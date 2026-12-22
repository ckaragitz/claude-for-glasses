// Claude Code sessions as the glasses see them: the ones you started at the
// keyboard (read from Claude Code's own transcripts) and the ones started
// from the glasses, which this server runs and streams.
import { randomUUID } from "node:crypto";
import { homedir } from "node:os";
import { existsSync, mkdirSync, readdirSync, statSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { listSessions } from "@anthropic-ai/claude-agent-sdk";
import type { Runner } from "./runner.ts";
import { approvalAction, describeTool, exactTarget, parsePreview, questionsIn, titleFor, type Attention, type Question, type Wire } from "./events.ts";
import type { Cloud } from "./cloud.ts";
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
  /**
   * terminal: open in a terminal right now, and linked. keyboard: an earlier one, on disk.
   * glasses: started from the glasses. cloud: running on Anthropic's servers.
   * cowork: handed to the Claude app on this Mac.
   */
  origin: "glasses" | "keyboard" | "terminal" | "cloud" | "cowork";
  branch?: string;
  /** Where to watch a cloud session. */
  url?: string;
}

export interface Config {
  /** Folders whose sub-folders are your projects, e.g. ~/code. */
  roots: string[];
  /** Where `owner/repo` projects get cloned. */
  reposDir: string;
  /** Where documents and decks made from the glasses are saved. */
  deskDir?: string;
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

type Seq = Wire & { seq: number };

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
  approvals = new Map<string, string>(); // request id -> tool name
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
  controller?: AbortController;
  terminal?: Terminal;
  cowork?: Link;
  url?: string;
  status: SessionSummary["status"] = "idle";
  lastModified = Date.now();
  constructor(public id: string, public title: string, public cwd: string, public origin: SessionSummary["origin"], public started: boolean) {}

  emit(e: Wire) {
    const s = { ...e, seq: this.events.length + 1 } as Seq;
    this.events.push(s);
    if (this.events.length > 2000) this.events.splice(0, this.events.length - 2000);
    this.lastModified = Date.now();
    for (const l of this.listeners) l(s);
  }
}

export class Sessions {
  private live = new Map<string, Live>();
  private inbox = new Map<string, Attention>();
  private held = new Map<string, Attention>();
  private watchers = new Set<(e: AttentionEvent) => void>();
  private poll?: NodeJS.Timeout;
  constructor(private runner: Runner, private cfg: Config) {}

  /** Projects you can name from the glasses: folders in your roots, and cloned repos. */
  projects(): { name: string; cwd: string }[] {
    const out: { name: string; cwd: string }[] = [];
    for (const root of [...this.cfg.roots, this.cfg.reposDir]) {
      if (!existsSync(root)) continue;
      for (const name of readdirSync(root)) {
        const cwd = join(root, name);
        try { if (statSync(cwd).isDirectory() && !name.startsWith(".")) out.push({ name, cwd }); } catch { /* skip */ }
      }
    }
    return out;
  }

  async list(): Promise<SessionSummary[]> {
    const existing = await (this.cfg.listExisting?.() ?? this.keyboardSessions());
    const mine = [...this.live.values()].map((l) => this.summary(l));
    const ids = new Set([...this.live.values()].flatMap((l) => [l.id, l.terminal?.claudeId ?? l.id]));
    return [...mine, ...existing.filter((s) => !ids.has(s.id))]
      .sort((a, b) => Number(b.origin === "terminal") - Number(a.origin === "terminal") || b.lastModified - a.lastModified)
      .slice(0, 30);
  }

  private async keyboardSessions(): Promise<SessionSummary[]> {
    const infos = await listSessions({ limit: 30 }).catch(() => []);
    return infos.map((i) => ({
      id: i.sessionId,
      title: i.customTitle ?? clean(i.summary || i.firstPrompt || "Claude Code session"),
      project: i.cwd ? basename(i.cwd) : "",
      cwd: i.cwd ?? "",
      lastModified: i.lastModified,
      status: "idle" as const,
      origin: "keyboard" as const,
      ...(i.gitBranch ? { branch: i.gitBranch } : {}),
    }));
  }

  private summary(l: Live): SessionSummary {
    return { id: l.id, title: l.title, project: basename(l.cwd), cwd: l.cwd, lastModified: l.lastModified, status: l.status, origin: l.origin, ...(l.url ? { url: l.url } : {}) };
  }

  /** Starts a new Claude Code session in a project. */
  async create(prompt: string, project: string | undefined, auto: boolean): Promise<SessionSummary> {
    return this.begin(prompt, await this.resolveProject(project, prompt), auto);
  }

  /** Starts a session for documents and decks: your Claude account and its connectors, no code project. */
  async createAtDesk(prompt: string, auto: boolean): Promise<SessionSummary> {
    const cwd = this.cfg.deskDir;
    if (!cwd) throw new HttpError(400, "This machine has no folder for documents");
    mkdirSync(cwd, { recursive: true });
    return this.begin(prompt, cwd, auto);
  }

