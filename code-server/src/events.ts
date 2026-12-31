// The events the iPhone app reads, one JSON object per SSE `data:` line.
// They mirror ClaudeKit's HudEvent so the glasses can show Claude Code runs
// with the same screens as agents.

export type Phase = "thinking" | "searching" | "working" | "writing" | "waiting" | "done";
export type StepIcon = "search" | "globe" | "terminal" | "code" | "file" | "pencil" | "sparkle" | "check";

export type Wire =
  | { type: "phase"; phase: Phase; label: string }
  | { type: "text"; text: string }
  /** `now` and `past` say it while it runs and after. `small` goes under it, `line` is how Claude Code shows it, `out` is what came back. */
  | { type: "step"; id: string; status: "start" | "end" | "error"; icon: StepIcon; label: string; detail?: string; now?: string; past?: string; small?: string; line?: string; out?: string }
  /** What it says it will do, when it keeps a list. All of it each time. */
  | { type: "plan"; items: PlanItem[] }
  /** Its words between steps in a session that's only watched. */
  | { type: "said"; text: string }
  /** What they might want to say next, likeliest first. */
  | { type: "next"; ideas: string[] }
  /** A new turn has started. */
  | { type: "began" }
  /** Still there. Passed along but never kept. */
  | { type: "alive"; thinking?: boolean }
  | { type: "approval"; id: string; tool: string; summary: string; action: string; code?: string }
  /** An approval or question was settled somewhere else, such as in the terminal. */
  | { type: "resolved"; id: string; label: string }
  | { type: "question"; id: string; question: string; options: string[] }
  | { type: "note"; text: string }
  /** Finished files, to fetch from /v1/sessions/:id/files/:name. */
  | { type: "files"; files: { id: string; name: string }[] }
  | { type: "error"; message: string; retryable: boolean }
  | { type: "done"; stopReason: string; elapsedMs: number }
  | { type: "session"; id: string; title: string };

export interface PlanItem { text: string; now?: string; state: "todo" | "doing" | "done" }

/** Something worth a tap on the shoulder, whichever session it's in. */
export interface Attention {
  id: string;
  kind: "approval" | "question" | "finished" | "waiting";
  sessionId: string;
  title: string;
  project: string;
  text: string;
  /** The approval or question to answer. */
  requestId?: string;
  /** The tool that's asking, so the glasses can color it. */
  tool?: string;
  at: number;
}

export interface Question { question: string; options: string[] }

/** The questions in an AskUserQuestion call. */
export function questionsIn(input: Record<string, unknown>): Question[] {
  const list = Array.isArray(input.questions) ? input.questions as Record<string, unknown>[] : [];
  return list.flatMap((q) => typeof q?.question !== "string" ? [] : [{
    question: q.question,
    options: (Array.isArray(q.options) ? q.options as { label?: unknown }[] : []).flatMap((o) => typeof o?.label === "string" ? [o.label] : []),
  }]);
}

/** A tool call's input as Claude Code relays it: JSON-shaped text. Undefined when Claude Code shortened it. */
export function parsePreview(preview: string): Record<string, unknown> | undefined {
  try {
    const v: unknown = JSON.parse(preview);
    if (v && typeof v === "object" && !Array.isArray(v)) return v as Record<string, unknown>;
  } catch { /* shortened: show it as it came */ }
  return undefined;
}

type Input = Record<string, unknown>;
const str = (v: unknown) => (typeof v === "string" ? v : undefined);
const base = (p?: string) => (p ? p.split("/").filter(Boolean).pop() : undefined);
/** A cut can leave half an emoji, which isn't valid text. */
const whole = (s: string) => s.replace(/[\uD800-\uDBFF]$/, "");
const clip = (s: string | undefined, n = 60) => (s && s.length > n ? whole(s.slice(0, n - 1)) + "…" : s);

export interface Described { icon: StepIcon; label: string; detail?: string; now: string; past: string; small?: string; line: string }

