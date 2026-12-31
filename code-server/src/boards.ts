// Claude Projects on the glasses: each project's orchestrator and its threads, put together from what they report.
//
// Reports are Claude Code's own hooks. Threads in the cloud send them to an address of their own (reports.ts), threads on
// this Mac send them straight here (sessions.ts). In a Project, Claude talks through tools, so what a thread says,
// asks and plans is read from those. Every report can get lost, so each one is enough to put its thread right again.
import { createHash, randomUUID } from "node:crypto";
import { readFileSync, renameSync, writeFileSync } from "node:fs";
import type { Cloud } from "./cloud.ts";
import { exactTarget, stepFor, textIn, titleFor, type PlanItem } from "./events.ts";
import type { Pull } from "./pulls.ts";
import { HttpError } from "./sessions.ts";

/** The groups of the Claude app's own Overview. "resting" waits for a plan limit, and goes on by itself. */
export type ThreadState = "needs" | "review" | "landing" | "working" | "resting" | "idle" | "done";
/** What a thread waits for. Without options, it wants words. `best` is the one it recommends. */
export interface BoardAsk {
  id: string; text: string; options: string[]; best?: number; at: number;
  /** What follows from each option, in the same order. */
  notes?: string[];
  /** It wants to use this tool, and waits for a yes or no. */
  tool?: string;
  /** Exactly what it would do: the command, the change to a file, or everything a tool is given. */
  detail?: string;
  /** It can only be answered in the Claude app: it waited too long here, or a yes from here doesn't count for it. */
  late?: boolean;
  /** It was that way from the start, so it still waits while its thread goes on. */
  there?: boolean;
  /** Which of the thread's own helpers wants it. The thread can carry on or stop meanwhile. */
  helper?: string;
}
/** Something a thread made or links to. A file has no address of its own, so it opens in its thread. */
export interface Made { kind: "file" | "page" | "link"; title: string; url?: string; at: number }
export interface Said { who: "you" | "claude"; text: string; at: number }
/** One Claude to another: "lead" is the orchestrator, anything else a thread's id. */
export interface Told { from: string; to: string; text: string; at: number }
export interface BoardThread {
  id: string;
  title: string;
  state: ThreadState;
  /** What it's on, asks or said last, in a few words. */
  note: string;
  steps: PlanItem[];
  ask?: BoardAsk;
  said: Said[];
  /** The pull request it talked about last, and how that's doing when GitHub could say. */
  pr?: string;
  pull?: Pull;
  /** It ended on an error, so it waits for you. */
  stopped?: { text: string; at: number };
  /** When it goes on by itself, if that's known. */
  until?: number;
  made: Made[];
  /** The thread in the Claude app. */
  url?: string;
  /** The session on this computer, when it runs here. */
  session?: string;
  /** Whether your words can reach it from here. */
  hears: boolean;
  /** For "review": it told you a result, and doesn't wait for a go-ahead or a merge. */
  finished?: boolean;
  /** It has never reported here itself, so what it says can only be read in the Claude app. */
  silent?: boolean;
  /** For "working": since when, this time. Its last report changes every few seconds, and this doesn't. */
  began?: number;
  since: number;
  at: number;
}
/** A thread the orchestrator proposes, and doesn't start by itself. */
export interface Idea { title: string; note: string }
export interface Board { id: string; name: string; url: string; lead: BoardThread; threads: BoardThread[]; told: Told[]; ideas: Idea[]; at: number }

/** One hook, as Claude Code passes it on. */
export interface Report {
  event: string;
  session: string;
  prompt?: string;
  tool?: string;
  input?: Record<string, unknown>;
  output?: unknown;
  /** Why a turn ended on an error, or what kind of notice this is, and how Claude Code puts it. */
  kind?: string;
  message?: string;
  /** Who's reporting, from the plugin: its id in the cloud, and the project's repository. */
  place?: Place;
  /** The step that waited for a yes is over: the thread's own, or a helper's. `ago` is when it asked, in milliseconds. */
  settled?: { helper?: string; ago: number };
  /** It runs on this computer. */
  here?: boolean;
  cwd?: string;
}
export interface Place { cloud: string; name?: string; /** Which project and thread it is, in case the prompt that says so got lost. */ project?: string; thread?: string }
/** What a thread wants an OK for: the tool, and everything it would be given. */
export interface Wants { session: string; tool: string; input?: Record<string, unknown>; helper?: string; /** Auto mode decides on everything that doesn't need a person. */ auto?: boolean }

/** `id` is the message's own. `heard` means that only the orchestrator told us about it, and it may have been shortened. */
interface Words extends Said { id?: string; heard?: boolean }
interface Thread {
  id: string;
  title: string;
  /** Claude gave it this title, so a guess doesn't replace it. */
  named: boolean;
  running: boolean;
  /** Since when it's at work, this time, and its last report as far as that knows. */
  began?: number;
  seen?: number;
  resolved: boolean;
  /** When it had something for you to look at. */
  ready?: number;
  /** That was only a result. It doesn't wait for you. */
  finished?: boolean;
  ask?: BoardAsk;
  /** Questions that are over, because news about them can come late. */
  closed: string[];
  /** The tools it wants an OK for, oldest first. */
  permits: BoardAsk[];
  stopped?: { text: string; at: number };
  rests?: { until?: number; at: number };
  pull?: Pull;
  /** When that pull request was merged or closed. */
  over?: number;
  made: Made[];
  steps: PlanItem[];
  said: Words[];
  /** Your words, until its next stop. */
  next: string[];
  cloud?: string;
  session?: string;
  since: number;
  at: number;
  /** When it last reported in itself, and not only through the orchestrator. */
  own?: number;
  /** It reports from the cloud. */
  away?: boolean;
  /** When it last said that a turn began or ended. */
  turned?: number;
}
interface Project { id: string; name: string; named: boolean; /** Its name is what its repository is called, which says more than a folder here. */ placed?: boolean; /** Its name is the one in the Claude app. */ called?: boolean; lead: Thread; threads: Record<string, Thread>; told: Told[]; ideas: Idea[]; ideasAt?: number; /** Messages of yours that were passed on, so each one is only news once. */ passed: string[]; at: number }
interface Seat { project?: string; thread?: string; place?: Place; at: number }
interface Kept { projects: Record<string, Project>; seats: Record<string, Seat>; /** When a thread in the cloud last reported in. */ heard?: number; /** Which key that was with, not the key itself. */ door?: string }

