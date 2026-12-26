// Every Claude Code session on this machine, however it was started: open in a
// terminal, in the background, needing an answer. This is the list behind
// Claude Code's own agent view (`claude agents`), which only the CLI can read.
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { getSessionMessages } from "@anthropic-ai/claude-agent-sdk";

const run = promisify(execFile);

/** One running or recent session, as Claude Code lists it. */
export interface Seat {
  sessionId: string;
  /** The short id background sessions are stopped by. */
  id?: string;
  name?: string;
  cwd: string;
  startedAt: number;
  /** In the background, or open in a terminal. */
  background: boolean;
  state: "needs" | "working" | "done" | "failed";
  /** What it's waiting for: "permission prompt", "input needed"… */
  waitingFor?: string;
}

export interface Roster {
  /** Undefined when Claude Code can't say: not installed, or too old. */
  list(): Promise<Seat[] | undefined>;
  /** The last thing Claude said in a session. */
  lastWords(sessionId: string, cwd: string): Promise<string>;
  /** Carries on a background session that isn't working. */
  send(seat: Seat, text: string): Promise<void>;
  /** Stops a background session. */
  stop(seat: Seat): Promise<void>;
}

const str = (v: unknown) => (typeof v === "string" && v ? v : undefined);

/** What `claude agents --json --all` prints. Anything unfamiliar is left out, or taken as done. */
export function parseRoster(json: string): Seat[] {
  const list: unknown = JSON.parse(json);
  if (!Array.isArray(list)) throw new Error("Expected a list");
  return list.flatMap((x: Record<string, unknown>) => {
    const sessionId = str(x?.sessionId), cwd = str(x?.cwd);
    // Only sessions a person has open or in the background, never one this server is running.
    if (!sessionId || !cwd || x.kind !== "interactive" && x.kind !== "background") return [];
    const background = x.kind === "background";
    const waitingFor = str(x.waitingFor);
    const state = x.state === "failed" ? "failed" as const
      : x.state === "blocked" || x.status === "waiting" ? "needs" as const
      : background ? (x.state === "working" ? "working" as const : "done" as const)
      : x.status === "busy" ? "working" as const : "done" as const;
    const id = str(x.id), name = str(x.name);
    return [{
      sessionId, cwd, background, state, startedAt: Number(x.startedAt) || 0,
      ...(id ? { id } : {}), ...(name ? { name } : {}), ...(state === "needs" && waitingFor ? { waitingFor } : {}),
    }];
  });
}

/** What it needs, in words for the glasses. */
export function needs(seat: Seat): string {
  if (seat.waitingFor === "permission prompt" || seat.waitingFor === "sandbox request") return "Wants a yes or no";
  if (seat.waitingFor === "input needed") return "Has a question";
  return "Waiting for you";
}

export class ClaudeRoster implements Roster {
  constructor(private bin = "claude") {}

  async list(): Promise<Seat[] | undefined> {
    try {
      const { stdout } = await run(this.bin, ["agents", "--json", "--all"], { timeout: 8000, maxBuffer: 8_000_000 });
      return parseRoster(stdout);
    } catch {
      return undefined;
    }
  }

  async lastWords(sessionId: string, cwd: string): Promise<string> {
    const all = await getSessionMessages(sessionId, { dir: cwd }).catch(() => []);
    for (const m of all.reverse()) {
      if (m.type !== "assistant" || m.parent_tool_use_id) continue;
      const content = (m.message as { content?: unknown })?.content;
      const text = Array.isArray(content) ? content.flatMap((c) => (c?.type === "text" ? [String(c.text)] : [])).join("\n").trim() : "";
      if (text) return text;
    }
    return "";
  }

  async send(seat: Seat, text: string): Promise<void> {
    // After `--`, words that start with a dash are still just words.
    await run(this.bin, ["--resume", seat.sessionId, "--bg", "--", text], { cwd: seat.cwd, timeout: 60_000 });
  }

  async stop(seat: Seat): Promise<void> {
    if (seat.id) await run(this.bin, ["stop", seat.id], { timeout: 20_000 });
  }
}
