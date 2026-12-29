// Every Claude Code session on this machine, however it was started: open in a
// terminal, in the background, needing an answer. This is the list behind
// Claude Code's own agent view (`claude agents`), which only the CLI can read.
import { execFile } from "node:child_process";
import { open } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { getSessionMessages } from "@anthropic-ai/claude-agent-sdk";
import { Plan, type PlanItem } from "./events.ts";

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

export interface Doing {
  id: string;
  tool: string;
  input: Record<string, unknown>;
  state: "going" | "done" | "failed";
  /** Something it said between two steps, instead of a step. */
  said?: string;
  at?: number;
  ended?: number;
  /** What the tool gave back. */
  out?: unknown;
}

/** What a session is doing. */
export interface Now {
  /** Its latest commands, edits and words, oldest first. */
  steps: Doing[];
  /** What it says it will do, when it keeps a list. */
  plan: PlanItem[];
  /** When it was told the last thing. */
  since?: number;
}

export interface Roster {
  /** Undefined when Claude Code can't say: not installed, or too old. */
  list(): Promise<Seat[] | undefined>;
  /** The last thing Claude said in a session. */
  lastWords(sessionId: string, cwd: string): Promise<string>;
  /** Whether its last turn was cut off: the last thing in it is a question or a step, with no answer after it. */
  cutOff?(sessionId: string, cwd: string): Promise<boolean>;
  /** What it's doing right now. */
  doing?(sessionId: string, cwd: string): Promise<Now>;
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

/** The end of a file, which can be very long. */
async function tail(file: string, most = 256_000): Promise<string> {
  const f = await open(file);
  try {
    const { size } = await f.stat(), from = Math.max(0, size - most);
    const { buffer, bytesRead } = await f.read(Buffer.alloc(Math.min(size, most)), 0, Math.min(size, most), from);
    return buffer.toString("utf8", 0, bytesRead);
  } finally { await f.close(); }
}

/** The last few things Claude did since the last thing it was told, from the end of a session's record. */
export function latest(lines: string, most = 14): Now {
  let steps: Doing[] = [], plan = new Plan(), since: number | undefined;
  for (const line of lines.split("\n")) {
    let m: any;
    try { m = JSON.parse(line); } catch { continue; } // the first one may be cut, and the last one half written
    if (!m || m.isSidechain || m.isMeta) continue;
    const said = m.message?.content, at = Date.parse(m.timestamp) || undefined;
    if (m.type === "user" && (typeof said === "string" || Array.isArray(said) && said.some((b) => b?.type === "text") && !said.some((b) => b?.type === "tool_result"))) {
      steps = [];
      plan = new Plan();
      since = at;
    }
    if (!Array.isArray(said)) continue;
    for (const [i, b] of said.entries()) {
      if (m.type === "assistant" && b?.type === "text" && str(b.text)?.trim()) {
        steps.push({ id: `${m.uuid ?? m.message.id}-${i}`, tool: "", input: {}, state: "done", said: b.text.trim(), ...(at ? { at } : {}) });
      }
      if (m.type === "assistant" && b?.type === "tool_use" && str(b.id) && str(b.name)) {
        if (Plan.keeps(b.name)) plan.use(b.id, b.name, b.input ?? {});
        else steps.push({ id: b.id, tool: b.name, input: b.input ?? {}, state: "going", ...(at ? { at } : {}) });
      }
      if (m.type !== "user" || b?.type !== "tool_result") continue;
      plan.result(b.tool_use_id, m.toolUseResult?.task ? m.toolUseResult : b.content);
      const of = steps.find((d) => d.id === b.tool_use_id);
      if (of) Object.assign(of, { state: b.is_error ? "failed" : "done", out: b.content, ...(at ? { ended: at } : {}) });
    }
  }
  return { steps: steps.slice(-most), plan: plan.items, ...(since ? { since } : {}) };
}

const TAGS = /^\s*<(command-(name|message|args)|local-command-\w+|bash-(input|stdout|stderr)|task-notification|system-reminder)>/;
const FILLER = /^\s*(This session is being continued from a previous conversation|No response requested\b)/;

/** A command such as /exit and what came out of it, the summary that /compact leaves, or a filler. */
function isItsOwn(m: { type: string; message: unknown }): boolean {
  const content = (m.message as { content?: unknown } | undefined)?.content;
  const text = Array.isArray(content) ? content.find((c) => c?.type === "text")?.text : content;
  return typeof text === "string" && (m.type === "user" && TAGS.test(text) || FILLER.test(text));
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

  async cutOff(sessionId: string, cwd: string): Promise<boolean> {
    // What Claude Code puts in by itself isn't a question or an answer, so what counts is what came before it.
    const last = (await getSessionMessages(sessionId, { dir: cwd }).catch(() => [])).filter((m) => m.type !== "system" && !m.parent_tool_use_id && !isItsOwn(m)).at(-1);
    if (last?.type !== "assistant") return !!last;
    const { model, stop_reason } = (last.message ?? {}) as { model?: unknown; stop_reason?: unknown };
    // Claude Code writes down its own errors ("API Error: …") as if Claude had said them.
    return model === "<synthetic>" || !stop_reason || stop_reason === "tool_use";
  }

  async doing(sessionId: string, cwd: string): Promise<Now> {
    // Claude Code writes a session down as it goes, in a folder named after the project's path.
    const file = join(process.env.CLAUDE_CONFIG_DIR ?? join(homedir(), ".claude"), "projects", cwd.replace(/[^a-zA-Z0-9]/g, "-"), `${sessionId}.jsonl`);
    return latest(await tail(file).catch(() => ""));
  }

  async send(seat: Seat, text: string): Promise<void> {
    // After `--`, words that start with a dash are still just words.
    await run(this.bin, ["--resume", seat.sessionId, "--bg", "--", text], { cwd: seat.cwd, timeout: 60_000 });
  }

  async stop(seat: Seat): Promise<void> {
    if (seat.id) await run(this.bin, ["stop", seat.id], { timeout: 20_000 });
  }
}