export const LEAD = "lead";
export type BoardEvent = { type: "board"; id: string } | { type: "boards" };
const NAMELESS = "Project";
const HOUR = 3600_000, DAY = 24 * HOUR;
/** A turn can be quiet for long. After this, nobody's working anymore. */
const QUIET = 4 * HOUR;
/** Finished threads leave after a day, and projects nobody works in after two weeks. */
const DONE = DAY, OLD = 14 * DAY;
/** Suggestions nobody took up aren't news for long. */
const IDEAS = 2 * DAY;
/** How long a session that isn't in a Project, as far as we know, stays in memory. It's never written down. */
const STRANGER = HOUR / 6;
/** Claude Code runs these one after the other, so it only asks for the next one when this one is over. */
const ALONE = /^(Bash|PowerShell|Edit|MultiEdit|Write|NotebookEdit)$/;
/** Except commands that only read, which can run side by side. It's a guess, and when it's wrong, a request only stays up for longer. */
const READS = /^\s*(?:cd [^&;|]+ && )?(?:ls|cat|head|tail|find|grep|rg|wc|stat|du|tree|file|diff|git (?:-C \S+ )?(?:log|status|diff|show|blame))\b/;
const alone = (a: BoardAsk) => ALONE.test(a.tool ?? "") && !(a.tool === "Bash" && READS.test(a.detail ?? ""));
const MOST = { projects: 30, threads: 60, said: 20, told: 40, seats: 500, next: 20, made: 12, permits: 5, ideas: 8, passed: 200, closed: 30, strangers: 100 };

/** Ids come from outside, and in here "constructor" is a key like any other. */
const bag = <T>(all: Record<string, T> = {}): Record<string, T> => Object.assign(Object.create(null) as Record<string, T>, all);
const str = (v: unknown) => (typeof v === "string" ? v.trim() : "");
/** Whole letters only: a cut can leave half an emoji. */
const cut = (s: string, n: number) => { const c = [...s.slice(0, 2 * n + 2)]; return c.length > n ? c.slice(0, n - 1).join("") + "…" : s; };
const unescape = (s: string) => s.replace(/&(?:#(\d{1,7})|#x([0-9a-f]{1,6})|(lt|gt|quot|apos|amp));/gi, (all, d, x, name) => {
  if (name) return { lt: "<", gt: ">", quot: '"', apos: "'", amp: "&" }[String(name).toLowerCase()]!;
  const n = d ? Number(d) : parseInt(x, 16);
  return n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : all;
});
/** Without Markdown, on one line. Only ever for the start of something, so odd text can't keep us busy. */
const flat = (s: string) => s.slice(0, 20_000).replace(/!?\[([^\][]*)\]\([^()\s]*\)/g, "$1").replace(/```[\s\S]*?(```|$)/g, " ").replace(/(\*\*|__|`|^#+ |^> ?)/gm, "").replace(/\s+/g, " ").trim();

// What starts a turn --------------------------------------------------------------

export interface Wake {
  project?: string;
  thread?: string;
  /** It went to the orchestrator. "sure" when it's news from its threads, which only the orchestrator hears. */
  lead: boolean | "sure";
  /** It can be the thread's own as well, so this isn't enough to tell which one it is. */
  unsure?: boolean;
  /** The orchestrator's own id in the cloud, when it sent this. */
  leadCloud?: string;
  title?: string;
  /** What the project is called in the Claude app. */
  name?: string;
  you: string[];
  /** Your messages that another Claude passed on. They can be older ones, there for context. */
  cited: string[];
  told: { from: string; text: string }[];
  /** What the orchestrator hears about one of its threads. */
  news?: News;
}
export interface News { thread: string; cloud?: string; title?: string; id?: string; said?: string; kind?: string; you?: string; ask?: { id: string; text: string; options: string[] } }

const CLOUD = /^(?:cse|session)_\w+$/;
const attr = (attrs: string, name: string) => { const v = new RegExp(`(?:^|\\s)${name}="([^"]*)"`).exec(attrs)?.[1]; return v === undefined ? undefined : unescape(v); };
/** What's in a tag, by hand: a pattern would go over a long text again and again when a tag is never closed. */
function all(s: string, tag: string) {
  const found: { attrs: string; text: string; raw: string }[] = [];
  for (let at = s.indexOf(`<${tag}`); at >= 0; at = s.indexOf(`<${tag}`, at + 1)) {
    if (/[\w-]/.test(s[at + tag.length + 1] ?? "")) continue;
    const from = s.indexOf(">", at), to = from < 0 ? -1 : s.indexOf(`</${tag}>`, from);
    if (to < 0) break;
    const raw = s.slice(from + 1, to);
    found.push({ attrs: s.slice(at + tag.length + 1, from), text: unescape(raw).trim(), raw });
    at = to;
  }
  return found;
}
const opening = (s: string, tag: string) => {
  for (let at = s.indexOf(`<${tag}`); at >= 0; at = s.indexOf(`<${tag}`, at + 1)) {
    if (/[\w-]/.test(s[at + tag.length + 1] ?? "")) continue;
    const to = s.indexOf(">", at);
    return to < 0 ? "" : s.slice(at + tag.length + 1, to);
  }
  return "";
};
/** The Claude app leaves notes to itself in some messages. */
const clean = (s: string) => s.split("<!--").map((part, i) => (i ? part.split("-->").slice(1).join("-->") : part)).join("").trim();

