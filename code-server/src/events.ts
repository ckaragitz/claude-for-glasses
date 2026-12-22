// The events the iPhone app reads, one JSON object per SSE `data:` line.
// They mirror ClaudeKit's HudEvent so the glasses can show Claude Code runs
// with the same screens as agents.

export type Phase = "thinking" | "searching" | "working" | "writing" | "waiting" | "done";
export type StepIcon = "search" | "globe" | "terminal" | "code" | "file" | "pencil" | "sparkle" | "check";

export type Wire =
  | { type: "phase"; phase: Phase; label: string }
  | { type: "text"; text: string }
  | { type: "step"; id: string; status: "start" | "end" | "error"; icon: StepIcon; label: string; detail?: string }
  | { type: "approval"; id: string; tool: string; summary: string; action: string; code?: string }
  /** An approval or question was settled somewhere else, such as in the terminal. */
  | { type: "resolved"; id: string; label: string }
  | { type: "question"; id: string; question: string; options: string[] }
  | { type: "note"; text: string }
  | { type: "error"; message: string; retryable: boolean }
  | { type: "done"; stopReason: string; elapsedMs: number }
  | { type: "session"; id: string; title: string };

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
const clip = (s: string | undefined, n = 60) => (s && s.length > n ? s.slice(0, n - 1) + "…" : s);

/** How a Claude Code tool call reads on the glasses. */
export function describeTool(name: string, input: Input): { icon: StepIcon; label: string; detail?: string } {
  switch (name) {
    case "Bash":
      return { icon: "terminal", label: "Running a command", detail: clip(str(input.description) ?? str(input.command)) };
    case "Read":
      return { icon: "file", label: "Reading a file", detail: base(str(input.file_path)) };
    case "Edit":
    case "MultiEdit":
      return { icon: "pencil", label: "Editing a file", detail: base(str(input.file_path)) };
    case "Write":
      return { icon: "pencil", label: "Writing a file", detail: base(str(input.file_path)) };
    case "Glob":
    case "Grep":
      return { icon: "search", label: "Searching the code", detail: clip(str(input.pattern)) };
    case "WebSearch":
      return { icon: "globe", label: "Searching the web", detail: clip(str(input.query)) };
    case "WebFetch":
      return { icon: "globe", label: "Reading a page", detail: domain(str(input.url)) };
    case "Task":
    case "Agent":
      return { icon: "sparkle", label: "Starting a helper", detail: clip(str(input.description)) };
    case "AskUserQuestion":
      return { icon: "sparkle", label: "Asking you something", detail: clip(questionsIn(input)[0]?.question) };
    case "TodoWrite":
      return { icon: "check", label: "Updating the plan" };
    default:
      if (name.startsWith("mcp__")) {
        const [, server, tool] = name.split("__");
        return { icon: "sparkle", label: `Using ${server ?? "a tool"}`, detail: tool?.replaceAll("_", " ") };
      }
      return { icon: "sparkle", label: `Using ${name}` };
  }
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
    default: return name.startsWith("mcp__") ? `Use ${name.split("__")[1] ?? "a tool"}` : `Use ${name}`;
  }
}

/** The exact thing being approved, shown in a code card. Nothing is left out without saying so. */
export function exactTarget(name: string, input: Input): string | undefined {
  const all = target(name, input);
  if (!all) return undefined;
  return all.length > 4000 ? `${all.slice(0, 4000)}\n… and ${all.length - 4000} more characters, not shown` : all;
}

function target(name: string, input: Input): string | undefined {
  const path = str(input.file_path);
  // Every line marked, so it reads as a diff.
  const side = (mark: string, v: unknown) => (str(v) ? str(v)!.split("\n").map((l) => `${mark} ${l}`) : []);
  const change = (e: Input) => [...side("-", e.old_string), ...side("+", e.new_string)];
  const lines = (parts: unknown[]) => parts.filter((p) => typeof p === "string" && p).join("\n");
  switch (name) {
    case "Bash": return str(input.command);
    case "Read": return path;
    case "WebFetch": return str(input.url);
    case "Write": return lines([path, input.content]);
    case "Edit": return lines([path, ...change(input)]);
    case "MultiEdit": return lines([path, ...(Array.isArray(input.edits) ? (input.edits as Input[]).flatMap(change) : [])]);
    // Any other tool: everything it was given, so nothing is approved unseen.
    default: return Object.keys(input).sort().map((k) => `${k}: ${str(input[k]) ?? JSON.stringify(input[k])}`).join("\n");
  }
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