  private begin(prompt: string, cwd: string, auto: boolean): SessionSummary {
    const l = new Live(randomUUID(), titleFor(prompt), cwd, "glasses", false);
    this.live.set(l.id, l);
    l.emit({ type: "session", id: l.id, title: l.title });
    this.turn(l, prompt, auto);
    return this.summary(l);
  }

  /** Starts a session on Anthropic's servers, which carries on when this computer sleeps. */
  async createInCloud(prompt: string, project: string | undefined): Promise<SessionSummary> {
    if (!this.cfg.cloud) throw new HttpError(400, "Cloud sessions aren't set up on this machine");
    const cwd = await this.resolveProject(project, prompt);
    const s = await this.cfg.cloud.start(prompt, cwd).catch((e: Error) => { throw new HttpError(502, e.message); });
    const l = new Live(s.id, titleFor(prompt), cwd, "cloud", true);
    l.url = s.url;
    this.live.set(l.id, l);
    l.emit({ type: "session", id: l.id, title: l.title });
    this.cloudSent(l, "**It's running in the cloud.** You can close your laptop.\n- Follow along in the Claude app");
    return this.summary(l);
  }

  /** Starts a Cowork session in the Claude app on this Mac, once the wearer says to send it. */
  createInCowork(message: string): SessionSummary {
    const app = this.cfg.cowork;
    if (!app) throw new HttpError(400, "Cowork needs the Claude app on a Mac");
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
      if (!found) throw new HttpError(404, "No such session");
      if (!found.cwd || !existsSync(found.cwd)) throw new HttpError(409, "That session's folder isn't on this machine");
      l = new Live(id, found.title, found.cwd, "keyboard", true);
      this.live.set(id, l);
    }
    if (l.terminal) return this.say(l, l.terminal, text, auto);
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
    if (l.status !== "idle") throw new HttpError(409, "Claude Code is still working on this session");
    this.turn(l, text, auto);
    return this.summary(l);
  }

  private turn(l: Live, prompt: string, auto: boolean) {
    const controller = new AbortController();
    l.controller = controller;
    l.status = "running";
    const started = Date.now();
    const resume = l.started ? l.id : undefined;
    l.started = true;
    this.runner
      .turn({
        prompt,
        cwd: l.cwd,
        sessionId: l.id,
        ...(resume ? { resume } : {}),
        signal: controller.signal,
        emit: (e) => l.emit(e),
        decide: (req) => this.ask(l, req, auto),
        ask: (q) => this.question(l, randomUUID(), q, controller.signal),
      })
      .then(({ stopReason }) => {
        if (stopReason === "end_turn") this.notify(l, "finished", lastWords(l));
        l.emit({ type: "phase", phase: "done", label: stopReason === "end_turn" ? "Done" : stopReason });
        l.emit({ type: "done", stopReason, elapsedMs: Date.now() - started });
      })
      .catch((err: unknown) => {
        l.emit({ type: "error", message: err instanceof Error ? err.message : String(err), retryable: true });
        l.emit({ type: "done", stopReason: "error", elapsedMs: Date.now() - started });
      })
      .finally(() => {
        l.status = "idle";
        l.controller = undefined;
        for (const [, settle] of l.pending) settle(false);
        l.pending.clear();
      });
  }

  private ask(l: Live, req: { id: string; tool: string; input: Record<string, unknown> }, auto: boolean): Promise<boolean> {
    const d = describeTool(req.tool, req.input);
    if (auto) {
      l.emit({ type: "note", text: `Auto mode allowed: ${d.detail ?? d.label}` });
      return Promise.resolve(true);
    }
    const code = exactTarget(req.tool, req.input);
    l.emit({
      type: "approval", id: req.id, tool: req.tool, action: approvalAction(req.tool),
      summary: d.detail ? `${d.label}: ${d.detail}` : d.label, ...(code ? { code } : {}),
    });
    l.emit({ type: "phase", phase: "waiting", label: "Needs your OK" });
    l.status = "waiting";
    this.notify(l, "approval", code ?? approvalAction(req.tool), req.id);
    return new Promise<boolean>((resolve) => {
      const timer = setTimeout(() => settle(false), this.cfg.approvalTimeoutMs);
      const settle = (allow: boolean) => {
        clearTimeout(timer);
        if (!l.pending.delete(req.id)) return;
        this.clear(l.id, req.id);
        if (l.status === "waiting") l.status = "running";
        l.emit({ type: "phase", phase: "working", label: allow ? "Approved" : "Denied" });
        resolve(allow);
      };
      l.pending.set(req.id, settle);
    });
  }

  decide(id: string, approvalId: string, allow: boolean) {
    const settle = this.live.get(id)?.pending.get(approvalId);
    if (!settle) throw new HttpError(404, "No such approval");
    settle(allow);
  }

  /** Puts a question on the glasses and waits for the answer. */
  private question(l: Live, id: string, q: Question, signal?: AbortSignal): Promise<string> {
    l.emit({ type: "question", id, question: q.question, options: q.options.slice(0, 4) });
    l.emit({ type: "phase", phase: "waiting", label: "Has a question" });
    l.status = "waiting";
    this.notify(l, "question", q.question, id);
    return new Promise((resolve) => {
      const settle = (answer: string) => {
        if (!l.questions.delete(id)) return;
        this.clear(l.id, id);
        if (l.status === "waiting") l.status = "running";
        l.emit({ type: "phase", phase: "working", label: "Got it" });
        resolve(answer);
      };
      l.questions.set(id, settle);
      signal?.addEventListener("abort", () => settle(""), { once: true });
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
    t.fromGlasses = true;
    t.auto = auto;
    if (idle) {
      l.status = "running";
      t.turnStarted = Date.now();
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
    const input = parsePreview(p.input_preview);
    const code = exactTarget(p.tool_name, input) ?? p.input_preview;
    if (t.auto) {
      l.emit({ type: "note", text: `Auto mode allowed: ${p.description}` });
      return verdict(true);
    }
    t.approvals.set(p.request_id, p.tool_name);
    l.pending.set(p.request_id, (allow) => {
      this.resolved(l, t, p.request_id, allow ? "Approved" : "Denied");
      verdict(allow);
    });
    l.emit({ type: "approval", id: p.request_id, tool: p.tool_name, action: approvalAction(p.tool_name), summary: p.description, code });
    l.emit({ type: "phase", phase: "waiting", label: "Needs your OK" });
    l.status = "waiting";
    this.notify(l, "approval", code, p.request_id);
  }

  private resolved(l: Live, t: Terminal, requestId: string, label: string) {
    if (!l.pending.delete(requestId)) return;
    t.approvals.delete(requestId);
    this.clear(l.id, requestId);
    l.emit({ type: "resolved", id: requestId, label });
    if (l.pending.size === 0 && l.questions.size === 0) {
      if (l.status === "waiting") l.status = "running";
      l.emit({ type: "phase", phase: "working", label });
    }
  }

  private settleTerminal(l: Live, t: Terminal, label: string) {
    for (const id of [...t.approvals.keys()]) this.resolved(l, t, id, label);
    for (const settle of [...l.questions.values()]) settle("");
  }

  /** ask_glasses, called by Claude in the terminal. */
  askFromTerminal(id: string, q: { id: string; question: string; options: string[] }) {
    const l = this.terminal(id);
    void this.question(l, q.id, q).then((answer) => l.terminal?.push?.({ type: "answer", id: q.id, answer }));
  }

  /** Claude Code's hooks: how the glasses follow along with a terminal session. */
  hook(id: string, h: Record<string, unknown>): HookReply {
    const l = this.terminal(id);
    const t = l.terminal!;
    const event = String(h.hook_event_name ?? "");
    if (typeof h.session_id === "string") t.claudeId = h.session_id;
    if (typeof h.cwd === "string" && event === "SessionStart") l.cwd = h.cwd;
    clearTimeout(t.unanswered);
    if (h.agent_id) return {}; // helpers' own steps stay off the glasses
    const tool = String(h.tool_name ?? "");
    const input = (h.tool_input ?? {}) as Record<string, unknown>;
    const stepId = String(h.tool_use_id ?? randomUUID());

    switch (event) {
      case "UserPromptSubmit": {
        const raw = String(h.prompt ?? "");
        const said = /<channel source="[^"]*glasses[^"]*"[^>]*>\s*([\s\S]*?)\s*<\/channel>/.exec(raw);
        const prompt = said ? said[1]! : raw;
        // Typing at the keyboard means they're back.
        if (!said && l.status === "idle") { t.fromGlasses = false; t.auto = false; }
        if (l.title === "Terminal session" && prompt.trim()) l.title = titleFor(prompt);
        if (l.status === "idle") t.turnStarted = Date.now();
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
        const d = describeTool(tool, input);
        l.status = "running";
        const searching = tool === "WebSearch" || tool === "WebFetch";
        l.emit({ type: "phase", phase: searching ? "searching" : "working", label: d.label });
        l.emit({ type: "step", id: stepId, status: "start", icon: d.icon, label: d.label, ...(d.detail ? { detail: d.detail } : {}) });
        if (tool === "AskUserQuestion") {
          const q = questionsIn(input)[0]?.question ?? "Claude has a question";
          l.emit({ type: "note", text: `Waiting at your computer: ${q}` });
          this.notify(l, "waiting", q);
        }
        break;
      }
      case "PostToolUse":
      case "PostToolUseFailure": {
        // It ran, so someone said yes in the terminal.
        const answered = [...t.approvals].find(([, name]) => name === tool);
        if (answered) this.resolved(l, t, answered[0], "Answered in the terminal");
        if (tool === "AskUserQuestion") this.clear(l.id);
        if (tool.startsWith("mcp__glasses__")) break;
        const failed = event === "PostToolUseFailure";
        l.emit({ type: "step", id: stepId, status: failed ? "error" : "end", icon: "check", label: failed ? "Step failed" : "Done" });
        if (t.stopping) {
          t.stopping = false;
          return { continue: false, stopReason: "Stopped from your glasses" };
        }
        break;
      }
      case "Stop": {
        this.settleTerminal(l, t, "Answered in the terminal");
        const text = typeof h.last_assistant_message === "string" ? h.last_assistant_message : "";
        if (text) {
          l.emit({ type: "phase", phase: "writing", label: "Writing" });
          l.emit({ type: "text", text });
        }
        l.status = "idle";
        l.emit({ type: "phase", phase: "done", label: "Done" });
        l.emit({ type: "done", stopReason: "end_turn", elapsedMs: Date.now() - t.turnStarted });
        this.notify(l, "finished", text || "Finished");
        t.fromGlasses = false;
        t.auto = false;
        break;
      }
      default:
        break;
    }
    return {};
  }

  // Taps on the shoulder ---------------------------------------------------------

  private notify(l: Live, kind: Attention["kind"], text: string, requestId?: string) {
    const a: Attention = {
      id: requestId ? `${l.id}:${requestId}` : `${l.id}:${kind}:${Date.now()}`,
      kind, sessionId: l.id, title: l.title, project: basename(l.cwd), text: plain(text), at: Date.now(),
      ...(requestId ? { requestId } : {}),
    };
    // They asked for this from the glasses, so it always goes there.
    if (!l.terminal || l.terminal.fromGlasses) return this.raise(a);
    // Otherwise only if they've left the desk. "Finished" is stale news by the time they do.
    void this.away().then((away) => {
      if (away) return this.raise(a);
      if (kind === "finished" || (requestId && !l.pending.has(requestId) && !l.questions.has(requestId))) return;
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
    return () => this.watchers.delete(on);
  }

  interrupt(id: string) {
    const l = this.live.get(id);
    if (l?.terminal && l.status !== "idle") {
      l.terminal.stopping = true;
      l.emit({ type: "note", text: "Stopping at the next step" });
      for (const settle of [...l.pending.values()]) settle(false);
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
    l.emit({ type: "note", text: "Stopped by you" });
    l.controller.abort();
  }

  /** Stops a run and drops it from the glasses. Claude Code's transcript stays on disk. */
  forget(id: string) {
    if (this.live.get(id)?.terminal) return; // still open in the terminal: nothing to drop
    this.clear(id);
    this.interrupt(id);
    clearTimeout(this.live.get(id)?.cowork?.quiet);
    this.live.delete(id);
  }

  /** Subscribes to a session's events after `after` (sequence number). */
  subscribe(id: string, after: number, on: (e: Seq) => void): () => void {
    const l = this.live.get(id);
    if (!l) throw new HttpError(404, "This session isn't running here. Send it a message to pick it up.");
    for (const e of l.events) if (e.seq > after) on(e);
    l.listeners.add(on);
    return () => l.listeners.delete(on);
  }

  /** Finds the folder for a project name, `owner/repo`, or a project named in the task. */
  async resolveProject(project: string | undefined, prompt: string): Promise<string> {
    const projects = this.projects();
    if (project && /^[\w.-]+\/[\w.-]+$/.test(project)) return this.clone(project);
    const wanted = project?.toLowerCase() ?? projects
      .map((p) => p.name.toLowerCase())
      .filter((n) => n.length > 2 && prompt.toLowerCase().includes(n))
      .sort((a, b) => b.length - a.length)[0];
    const hit = projects.find((p) => p.name.toLowerCase() === wanted);
    if (hit) return hit.cwd;
    if (project) throw new HttpError(404, `No project called ${project} on this machine`);
    const fallback = this.cfg.roots[0];
    if (!fallback) throw new HttpError(400, "Say which project, or set CODE_ROOTS on the server");
    return resolve(fallback);
  }

  private async clone(slug: string): Promise<string> {
    const dir = join(this.cfg.reposDir, slug.split("/")[1]!);
    if (existsSync(dir)) {
      await run("git", ["-C", dir, "pull", "--ff-only"], { env: this.gitEnv() }).catch(() => undefined);
      return dir;
    }
    await run("git", ["clone", "--depth", "50", `https://github.com/${slug}.git`, dir], { env: this.gitEnv() });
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