/** Reads who a thread is and what it was told, from the prompt a Project gives it. */
export function readWake(prompt: string): Wake {
  const w: Wake = { lead: false, you: [], cited: [], told: [] };
  // The newest one counts, because older ones can come along for context.
  const wake = prompt.slice(Math.max(0, prompt.lastIndexOf("<wake ")));
  const open = (tag: string) => opening(wake, tag);
  const id = (v?: string) => (v && /^[\w-]{1,120}$/.test(v) ? v : undefined);
  const project = id(attr(open("project"), "id")), thread = id(attr(open("thread"), "ts")), reason = attr(open("wake"), "reason") ?? "";
  if (project) w.project = project;
  const name = flat(attr(open("project"), "name") ?? "");
  if (project && name) w.name = name;
  const title = /\bthread(?:'s)? (?:title|name)\b(?: is)?:?\s*["“]([^"”\n]{2,120})["”]/i.exec(prompt);
  if (title) w.title = unescape(title[1]!).trim();
  const messages = all(wake, "message");
  // A new thread hears about itself too: the message that started it.
  const first = reason === "project-activity" && thread ? messages.find((m) => attr(m.attrs, "role") === "initiator" && attr(m.attrs, "id") === thread) : undefined;
  const own = !!first && attr(first.attrs, "trigger") === "true";
  // With something newer in there, it could be either of them.
  if (first && !own) w.unsure = true;
  w.lead = !!project && (/^(thread|project)-activity$/.test(reason) && !own ? (first ? true : "sure") : !thread);
  if (thread && !w.lead) w.thread = thread;

  const notes = all(wake, "system-note").map((n) => n.text);
  const trigger = messages.find((m) => attr(m.attrs, "trigger") === "true"), from = trigger && attr(trigger.attrs, "from");
  const noted = (name: string) => id(notes.flatMap((n) => new RegExp(`^${name}=(\\S+)$`, "m").exec(n)?.[1] ?? [])[0]);
  // A tap on one of the answers says so in a sentence.
  const words = (said: string) => /^Chose ["“]([\s\S]+?)["”] on the decision card/.exec(said)?.[1] ?? said;
  for (const m of messages) if (m.text && attr(m.attrs, "trigger") === "true" && attr(m.attrs, "from") === "human" && attr(m.attrs, "trust") === "principal") w.you.push(words(clean(m.text)));

  const about = w.lead ? thread ?? noted("thread_id") : undefined;
  if (about) {
    const says = (label: string) => messages.flatMap((m) => (m.text.startsWith(`${label}: `) && attr(m.attrs, "from") === "system" ? [m.text.slice(label.length + 2).trim()] : []))[0];
    const cloud = attr(open("thread"), "session_id") ?? (from === "agent" ? attr(trigger!.attrs, "author-id") : undefined);
    const called = says("task title"), kind = notes.flatMap((n) => /^Update type: (\w+)/.exec(n)?.[1] ?? [])[0], question = says("question"), card = noted("decision_id");
    w.news = {
      thread: about, ...(cloud && CLOUD.test(cloud) ? { cloud } : {}), ...(called ? { title: called } : {}), ...(kind ? { kind } : {}),
      ...(from === "agent" && trigger!.text ? { said: trigger!.text, ...(id(attr(trigger!.attrs, "id")) ? { id: id(attr(trigger!.attrs, "id"))! } : {}) } : {}),
      ...(from === "human" && trigger!.text && attr(trigger!.attrs, "trust") !== "principal" ? { you: words(trigger!.text) } : {}),
      ...(question && card ? { ask: { id: card, text: question, options: (says("options") ?? "").split(" / ").map((o) => o.trim()).filter(Boolean).slice(0, 4) } } : {}),
    };
  }

  for (const r of all(prompt, "relay")) {
    const by = attr(r.attrs, "from") ?? "", session = attr(r.attrs, "session"), lead = by === "coordinator";
    if (lead && session && CLOUD.test(session)) w.leadCloud = session;
    for (const c of all(r.raw, "cited")) if (attr(c.attrs, "author") === "user" && clean(c.text)) w.cited.push(clean(c.text));
    const note = all(r.raw, "note").map((n) => n.text).filter(Boolean).join("\n");
    if (note) w.told.push({ from: lead ? LEAD : id(attr(r.attrs, "thread") ?? attr(r.attrs, "thread_id") ?? attr(r.attrs, "ts")) ?? "", text: note });
  }
  // Words sent with `claude --cloud` arrive bare.
  if (!/<(?:wake|relay|coordinator-relay|system-note|task-notification)\b/.test(prompt) && prompt.trim() && !prompt.trimStart().startsWith("<")) w.you.push(prompt.trim());
  w.you = w.you.filter(Boolean);
  return w;
}

/** A checklist as threads write it: a header, then a line for each step that starts with ✓, ✱ or ○. */
export function readSteps(text: string): PlanItem[] {
  return text.slice(0, 40_000).split("\n").flatMap((l): PlanItem[] => {
    const m = /^\s*(?:[-*] )?([✓✔☑✅]|[✱✳◐▶►⏳]|\*(?!\*)|[○◯☐])\s*(.+)$/u.exec(l);
    if (!m) return [];
    return [{ text: cut(flat(m[2]!), 120), state: /[✓✔☑✅]/u.test(m[1]!) ? "done" : /[○◯☐]/u.test(m[1]!) ? "todo" : "doing" }];
  }).slice(0, 30);
}
/** What a checklist is for, from the line above its steps. */
export function readHeader(text: string): string {
  const first = text.slice(0, 2000).split("\n").find((l) => l.trim()) ?? "";
  return readSteps(first).length ? "" : flat(first);
}

/** What the plugin puts in the name of a file, because a hook that calls a tool can only pass on what Claude Code gives it. */
export function readSettled(path: string): Report["settled"] {
  const m = /\/claude-glasses\/(?:cse|session)_[A-Za-z0-9]+\.asks\/done\/(?:self|helper-([A-Za-z0-9_-]+))\.(\d{1,12})\.\d+$/.exec(path);
  return m ? { ago: Number(m[2]), ...(m[1] ? { helper: m[1] } : {}) } : undefined;
}
export function readPlace(path: string): Place | undefined {
  const m = /\/claude-glasses\/((?:cse|session)_[A-Za-z0-9]+)\/([A-Za-z0-9._-]*)(?:@([\w-]{1,120})@([\w-]{1,120}))?$/.exec(path);
  return m ? { cloud: m[1]!, ...(m[2] ? { name: m[2] } : {}), ...(m[3] && m[4] ? { project: m[3], thread: m[4] } : {}) } : undefined;
}

const short = (s: string) => createHash("sha256").update(s).digest("base64url").slice(0, 12);
/** "photo-book" is what a repository is called, "Photo book" what a person calls it. */
const nice = (s: string) => { const t = s.replace(/\.git$/, "").replace(/[-_]+/g, " ").trim(); return t && t[0]!.toUpperCase() + t.slice(1); };
const PLAIN = /^(home|user|claude|root|workspace|tmp|project|app|repo)$/i;

/** What a tool gave back, as text. It can come as text, in blocks of it, or as the object itself. */
const wordsIn = (output: unknown) => {
  const v = output && typeof output === "object" && Array.isArray((output as { content?: unknown }).content) ? (output as { content: unknown }).content : output;
  return textIn(v) || (v && typeof v === "object" ? JSON.stringify(v) : "");
};
/** The rows in what list_threads gave back. It's wrapped in a warning that it's data, which is all it's used as. */
function rowsIn(output: unknown): Record<string, unknown>[] {
  const text = wordsIn(output), from = text.indexOf("{"), to = text.lastIndexOf("}");
  if (from < 0 || to < from) return [];
  try {
    const v = JSON.parse(text.slice(from, to + 1)) as { sessions?: unknown; threads?: unknown };
    const rows = v.sessions ?? v.threads;
    return Array.isArray(rows) ? rows.filter((r) => r && typeof r === "object") : [];
  } catch { return []; }
}
const idIn = (output: unknown, key: string) => new RegExp(`"${key}"\\s*:\\s*"([\\w-]{1,120})"`).exec(wordsIn(output))?.[1];

// The boards ----------------------------------------------------------------------

export class Boards {
  private kept: Kept = { projects: bag(), seats: bag() };
  private watchers = new Set<(e: BoardEvent) => void>();
  private saving: NodeJS.Timeout | undefined;

  /** Without a file it lasts as long as the server does. */
  constructor(private file?: string, private cloud?: Pick<Cloud, "send">, private now = () => Date.now()) {
    if (!file) return;
    try {
      const k = JSON.parse(readFileSync(file, "utf8")) as Partial<Kept>;
      if (k.projects && k.seats) this.kept = { projects: bag(k.projects), seats: bag(k.seats), ...(k.heard ? { heard: k.heard } : {}), ...(k.door ? { door: k.door } : {}) };
      for (const p of Object.values(this.kept.projects)) {
        p.threads = bag(p.threads);
        p.ideas ??= [];
        p.passed ??= [];
        for (const t of [p.lead, ...Object.values(p.threads)]) {
          t.made ??= [];
          t.closed ??= [];
          // Whoever was waiting for a yes has lost its connection to us.
          t.permits = (t.permits ?? []).map((a) => ({ ...a, late: true }));
          // One on this computer may be gone with whatever stopped us. It's back as soon as it does something.
          if (t.session) { delete t.session; delete t.began; t.running = false; }
        }
      }
      // What's old goes, also when nothing reports anymore.
      this.tidy();
      this.save();
    } catch { /* nothing yet, or damaged: threads report in again */ }
    setInterval(() => { this.tidy(); this.save(); }, DAY).unref();
  }

  /** Reaches a thread on this computer. Set by the server, because sessions come first. */
  tell?: (session: string, text: string) => Promise<unknown>;
  /** How a thread on this computer is doing. It can wait for an OK, which only its session knows about. */
  look?: (session: string) => { state: string; note?: string } | undefined;
  /** Asks GitHub how a pull request is doing. */
  pulls?: (url: string) => Promise<Pull | undefined>;
  /** When a thread in the cloud last reported in, so the app can tell that it works. */
  get heardAt() { return this.kept.heard ?? 0; }
  /** The key that reports have to come with. After a new one, what worked with the old one doesn't count. */
  behind(key: string) {
    const door = short(key);
    if (this.kept.door === door) return;
    if (this.kept.door) delete this.kept.heard;
    this.kept.door = door;
    this.save();
  }
  /** The address closed. What worked before says nothing about the next time. */
  closed() { delete this.kept.heard; this.save(); }
  /** It has told us which thread it is. */
  knows(session: string) { return !!this.kept.seats[session]?.thread; }
  /** It has told us that it's in the cloud. */
  cloudy(session: string) { return !!(this.kept.seats[session] ?? this.strangers.get(session))?.place; }
  private hears() { this.kept.heard = this.now(); }
  private strangers = new Map<string, Seat>();
  private waiting = new Map<string, (yes?: boolean) => void>();
  private asked = new Map<string, { at: number; pull?: Pull }>();

  // For the phone -------------------------------------------------------------

  list(): Board[] {
    return Object.values(this.kept.projects).filter((p) => p.at > this.now() - OLD).sort((a, b) => b.at - a.at).map((p) => this.view(p));
  }

  get(id: string): Board { return this.view(this.project(id)); }

  watch(on: (e: BoardEvent) => void): () => void {
    this.watchers.add(on);
    return () => { this.watchers.delete(on); };
  }

  /** Has the iPhone ask for everything again, also this computer's address. */
  nudge() { for (const w of this.watchers) w({ type: "boards" }); }

  rename(id: string, name: string) {
    const p = this.project(id);
    p.name = cut(flat(name), 60);
    p.named = true;
    this.changed(p);
  }

  /** Off the glasses, until something happens in it again. */
  forget(id: string) {
    this.project(id);
    delete this.kept.projects[id];
    for (const [s, seat] of Object.entries(this.kept.seats)) if (seat.project === id) delete this.kept.seats[s];
    this.changed({ id } as Project);
  }

  /** Your yes or no to a thread that wants to use a tool. Only that thread can take it, the orchestrator can't pass it on. */
  decide(id: string, to: string, ask: string, yes: boolean): Board {
    const p = this.project(id), t = to === LEAD ? p.lead : p.threads[to], answer = this.waiting.get(ask);
    if (!t?.permits.some((a) => a.id === ask)) throw new HttpError(409, "That was already answered");
    if (!answer) throw new HttpError(409, "It waited too long for this. Answer in the Claude app instead");
    answer(yes);
    return this.view(p);
  }

  /** Your words, for the orchestrator or one of the threads. "later" means when it's about to stop. */
  async say(id: string, to: string, text: string): Promise<{ board: Board; when: "now" | "later" }> {
    const p = this.project(id), t = to === LEAD ? p.lead : p.threads[to];
    if (!t) throw new HttpError(404, "That thread isn't there anymore");
    const when = await this.reach(t, text);
    this.heard(t, text);
    this.answered(t);
    delete t.stopped;
    if (when === "now") { t.running = true; t.resolved = false; }
    t.at = this.now();
    this.changed(p);
    return { board: this.view(p), when };
  }

  private async reach(t: Thread, text: string): Promise<"now" | "later"> {
    let why = "";
    if (t.session && this.tell) {
      try { await this.tell(t.session, text); return t.running ? "later" : "now"; } catch (e) { why = e instanceof Error ? e.message : ""; }
    }
    if (t.cloud && this.cloud) {
      try { await this.cloud.send(t.cloud, text); return "now"; } catch (e) { why = e instanceof Error ? e.message : ""; }
    }
    // Claude Code on this computer couldn't. A thread that's working gets it from its own hook instead.
    if (t.running && !t.session) {
      if (t.next.length >= MOST.next) throw new HttpError(409, "It already has a lot to read. Try again when it's done");
      t.next.push(text);
      return "later";
    }
    if (why) console.error(`Couldn't reach a thread: ${why.slice(0, 300)}`);
    throw new HttpError(502, "That didn't reach it. Answer in the Claude app instead");
  }

  // For the threads -----------------------------------------------------------

  /** Takes in a report. Gives back your words when there are any for this thread. */
  report(r: Report): string | undefined {
    if (!r.session) return undefined;
    if (!r.here) this.hears();
    const seat = this.seat(r.session);
    if (r.place) seat.place = { ...seat.place, ...r.place };
    const wake = r.event === "UserPromptSubmit" && r.prompt ? readWake(r.prompt) : undefined;
    if (wake?.project && (seat.thread || !wake.unsure)) {
      seat.project = wake.project;
      // Which one it is never changes, and an odd message shouldn't make it.
      seat.thread = wake.lead === "sure" ? LEAD : seat.thread ?? (wake.lead ? LEAD : wake.thread);
    }
    // The first report can get lost, because Claude only connects to us with the first call. Any later one says where it is, too.
    if (!seat.project && r.place?.project) { seat.project = r.place.project; seat.thread = r.place.thread; }
    // Other Claude Code sessions use the same plugin, and they aren't in a Project.
    if (!seat.project || !seat.thread) { if (wake) this.strangers.delete(r.session); return undefined; }
    this.strangers.delete(r.session);
    this.kept.seats[r.session] = seat;

    // Claude Code gives some threads their own copy of the folder, a few folders down.
    const p = this.open(seat.project, seat.place?.name ?? r.cwd?.split("/.claude/worktrees/")[0]!.split("/").filter(Boolean).pop(), !!seat.place?.name);
    if (wake?.name && !p.named) { p.name = cut(wake.name, 60); p.called = true; }
    const t = seat.thread === LEAD ? p.lead : this.thread(p, seat.thread);
    if (seat.place) t.cloud = seat.place.cloud;
    // A thread in the cloud can have a helper on this computer that carries its id. The thread speaks for itself.
    if (r.here && t.away) return undefined;
    if (r.here) t.session = r.session; else if (seat.place) { t.away = true; delete t.session; }
    t.at = t.own = this.now();
    if (wake) this.began(p, t, wake);
    // A helper's own request that only the Claude app can answer has nothing to do with what its thread does meanwhile.
    const old = (a: BoardAsk) => a.late && !(a.helper && a.there && a.at > this.now() - HOUR / 6);
    // Its turn can't be over, or a new one begin, while it still waits for a yes. So that was given in the Claude app.
    if (/^(UserPromptSubmit|Stop|StopFailure|Interrupt|SessionEnd)$/.test(r.event)) {
      for (const a of t.permits) if (!a.helper) this.waiting.get(a.id)?.();
      t.permits = t.permits.filter((a) => a.helper && !old(a));
    }
    // It was answered in the Claude app. What it asked for next may be here already, so only what came in before then is meant.
    // The request can have been slower on its way than this news, so the plugin takes half a second off, and this a bit more.
    if (r.settled) {
      const { helper, ago } = r.settled, over = t.permits.filter((a) => a.helper === helper && a.at <= this.now() - ago + 200);
      for (const a of over) this.waiting.get(a.id)?.();
      t.permits = t.permits.filter((a) => !over.includes(a));
      if (over.length && !helper) t.running = true;
    }
    if (r.event === "PostToolUse" && r.tool) this.used(p, t, r.tool, r.input ?? {}, r.output);
    // It carries on, so whatever it waited for in the Claude app is over.
    if (!/^(FileChanged|Notification|SessionEnd)$/.test(r.event)) { t.permits = t.permits.filter((a) => !old(a)); delete t.stopped; delete t.rests; }
    if (r.event === "PreToolUse" || r.event === "PostToolUse") t.running = true;
    // The plugin says where it is a moment after every prompt, so that's news too when the prompt itself got lost.
    if (r.event === "FileChanged" && r.place?.project && (t.turned ?? 0) < this.now() - 30_000) t.running = true;
    if (/^(UserPromptSubmit|Stop|StopFailure|Interrupt|SessionEnd)$/.test(r.event)) t.turned = this.now();
    // Esc at the keyboard ends a turn without a Stop. Then it says that it waits for you to type.
    if (r.event === "Stop" || r.event === "Interrupt" || (r.event === "Notification" && r.kind === "idle_prompt")) t.running = false;
    if (r.event === "StopFailure") this.failed(t, r);
    if (r.event === "Notification" && r.kind === "quota_auto_resume_fired") { t.running = true; delete t.rests; }
    if (r.event === "Notification" && /^quota_auto_resume_(disabled|stale)$/.test(r.kind ?? "")) { delete t.rests; t.stopped = { text: "Your plan's limit is over, and it waits for you to go on.", at: this.now() }; }
    if (r.event === "SessionEnd") { t.running = false; delete t.session; }
    // From the cloud only at the end of a turn, because that hook waits long enough for an answer. Also when it's only still going
    // because of your last words. Each of them goes in once, so that ends.
    const next = r.event === "Stop" || (r.here && r.event === "UserPromptSubmit") ? t.next.splice(0) : [];
    if (next.length) t.running = true;
    this.changed(p);
    return next.length ? `The user says, from their smart glasses: ${next.join("\n\n")}` : undefined;
  }

  /** A thread wants to use a tool. Waits for your yes or no, and nobody's answer is none: it can still come in the Claude app. */
  permit(w: Wants, gone: AbortSignal, ms: number): Promise<boolean | undefined> {
    this.hears();
    const seat = this.kept.seats[w.session], p = seat?.project ? this.kept.projects[seat.project] : undefined;
    const t = p && (seat!.thread === LEAD ? p.lead : p.threads[seat!.thread ?? ""]);
    if (!p || !t || gone.aborted) return Promise.resolve(undefined);
    // All of it, so nothing gets a yes unseen. When we can't tell what it is, a yes has to come in the Claude app.
    const detail = w.input && exactTarget(w.tool, w.input), about = w.tool === "Bash" ? flat(str(w.input?.description)) : "";
    // In auto mode Claude Code only asks about a connector's tool when a person has to say yes in the Claude app. A yes from a hook
    // doesn't count for those, and nothing says so. So this doesn't offer one.
    const there = !w.input || (w.auto && w.tool.startsWith("mcp__"));
    const ask: BoardAsk = { id: `ok-${randomUUID()}`, text: cut(about || stepFor(w.tool, w.input), 300), options: [], tool: cut(w.tool, 80), at: this.now(), ...(detail ? { detail } : {}), ...(there ? { late: true, there } : {}), ...(w.helper ? { helper: cut(w.helper, 80) } : {}) };
    // It got to the next one, so the last one was answered in the Claude app. Unless it asks for several at once, which come in together.
    // Two commands in one step run one after the other, and there's no news until both are done.
    const over = t.permits.filter((a) => a.helper === ask.helper && a.at < ask.at - 1000 && (alone(a) || alone(ask)));
    for (const a of over) this.waiting.get(a.id)?.();
    t.permits = [...t.permits.filter((a) => !over.includes(a) && (!a.late || a.at > ask.at - 5000 || (a.helper !== ask.helper && a.there))), ask].slice(-MOST.permits);
    t.at = t.own = this.now();
    this.changed(p);
    if (ask.late) return Promise.resolve(undefined);
    return new Promise((resolve) => {
      const over = (yes?: boolean) => {
        clearTimeout(timer);
        gone.removeEventListener("abort", lost);
        this.waiting.delete(ask.id);
        // Cut off on the way, or it waited too long: we can't tell, so it stays up until the thread goes on.
        if (yes === undefined) ask.late = true; else t.permits = t.permits.filter((a) => a !== ask);
        if (yes !== undefined) t.running = true;
        this.changed(p);
        resolve(yes);
      };
      const lost = () => over(), timer = setTimeout(() => over(), ms).unref();
      gone.addEventListener("abort", lost);
      this.waiting.set(ask.id, over);
    });
  }

  private failed(t: Thread, r: Report) {
    t.running = false;
    const said = flat(r.message ?? "").replace(/^API Error: /, "");
    if (/hit your (?:session|weekly|\w+) limit\b/i.test(said) && /\bresets\b/i.test(said)) {
      const until = readReset(said, this.now());
      t.rests = { at: this.now(), ...(until ? { until } : {}) };
    } else t.stopped = { text: cut(said || "It stopped with an error.", 300), at: this.now() };
  }

  private began(p: Project, t: Thread, w: Wake) {
    t.running = true;
    if (w.title && !t.named) { t.title = cut(w.title, 80); t.named = true; }
    if (w.leadCloud) p.lead.cloud = w.leadCloud;
    if (w.news && w.news.thread !== t.id) this.news(p, w.news);
    for (const m of w.told) this.tells(p, m.from || "", t.id, m.text);
    for (const y of w.you) this.heard(t, y);
    // What another Claude passes on may be old. It only settles a question when you said it after that was asked.
    for (const c of w.cited) {
      const said = cut(c, 4000), first = p.lead.said.filter((s) => s.who === "you" && s.text === said).at(-1);
      if (t.ask && first && first.at >= t.ask.at) this.answered(t);
      if (t.id !== LEAD && !p.passed.includes(short(said))) { p.passed = [...p.passed, short(said)].slice(-MOST.passed); if (!t.said.some((s) => s.text === said)) this.push(t, { who: "you", text: said, at: this.now() }); }
    }
    // Your own words settle what it asked. A timer or another thread doesn't.
    if (w.you.length) this.answered(t);
    if (w.you.length || w.cited.length || w.told.length) t.resolved = false;
    if (!t.named && t.title === UNNAMED) { const first = w.you[0] ?? w.cited.at(-1) ?? w.told[0]?.text; if (first) t.title = titleFor(cut(flat(first), 80)); }
  }

  /** In a Project, Claude talks through these tools. */
  private used(p: Project, t: Thread, tool: string, input: Record<string, unknown>, output: unknown) {
    const [, server, name] = /^mcp__(.+?)__(.+)$/.exec(tool) ?? [];
    if (server !== "hearthbot") return;
    const text = str(input.text), kind = str(input.update_type);
    switch (name) {
      case "post_message":
        if (text) this.posted(t, text, kind, { id: idIn(output, "message_id") });
        // Better than no name, until the thread says where it is.
        if (p.name === NAMELESS && !p.named) p.name = cut(nice(/https:\/\/github\.com\/[\w.-]+\/([\w.-]+)\/pull\/\d/.exec(text)?.[1] ?? NAMELESS), 60);
        this.brought(t, input.attached_outputs);
        return;
      case "edit_message": {
        const id = str(input.message_id), old = t.said.find((s) => s.id && s.id === id);
        if (text && old) old.text = cut(text, 4000);
        if (text && id && t.ask?.id === id && !t.ask.options.length) t.ask.text = cut(text, 1500);
        return;
      }
      case "request_decision": {
        const question = str(input.question);
        const picks = (Array.isArray(input.options) ? input.options : []).filter((o: { label?: unknown } | null) => str(o?.label)).slice(0, 4) as { label: string; consequence?: unknown }[];
        const options = picks.map((o) => cut(o.label, 80)), notes = picks.map((o) => cut(flat(str(o.consequence)), 200));
        if (!question) return;
        const best = Number(input.recommended);
        t.ask = { id: idIn(output, "message_id") ?? `card-${this.now()}`, text: cut(question, 400), options, at: this.now(), ...(notes.some(Boolean) ? { notes } : {}), ...(Number.isInteger(best) && options[best] ? { best } : {}) };
        return;
      }
      case "close_decision": this.closes(t, str(input.message_id) || t.ask?.id); return;
      case "update_progress_checklist": {
        const steps = readSteps(text), header = steps.length ? readHeader(text) : "";
        if (steps.length || !text) t.steps = steps;
        // A new thread doesn't say what it's called: the message with its title starts no turn, so no hook gets it.
        if (header && !t.named && t.title === UNNAMED) t.title = cut(header, 80);
        return;
      }
      case "rename_thread": if (str(input.title)) { t.title = cut(str(input.title), 80); t.named = true; } return;
      case "set_thread_resolved": t.resolved = input.resolved !== false; if (t.resolved) this.answered(t); return;
      case "message_coordinator":
        if (text) this.tells(p, t.id, LEAD, text);
        if (kind === "needs_you" && !t.ask) t.ask = { id: `told-${this.now()}`, text: cut(text, 1500), options: [], at: this.now() };
        return;
      case "message_thread": if (text && str(input.thread_id)) this.tells(p, t.id, str(input.thread_id), text); return;
      case "list_threads": for (const row of rowsIn(output)) this.listed(p, t, row); return;
    }
    // The orchestrator proposing threads instead of starting them. The tool's name isn't documented, so its shape decides.
    if (t.id === LEAD && /suggest|propos/.test(name ?? "")) {
      const ideas = Object.values(input).flatMap((v) => (Array.isArray(v) ? v : [])).flatMap((o: Record<string, unknown> | null): Idea[] => {
        const called = str(o?.title) || str(o?.name) || str(o?.label);
        return called ? [{ title: cut(flat(called), 80), note: cut(flat(str(o!.summary) || str(o!.description) || str(o!.reason) || str(o!.consequence)), 120) }] : [];
      });
      if (ideas.length) { p.ideas = ideas.slice(0, MOST.ideas); p.ideasAt = this.now(); }
      return;
    }
    // The orchestrator starting a thread, whatever that tool is called: a title goes in and the thread's id comes out.
    const id = idIn(output, "thread_id"), title = str(input.title);
    if (t.id === LEAD && id?.startsWith("cmsg_") && title) {
      const made = this.thread(p, id), cloud = idIn(output, "session_id");
      made.title = cut(title, 80);
      made.named = made.running = true;
      if (cloud && /^(cse|session)_/.test(cloud)) made.cloud = cloud;
      const words = str(input.instructions) || str(input.prompt) || text;
      if (words) this.tells(p, LEAD, id, words);
    }
  }

  private posted(t: Thread, text: string, kind: string, m: { id?: string | undefined; heard?: boolean } = {}) {
    // It can come by twice: from the thread, and through the orchestrator, which gets a long one shortened. The thread
    // itself can say the same thing again, and mean it: "Can I go on?"
    const alike = (s: Words) => s.who === "claude" && s.at > this.now() - HOUR / 4 && s.text.startsWith(text.slice(0, 200)) && !(m.id && s.id) && !!(m.heard || s.heard);
    const old = t.said.find((s) => m.id && s.id === m.id) ?? t.said.filter(alike).at(-1);
    if (old) {
      if (text.length > old.text.length) old.text = cut(text, 4000);
      if (m.id) old.id ??= m.id;
      if (!m.heard) delete old.heard;
      return;
    }
    this.push(t, { who: "claude", text: cut(text, 4000), at: this.now(), ...(m.id ? { id: m.id } : {}), ...(m.heard ? { heard: true } : {}) });
    if (kind === "needs_you") t.ask = { id: m.id ?? `said-${this.now()}`, text: cut(text, 1500), options: [], at: this.now() };
    // Something new to look at. A card that's still open stays open.
    if (kind === "ready" || kind === "result") { t.ready = this.now(); t.finished = kind === "result"; if (!t.ask?.options.length) this.closes(t, t.ask?.id); }
  }

  /** What a message delivers: files, pages and links. The newest one counts. */
  private brought(t: Thread, outputs: unknown) {
    for (const o of (Array.isArray(outputs) ? outputs : []).slice(0, MOST.made) as (Record<string, unknown> | null)[]) {
      const ref = str(o?.ref), url = /^https:\/\/[^\s"<>]+$/.test(ref) ? ref : undefined, kind = o?.kind === "frame" ? "page" : url ? "link" : "file";
      const title = cut(flat(str(o?.title)) || (kind === "file" ? ref.split("/").pop() ?? "" : kind === "page" ? "Page" : new URL(ref).hostname), 80);
      if (!title) continue;
      t.made = [...t.made.filter((m) => (url ? m.url !== url : m.title !== title)), { kind, title, at: this.now(), ...(url ? { url } : {}) } as Made].slice(-MOST.made);
    }
  }

  /** The orchestrator is told about everything in its threads. So a thread that can't report still shows up. */
  private news(p: Project, n: News) {
    const t = this.thread(p, n.thread), silent = !t.own || t.own < this.now() - DAY;
    t.at = this.now();
    if (n.title) { t.title = cut(n.title, 80); t.named = true; }
    if (n.cloud) t.cloud = n.cloud;
    if (n.you) { this.heard(t, n.you); this.answered(t); t.resolved = false; if (silent) t.running = true; }
    if (n.said) { this.posted(t, n.said, n.kind ?? "", { id: n.id, heard: true }); if (silent) t.running = !n.kind || n.kind === "progress"; }
    if (n.ask && t.ask?.id !== n.ask.id && !t.closed.includes(n.ask.id)) { t.ask = { ...n.ask, text: cut(n.ask.text, 400), options: n.ask.options.map((o) => cut(o, 80)), at: this.now() }; if (silent) t.running = false; }
  }

  /** What the Project itself says about a thread. It puts right what we missed. */
  private listed(p: Project, by: Thread, row: Record<string, unknown>) {
    const id = str(row.thread_id), state = str(row.state), at = Date.parse(str(row.last_activity_at)) || this.now();
    if (!/^[\w-]{1,120}$/.test(id)) return;
    // The long tail of finished work isn't news.
    if (!p.threads[id] && (state === "done" || at < this.now() - 3 * DAY)) return;
    const t = this.thread(p, id, at);
    if (str(row.title)) { t.title = cut(str(row.title), 80); t.named = true; }
    if (/^(cse|session)_\w+$/.test(str(row.session_id))) t.cloud = str(row.session_id);
    // The one that asked is working, and says more about itself.
    if (t === by || at < t.at - 60_000) return;
    t.at = Math.max(t.at, at);
    t.resolved = state === "done";
    t.running = state === "working";
    // It doesn't say why, and most are only done. What waits for a go-ahead says so in its own report.
    if (state === "review_ready" && !t.ready) { t.ready = at; t.finished = true; }
    if (state === "failed") t.stopped ??= { text: "It stopped with an error.", at }; else delete t.stopped;
    if (state === "blocked") t.ask ??= { id: `blocked-${id}`, text: "It's waiting for you in the Claude app. It can't say here what for.", options: [], late: true, at };
    else if (state !== "working") this.closes(t, t.ask?.id);
  }

  // Bits ----------------------------------------------------------------------

  /** Once, though it can come by twice: when you say it here, and when the thread gets it. */
  private heard(t: Thread, text: string) {
    const said = cut(text, 4000);
    if (t.said.some((s) => s.who === "you" && s.text === said && s.at > this.now() - HOUR / 4)) return;
    this.push(t, { who: "you", text: said, at: this.now() });
  }

  private push(t: Thread, s: Said) { t.said.push(s); t.said = t.said.slice(-MOST.said); }

  private answered(t: Thread) { this.closes(t, t.ask?.id); delete t.ready; delete t.finished; }

  /** The orchestrator hears about a question in a turn of its own, which can be after you answered it. */
  private closes(t: Thread, id: string | undefined) {
    if (!id) return;
    if (!t.closed.includes(id)) t.closed = [...t.closed, id].slice(-MOST.closed);
    if (t.ask?.id === id) delete t.ask;
  }

  private seat(session: string): Seat {
    for (const [k, s] of this.strangers) if (s.at < this.now() - STRANGER) this.strangers.delete(k);
    let seat = this.kept.seats[session] ?? this.strangers.get(session);
    if (!seat) {
      seat = { at: this.now() };
      this.strangers.set(session, seat);
      if (this.strangers.size > MOST.strangers) this.strangers.delete(this.strangers.keys().next().value!);
    }
    seat.at = this.now();
    return seat;
  }

  /** Once, though both the one who says it and the one who hears it report it. */
  private tells(p: Project, from: string, to: string, text: string) {
    const said = cut(text, 1500);
    if (p.told.some((m) => m.text === said && m.to === to && m.at > this.now() - HOUR / 4)) return;
    p.told = [...p.told, { from, to, text: said, at: this.now() }].slice(-MOST.told);
  }

  private project(id: string): Project {
    const p = this.kept.projects[id];
    if (!p) throw new HttpError(404, "That project isn't there anymore");
    return p;
  }

  private open(id: string, called?: string, placed = false): Project {
    const p = (this.kept.projects[id] ??= { id, name: NAMELESS, named: false, lead: fresh(LEAD, "Orchestrator", this.now()), threads: bag(), told: [], ideas: [], passed: [], at: this.now() });
    // The first name stays, so threads in different folders don't take turns.
    if (!p.named && called && !PLAIN.test(called) && !p.called && (p.name === NAMELESS || (placed && !p.placed))) { p.name = cut(nice(called), 60); p.placed = placed; }
    p.at = this.now();
    return p;
  }

  private thread(p: Project, id: string, at = this.now()): Thread {
    return (p.threads[id] ??= fresh(id, UNNAMED, at));
  }

  private view(p: Project): Board {
    const threads = Object.values(p.threads).filter((t) => !t.resolved || t.at > this.now() - DONE).sort((a, b) => a.since - b.since || (a.id < b.id ? -1 : 1));
    const started = new Set(Object.values(p.threads).filter((t) => t.since >= (p.ideasAt ?? 0)).map((t) => t.title.toLowerCase()));
    const ideas = (p.ideasAt ?? 0) > this.now() - IDEAS ? p.ideas.filter((i) => !started.has(i.title.toLowerCase())) : [];
    // The orchestrator hears what every thread says, so then nothing is missed.
    const deaf = !p.lead.own;
    return { id: p.id, name: p.name, url: `https://claude.ai/code/project/${p.id}`, lead: this.show(p.lead, deaf), threads: threads.map((t) => this.show(t, deaf)), told: p.told, ideas, at: p.at };
  }

  private show(t: Thread, deaf: boolean): BoardThread {
    const silent = deaf && !t.own, working = t.running && t.at > this.now() - quiet(t, deaf), here = t.session ? this.look?.(t.session) : undefined;
    // A yes comes first: it's quick, and nothing happens in that thread before it.
    const ask = t.permits.find((a) => !a.late) ?? t.permits[0] ?? t.ask, pull = t.pull?.state, over = pull === "merged" || pull === "closed";
    const resting = t.rests && (t.rests.until ?? t.rests.at + 5 * HOUR) > this.now() - HOUR / 2;
    const state: ThreadState = ask || t.stopped || here?.state === "needs" ? "needs" : t.resolved ? "done" : resting ? "resting" : working ? "working"
      : pull === "landing" ? "landing" : pull === "open" || (t.ready && !(over && t.ready <= (t.over ?? 0))) ? "review" : "idle";
    const last = t.said.filter((s) => s.who === "claude").at(-1)?.text ?? "", step = t.steps.find((s) => s.state === "doing")?.text, pr = this.pr(t);
    const note = state === "needs" ? ask?.text ?? t.stopped?.text ?? here?.note ?? "It needs your OK" : state === "working" ? step ?? last : last;
    return {
      id: t.id, title: t.title, state, note: cut(flat(note), 200), steps: t.steps, ...(ask ? { ask } : {}), ...(t.stopped ? { stopped: t.stopped } : {}),
      ...(state === "resting" && t.rests?.until ? { until: t.rests.until } : {}), said: t.said.map(({ who, text, at }) => ({ who, text, at })), made: t.made,
      ...(pr ? { pr } : {}), ...(t.pull && t.pull.url === pr ? { pull: t.pull } : {}), ...(t.cloud ? { url: `https://claude.ai/code/${t.cloud.replace(/^cse_/, "session_")}` } : {}),
      ...(t.session ? { session: t.session } : {}), hears: !!(t.session || t.cloud || t.running),
      ...(state === "review" && t.finished && (!pr || over) ? { finished: true } : {}), ...(silent ? { silent: true } : {}), ...(state === "working" && t.began ? { began: t.began } : {}), since: t.since, at: t.at,
    };
  }

  private pr(t: Thread) { return t.said.flatMap((s) => [...s.text.matchAll(/https:\/\/github\.com\/[\w.-]+\/[\w.-]+\/pull\/\d+/g)].map((m) => m[0])).at(-1); }

  /** Pull requests change without a thread saying so: checks pass, or someone merges. Asked while someone's looking. */
  async checkPulls(every = 90_000): Promise<void> {
    if (!this.pulls) return;
    const by = new Map<string, { p: Project; t: Thread }[]>();
    const open = Object.values(this.kept.projects).flatMap((p) => Object.values(p.threads).map((t) => ({ p, t, url: this.pr(t) })))
      .filter(({ t, url }) => url && !t.resolved && t.at > this.now() - 7 * DAY && !(t.pull?.url === url && t.pull.state === "merged"));
    // Several threads can talk about the same one.
    for (const { p, t, url } of open.sort((a, b) => b.t.at - a.t.at)) by.set(url!, [...(by.get(url!) ?? []), { p, t }]);
    for (const [url, all] of [...by].slice(0, 20)) {
      let known = this.asked.get(url);
      if (!known || known.at <= this.now() - every) {
        this.asked.set(url, known = { ...known, at: this.now() });
        const pull = await this.pulls(url).catch(() => undefined);
        if (pull) known.pull = pull;
      }
      const pull = known.pull;
      for (const { p, t } of all) {
        if (!pull || JSON.stringify(pull) === JSON.stringify(t.pull)) continue;
        if (pull.over || pull.state !== t.pull?.state) t.over = pull.over ?? this.now();
        t.pull = pull;
        this.changed(p);
      }
    }
    if (this.asked.size > 200) this.asked.clear();
  }

  private changed(p: Project) {
    // One that was forgotten has only its id left.
    for (const t of p.threads ? [p.lead, ...Object.values(p.threads)] : []) {
      // After a long silence nobody took it for working anymore, so this is new work.
      if (!t.running || t.at - (t.seen ?? t.at) > quiet(t, !p.lead.own)) delete t.began;
      if (t.running) t.began ??= this.now();
      t.seen = t.at;
    }
    this.tidy();
    for (const w of this.watchers) w({ type: "board", id: p.id });
    if (!this.file || this.saving) return;
    this.saving = setTimeout(() => { this.saving = undefined; this.save(); }, 300);
    this.saving.unref();
  }

  /** Writes what's still waiting to be written. */
  save() {
    if (!this.file) return;
    clearTimeout(this.saving);
    this.saving = undefined;
    try {
      writeFileSync(`${this.file}.new`, JSON.stringify(this.kept), { mode: 0o600 });
      renameSync(`${this.file}.new`, this.file);
    } catch (e) { console.error("Couldn't keep the projects:", e instanceof Error ? e.message : e); }
  }

  private tidy() {
    const old = <T extends { at: number }>(all: Record<string, T>, most: number, age: number) => {
      const rows = Object.entries(all).sort((a, b) => b[1].at - a[1].at);
      rows.forEach(([k, v], i) => { if (i >= most || v.at < this.now() - age) delete all[k]; });
    };
    old(this.kept.projects, MOST.projects, OLD);
    for (const p of Object.values(this.kept.projects)) {
      for (const t of Object.values(p.threads)) if (t.resolved && t.at < this.now() - DONE) delete p.threads[t.id];
      old(p.threads, MOST.threads, OLD);
    }
    this.tidySeats();
  }

  private tidySeats() {
    const rows = Object.entries(this.kept.seats);
    if (rows.length <= MOST.seats) return;
    rows.sort((a, b) => a[1].at - b[1].at).slice(0, rows.length - MOST.seats).forEach(([k]) => delete this.kept.seats[k]);
  }
}

const UNNAMED = "New thread";
/** How long it can say nothing and still be at work. One that never says when it's done isn't at work for hours. */
const quiet = (t: Thread, deaf: boolean) => deaf && !t.own ? HOUR / 4 : QUIET;
const fresh = (id: string, title: string, at: number): Thread => ({ id, title, named: id === LEAD, running: false, resolved: false, closed: [], permits: [], made: [], steps: [], said: [], next: [], since: at, at });

/** "resets 3:45pm" or "resets Mon 12:00am", as a moment. In the cloud that's in UTC, unless it says otherwise. */
export function readReset(text: string, now: number): number | undefined {
  const m = /\bresets (?:(sun|mon|tue|wed|thu|fri|sat)\w* )?(\d{1,2})(?::(\d\d))?\s*(am|pm)(?: \(([\w/+-]+)\))?/i.exec(text);
  if (!m) return undefined;
  const hour = (Number(m[2]) % 12) + (m[4]!.toLowerCase() === "pm" ? 12 : 0), minute = Number(m[3] ?? 0);
  if (Number(m[2]) > 12 || minute > 59) return undefined;
  let zone = 0;
  try { zone = m[5] && m[5] !== "UTC" ? offset(m[5], now) : 0; } catch { return undefined; }
  const there = new Date(now + zone);
  let at = Date.UTC(there.getUTCFullYear(), there.getUTCMonth(), there.getUTCDate(), hour, minute);
  const day = m[1] ? ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].indexOf(m[1].toLowerCase()) : -1;
  while (at <= now + zone || (day >= 0 && new Date(at).getUTCDay() !== day)) at += DAY;
  return at - zone;
}
/** How far a time zone is ahead of UTC. */
const offset = (zone: string, now: number) => {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-US", { timeZone: zone, hourCycle: "h23", year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric" }).formatToParts(now).map((x) => [x.type, Number(x.value)]));
  return Date.UTC(p.year!, p.month! - 1, p.day, p.hour, p.minute) - Math.floor(now / 60_000) * 60_000;
};
