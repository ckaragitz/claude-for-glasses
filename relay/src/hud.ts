/**
 * The HUD event protocol.
 *
 * Every client (the glasses Web App, the native Android companion, the
 * simulator) speaks only this small, renderer-agnostic protocol. The relay
 * translates the much richer Claude Messages API and Managed Agents event
 * streams into it, so clients stay thin and the API key never leaves the relay.
 *
 * Wire format: Server-Sent Events, `event: hud`, `data: <HudEvent JSON>`.
 */

export type Phase =
  | "listening" // waiting for the wearer
  | "thinking" // model is reasoning (summaries arrive as `thinking` events)
  | "searching" // a web search / fetch is running
  | "working" // an agent tool is running (bash, edit, ...)
  | "writing" // answer text is streaming
  | "waiting" // agent is paused for the wearer's approval
  | "done"
  | "error";

export type HudEvent =
  /** Coarse state for the big animated status orb. */
  | { type: "phase"; phase: Phase; label: string }
  /** A summarized-thinking fragment (append). */
  | { type: "thinking"; delta: string }
  /** Answer text (append). */
  | { type: "text"; delta: string }
  /** A tool step started or finished. `id` pairs start/end. */
  | {
      type: "step";
      id: string;
      status: "start" | "end" | "error";
      icon: StepIcon;
      label: string;
      detail?: string;
    }
  /** The agent needs a yes/no from the wearer before running a tool. */
  /** `action` is the plain-language step; `code` the exact command or target, shown verbatim. */
  | { type: "approval"; id: string; tool: string; summary: string; action?: string; code?: string }
  /** Sources the answer drew on (deduplicated domains). */
  | { type: "sources"; items: { title: string; domain: string; url: string }[] }
  /** Small footnote, e.g. "answered by fallback model". */
  | { type: "note"; text: string }
  /** End of the turn. */
  | {
      type: "done";
      stopReason: string;
      usage?: { inputTokens: number; outputTokens: number };
      elapsedMs: number;
    }
  | { type: "error"; message: string; retryable: boolean };

export type StepIcon =
  | "search"
  | "globe"
  | "terminal"
  | "file"
  | "pencil"
  | "code"
  | "sparkle"
  | "check";

/** A thing that receives HUD events. */
export type HudSink = (event: HudEvent) => void;

/** Map a Managed Agents built-in tool name to an icon + friendly verb. */
export function describeAgentTool(
  name: string,
  input: Record<string, unknown>,
): { icon: StepIcon; label: string; detail?: string } {
  const str = (k: string) => (typeof input[k] === "string" ? (input[k] as string) : undefined);
  const short = (s: string | undefined, n = 48) =>
    s === undefined ? undefined : s.length > n ? s.slice(0, n - 1) + "…" : s;
  switch (name) {
    case "bash":
      return { icon: "terminal", label: "Running a command", detail: short(str("command")) };
    case "read":
      return { icon: "file", label: "Reading a file", detail: short(basename(str("file_path"))) };
    case "write":
      return { icon: "pencil", label: "Writing a file", detail: short(basename(str("file_path"))) };
    case "edit":
      return { icon: "pencil", label: "Editing a file", detail: short(basename(str("file_path"))) };
    case "glob":
    case "grep":
      return { icon: "search", label: "Searching files", detail: short(str("pattern")) };
    case "web_search":
      return { icon: "search", label: "Searching the web", detail: short(str("query")) };
    case "web_fetch":
      return { icon: "globe", label: "Reading a page", detail: short(domainOf(str("url"))) };
    default:
      return { icon: "sparkle", label: `Using ${name}` };
  }
}

function basename(p: string | undefined): string | undefined {
  return p?.split("/").filter(Boolean).pop();
}

export function domainOf(url: string | undefined): string | undefined {
  if (!url) return undefined;
  try {
    return new URL(url).hostname.replace(/^www\./, "");
  } catch {
    return undefined;
  }
}
