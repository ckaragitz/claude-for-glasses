// Claude Code sessions as the glasses see them: the ones you started at the
// keyboard (read from Claude Code's own transcripts) and the ones started
// from the glasses, which this server runs and streams.
import { randomUUID } from "node:crypto";
import { homedir } from "node:os";
import { existsSync, lstatSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, statSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { getSessionInfo, listSessions, type SDKSessionInfo } from "@anthropic-ai/claude-agent-sdk";
import type { Runner } from "./runner.ts";
import { approvalAction, describeTool, ending, exactTarget, parsePreview, Plan, questionsIn, starting, takeIdeas, titleFor, type Attention, type Question, type Wire } from "./events.ts";
import type { Cloud } from "./cloud.ts";
import { needs, type Doing, type Roster, type Seat } from "./roster.ts";
import { CHAT_FOLDER } from "./chat.ts";
import { meant, nearest } from "./heard.ts";
import { choice, coworkLink, footer, type Cowork, type Sent } from "./cowork.ts";

const run = promisify(execFile);

export interface SessionSummary {
  id: string;
  title: string;
  project: string;
  cwd: string;
  lastModified: number;
  /** running: working now. waiting: needs an Allow / Deny. idle: ready for a message. */
  status: "running" | "waiting" | "idle";
  /** For the board. needs: waiting for you. working. done: finished, and ready for more. earlier: not open anymore. */
  state: "needs" | "working" | "done" | "earlier";
  /** One line: what it needs, what it's doing, or what it last said. */
  note?: string;
  /** It was stopped, or ended with an error. */
  cut?: true;
  /**
   * terminal: open in a terminal right now, and linked. keyboard: an earlier one, on disk.
   * open: in a terminal that isn't linked, so it can be watched but not talked to.
   * background: one of Claude Code's own background sessions.
   * glasses: started from the glasses. cloud: running on Anthropic's servers.
   * cowork: handed to the Claude app on this Mac.
   */
  origin: "glasses" | "keyboard" | "terminal" | "cloud" | "cowork" | "open" | "background" | "project";
  branch?: string;
  /** Where to watch a cloud session. */
  url?: string;
}

export interface Config {
  /** Folders whose sub-folders are your projects, e.g. ~/code. */
  roots: string[];
  /** Where `owner/repo` projects get cloned. */
  reposDir: string;
  /** Where work that isn't about a project gets a folder of its own. */
  workDir?: string;
  /** Folders the wearer calls something else, by path. */
  names?: () => Record<string, string>;
  githubToken?: string;
  approvalTimeoutMs: number;
  /** Seconds since the wearer last touched this computer. Null: unknown, treated as away. */
  idleSeconds?: () => Promise<number | null>;
  /** How long the keyboard must be quiet before the glasses get alerts about terminal sessions. */
  awayAfterS?: number;
  /** How often to check for that. */
  awayPollMs?: number;
  /** How long a linked terminal gets to react to a message before we say it didn't. */
  linkTimeoutMs?: number;
  /** How long Cowork gets to check in before we say to look in the Claude app. */
  coworkQuietMs?: number;
  /** How long Cowork waits on the wearer in one go. */
  coworkWaitMs?: number;
  cloud?: Cloud;
  /** The Claude app on this Mac. */
  cowork?: Cowork;
  /** Every session Claude Code knows about on this machine. */
  roster?: Roster;
  /** How often to look, while a phone is listening. */
  rosterPollMs?: number;
  /** How often to look what a session that's on the display is doing. */
  peekMs?: number;
  /** Fake session list for demos and tests. */
  listExisting?: () => Promise<SessionSummary[]>;
}

/** What the glasses say after trying to press Send. */
const SENT: Record<Sent, string> = {
  sent: "**Sent to Cowork on your Mac.** Follow along there or in the Claude app on your phone.",
  locked: "**It's open in Cowork, but not sent.** Your Mac is locked, so press Send when you're back.",
  "not-in-front": "**It's open in Cowork, but not sent.** Another app was in front. Press Send on your Mac.",
  "not-allowed": "**It's open in Cowork, but not sent.** To send from here, allow the helper on your Mac in System Settings, Privacy & Security, Accessibility.",
};

const NOT_LINKED = "That one's open in the Claude app or a terminal on your computer, so you can only watch it from here. Start Claude Code with claude-glasses to talk to it.";

const ELIDED = /⋯ [\d,.]+ code points elided ⋯/;

/** Whether a relayed preview could be of this input: the same text, but for spacing and what was left out. */
function relays(preview: string, input: Record<string, unknown>) {
  const squeeze = (v: string) => v.replace(/\\[nrt]|\s+/g, "");
  const parts = squeeze(preview.replace(/(…|\.\.\.)\s*$/, "")).split(/⋯[\d,.]+codepointselided⋯/);
  const all = squeeze(JSON.stringify(input));
  let at = parts[0]!.length;
  if (!all.startsWith(parts[0]!)) return false;
  for (const part of parts.slice(1)) {
    const i = all.indexOf(part, at);
    if (i < 0) return false;
    at = i + part.length;
  }
  return true;
}

type Seq = Wire & { seq: number; at: number };

/** What the server sends to the channel inside a terminal session. */
export type Inbox =
  | { type: "message"; text: string }
  | { type: "verdict"; id: string; allow: boolean }
  | { type: "answer"; id: string; answer: string };

/** A Claude Code session that's open in a terminal and linked through its channel. */
class Terminal {
  push?: (m: Inbox) => void;
  /** Claude Code's own id for the session, learned from its first hook. */
  claudeId?: string;
  /** This turn was asked for from the glasses, so its news always goes there. */
  fromGlasses = false;
  auto = false;
  stopping = false;
  turnStarted = Date.now();
  /** Set while we wait to see the terminal react to a message. */
  unanswered?: NodeJS.Timeout;
  gone?: NodeJS.Timeout;
  /** Answers given while the link was down. */
  held: Inbox[] = [];
  /** Steps that have started and not finished, with everything they were given. */
  steps = new Map<string, { tool: string; input: Record<string, unknown> }>();
  /** Open approvals, and the step each one is about when we know. */
  approvals = new Map<string, { tool: string; step?: string }>();
  /** Approvals Claude Code is holding on for. Undefined: it was settled somewhere else. */
  verdicts = new Map<string, (allow?: boolean) => void>();
  /** Said while a Project's thread was working. It hears it when it's about to stop. */
  next: string[] = [];
  /** Its list of what's to do, if it keeps one. */
  plan = new Plan();
}

/** A Cowork session that can answer through the connector in the Claude app. */
class Link {
  code = randomUUID().slice(0, 8);
  /** What the wearer has said that Claude hasn't picked up yet. */
  said: string[] = [];
  wake?: () => void;
  quiet?: NodeJS.Timeout;
  heardFrom = false;
}

export type HookReply = Record<string, unknown>;

class Live {
  events: Seq[] = [];
  listeners = new Set<(e: Seq) => void>();
  pending = new Map<string, (allow: boolean) => void>();
  questions = new Map<string, (answer: string) => void>();
  /** What's on the card for everything still open, to show again when the one in front is settled. */
  cards = new Map<string, Wire>();
  /** How earlier approvals went, so a second tap hears the truth. Undefined: nobody answered. */
  settled = new Map<string, boolean | undefined>();
  /** Said while Claude was still working. */
  queue: { text: string; auto: boolean }[] = [];
  /** Starts from the clock, so numbers keep going up when this server restarts. */
  private seq = Date.now() * 1000;
  controller?: AbortController;
  /** The last turn's. It may still be listening for a suggestion. */
  last?: AbortController;
  terminal?: Terminal;
  cowork?: Link;
  /** It has worked for the wearer since this server started. */
  used = false;
  /** Someone else's session: this only shows what Claude Code says about it. */
  seat?: Seat;
  /** Looks at what it's doing right away, and not at its next turn. */
  look?: () => void;
  url?: string;
  /** What the glasses app knows about the wearer that may help. */
  about?: string;
  status: SessionSummary["status"] = "idle";
  lastModified = Date.now();
  constructor(public id: string, public title: string, public cwd: string, public origin: SessionSummary["origin"], public started: boolean) {}

  private pulsed = 0;

  emit(e: Wire, at = Date.now()) {
    if (e.type === "alive") {
      // Only says that it's still at it, so it isn't kept, and a few a minute will do.
      if (at - this.pulsed < 5000) return;
      this.pulsed = at;
      for (const l of this.listeners) l({ ...e, seq: this.seq, at });
      return;
    }
    const s = { ...e, seq: ++this.seq, at } as Seq;
    this.events.push(s);
    if (this.events.length > 2000) this.events.splice(0, this.events.length - 2000);
    this.lastModified = at;
    for (const l of this.listeners) l(s);
  }
}

export class Sessions {
  private live = new Map<string, Live>();
  private inbox = new Map<string, Attention>();
  private held = new Map<string, Attention>();
  private watchers = new Set<(e: AttentionEvent) => void>();
  private poll?: NodeJS.Timeout;
  /** What Claude Code last said is on this machine, by session id. */
  private seats = new Map<string, Seat>();
  private looked = false;
  private looking?: Promise<void>;
  private lookout?: NodeJS.Timeout;
  /** The last thing each session said, kept until it works again. */
  private words = new Map<string, Promise<string>>();
  private workDir: string;
  constructor(private runner: Runner, private cfg: Config) { this.workDir = cfg.workDir ?? join(homedir(), "glasses-work"); }

  /** Projects you can name from the glasses: folders in your roots, and cloned repos. */
  projects(): { name: string; cwd: string }[] {
    // Theirs first, so a name they gave wins over a folder that's called nearly the same.
    const out = Object.entries(this.cfg.names?.() ?? {}).filter(([cwd]) => existsSync(cwd)).map(([cwd, name]) => ({ name, cwd }));
    const given = new Set(out.map((p) => p.cwd));
    for (const root of new Set([...this.cfg.roots, this.cfg.reposDir])) {
      if (!existsSync(root)) continue;
      for (const name of readdirSync(root)) {
        const cwd = join(root, name);
        try { if (statSync(cwd).isDirectory() && !name.startsWith(".") && !given.has(cwd)) out.push({ name: name.split("--").at(-1)!, cwd }); } catch { /* skip */ }
      }
    }
    return out;
  }

  /** What the wearer calls this folder, or the one it's in, if they've given it a name. */
  private called(cwd: string): string | undefined {
    return Object.entries(this.cfg.names?.() ?? {}).filter(([at]) => cwd === at || cwd.startsWith(at + "/")).sort(([a], [b]) => b.length - a.length)[0]?.[1];
  }

  /** The project a session is in. */
  private projectOf(cwd: string) { return this.called(cwd) ?? folder(cwd); }

  async list(): Promise<SessionSummary[]> {
    const [existing] = await Promise.all([this.cfg.listExisting?.() ?? this.keyboardSessions(), this.look()]);
    const mine = [...this.live.values()].filter((l) => !l.seat);
    const ids = new Set(mine.flatMap((l) => [l.id, l.terminal?.claudeId ?? l.id]));
    const known = new Map(existing.map((s) => [s.id, s]));
    const seated = await Promise.all([...this.seats.values()].filter((s) => !ids.has(s.sessionId)).map((s) => this.seated(s, known.get(s.sessionId))));
    const rank = { needs: 0, working: 1, done: 2, earlier: 3 };
    return [
      ...mine.map((l) => {
        // The name it has in Claude Code is the one they know it by.
        const seat = l.terminal?.claudeId ? this.seats.get(l.terminal.claudeId) : undefined;
        return { ...this.summary(l), ...(seat && named(seat) ? { title: named(seat)! } : {}) };
      }),
      ...seated,
      ...existing.filter((s) => !ids.has(s.id) && !this.seats.has(s.id)),
    ].sort((a, b) => rank[a.state] - rank[b.state] || b.lastModified - a.lastModified).slice(0, 60);
  }

  /** A session this server doesn't run, as Claude Code describes it. */
  private async seated(s: Seat, known?: SessionSummary): Promise<SessionSummary> {
    const lastModified = known?.lastModified ?? s.startedAt;
    // Background sessions stay on Claude Code's list for good. After a day they're history.
    const old = s.background && (s.state === "done" || s.state === "failed") && Date.now() - lastModified > 24 * 3600_000;
    const said = s.state === "done" && !old ? await this.lastSaid(s) : "";
    const note = s.state === "needs" ? needs(s) : s.state === "failed" ? "Stopped with an error" : said ? plain(takeIdeas(said).text) : undefined;
    return {
      id: s.sessionId, title: named(s) ?? known?.title ?? s.name ?? "Claude Code session", project: this.projectOf(s.cwd), cwd: s.cwd, lastModified,
      status: s.state === "needs" ? "waiting" : s.state === "working" ? "running" : "idle",
      state: old ? "earlier" : s.state === "failed" ? "done" : s.state,
      origin: s.background ? "background" : "open",
      ...(s.state === "failed" ? { cut: true as const } : {}), ...(note ? { note } : {}), ...(known?.branch ? { branch: known.branch } : {}),
    };
  }

  private lastSaid(s: Seat): Promise<string> {
    let p = this.words.get(s.sessionId);
    if (!p) this.words.set(s.sessionId, p = this.cfg.roster!.lastWords(s.sessionId, s.cwd).catch(() => ""));
    return p;
  }

  /** Stopped, or cut off when this server or the computer did. That's no answer, whatever it said before. */
  private async cutOff(id: string, cwd: string): Promise<boolean> {
    return await this.cfg.roster?.cutOff?.(id, cwd).catch(() => false) ?? false;
  }

  /** Asks Claude Code what's on this machine, once at a time. */
  private look(): Promise<void> {
    if (!this.cfg.roster) return Promise.resolve();
    return this.looking ??= this.takeStock(this.cfg.roster).finally(() => { this.looking = undefined; });
  }

  private async takeStock(roster: Roster) {
    const list = (await roster.list())?.filter((s) => !ownChat(s.cwd));
    if (!list) return; // it couldn't say, so what it said last still stands
    const before = this.seats;
    this.seats = new Map(list.map((s) => [s.sessionId, s]));
    const linked = new Set([...this.live.values()].flatMap((l) => (l.seat ? [] : [l.id, l.terminal?.claudeId ?? l.id])));
    for (const id of before.keys()) if (!this.seats.has(id)) this.left(id);
    for (const s of list) {
      const was = before.get(s.sessionId);
      if (s.state === "working") this.words.delete(s.sessionId);
      if (linked.has(s.sessionId)) continue; // its own hooks say more, and sooner
      if (was && was.state === s.state && was.waitingFor === s.waitingFor) continue;
      if (was) this.clear(s.sessionId);
      const l = this.live.get(s.sessionId);
      if (l) { l.seat = s; void this.report(l, s); }
      if (s.state === "needs") void this.nudge(s, "waiting", needs(s));
      // What had already finished when we first looked is old news.
      else if (this.looked && was?.state === "working" && s.background) void this.lastSaid(s).then((text) => this.nudge(s, "finished", s.state === "failed" ? "Stopped with an error" : takeIdeas(text).text || "Finished"));
      if (l && s.state !== "working" && s.state !== "needs") this.passOn(l, s);
    }
    this.looked = true;
  }

  /** Its window closed, or it was cleared away. */
  private left(id: string) {
    this.words.delete(id);
    const l = this.live.get(id);
    if (!l?.seat) return;
    this.clear(id);
    if (l.queue.length) l.emit({ type: "error", message: "That session closed before it got your message", retryable: false });
    if (l.status !== "idle") l.emit({ type: "done", stopReason: "closed", elapsedMs: 0 });
    this.live.delete(id);
  }

  private async nudge(s: Seat, kind: "waiting" | "finished", text: string) {
    const known = (await this.keyboardSessions()).find((k) => k.id === s.sessionId);
    // It may have moved on while we looked up its name.
    const now = this.seats.get(s.sessionId);
    if (!now || now.state !== s.state) return;
    const title = named(s) ?? known?.title ?? s.name ?? "Claude Code session";
    this.tap({ id: `${s.sessionId}:${kind}:${Date.now()}`, kind, sessionId: s.sessionId, title, project: this.projectOf(s.cwd), text: plain(text), at: Date.now() },
      false, () => this.seats.get(s.sessionId)?.state === s.state);
  }

  /**
   * Shows where a session is that only Claude Code can see into. `when` is when it got there, if it wasn't just now.
   * `back`: see `open`.
   */
  private async report(l: Live, s: Seat, when?: number, back = false) {
    if (s.state === "working") {
      l.status = "running";
      l.emit({ type: "phase", phase: "working", label: s.background ? "Working in the background" : "Working at your computer" });
      void this.peek(l, s);
      return;
    }
    const { text: said, ideas } = takeIdeas(await this.lastSaid(s));
    const cut = back && s.state === "done" && await this.cutOff(s.sessionId, s.cwd);
    if (l.seat !== s) return;
    l.emit({ type: "phase", phase: "writing", label: "Latest" });
    const ask = s.state === "needs" ? `**${needs(s)}.** Answer it at your computer.` : s.state === "failed" ? "**It stopped with an error.**" : "";
    const text = [ask, said].filter(Boolean).join("\n\n") || "Nothing to show yet.";
    l.emit({ type: "text", text });
    l.status = s.state === "needs" ? "waiting" : "idle";
    if (ideas.length && s.state === "done") l.emit({ type: "next", ideas });
    l.emit({ type: "phase", phase: "done", label: s.state === "needs" ? needs(s) : "Done" });
    l.emit({ type: "done", stopReason: s.state === "failed" ? "error" : cut ? "closed" : "end_turn", elapsedMs: 0 }, when);
  }

  /** Shows what it's doing, for as long as someone is looking. */
  private async peek(l: Live, s: Seat) {
    const roster = this.cfg.roster!, shown = new Map<string, Doing["state"]>();
    let thinking = false, since = 0, plan = "";
    const end = (id: string, state: Doing["state"], d?: Doing) => {
      l.emit(ending(id, state === "failed", d?.tool, d?.out, d?.input), d?.ended);
      shown.set(id, state);
    };
    while (roster.doing && this.live.get(l.id) === l && l.seat === s && l.status === "running") {
      // Nobody has it on their display right now.
      const now = l.listeners.size ? await roster.doing(s.sessionId, s.cwd).catch(() => undefined) : undefined;
      if (l.seat !== s) return;
      if (now?.since && now.since !== since) l.emit({ type: "began" }, since = now.since);
      for (const d of now?.steps ?? []) {
        if (shown.get(d.id) === d.state) continue;
        if (d.said !== undefined) {
          l.emit({ type: "said", text: takeIdeas(d.said).text }, d.at);
          shown.set(d.id, d.state);
          continue;
        }
        if (!shown.has(d.id)) {
          for (const e of starting(d.id, d.tool, d.input)) l.emit(e, d.at);
          shown.set(d.id, "going");
          thinking = false;
        }
        if (d.state !== "going") end(d.id, d.state, d);
      }
      if (now) {
        const items = JSON.stringify(now.plan);
        if (now.plan.length && items !== plan) { plan = items; l.emit({ type: "plan", items: now.plan }); }
        // One that ended just before it was told something new isn't on the list any more.
        for (const [id, state] of shown) if (state === "going" && !now.steps.some((d) => d.id === id)) end(id, "done");
        // Between two steps it's thinking about the next one.
        if (!thinking && shown.size && !now.steps.some((d) => d.state === "going")) {
          thinking = true;
          l.emit({ type: "phase", phase: "thinking", label: "Thinking" });
        }
      }
      await new Promise<void>((r) => { l.look = r; setTimeout(r, this.cfg.peekMs ?? 2000).unref(); });
    }
  }

  /** What was said while a background session worked, now that it can listen. */
  private passOn(l: Live, s: Seat) {
    const next = l.queue.splice(0);
    if (next.length) void this.sendTo(l, s, next.map((n) => n.text).join("\n\n")).catch((e: Error) => l.emit({ type: "error", message: e.message, retryable: true }));
  }

  private async sendTo(l: Live, s: Seat, text: string) {
    await this.cfg.roster!.send(s, text).catch(() => { throw new HttpError(502, "Claude Code didn't take that message. Try it at your computer."); });
    l.status = "running";
    l.emit({ type: "began" });
    l.emit({ type: "phase", phase: "thinking", label: "Picking up where it left off" });
    // So the next look tells working from done, however quick it was.
    this.words.delete(s.sessionId);
    const now = { ...s, state: "working" as const };
    this.seats.set(s.sessionId, now);
    l.seat = now;
  }

  /**
   * Follows a session from the board that this server doesn't run, or one from earlier. `back`: the phone was following it
   * when this server restarted, so it may have missed the answer and the files.
   */
  async open(id: string, back = false): Promise<void> {
    if (this.live.has(id)) return;
    const found = (await this.list()).find((s) => s.id === id) ?? await this.older(id);
    if (!found || this.live.has(id)) return;
    const seat = this.seats.get(id);
    const l = new Live(id, found.title, found.cwd, found.origin, true);
    this.live.set(id, l);
    l.emit({ type: "session", id, title: l.title });
    if (seat) { l.seat = seat; return this.report(l, seat, found.lastModified, back); }
    const { text, ideas } = takeIdeas(await this.cfg.roster?.lastWords(id, found.cwd).catch(() => "") ?? "");
    const cut = back && await this.cutOff(id, found.cwd);
    if (l.events.length > 1) return; // they've already said something
    // The phone may have the answer already. This takes its place, and doesn't end up behind it.
    if (back && text) l.emit({ type: "began" });
    if (text || !back) l.emit({ type: "text", text: text || "Say what's next, and Claude picks up where it left off." });
    // The phone knows which ones it already has.
    const files = back ? this.made(l.cwd) : [];
    if (files.length) l.emit({ type: "files", files });
    if (ideas.length) l.emit({ type: "next", ideas });
    l.emit({ type: "phase", phase: "done", label: "Done" });
    l.emit({ type: "done", stopReason: cut ? "closed" : "end_turn", elapsedMs: 0 }, found.lastModified);
  }

  /** The last thing Claude said in a session that's done and can be told what's next. Otherwise nothing. */
  async leftOff(id: string): Promise<string> {
    await this.open(id);
    const l = this.live.get(id);
    if (!l || l.status !== "idle" || l.seat && !l.seat.background || ["cloud", "cowork", "project"].includes(l.origin)) return "";
    const said = lastWords(l);
    return said === "Finished" ? "" : said;
  }

  private async keyboardSessions(): Promise<SessionSummary[]> {
    const infos = await listSessions({ limit: 60 }).catch(() => []);
    return infos.filter((i) => !ownChat(i.cwd ?? "")).map((i) => this.earlier(i));
  }

  /** One that's too long ago for the board. The phone keeps its list of jobs for longer than that. */
  private async older(id: string): Promise<SessionSummary | undefined> {
    if (this.cfg.listExisting) return;
    const i = await getSessionInfo(id).catch(() => undefined);
    return i && !ownChat(i.cwd ?? "") ? this.earlier(i) : undefined;
  }

  private earlier(i: SDKSessionInfo): SessionSummary {
    return {
      id: i.sessionId,
      title: i.customTitle ?? clean(i.summary || i.firstPrompt || "Claude Code session"),
      project: i.cwd ? this.projectOf(i.cwd) : "",
      cwd: i.cwd ?? "",
      lastModified: i.lastModified,
      status: "idle" as const,
      state: "earlier" as const,
      origin: "keyboard" as const,
      ...(i.gitBranch ? { branch: i.gitBranch } : {}),
    };
  }

  private summary(l: Live): SessionSummary {
    const state = l.status === "waiting" ? "needs" : l.status === "running" ? "working" : l.origin === "cloud" || l.origin === "keyboard" && !l.used ? "earlier" : "done";
    const note = noteFor(l, state);
    return { id: l.id, title: l.title, project: this.projectOf(l.cwd), cwd: l.cwd, lastModified: l.lastModified, status: l.status, state, origin: l.origin,
      ...(state === "done" && cutShort(l) ? { cut: true as const } : {}), ...(note ? { note } : {}), ...(l.url ? { url: l.url } : {}) };
  }

  /** How a session that's open here is doing right now. */
  standing(id: string): Pick<SessionSummary, "state" | "note"> | undefined {
    const l = this.live.get(id);
    return l && this.summary(l);
  }

  /** Starts a new Claude Code session in a project. `said` is where that's named, when the prompt has more in it than their own words. */
  async create(prompt: string, project: string | undefined, auto: boolean, about?: string, title?: string, said = prompt): Promise<SessionSummary> {
    return this.begin(prompt, await this.resolveProject(project, said), auto, title, about);
  }

  /** Starts something that isn't about a project, in a new folder of its own. What it makes there goes to the phone. */
  createAtDesk(prompt: string, title: string, auto: boolean): SessionSummary {
    const name = title.normalize("NFKD").toLowerCase().replace(/[^a-z0-9]+/g, "-").slice(0, 50).replace(/^-+|-+$/g, "") || "job";
    let cwd = join(this.workDir, name);
    for (let n = 2; existsSync(cwd); n++) cwd = join(this.workDir, `${name}-${n}`);
    mkdirSync(cwd, { recursive: true });
    return this.begin(prompt, cwd, auto, title);
  }

  private atDesk(cwd: string) { return cwd.startsWith(this.workDir + "/"); }

  /** What a job at the desk has finished, newest last. Only plain files at the top of its folder. */
  private made(cwd: string, since = 0): { id: string; name: string }[] {
    if (!this.atDesk(cwd) || !existsSync(cwd)) return [];
    return readdirSync(cwd).filter((n) => !n.startsWith(".") && MADE.test(n)).flatMap((name) => {
      const s = lstatSync(join(cwd, name));
      return s.isFile() && s.size > 0 && s.size <= MOST && s.mtimeMs >= since ? [{ id: `${Math.round(s.mtimeMs)}-${name}`, name, at: s.mtimeMs }] : [];
    }).sort((a, b) => a.at - b.at).slice(-10).map(({ id, name }) => ({ id, name }));
  }

  /** Where one of those is, to send it to the phone. */
  async file(id: string, name: string): Promise<string> {
    await this.open(id);
    const l = this.live.get(id);
    if (!l || !this.made(l.cwd).some((f) => f.name === name)) throw new HttpError(404, "No such file");
    return join(l.cwd, name);
  }

  private begin(prompt: string, cwd: string, auto: boolean, title = titleFor(prompt), about?: string): SessionSummary {
    const l = new Live(randomUUID(), title, cwd, "glasses", false);
    l.about = about;
    this.live.set(l.id, l);
    l.emit({ type: "session", id: l.id, title: l.title });
    this.turn(l, prompt, auto);
    return this.summary(l);
  }

  /** Starts a session on Anthropic's servers, which carries on when this computer sleeps. */
  async createInCloud(prompt: string, project: string | undefined, said = prompt): Promise<SessionSummary> {
    if (!this.cfg.cloud) throw new HttpError(400, "Cloud sessions aren't set up on this machine");
    const cwd = await this.resolveProject(project, said);
    const s = await this.cfg.cloud.start(prompt, cwd).catch((e: Error) => { throw new HttpError(502, e.message); });
    const l = new Live(s.id, titleFor(prompt), cwd, "cloud", true);
    l.url = s.url;
    this.live.set(l.id, l);
    l.emit({ type: "session", id: l.id, title: l.title });
    this.cloudSent(l, "**It's running in the cloud.** You can close your laptop.\n- Follow along in the Claude app");
    return this.summary(l);
  }

  /** Starts a Cowork session in the Claude app on this Mac, once the wearer says to send it. */
  async createInCowork(message: string): Promise<SessionSummary> {
    const app = this.cfg.cowork;
    if (!app) throw new HttpError(400, "Cowork needs the Claude app on a Mac");
    if (await app.locked()) throw new HttpError(409, "Your Mac is locked");
    if (!(await app.allowed())) throw new HttpError(409, "Your Mac doesn't let the glasses send to Cowork yet");
    const l = new Live(randomUUID(), titleFor(message), homedir(), "cowork", true);
    this.live.set(l.id, l);
    l.emit({ type: "session", id: l.id, title: l.title });
    const link = app.linked() ? new Link() : undefined;
    const tail = link ? footer(link.code) : "";
    if (coworkLink(message, tail).cut) l.emit({ type: "note", text: "The notes were long, so the end was left out" });
    l.controller = new AbortController();
    void (async () => {
      const q = { question: "Start this in Cowork on your Mac?", options: ["Send", "Just open it", "Not now"] };
      const picked = choice(await this.question(l, randomUUID(), q, l.controller!.signal));
      l.controller = undefined; // from here it's Claude's, and can't be stopped from the glasses
      if (picked === "no") return this.handedOff(l, "**Not sent.** Nothing was opened.", "Not sent");
      l.emit({ type: "phase", phase: "working", label: "Opening Cowork" });
      const { running } = await app.open(message, tail);
      const sent = picked === "send" ? await app.send(running) : undefined;
      if (sent === "sent" && link) {
        l.cowork = link;
        l.emit({ type: "phase", phase: "working", label: "Sent to Cowork" });
        return this.expect(l, link);
      }
      this.handedOff(l, sent ? SENT[sent] : "**It's open in Cowork on your Mac.** Press Send there when you're ready.", sent === "sent" ? "In Cowork" : "Open on your Mac");
    })().catch(() => {
      l.emit({ type: "error", message: "Couldn't open the Claude app on your Mac", retryable: true });
      l.emit({ type: "done", stopReason: "error", elapsedMs: 0 });
    }).finally(() => { l.status = l.cowork ? "running" : "idle"; });
    return this.summary(l);
  }

  /** Cowork can't be watched, only heard from. If it goes quiet, say where to look. */
  private expect(l: Live, c: Link) {
    clearTimeout(c.quiet);
    c.quiet = setTimeout(() => {
      if (l.status !== "running") return;
      l.status = "idle";
      this.handedOff(l, c.heardFrom ? "**Cowork has gone quiet.** Check on it in the Claude app." : SENT.sent, "In Cowork");
    }, c.heardFrom ? (this.cfg.coworkQuietMs ?? 180_000) * 3 : this.cfg.coworkQuietMs ?? 180_000).unref();
  }

  private linked(code: string): { l: Live; c: Link } {
    for (const l of this.live.values()) if (l.cowork && l.cowork.code === code) {
      l.cowork.heardFrom = true;
      this.expect(l, l.cowork);
      return { l, c: l.cowork };
    }
    throw new HttpError(404, "The wearer closed this session on their glasses");
  }

  coworkUpdate(code: string, text: string, finished: boolean) {
    const { l } = this.linked(code);
    if (!finished) {
      l.status = "running";
      const id = randomUUID();
      l.emit({ type: "phase", phase: "working", label: "Working in Cowork" });
      l.emit({ type: "step", id, status: "start", icon: "sparkle", label: text });
      l.emit({ type: "step", id, status: "end", icon: "sparkle", label: text });
      return;
    }
    l.status = "idle";
    this.notify(l, "finished", text);
    this.handedOff(l, text, "Done");
  }

  coworkAsk(code: string, q: Question) {
    const { l, c } = this.linked(code);
    void this.question(l, randomUUID(), q).then((a) => { if (a) this.tell(c, `Asked "${q.question}", they answered: ${a}`); });
  }

  private tell(c: Link, text: string) { c.said.push(text); c.wake?.(); }

  /** What the wearer has said since Claude last looked, waiting a while if it's nothing. */
  async heard(code: string, waitMs = this.cfg.coworkWaitMs ?? 50_000): Promise<string[]> {
    const { c } = this.linked(code);
    if (!c.said.length && waitMs) {
      await new Promise<void>((done) => {
        const t = setTimeout(done, waitMs);
        c.wake = () => { clearTimeout(t); done(); };
      });
      c.wake = undefined;
    }
    return c.said.splice(0);
  }

  /** Claude Code has no way to stream a cloud session back yet, so say it's on its way and leave it there. */
  private cloudSent(l: Live, text: string) { this.handedOff(l, text, "In the cloud"); }

  private handedOff(l: Live, text: string, label: string) {
    const more = l.events.some((e) => e.type === "text");
    l.emit({ type: "phase", phase: "writing", label });
    l.emit({ type: "text", text: more ? `\n\n${text}` : text });
    l.emit({ type: "phase", phase: "done", label });
    l.emit({ type: "done", stopReason: "handed_off", elapsedMs: 0 });
  }

  /** Sends a message: a follow-up to a glasses run, or a new turn in a keyboard session. */
  async message(id: string, text: string, auto: boolean): Promise<SessionSummary> {
    let l = this.live.get(id);
    if (!l) {
      const found = (await this.list()).find((s) => s.id === id);
      l = this.live.get(id); // another message may have picked it up meanwhile
      if (l) return this.message(id, text, auto);
      if (!found) throw new HttpError(404, "No such session");
      if (!found.cwd || !existsSync(found.cwd)) throw new HttpError(409, "That session's folder isn't on this machine");
      const seat = this.seats.get(id);
      l = new Live(id, found.title, found.cwd, found.origin, true);
      if (seat) { l.seat = seat; if (!seat.background) throw new HttpError(409, NOT_LINKED); }
      this.live.set(id, l);
    }
    if (l.terminal) return this.say(l, l.terminal, text, auto);
    if (l.status === "idle" || l.seat) {
      await this.look();
      const seat = this.seats.get(id);
      if (seat) return this.sayTo(l, seat, text, auto);
      l.seat = undefined;
    }
    if (l.cowork) {
      l.status = "running";
      l.emit({ type: "phase", phase: "working", label: "Told Cowork" });
      this.tell(l.cowork, text);
      this.expect(l, l.cowork);
      return this.summary(l);
    }
    if (l.origin === "cowork") throw new HttpError(409, "Carry on in the Claude app. Cowork can't take messages from here.");
    if (l.origin === "cloud") {
      await this.cfg.cloud?.send(id, text).catch(() => { throw new HttpError(502, "The cloud session didn't take that message"); });
      this.cloudSent(l, "**Sent.** Claude will pick it up in the cloud.");
      return this.summary(l);
    }
    if (l.status !== "idle") {
      l.queue.push({ text, auto });
      l.emit({ type: "note", text: "Claude will get to that next" });
      return this.summary(l);
    }
    this.turn(l, text, auto);
    return this.summary(l);
  }

  /** A message for a session Claude Code is running itself. Resuming one that's open would start a second copy of it. */
  private async sayTo(l: Live, s: Seat, text: string, auto: boolean): Promise<SessionSummary> {
    if (!s.background) throw new HttpError(409, NOT_LINKED);
    if (s.state === "needs") throw new HttpError(409, "It needs an answer at your computer first. In a terminal: claude agents");
    l.seat = s;
    if (s.state === "working") {
      l.queue.push({ text, auto });
      l.status = "running";
      l.emit({ type: "note", text: "Claude will get to that next" });
    } else await this.sendTo(l, s, text);
    return this.summary(l);
  }

  private turn(l: Live, prompt: string, auto: boolean) {
    const controller = new AbortController();
    l.last?.abort();
    l.controller = l.last = controller;
    l.used = true;
    l.status = "running";
    const started = Date.now();
    const resume = l.started ? l.id : undefined, called = this.called(l.cwd);
    l.started = true;
    l.emit({ type: "began" });
    this.runner
      .turn({
        prompt,
        cwd: l.cwd,
        sessionId: l.id,
        ...(resume ? { resume } : {}),
        ...(this.atDesk(l.cwd) ? { desk: true } : {}),
        ...(l.about ? { about: l.about } : {}),
        ...(called ? { called } : {}),
        signal: controller.signal,
        emit: (e) => l.emit(e),
        decide: (req) => this.ask(l, req, auto, controller.signal),
        ask: (q) => this.question(l, randomUUID(), q, controller.signal),
      })
      .then(({ stopReason }) => {
        const files = this.made(l.cwd, started - 1000);
        if (files.length) l.emit({ type: "files", files });
        if (stopReason === "end_turn") this.notify(l, "finished", lastWords(l));
        l.emit({ type: "phase", phase: "done", label: stopReason === "end_turn" ? "Done" : stopReason === "interrupted" ? "Stopped" : "Didn't finish" });
        l.emit({ type: "done", stopReason, elapsedMs: Date.now() - started });
      })
      .catch((err: unknown) => {
        l.emit({ type: "error", message: err instanceof Error ? err.message : String(err), retryable: true });
        l.emit({ type: "done", stopReason: "error", elapsedMs: Date.now() - started });
      })
      .finally(() => {
        l.status = "idle";
        l.controller = undefined;
        const next = l.queue.splice(0);
        if (next.length && this.live.get(l.id) === l) this.turn(l, next.map((n) => n.text).join("\n\n"), next.every((n) => n.auto));
      });
  }

  private ask(l: Live, req: { id: string; tool: string; input: Record<string, unknown> }, auto: boolean, signal: AbortSignal): Promise<boolean | undefined> {
    const { label, detail } = describeTool(req.tool, req.input);
    if (auto) {
      l.emit({ type: "note", text: `Auto mode allowed: ${detail ?? label}` });
      return Promise.resolve(true);
    }
    const code = exactTarget(req.tool, req.input);
    this.show(l, req.id, {
      type: "approval", id: req.id, tool: req.tool, action: approvalAction(req.tool),
      summary: detail ? `${label}: ${detail}` : label, ...(code ? { code } : {}),
    });
    this.notify(l, "approval", code ?? approvalAction(req.tool), req.id, req.tool);
    return new Promise((resolve) => {
      const settle = (allow: boolean | undefined, quietly = false) => {
        clearTimeout(timer);
        if (!l.pending.delete(req.id)) return;
        l.settled.set(req.id, allow);
        this.clear(l.id, req.id);
        l.cards.delete(req.id);
        l.emit({ type: "resolved", id: req.id, label: allow === undefined ? "No answer, so it was skipped" : allow ? "Approved" : "Denied" });
        if (!quietly) this.next(l, allow === undefined ? "No answer, so it was skipped" : allow ? "Approved" : "Denied");
        resolve(allow);
      };
      const timer = setTimeout(() => settle(undefined), this.cfg.approvalTimeoutMs);
      l.pending.set(req.id, settle);
      // Stopped: "done" is on its way, so nothing after it may say it's working.
      signal.addEventListener("abort", () => settle(false, true), { once: true });
    });
  }

  /** Puts a card on the glasses. */
  private show(l: Live, id: string, card: Wire) {
    l.cards.set(id, card);
    l.emit(card);
    l.emit({ type: "phase", phase: "waiting", label: card.type === "question" ? "Has a question" : "Needs your OK" });
    l.status = "waiting";
  }

  /** After one is settled: the next one that's still open, or back to work. */
  private next(l: Live, label: string) {
    l.emit({ type: "phase", phase: "working", label });
    const [id, card] = [...l.cards].at(-1) ?? [];
    if (id && card) this.show(l, id, card);
    else if (l.status === "waiting") l.status = "running";
  }

  /** Settles an approval. Says how it went if that had already happened. */
  decide(id: string, approvalId: string, allow: boolean): { already?: boolean; allowed?: boolean } {
    const l = this.live.get(id), settle = l?.pending.get(approvalId);
    if (l && !settle && l.settled.has(approvalId)) return { already: true, allowed: l.settled.get(approvalId) === true };
    if (!l || !settle) throw new HttpError(404, "No such approval");
    const card = l.cards.get(approvalId);
    try { settle(allow); } catch (err) {
      if (card) l.emit(card); // the phone already took it down
      throw err;
    }
    return {};
  }

  /** Puts a question on the glasses and waits for the answer. */
  private question(l: Live, id: string, q: Question, signal?: AbortSignal): Promise<string> {
    this.show(l, id, { type: "question", id, question: q.question, options: q.options.slice(0, 4) });
    this.notify(l, "question", q.question, id);
    return new Promise((resolve) => {
      const settle = (answer: string, quietly = false) => {
        if (!l.questions.delete(id)) return;
        this.clear(l.id, id);
        l.cards.delete(id);
        l.emit({ type: "resolved", id, label: "Got it" });
        if (!quietly) this.next(l, "Got it");
        resolve(answer);
      };
      l.questions.set(id, settle);
      signal?.addEventListener("abort", () => settle("", !l.cowork && l.origin !== "cowork"), { once: true });
    });
  }

  answer(id: string, questionId: string, answer: string) {
    const settle = this.live.get(id)?.questions.get(questionId);
    if (!settle) throw new HttpError(404, "That question was already answered");
    settle(answer);
  }

  // Terminal sessions ----------------------------------------------------------

  /** A session in a terminal says hello (and again after a dropped connection). */
  attach(id: string, cwd: string) {
    let l = this.live.get(id);
    if (!l) {
      l = new Live(id, "Terminal session", cwd, "terminal", true);
      l.terminal = new Terminal();
      this.live.set(id, l);
      l.emit({ type: "session", id, title: l.title });
    }
    return l;
  }

  /** Opens the line into the terminal. Returns how to hang up. */
  connect(id: string, push: (m: Inbox) => void): () => void {
    const l = this.terminal(id);
    const t = l.terminal!;
    clearTimeout(t.gone);
    t.push = push;
    for (const m of t.held.splice(0)) push(m);
    return () => {
      if (t.push !== push) return;
      t.push = undefined;
      // Closed terminal, or a blip? Give it a moment to come back.
      t.gone = setTimeout(() => {
        this.settleTerminal(l, t, "The terminal was closed");
        if (l.status !== "idle") l.emit({ type: "done", stopReason: "closed", elapsedMs: Date.now() - t.turnStarted });
        this.live.delete(id);
      }, 8000);
      t.gone.unref();
    };
  }

  private terminal(id: string): Live {
    const l = this.live.get(id);
    if (!l?.terminal) throw new HttpError(404, "No such terminal session");
    return l;
  }

  /** Says something into the running terminal session. Claude queues it if it's busy. */
  private say(l: Live, t: Terminal, text: string, auto: boolean): SessionSummary {
    if (!t.push) throw new HttpError(409, "That terminal isn't connected right now");
    const idle = l.status === "idle";
    if (idle && l.origin === "project") throw new HttpError(409, "That thread has finished. Pick it up in the Claude app, or say “start a new session” to work on it here.");
    t.fromGlasses = true;
    t.auto = auto;
    if (idle) {
      l.status = "running";
      t.turnStarted = Date.now();
      l.emit({ type: "began" });
      l.emit({ type: "phase", phase: "thinking", label: "Working in your terminal" });
      const ms = this.cfg.linkTimeoutMs ?? 30_000;
      clearTimeout(t.unanswered);
      t.unanswered = setTimeout(() => {
        l.status = "idle";
        l.emit({ type: "error", retryable: true, message: "Your terminal didn't pick that up. Claude Code channels may be turned off: see the code-server guide." });
      }, ms);
      t.unanswered.unref();
    } else {
      l.emit({ type: "note", text: "Claude will get to that next" });
    }
    t.push({ type: "message", text });
    return this.summary(l);
  }

  /** Claude Code's Allow / Deny prompt, relayed. It stays open in the terminal too. */
  permission(id: string, p: { request_id: string; tool_name: string; description: string; input_preview: string }) {
    const l = this.terminal(id);
    const t = l.terminal!;
    const verdict = (allow: boolean) => t.push?.({ type: "verdict", id: p.request_id, allow });
    // What's relayed here has its line breaks folded and the middle of long values left out. The hook had it all.
    const matches = [...t.steps].filter(([step, x]) => x.tool === p.tool_name && relays(p.input_preview, x.input) && ![...t.approvals.values()].some((a) => a.step === step));
    const same = new Set(matches.map(([, x]) => JSON.stringify(x.input))).size === 1;
    const match = same ? matches[0] : undefined;
    const input = match?.[1].input ?? (ELIDED.test(p.input_preview) ? undefined : parsePreview(p.input_preview));
    const code = input ? exactTarget(p.tool_name, input) ?? p.input_preview : `${p.input_preview}\n… and more not shown`;
    if (t.auto) {
      l.emit({ type: "note", text: `Auto mode allowed: ${p.description}` });
      return verdict(true);
    }
    t.approvals.set(p.request_id, { tool: p.tool_name, ...(match ? { step: match[0] } : {}) });
    l.pending.set(p.request_id, (allow) => {
      if (allow && !t.push) throw new HttpError(409, "That terminal isn't connected right now. Try again in a moment.");
      if (!allow && match) t.steps.delete(match[0]); // it won't run, so it never finishes
      l.settled.set(p.request_id, allow);
      verdict(allow);
      this.resolved(l, t, p.request_id, allow ? "Approved" : "Denied");
    });
    this.show(l, p.request_id, { type: "approval", id: p.request_id, tool: p.tool_name, action: approvalAction(p.tool_name), summary: p.description, code });
    this.notify(l, "approval", code, p.request_id, p.tool_name);
  }

  private resolved(l: Live, t: Terminal, requestId: string, label: string) {
    if (!l.pending.delete(requestId)) return;
    t.approvals.delete(requestId);
    t.verdicts.get(requestId)?.();
    this.clear(l.id, requestId);
    l.cards.delete(requestId);
    l.emit({ type: "resolved", id: requestId, label });
    this.next(l, label);
  }

  private settleTerminal(l: Live, t: Terminal, label: string) {
    for (const id of [...t.approvals.keys()]) this.resolved(l, t, id, label);
    for (const settle of [...l.questions.values()]) settle("");
  }

  /** ask_glasses, called by Claude in the terminal. */
  askFromTerminal(id: string, q: { id: string; question: string; options: string[] }) {
    const l = this.terminal(id);
    void this.question(l, q.id, q).then((answer) => {
      const m: Inbox = { type: "answer", id: q.id, answer };
      if (l.terminal?.push) l.terminal.push(m); else l.terminal?.held.push(m);
    });
  }

  /** Claude Code's hooks: how the glasses follow along with a terminal session. */
  hook(id: string, h: Record<string, unknown>): HookReply {
    const l = this.terminal(id);
    const t = l.terminal!;
    const there = l.origin === "project" ? "Answered in the Claude app" : "Answered in the terminal";
    const event = String(h.hook_event_name ?? "");
    if (typeof h.session_id === "string") t.claudeId = h.session_id;
    if (typeof h.cwd === "string" && event === "SessionStart") l.cwd = h.cwd;
    clearTimeout(t.unanswered);
    const tool = String(h.tool_name ?? "");
    const input = (h.tool_input ?? {}) as Record<string, unknown>;
    const stepId = String(h.tool_use_id ?? randomUUID());
    if (h.agent_id) {
      // Helpers' own steps stay off the glasses, but their approvals need the whole request.
      if (event === "PreToolUse") t.steps.set(stepId, { tool, input });
      if (event === "PostToolUse" || event === "PostToolUseFailure") {
        t.steps.delete(stepId);
        const done = [...t.approvals].find(([, a]) => a.step === stepId);
        if (done) this.resolved(l, t, done[0], there);
      }
      return {};
    }

    switch (event) {
      case "UserPromptSubmit": {
        const raw = String(h.prompt ?? "");
        const said = /<channel source="[^"]*glasses[^"]*"[^>]*>\s*([\s\S]*?)\s*<\/channel>/.exec(raw);
        const prompt = said ? said[1]! : raw;
        // Typing at the keyboard means they're back, whatever the last turn was up to.
        if (!said) {
          t.fromGlasses = t.auto = t.stopping = false;
          this.settleTerminal(l, t, there);
        }
        if (["Terminal session", "Project thread"].includes(l.title) && prompt.trim()) l.title = titleFor(prompt);
        if (l.status === "idle") {
          t.turnStarted = Date.now();
          l.emit({ type: "began" });
        }
        l.status = "running";
        this.clear(l.id);
        l.emit({ type: "phase", phase: "thinking", label: "Thinking" });
        break;
      }
      case "PreToolUse": {
        if (t.stopping) {
          t.stopping = false;
          return { continue: false, stopReason: "Stopped from your glasses" };
        }
        if (tool.startsWith("mcp__glasses__")) break;
        if (Plan.keeps(tool)) {
          const items = t.plan.use(stepId, tool, input);
          if (items) l.emit({ type: "plan", items });
          break;
        }
        t.steps.set(stepId, { tool, input });
        if (!l.cards.size) l.status = "running";
        for (const e of starting(stepId, tool, input)) l.emit(e);
        if (tool === "AskUserQuestion" && l.origin !== "project") {
          const q = questionsIn(input)[0]?.question ?? "Claude has a question";
          l.emit({ type: "note", text: `Waiting at your computer: ${q}` });
          this.notify(l, "waiting", q);
        }
        break;
      }
      case "PostToolUse":
      case "PostToolUseFailure": {
        // It ran, so someone said yes in the terminal. Another one like it may still be waiting.
        t.steps.delete(stepId);
        const alike = [...t.approvals].filter(([, a]) => a.tool === tool && !a.step);
        const answered = [...t.approvals].find(([, a]) => a.step === stepId) ?? (alike.length === 1 ? alike[0] : undefined);
        if (answered) this.resolved(l, t, answered[0], there);
        if (tool === "AskUserQuestion") {
          this.clear(l.id);
          if (l.origin === "project") for (const settle of [...l.questions.values()]) settle("");
        }
        if (tool.startsWith("mcp__glasses__")) break;
        if (Plan.keeps(tool)) t.plan.result(stepId, h.tool_response);
        else l.emit(ending(stepId, event === "PostToolUseFailure", tool, h.tool_response ?? h.error, input));
        if (t.stopping) {
          t.stopping = false;
          return { continue: false, stopReason: "Stopped from your glasses" };
        }
        break;
      }
      case "Stop": {
        this.settleTerminal(l, t, there);
        const { text, ideas } = takeIdeas(typeof h.last_assistant_message === "string" ? h.last_assistant_message : "");
        if (text) {
          l.emit({ type: "phase", phase: "writing", label: "Writing" });
          l.emit({ type: "text", text });
        }
        if (ideas.length) l.emit({ type: "next", ideas });
        l.status = "idle";
        l.emit({ type: "phase", phase: "done", label: "Done" });
        l.emit({ type: "done", stopReason: "end_turn", elapsedMs: Date.now() - t.turnStarted });
        this.notify(l, "finished", text || "Finished");
        t.fromGlasses = t.auto = t.stopping = false;
        t.steps.clear();
        break;
      }
      case "Notification": {
        // Esc at the keyboard ends a turn without a Stop. This is how we hear it's waiting for them.
        if (h.notification_type !== "idle_prompt" || l.status === "idle") break;
        this.settleTerminal(l, t, "Stopped");
        t.fromGlasses = t.auto = t.stopping = false;
        t.steps.clear();
        l.status = "idle";
        l.emit({ type: "phase", phase: "done", label: "Stopped" });
        l.emit({ type: "done", stopReason: "interrupted", elapsedMs: Date.now() - t.turnStarted });
        break;
      }
      default:
        break;
    }
    return {};
  }

  // Threads of a Claude Project ---------------------------------------------------

  /**
   * A Project's thread that works on this computer, through `claude-glasses projects`. All it has are
   * Claude Code's hooks, so an approval holds the line until there's an answer, here or in the Claude app.
   */
  async thread(h: Record<string, unknown>, gone: AbortSignal): Promise<HookReply> {
    const id = String(h.session_id ?? "");
    if (!id) throw new HttpError(400, "Which session?");
    const event = String(h.hook_event_name ?? "");
    if (event === "SessionEnd") { this.threadLeft(id); return {}; }
    const l = this.threadFor(id, String(h.cwd ?? ""));
    const t = l.terminal!;
    clearTimeout(t.gone);
    // If it's cut off it can't say so. A day of silence is an answer too.
    t.gone = setTimeout(() => this.threadLeft(id), 24 * 3600_000);
    t.gone.unref();

    if (event === "PermissionRequest") return this.threadAsks(l, t, String(h.tool_name ?? ""), (h.tool_input ?? {}) as Record<string, unknown>, gone);
    if (event === "Stop" && t.next.length && !t.stopping) {
      const said = t.next.splice(0).join("\n\n");
      this.settleTerminal(l, t, "Answered in the Claude app");
      if (typeof h.last_assistant_message === "string" && h.last_assistant_message) {
        l.emit({ type: "phase", phase: "writing", label: "Writing" });
        l.emit({ type: "text", text: `${takeIdeas(h.last_assistant_message).text}\n\n` });
      }
      l.emit({ type: "phase", phase: "thinking", label: "On to what you said" });
      return { decision: "block", reason: `The user says, from their smart glasses: ${said}` };
    }
    if (event === "UserPromptSubmit") return this.hook(id, { ...h, prompt: String(h.prompt ?? "").replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim() });
    return this.hook(id, h);
  }

  private threadFor(id: string, cwd: string): Live {
    let l = this.live.get(id);
    if (l?.terminal) return l;
    if (!l) {
      l = new Live(id, "Project thread", cwd, "project", true);
      this.live.set(id, l);
      l.emit({ type: "session", id, title: l.title });
    }
    // They may have opened it from the board before it first reported in.
    l.origin = "project";
    l.seat = undefined;
    const t = l.terminal = new Terminal();
    t.push = (m) => { if (m.type === "message") t.next.push(m.text); else if (m.type === "verdict") t.verdicts.get(m.id)?.(m.allow); };
    return l;
  }

  private threadLeft(id: string) {
    const l = this.live.get(id);
    if (!l?.terminal || l.origin !== "project") return;
    clearTimeout(l.terminal.gone);
    this.settleTerminal(l, l.terminal, "The thread was closed");
    if (l.terminal.next.length) l.emit({ type: "error", message: "That thread closed before it got your message", retryable: false });
    if (l.status !== "idle") l.emit({ type: "done", stopReason: "closed", elapsedMs: Date.now() - l.terminal.turnStarted });
    this.live.delete(id);
  }

  private async threadAsks(l: Live, t: Terminal, tool: string, input: Record<string, unknown>, gone: AbortSignal): Promise<HookReply> {
    const decided = (decision: Record<string, unknown>) => ({ hookSpecificOutput: { hookEventName: "PermissionRequest", decision } });
    const no = () => {
      if (!t.stopping) return decided({ behavior: "deny", message: "The user denied this from their glasses." });
      // Cut short like this, Claude Code doesn't always say it stopped.
      this.hook(l.id, { hook_event_name: "Notification", notification_type: "idle_prompt", session_id: l.id });
      return decided({ behavior: "deny", message: "The user stopped this from their glasses.", interrupt: true });
    };
    if (tool === "AskUserQuestion") {
      const answers: Record<string, string> = {};
      for (const q of questionsIn(input)) {
        const id = randomUUID();
        const settle = () => l.questions.get(id)?.("");
        const asked = this.question(l, id, q);
        gone.addEventListener("abort", settle, { once: true });
        if (gone.aborted) settle();
        const answer = await asked;
        gone.removeEventListener("abort", settle);
        if (t.stopping) return no();
        if (!answer) return {}; // it's still up in the Claude app, or was answered there
        answers[q.question] = answer;
      }
      return decided({ behavior: "allow", updatedInput: { ...input, answers } });
    }
    const id = randomUUID();
    const allow = await new Promise<boolean | undefined>((resolve) => {
      t.verdicts.set(id, resolve);
      gone.addEventListener("abort", () => this.resolved(l, t, id, "Answered in the Claude app"), { once: true });
      const about = typeof input.description === "string" && input.description ? input.description : describeTool(tool, input).label;
      this.permission(l.id, { request_id: id, tool_name: tool, description: about, input_preview: JSON.stringify(input) });
    });
    t.verdicts.delete(id);
    return allow === undefined ? {} : allow ? decided({ behavior: "allow" }) : no();
  }

  // Taps on the shoulder ---------------------------------------------------------

  private notify(l: Live, kind: Attention["kind"], text: string, requestId?: string, tool?: string) {
    const a: Attention = {
      id: requestId ? `${l.id}:${requestId}` : `${l.id}:${kind}:${Date.now()}`,
      kind, sessionId: l.id, title: l.title, project: this.projectOf(l.cwd), text: kind === "approval" ? text : plain(text), at: Date.now(),
      ...(requestId ? { requestId } : {}), ...(tool ? { tool } : {}),
    };
    this.tap(a, !l.terminal || l.terminal.fromGlasses, () => !requestId || l.pending.has(requestId) || l.questions.has(requestId));
  }

  /** Alerts them now if they asked for it from the glasses. Otherwise only once they've left the desk. */
  private tap(a: Attention, always: boolean, still: () => boolean) {
    if (always) return this.raise(a);
    void this.away().then((away) => {
      if (!still()) return; // settled meanwhile
      if (away) return this.raise(a);
      if (a.kind === "finished") return; // stale news by the time they leave
      this.held.set(a.id, a);
      this.poll ??= setInterval(() => void this.release(), this.cfg.awayPollMs ?? 5000).unref();
    });
  }

  private async away() {
    const idle = await (this.cfg.idleSeconds?.() ?? Promise.resolve(null));
    return idle === null || idle >= (this.cfg.awayAfterS ?? 45);
  }

  private async release() {
    if (this.held.size > 0 && await this.away()) {
      for (const a of this.held.values()) this.raise(a);
      this.held.clear();
    }
    if (this.held.size === 0) { clearInterval(this.poll); this.poll = undefined; }
  }

  private raise(a: Attention) {
    this.inbox.set(a.id, a);
    for (const w of this.watchers) w({ type: "attention", ...a });
  }

  /** Clears one alert, or everything about a session. */
  private clear(sessionId: string, requestId?: string) {
    for (const map of [this.inbox, this.held]) {
      for (const [id, a] of map) {
        if (a.sessionId !== sessionId || (requestId && a.requestId !== requestId)) continue;
        map.delete(id);
        if (map === this.inbox) for (const w of this.watchers) w({ type: "cleared", id });
      }
    }
  }

  /** Alerts across every session: what's still open now, then new ones as they happen. */
  watch(on: (e: AttentionEvent) => void): () => void {
    const fresh = Date.now() - 30 * 60_000;
    for (const a of this.inbox.values()) if (a.requestId || a.at > fresh) on({ type: "attention", ...a });
    this.watchers.add(on);
    if (this.cfg.roster && !this.lookout) {
      void this.look();
      this.lookout = setInterval(() => void this.look(), this.cfg.rosterPollMs ?? 5000).unref();
    }
    return () => {
      this.watchers.delete(on);
      if (!this.watchers.size) { clearInterval(this.lookout); this.lookout = undefined; }
    };
  }

  /** Stops what a session is doing. */
  async stop(id: string): Promise<void> {
    const l = this.live.get(id);
    if (l && !l.seat) return this.interrupt(id);
    await this.look();
    const seat = this.seats.get(id);
    if (!seat) return;
    if (!seat.background) throw new HttpError(409, "That one's open in the Claude app or a terminal on your computer. Stop it there.");
    if (l) l.queue = [];
    await this.cfg.roster!.stop(seat).catch(() => { throw new HttpError(502, "Couldn't stop it. Try at your computer: claude agents"); });
    l?.emit({ type: "note", text: "Stopped by you" });
    await this.look();
  }

  interrupt(id: string) {
    const l = this.live.get(id);
    if (l?.terminal && l.status !== "idle") {
      l.terminal.stopping = true;
      l.emit({ type: "note", text: "Stopping at the next step" });
      l.terminal.next = [];
      for (const settle of [...l.pending.values()]) settle(false);
      if (l.origin === "project") for (const settle of [...l.questions.values()]) settle("");
      return;
    }
    if (l?.cowork) {
      // Only Claude can stop itself here, at its next check-in.
      this.tell(l.cowork, "Stop. Don't do anything more.");
      l.emit({ type: "note", text: "Asked Cowork to stop" });
      for (const settle of [...l.questions.values()]) settle("");
      return;
    }
    if (!l?.controller) return;
    l.queue = [];
    l.emit({ type: "note", text: "Stopped by you" });
    l.controller.abort();
  }

  /** Stops a run and drops it from the glasses. Claude Code's transcript stays on disk. */
  forget(id: string) {
    if (this.live.get(id)?.terminal) return; // still open in the terminal: nothing to drop
    this.clear(id);
    this.interrupt(id);
    this.live.get(id)?.last?.abort();
    clearTimeout(this.live.get(id)?.cowork?.quiet);
    this.live.delete(id);
  }

  /** Subscribes to a session's events after `after` (sequence number). */
  subscribe(id: string, after: number, on: (e: Seq) => void): () => void {
    const l = this.live.get(id);
    if (!l) throw new HttpError(404, "This session isn't running here. Send it a message to pick it up.");
    for (const e of l.events) if (e.seq > after) on(e);
    l.listeners.add(on);
    l.look?.();
    return () => l.listeners.delete(on);
  }

  /** Finds the folder for a project name, `owner/repo`, or a project named in the task. */
  async resolveProject(project: string | undefined, prompt: string): Promise<string> {
    const projects = this.projects();
    if (project && /^[\w-][\w.-]*\/[\w-][\w.-]*$/.test(project)) return this.clone(project);
    // Whole words, said the way people say them: "claude for glasses" is claude-for-glasses, and "photo book" is PhotoBook.
    const said = (s: string) => ` ${s.replace(/([a-z0-9])([A-Z])/g, "$1 $2").toLowerCase().replace(/[^a-z0-9]+/g, " ").trim()} `;
    const same = (a: string, b: string) => said(a).replaceAll(" ", "") === said(b).replaceAll(" ", "");
    // "What's in the photo glass folder": heard nearly right is enough, when one folder fits best.
    const close = project ? undefined : meant(prompt, projects);
    if (close) return close.cwd;
    const hit = project ? projects.find((p) => said(p.name) === said(project)) ?? projects.find((p) => same(p.name, project))
      : projects.filter((p) => p.name.length > 2 && said(prompt).includes(said(p.name))).sort((a, b) => b.name.length - a.name.length)[0];
    if (hit) return hit.cwd;
    // "In the shop project": part of the name will do, when only one folder has it.
    const part = project ? undefined : /^(?:hey )?(?:claude )?(?:in|for|on) (?:the|my) ((?:[a-z0-9]+ ){1,4}?)project\b/.exec(said(prompt).trim())?.[1];
    if (part) {
      const exact = projects.find((p) => same(p.name, part));
      if (exact) return exact.cwd;
      const near = projects.filter((p) => part.trim().split(" ").every((w) => said(p.name).includes(` ${w} `)));
      if (near.length === 1) return near[0]!.cwd;
      if (near.length) throw new HttpError(409, `More than one matches: ${near.slice(0, 3).map((p) => p.name).join(", ")}. Say which.`);
      throw new HttpError(404, `There's no ${part.trim()} project in your code folder`);
    }
    const like = project && nearest(project, projects);
    if (like) return like.cwd;
    if (project) throw new HttpError(404, `No project called ${project} on this machine`);
    const fallback = this.cfg.roots[0];
    if (!fallback) throw new HttpError(400, "Say which project, or set CODE_ROOTS on the server");
    if (!existsSync(fallback)) throw new HttpError(409, "There's no code folder on that computer yet. Make one called \"code\" in the home folder.");
    return resolve(fallback);
  }

  private cloning = new Map<string, Promise<string>>();
  /** One at a time per repo, so nobody starts in a half-finished copy. */
  private clone(slug: string): Promise<string> {
    const key = slug.toLowerCase();
    const p = this.cloning.get(key) ?? this.fetchRepo(slug).finally(() => this.cloning.delete(key));
    this.cloning.set(key, p);
    return p;
  }

  private async fetchRepo(slug: string): Promise<string> {
    // One that's already here, if it really is that repo.
    const name = slug.split("/")[1]!;
    for (const p of this.projects().filter((p) => p.name.toLowerCase() === name.toLowerCase())) {
      const { stdout } = await run("git", ["-C", p.cwd, "config", "--get", "remote.origin.url"]).catch(() => ({ stdout: "" }));
      if (new RegExp(`[/:]${slug.replaceAll(".", "\\.")}(\\.git)?$`, "i").test(stdout.trim()) && !p.cwd.startsWith(this.cfg.reposDir)) return p.cwd;
    }
    const dir = join(this.cfg.reposDir, slug.replace("/", "--"));
    if (existsSync(dir)) {
      await run("git", ["-C", dir, "pull", "--ff-only"], { env: this.gitEnv() }).catch(() => undefined);
      return dir;
    }
    // Somewhere else first, so a clone that's cut off never looks like a project.
    mkdirSync(this.cfg.reposDir, { recursive: true });
    const part = join(this.cfg.reposDir, `.cloning-${randomUUID()}`);
    try {
      await run("git", ["clone", "--depth", "50", `https://github.com/${slug}.git`, part], { env: this.gitEnv() });
      renameSync(part, dir);
    } finally { rmSync(part, { recursive: true, force: true }); }
    return dir;
  }

  /** Passes the GitHub token as a header, so it never lands in .git/config or the process list. */
  private gitEnv(): NodeJS.ProcessEnv {
    if (!this.cfg.githubToken) return process.env;
    const basic = Buffer.from(`x-access-token:${this.cfg.githubToken}`).toString("base64");
    return {
      ...process.env,
      GIT_CONFIG_COUNT: "1",
      GIT_CONFIG_KEY_0: "http.https://github.com/.extraheader",
      GIT_CONFIG_VALUE_0: `AUTHORIZATION: basic ${basic}`,
    };
  }
}

export type AttentionEvent = ({ type: "attention" } & Attention) | { type: "cleared"; id: string };

/** What someone would want on their phone, not what it took to make it. */
const MADE = /\.(pptx|docx|xlsx|pdf|png|jpe?g|svg|csv|md|txt|html|key|ics)$/i;
const MOST = 30_000_000;

/** The folder a session is about. Claude Code gives some sessions their own copy of it, a few folders down. */
const folder = (cwd: string) => basename(cwd.split("/.claude/worktrees/")[0]!);

/** Chat from the glasses, which answers there. On the board it would look like a session to talk to. */
const ownChat = (cwd: string) => basename(cwd) === CHAT_FOLDER;

/** The name someone gave a session. Claude Code makes one up from the folder ("shop-2b"), which says nothing. */
function named(s: Seat) {
  const auto = s.name?.startsWith(`${basename(s.cwd).toLowerCase()}-`) && /-[0-9a-f]{2,4}$/.test(s.name);
  return s.name && !auto ? s.name : undefined;
}

/** One line for the board. */
function noteFor(l: Live, state: SessionSummary["state"]): string | undefined {
  const card = [...l.cards.values()].at(-1);
  if (state === "needs") return card?.type === "approval" ? `${card.action}?` : card?.type === "question" ? plain(card.question) : undefined;
  if (state === "working") {
    const e = l.events.filter((e) => e.type === "phase" || e.type === "step" && e.status === "start").at(-1);
    return e?.type === "step" ? e.now ?? e.label : e?.type === "phase" ? e.label : undefined;
  }
  const cut = state === "done" && cutShort(l);
  if (cut) return cut;
  const said = lastWords(l);
  return said === "Finished" ? undefined : plain(said);
}

/** Its last turn didn't get to its end. */
function cutShort(l: Live) {
  const e = l.events.filter((e) => e.type === "done").at(-1);
  return e?.type !== "done" ? undefined : e.stopReason === "interrupted" ? "Stopped" : e.stopReason.startsWith("error") ? "Stopped with an error" : e.stopReason === "closed" ? "Didn't finish" : undefined;
}

/** The last thing Claude wrote, for a "finished" alert. */
function lastWords(l: Live) {
  const from = l.events.map((e) => e.type === "phase" && e.phase === "writing").lastIndexOf(true);
  return l.events.slice(Math.max(from, 0)).flatMap((e) => (e.type === "text" ? [e.text] : [])).join("") || "Finished";
}

/** Markdown down to one short plain line. */
function plain(s: string) {
  const t = s.replace(/[*_`#]+/g, "").replace(/\s+/g, " ").trim();
  return t.length > 180 ? t.slice(0, 179) + "…" : t;
}

export class HttpError extends Error {
  constructor(public status: number, message: string) { super(message); }
}

function clean(s: string) {
  const t = s.replace(/\s+/g, " ").trim();
  return t.length > 70 ? t.slice(0, 69) + "…" : t;
}
