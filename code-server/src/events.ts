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
  /** Finished files, to fetch from /v1/sessions/:id/files/:name. */
  | { type: "files"; files: { id: string; name: string }[] }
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
/** A cut can leave half an emoji, which isn't valid text. */
const whole = (s: string) => s.replace(/[\uD800-\uDBFF]$/, "");
const clip = (s: string | undefined, n = 60) => (s && s.length > n ? whole(s.slice(0, n - 1)) + "…" : s);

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
    default: return name.startsWith("mcp__") ? `Use ${(name.split("__")[1] || "tool").replace(/^claude_ai_/i, "").split(/[_-]+/).map((w) => w[0]?.toUpperCase() + w.slice(1)).join(" ")}` : `Use ${name}`;
  }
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