/** How a Claude Code tool call reads on the glasses. */
export function describeTool(name: string, input: Input): Described {
  const d = (icon: StepIcon, label: string, past: string, detail?: string, more: { now?: string; past?: string; small?: string; line?: string } = {}): Described => ({
    icon, label, ...(detail ? { detail } : {}), now: more.now ?? label, past: more.past ?? past,
    ...(more.small ? { small: more.small } : {}), line: more.line ?? `${name}(${detail ?? ""})`.replace("()", ""),
  });
  const file = base(str(input.file_path));
  const about = (now: string, past: string) => (file ? { now: `${now} ${file}`, past: `${past} ${file}` } : {});
  switch (name) {
    case "Bash": {
      const does = str(input.description), command = clip(str(input.command)?.trim().split("\n")[0], 80);
      return d("terminal", "Running a command", "Ran a command", clip(does ?? str(input.command)),
        { ...(does ? { now: clip(doing(does))!, past: clip(did(does))! } : {}), small: command, line: `Bash(${command ?? ""})` });
    }
    case "Read":
      return d("file", "Reading a file", "Read a file", file, about("Reading", "Read"));
    case "Edit":
    case "MultiEdit":
      return d("pencil", "Editing a file", "Edited a file", file, { ...about("Editing", "Edited"), small: changed(input), line: `Update(${file ?? ""})` });
    case "Write": {
      const lines = str(input.content)?.trimEnd().split("\n").length;
      return d("pencil", "Writing a file", "Wrote a file", file, { ...about("Writing", "Wrote"), small: lines ? count(lines, "line") : undefined });
    }
    case "Glob":
    case "Grep": {
      const pattern = clip(str(input.pattern));
      return d("search", "Searching the code", "Searched the code", pattern, { small: pattern, line: `Search(${pattern ?? ""})` });
    }
    case "WebSearch": {
      const q = clip(str(input.query));
      return d("globe", "Searching the web", "Searched the web", q, { small: q, line: `Web Search(${q ?? ""})` });
    }
    case "WebFetch": {
      const at = domain(str(input.url));
      return d("globe", "Reading a page", "Read a page", at, { ...(at ? { now: `Reading ${at}`, past: `Read ${at}` } : {}), line: `Fetch(${at ?? ""})` });
    }
    case "Task":
    case "Agent": {
      const what = clip(str(input.description));
      return d("sparkle", "Starting a helper", "Used a helper", what, { now: "Waiting for a helper", small: what, line: `Agent(${what ?? ""})` });
    }
    case "AskUserQuestion":
      return d("sparkle", "Asking you something", "Asked you something", clip(questionsIn(input)[0]?.question), { line: "Asking you something" });
    case "TodoWrite":
      return d("check", "Updating the plan", "Updated the plan");
    default:
      if (/^mcp__\w*gmail__(search|list|get)_/i.test(name)) {
        const q = clip(str(input.query));
        return /__get_/.test(name) ? d("file", "Reading an email", "Read an email") : d("search", "Searching your email", "Searched your email", q, { small: q });
      }
      if (name.startsWith("mcp__")) {
        const [, server, tool] = name.split("__");
        const what = tool?.replaceAll("_", " ");
        return d("sparkle", `Using ${server ?? "a tool"}`, `Used ${server ?? "a tool"}`, what, { small: what, line: `${server ?? "a tool"} - ${what ?? ""}` });
      }
      return d("sparkle", `Using ${name}`, `Used ${name}`);
  }
}

/** A step that starts, for the glasses. */
export function starting(id: string, tool: string, input: Input): Wire[] {
  const { icon, label, detail, now, past, small, line } = describeTool(tool, input);
  return [
    { type: "phase", phase: tool === "WebSearch" || tool === "WebFetch" ? "searching" : "working", label },
    { type: "step", id, status: "start", icon, label, ...(detail ? { detail } : {}), now, past, ...(small ? { small } : {}), line },
  ];
}

/** A step that's over. `said` is what the tool gave back, `input` what it was given. */
export function ending(id: string, failed: boolean, tool?: string, said?: unknown, input?: Input): Wire {
  const out = tool === "Bash" ? outcome(said, str(input?.command)) : undefined;
  return { type: "step", id, status: failed ? "error" : "end", icon: "check", label: failed ? "Step failed" : "Done", ...(out ? { out } : {}) };
}

/** A line that says how it went: "1 failed, 3 passed", "Found 3 errors", "BUILD SUCCEEDED". */
const TELLS = /\b[1-9]\d* (?:\w+ ){0,2}(?:pass(?:ed|ing)?|fail(?:ed|ing|ures?)?|errors?|warnings?|problems?)\b|\bExecuted \d+ tests\b|\b(?:build|tests?) (?:succeeded|successful|failed|passed)\b|\[(?:SUCCESS|FAILED)\]/i;
/** Commands that only show something. The last line of that says nothing about how it went. */
const LOOKS = /^(?:cd [^;&|]+(?:&&|;)\s*)?(?:ls|cat|head|tail|find|grep|rg|sed|awk|tree|wc|echo|pwd|git (?:diff|show|log|status))\b/;

/** How a command went, from what it printed: the counts of its tests, a line that says so, or else its last line. */
function outcome(said: unknown, command = ""): string | undefined {
  const text = textIn(said).replace(/\u001b\[[0-9;?]*[A-Za-z]/g, "").replace(/<[^>]+>/g, "");
  const lines = text.split("\n").map((l) => l.trim()).filter((l) => /[\p{L}\p{N}]/u.test(l));
  // Node's own test runner gives each count a line of its own, before the details.
  const [pass, fail] = ["pass", "fail"].map((w) => lines.flatMap((l) => new RegExp(`^\\W*${w} (\\d+)$`).exec(l)?.[1] ?? []).at(-1));
  if (pass && fail) return +fail ? `${fail} of ${count(+pass + +fail, "test")} failed` : `${count(+pass, "test")} passed`;
  const told = lines.filter((l) => l.length <= 160 && TELLS.test(l)).at(-1) ?? (LOOKS.test(command.trim()) ? undefined : lines.at(-1));
  return clip(told?.replace(/^[\s=*#>✔✖✓✗ℹ◇↳•·-]+|[\s=*]+$/gu, ""), 80);
}

/** The text in a tool's result, however it's wrapped. */
export function textIn(said: unknown): string {
  if (typeof said === "string") return said;
  if (Array.isArray(said)) return said.map((b) => (b?.type === "text" ? String(b.text) : "")).join("\n");
  const r = said as { stdout?: unknown; stderr?: unknown } | undefined;
  return [r?.stdout, r?.stderr].filter((t) => typeof t === "string" && t).join("\n");
}

const count = (n: number, thing: string) => `${n} ${thing}${n === 1 ? "" : "s"}`;

/** How much an edit changes: "6 lines added, 2 removed". */
function changed(input: Input): string | undefined {
  let added = 0, removed = 0;
  for (const e of Array.isArray(input.edits) ? input.edits as Input[] : [input]) {
    const lines = (v: unknown) => (str(v) ? str(v)!.split("\n") : []);
    const was = lines(e?.old_string), is = lines(e?.new_string);
    while (was.length && is.length && was[0] === is[0]) { was.shift(); is.shift(); }
    while (was.length && is.length && was.at(-1) === is.at(-1)) { was.pop(); is.pop(); }
    added += is.length;
    removed += was.length;
  }
  if (added === removed) return added ? `${count(added, "line")} changed` : undefined;
  return added ? `${count(added, "line")} added${removed ? `, ${removed} removed` : ""}` : `${count(removed, "line")} removed`;
}

/** Claude Code says what a command does as an order: "Run the tests". These turn it into news. Other words stay as they are. */
const REGULAR = ["add", "apply", "back", "bump", "check", "clean", "clear", "clone", "commit", "compare", "compile", "confirm", "copy", "count", "create", "delete", "download", "dump",
  "enable", "ensure", "examine", "execute", "extract", "fetch", "fix", "format", "generate", "inspect", "install", "kill", "launch", "lint", "list", "locate", "look", "measure", "merge", "move", "open",
  "parse", "print", "pull", "push", "query", "rebuild", "reinstall", "remove", "rename", "render", "replace", "restart", "restore", "review", "sample", "save", "search", "sort",
  "stage", "start", "summarize", "sync", "test", "time", "trace", "try", "update", "upload", "validate", "verify", "view", "wait", "watch"];
const ODD: Record<string, [string, string]> = {
  run: ["running", "ran"], rerun: ["rerunning", "reran"], "re-run": ["re-running", "re-ran"], get: ["getting", "got"], set: ["setting", "set"], find: ["finding", "found"], show: ["showing", "showed"], build: ["building", "built"],
  make: ["making", "made"], read: ["reading", "read"], write: ["writing", "wrote"], see: ["seeing", "saw"], send: ["sending", "sent"], take: ["taking", "took"], stop: ["stopping", "stopped"],
  scan: ["scanning", "scanned"], grep: ["searching", "searched"], put: ["putting", "put"], tail: ["reading", "read"], drop: ["dropping", "dropped"],
};
function verb(word = "", to: 0 | 1): string | undefined {
  const w = word.toLowerCase();
  return ODD[w]?.[to] ?? (!REGULAR.includes(w) ? undefined
    : to === 0 ? (w.endsWith("e") ? w.slice(0, -1) : w === "commit" ? "committ" : w) + "ing"
    : w.endsWith("e") ? w + "d" : /[^aeiou]y$/.test(w) ? w.slice(0, -1) + "ied" : w === "commit" ? "committed" : w + "ed");
}
function turned(does: string, to: 0 | 1): string {
  const words = does.trim().split(" "), first = verb(words[0], to);
  if (!first) return does.trim();
  words[0] = first[0]!.toUpperCase() + first.slice(1);
  // "Commit and push" has a second order in it, which turns too. In "Run the tests and show the files", the first one says enough.
  const next = (i: number) => (words[i + 1] === "then" ? i + 2 : i + 1);
  const and = words.findIndex((w, i) => i > 0 && /^(and|then)$/.test(w) && verb(words[next(i)], to));
  if (and === 1) words[next(1)] = verb(words[next(1)], to)!;
  return (and > 1 ? words.slice(0, and) : words).join(" ").replace(/,$/, "");
}
export const doing = (does: string) => turned(does, 0);
export const did = (does: string) => turned(does, 1);

/** The list Claude Code keeps of what's to do, from the tools it uses to keep it. */
export class Plan {
  private all: (PlanItem & { id?: string })[] = [];
  private made = new Map<string, PlanItem & { id?: string }>();

  /** Whether a tool only keeps the list, looks for other tools or hands in the answer, which isn't a step of the work. */
  static keeps(tool: string) { return /^(TodoWrite|Task(Create|Update|List|Get)|ToolSearch|StructuredOutput)$/.test(tool); }

  get items(): PlanItem[] { return this.all.map(({ text, now, state }) => ({ text, ...(now ? { now } : {}), state })); }

  /** Resolves to the whole list when this changed it. */
  use(id: string, tool: string, input: Input): PlanItem[] | undefined {
    const states = { pending: "todo", in_progress: "doing", completed: "done" } as const;
    const state = states[input.status as keyof typeof states];
    if (tool === "TodoWrite" && Array.isArray(input.todos)) {
      this.all = (input.todos as Input[]).flatMap((t) => (str(t?.content) ? [{ text: clip(str(t.content), 80)!, ...(str(t.activeForm) ? { now: clip(str(t.activeForm), 80)! } : {}), state: states[t.status as keyof typeof states] ?? "todo" }] : []));
      return this.items;
    }
    if (tool === "TaskCreate" && str(input.subject)) {
      const item = { text: clip(str(input.subject), 80)!, ...(str(input.activeForm) ? { now: clip(str(input.activeForm), 80)! } : {}), state: "todo" as const };
      this.all.push(item);
      this.made.set(id, item);
      return this.items;
    }
    const item = tool === "TaskUpdate" ? this.all.find((t) => t.id !== undefined && t.id === String(input.taskId ?? "").replace(/^#/, "")) : undefined;
    if (!item) return undefined;
    if (input.status === "deleted") this.all = this.all.filter((t) => t !== item);
    if (state) item.state = state;
    if (str(input.subject)) item.text = clip(str(input.subject), 80)!;
    if (str(input.activeForm)) item.now = clip(str(input.activeForm), 80)!;
    return this.items;
  }

  /** Claude Code gives a new item its number in the result. */
  result(id: string, said: unknown) {
    const item = this.made.get(id);
    if (!item) return;
    this.made.delete(id);
    const n = (said as { task?: { id?: unknown } } | undefined)?.task?.id ?? /#(\d+)/.exec(textIn(said))?.[1];
    if (n !== undefined) item.id = String(n);
  }
}

const MARK = "[[next:";
/** The most suggestions on the display. */
const IDEAS = 3;

export const ideasFrom = (list: unknown[]) => [...new Set(list.map((i) => String(i).replace(/\s+/g, " ").replace(/^["“'\s]+|["”'\s]+$/g, "")).filter((i) => i && i.length <= 90))].slice(0, IDEAS);

/** Takes the line with suggestions out of Claude's words, also while they stream in. */
export class Aside {
  private held = "";
  constructor(private text: (t: string) => void, private next: (ideas: string[]) => void) {}

  add(t: string) {
    this.held += t;
    while (this.held) {
      const at = this.held.indexOf("[");
      if (at !== 0) this.pass(at < 0 ? this.held.length : at);
      else if (!MARK.startsWith(this.held.slice(0, MARK.length).toLowerCase())) this.pass(1);
      else if (this.held.length < MARK.length) return; // the rest is still on its way
      else {
        const end = this.held.indexOf("]]");
        if (end < 0 && this.held.length < 600) return;
        if (end < 0) { this.pass(this.held.length); return; }
        this.suggest(this.held.slice(MARK.length, end));
        this.held = this.held.slice(end + 2);
      }
    }
  }

  /** That was all of it. */
  end() {
    const rest = this.held;
    this.held = "";
    if (rest.toLowerCase().startsWith(MARK)) this.suggest(rest.slice(MARK.length));
    else if (rest) this.text(rest);
  }

  private pass(n: number) {
    const t = this.held.slice(0, n);
    this.held = this.held.slice(n);
    if (t) this.text(t);
  }

  private suggest(list: string) {
    const ideas = ideasFrom(list.split("|"));
    if (ideas.length) this.next(ideas);
  }
}

/** The same for words that are all there. */
export function takeIdeas(said: string): { text: string; ideas: string[] } {
  let text = "", ideas: string[] = [];
  const a = new Aside((t) => { text += t; }, (i) => { ideas = i; });
  a.add(said);
  a.end();
  return { text: text.trim(), ideas };
}

/** The short verb shown on the Allow / Deny card. */
export function approvalAction(name: string): string {
  switch (name) {
    case "Bash": return "Run a command";
    case "Read": return "Read a file";
    case "Write": return "Write a file";
    case "Edit": case "MultiEdit": return "Edit a file";
    case "Glob": case "Grep": return "Search your files";
    case "WebSearch": return "Search the web";
    case "WebFetch": return "Open a web page";
    default: return name.startsWith("mcp__") ? `Use ${(name.split("__")[1] || "tool").replace(/^claude_ai_/i, "").split(/[_-]+/).map((w) => w[0]?.toUpperCase() + w.slice(1)).join(" ")}` : `Use ${name}`;
  }
}

/**
 * What a step would do and to what, as an order: "Delete the artifact “Trip plan”". The names in it are Claude's, so this
 * only says what it's about. The card shows exactly what the tool is given.
 */
export function stepFor(tool: string, input: Input = {}): string {
  const file = str(input.file_path) ?? str(input.notebook_path), site = domain(str(input.url));
  switch (tool) {
    case "Bash": return "Run a command";
    case "Read": case "Write": case "Edit": case "MultiEdit": case "NotebookEdit":
      return `${tool === "Read" ? "Read" : tool === "Write" ? "Write" : "Edit"} ${file ? `the file ${named(file.split(/[\\/]/).pop()!, 60)}` : "a file"}`;
    case "WebFetch": return site ? `Open a page on ${site}` : "Open a web page";
    case "WebSearch": return str(input.query) ? `Search the web for “${named(str(input.query)!, 60)}”` : "Search the web";
    case "Glob": case "Grep": return "Search your files";
  }
  const [, server, name = ""] = /^mcp__(.+?)__(.+)$/.exec(tool) ?? [];
  if (!server) return `Use ${tool || "a tool"}`;
  // "claude_ai_Gmail" is Gmail. Some are only known by a number, and Claude's own don't need a name.
  const from = server.replace(/^claude_ai_/i, "").split(/[_\s-]+/).filter(Boolean), own = /^claude$/i.test(from[0] ?? "") || from.some((w) => /^(?=.*\d)[\da-f]{6,}$/i.test(w));
  const where = own ? "" : from.map((w) => (/^github$/i.test(w) ? "GitHub" : w[0]!.toUpperCase() + w.slice(1))).join(" ");
  const all = name.replace(/([a-z\d])([A-Z])/g, "$1 $2").split(/[_\s-]+/).filter(Boolean).map((w) => w.toLowerCase());
  // "slack_send_message", from Slack.
  const words = all.length > 1 && all[0] === from[0]?.toLowerCase() ? all.slice(1) : all, verb = words[0] ?? "", what = words.slice(1);
  if (!VERBS.has(verb)) return `Use ${where ? `${where}: ` : ""}${words.join(" ") || "a tool"}`;
  // "Create an event", but "delete the event" and "list events".
  const called = nameIn(input), numbered = /^\d/.test(called), many = /[^s]s$/.test(what.at(-1) ?? "");
  const a = many || numbered || !what.length ? "" : MAKES.has(verb) ? (/^[aeio]/.test(what[0]!) ? "an " : "a ") : "the ";
  const it = what.length ? ` ${a}${what.join(" ")}` : "", to = /^(send|forward|share|reply|invite)$/.test(verb) ? toIn(input) : "";
  return `${verb[0]!.toUpperCase()}${verb.slice(1)}${it}${called ? ` ${called}` : ""}${to ? ` ${verb === "share" ? "with" : "to"} ${to}` : ""}${where ? ` in ${where}` : ""}`;
}
const MAKES = new Set(["create", "add", "make", "new", "send", "post", "write", "draft", "start", "open", "book", "schedule", "upload", "generate", "insert"]);
const VERBS = new Set([...MAKES, "delete", "remove", "update", "edit", "change", "rename", "move", "copy", "merge", "close", "reopen", "approve", "reject", "publish", "unpublish", "share", "forward", "reply", "invite", "archive", "unarchive", "trash", "restore", "cancel", "stop", "restart", "run", "execute", "deploy", "install", "uninstall", "enable", "disable", "set", "switch", "replace", "assign", "label", "pin", "unpin", "read", "get", "list", "search", "find", "fetch", "download", "export", "import", "push", "pull", "sync", "submit", "pay", "buy", "order", "respond", "subscribe", "unsubscribe", "connect", "disconnect", "apply", "clear", "register", "fork", "resolve"]);

/** On one line, and short enough to say out loud. */
const named = (s: string, most: number) => { const t = s.replace(/\s+/g, " ").trim(); return t.length > most ? `${t.slice(0, most - 1).trimEnd()}…` : t; };
/** What the thing is called, when what the tool gets says so. */
function nameIn(input: Input): string {
  for (const like of [/^(title|name|subject|summary)$/i, /(_|[a-z](?=[TN]))(title|name)$/i]) {
    const key = Object.keys(input).find((k) => like.test(k) && !/^(user|owner|server|tool|repo|file|first|last)/i.test(k) && str(input[k])?.trim());
    if (key) return `“${named(str(input[key])!, 60)}”`;
  }
  const number = Object.keys(input).find((k) => /(^|_)(number|index)$|Number$/.test(k) && /^\d{1,9}$/.test(String(input[k])));
  if (number) return String(input[number]);
  const path = Object.values(input).map((v) => (typeof v === "string" && /^[~./\w][^\s:]*\/[^\s/]+\.\w{1,8}$/.test(v) ? v.split("/").pop()! : "")).find(Boolean);
  return path ? `“${named(path, 60)}”` : "";
}
function toIn(input: Input): string {
  const v = input.to ?? input.recipients ?? input.recipient ?? input.channel ?? input.emails ?? input.email, all = (Array.isArray(v) ? v : [v]).map((x) => str(x)).filter((x): x is string => !!x?.trim());
  return all.length > 1 ? `${named(all[0]!, 40)} and ${all.length - 1} more` : all[0] ? named(all[0], 40) : "";
}

/** The exact thing being approved, shown in a code card. Nothing is left out without saying so. */
export function exactTarget(name: string, input: Input): string | undefined {
  const all = target(name, input);
  if (!all) return undefined;
  return all.length > 4000 ? `${whole(all.slice(0, 4000))}\n… and ${all.length - 4000} more characters, not shown` : all;
}

function target(name: string, input: Input): string | undefined {
  const text = (v: unknown) => (str(v) ?? JSON.stringify(v) ?? "").replaceAll("\r\n", "\n");
  // A value with several lines is set in, so none of them can pass for another field.
  const say = (keys: string[], comment = false) => keys.map((k) => `${comment ? "# " : ""}${k}: ${text(input[k]).replaceAll("\n", comment ? "\n#   " : "\n    ")}`);
  // The main thing, then every other setting that changes what happens.
  const rest = (lines: string[], used: string[]) => [...lines, ...say(Object.keys(input)
    .filter((k) => !used.includes(k) && !["description", "timeout"].includes(k) && ![undefined, null, false, ""].includes(input[k] as never)).sort(), name === "Bash")];
  // Every line marked, so it reads as a diff.
  const side = (mark: string, v: unknown) => (str(v) ? text(v).split("\n").map((l) => `${mark} ${l}`) : []);
  const change = (e: Input) => [...(e.replace_all === true ? ["(every match in the file)"] : []), ...side("-", e.old_string), ...side("+", e.new_string)];
  const main: Record<string, string> = {
    Bash: "command", Read: "file_path", Write: "file_path", Edit: "file_path", MultiEdit: "file_path", WebFetch: "url", WebSearch: "query", Glob: "pattern", Grep: "pattern",
  };
  const key = main[name], it = key ? str(input[key]) : undefined;
  // Any other tool, or an odd request: everything it was given, so nothing is approved unseen.
  if (!key || !it) return say(Object.keys(input).sort()).join("\n");
  const lines = name === "Write" ? rest([it, str(input.content) || "(empties the file)"], ["file_path", "content"])
    : name === "Edit" ? rest([it, ...change(input)], ["file_path", "old_string", "new_string", "replace_all"])
    : name === "MultiEdit" && Array.isArray(input.edits) ? rest([it, ...(input.edits as Input[]).flatMap(change)], ["file_path", "edits"])
    : rest([it], [key]);
  return lines.join("\n");
}

function domain(url?: string) {
  try { return url ? new URL(url).hostname.replace(/^www\./, "") : undefined; } catch { return undefined; }
}

export function titleFor(task: string): string {
  const words = task.trim().split(/\s+/);
  const head = words.slice(0, 6).join(" ");
  const t = words.length > 6 ? head + "…" : head;
  return t.charAt(0).toUpperCase() + t.slice(1);
}
