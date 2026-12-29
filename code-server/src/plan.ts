// "Plan first": before a task from the glasses starts, Claude Code reads the project it's about, so the plan the wearer
// says yes to fits what's really there. It can only read, and only in that project: it can't write, run or send anything.
import { existsSync, realpathSync } from "node:fs";
import { basename, dirname, isAbsolute, join, relative, resolve } from "node:path";
import { query, type Options, type Query } from "@anthropic-ai/claude-agent-sdk";
import { KEYED, planEnv, Reason, reason, type ChatWire } from "./chat.ts";
import { TurnMapper } from "./runner.ts";

export interface PlanAsk {
  /** How to write a plan, and the task with what they answered and changed. The app has the words for both. */
  system: string;
  question: string;
  schema: Record<string, unknown>;
}

export interface Planning {
  plan(a: PlanAsk, cwd: string, emit: (e: ChatWire) => void, signal: AbortSignal): Promise<void>;
}

const TOOLS = ["Read", "Glob", "Grep"];

/** Files that hold keys and passwords. A plan never needs one, and it ends up on a display. One list for both ways in. */
const KEYS = [
  ".env", ".env.*", "*.env", "*.tfvars", ".netrc", ".npmrc", ".pypirc", ".pgpass", ".git-credentials", ".htpasswd", "id_rsa*", "id_dsa*", "id_ecdsa*", "id_ed25519*",
  "*.pem", "*.key", "*.p8", "*.p12", "*.pfx", "*.jks", "*.keystore", "*.mobileprovision",
  ...["secret", "secrets", "credential", "credentials"].flatMap((n) => ["json", "yml", "yaml", "toml", "ini", "env", "txt", "plist", "xml", "properties"].map((e) => `*${n}.${e}`)),
];
/** Whole folders of them. Only these: a project may well keep its code in one that's called "credentials". */
const VAULTS = [".aws", ".ssh", ".gnupg"];
/** By name, for a step that says which file it wants. */
const SECRET = new RegExp(`^(${KEYS.map((k) => k.replaceAll(".", "\\.").replaceAll("*", ".*")).join("|")})$`, "i");
/** For a search through everything, which Claude Code itself leaves these out of. Capitals count there, so each letter goes in as both. */
export const UNREAD = [...KEYS, ...VAULTS.map((v) => `${v}/**`)].map((k) => `Read(**/${k.replace(/[a-z]/g, (c) => `[${c}${c.toUpperCase()}]`)})`);
const HARMLESS = /\.(example|sample|template|dist)$/i;

/** Where a path really leads, also when the end of it isn't there. */
function real(path: string): string {
  if (existsSync(path)) return realpathSync(path);
  const up = dirname(path);
  return up === path ? path : join(real(up), basename(path));
}

/** Why a step isn't allowed, or undefined when it only looks inside the project. */
export function refused(tool: string, input: Record<string, unknown>, cwd: string): string | undefined {
  if (!TOOLS.includes(tool)) return "You can only read here.";
  const home = real(resolve(cwd));
  const outside = (p: string) => { const r = relative(home, real(resolve(cwd, p))); return r === ".." || r.startsWith("../") || isAbsolute(r); };
  const at = tool === "Read" ? input.file_path : input.path;
  if (at !== undefined && (typeof at !== "string" || at.startsWith("~") || outside(at))) return "Stay inside the project.";
  // A pattern can leave the project too.
  const pattern = tool === "Glob" ? input.pattern : tool === "Grep" ? input.glob : undefined;
  if (typeof pattern === "string" && (/(^|[/{,])\.\.([/},]|$)/.test(pattern) || /^[~/]/.test(pattern))) return "Stay inside the project.";
  const paths = [at, pattern].filter((p): p is string => typeof p === "string");
  // Where the project itself is doesn't matter, and a link can have another name than what it leads to.
  if (typeof at === "string") paths.push(relative(home, real(resolve(cwd, at))));
  const inside = paths.map((p) => (isAbsolute(p) ? relative(resolve(cwd), p) : p));
  if (paths.some((p) => SECRET.test(basename(p)) && !HARMLESS.test(p)) || inside.some((p) => p.split("/").some((d) => VAULTS.includes(d.toLowerCase())))) return "That file may hold keys. Leave it alone.";
  return undefined;
}

export function planOptions(a: PlanAsk, model: string, cwd: string): Options {
  return {
    cwd, model, tools: TOOLS, disallowedTools: UNREAD,
    systemPrompt: a.system,
    effort: "medium",
    maxTurns: 40,
    outputFormat: { type: "json_schema", schema: a.schema },
    // Reading in this folder needs no permission. Everything else would, and is refused.
    permissionMode: "dontAsk",
    // Not the project's own settings: those can run commands. Its CLAUDE.md is a file it can read.
    settingSources: [],
    strictMcpConfig: true,
    persistSession: false,
    includePartialMessages: true,
    env: planEnv(),
    hooks: {
      PreToolUse: [{
        matcher: TOOLS.join("|"),
        hooks: [async (h) => {
          if (h.hook_event_name !== "PreToolUse") return {};
          const why = refused(h.tool_name, (h.tool_input ?? {}) as Record<string, unknown>, cwd);
          return why ? { hookSpecificOutput: { hookEventName: "PreToolUse" as const, permissionDecision: "deny" as const, permissionDecisionReason: why } } : {};
        }],
      }],
    },
  };
}

type Start = (prompt: AsyncIterable<never>, options: Options) => Query;

/** Reads the project with the Claude Code that's signed in here, on your Claude plan, and writes the plan. */
export class ProjectPlanner implements Planning {
  constructor(private opts: { model?: string; timeoutMs?: number; start?: Start } = {}) {}

  async plan(a: PlanAsk, cwd: string, emit: (e: ChatWire) => void, signal: AbortSignal): Promise<void> {
    const began = Date.now();
    const until = AbortSignal.any([signal, AbortSignal.timeout(this.opts.timeoutMs ?? 150_000)]);
    // Claude Code opens files named with @ and runs /commands in the last thing said. That must never be the task.
    async function* said() {
      yield { type: "user", parent_tool_use_id: null, message: { role: "user", content: [{ type: "text", text: a.question }, { type: "text", text: "(Look at the project you're in, then write the plan for the task above.)" }] } } as never;
      await new Promise<void>((r) => { if (until.aborted) r(); else until.addEventListener("abort", () => r(), { once: true }); });
    }
    const q = (this.opts.start ?? ((prompt, options) => query({ prompt, options })))(said(), planOptions(a, this.opts.model ?? "sonnet", cwd));
    const stop = () => { try { q.close(); } catch { /* already gone */ } };
    if (until.aborted) stop();
    until.addEventListener("abort", stop, { once: true });
    // What it says on the way isn't the plan. What it reads is worth showing.
    let plain = "";
    const map = new TurnMapper((e) => { if (e.type === "text") plain += e.text; else emit(e); });
    try {
      for await (const m of q) {
        if (m.type === "system" && m.subtype === "init" && KEYED.includes(m.apiKeySource)) {
          throw new Reason("Claude Code on your computer is signed in with an API account, not a Claude plan.");
        }
        if (m.type === "assistant" && m.error) throw new Reason(reason(m.error));
        if (m.type === "result") {
          if (m.subtype !== "success" || m.is_error || m.stop_reason === "refusal") throw new Reason("Claude Code couldn't write a plan for that.");
          const text = m.structured_output ? JSON.stringify(m.structured_output) : plain.trim();
          if (!text) throw new Reason("Claude Code couldn't write a plan for that.");
          emit({ type: "text", text });
          return emit({ type: "done", stopReason: "end_turn", elapsedMs: Date.now() - began });
        }
        map.handle(m);
      }
      throw new Error("Claude Code stopped before it finished.");
    } catch (err) {
      if (signal.aborted) return;
      if (until.aborted) return emit({ type: "failed", message: "Reading the project took too long." });
      if (!(err instanceof Reason)) console.error("plan:", err);
      emit({ type: "failed", message: err instanceof Reason ? err.message : "Claude Code couldn't write a plan for that." });
    } finally {
      until.removeEventListener("abort", stop);
      stop();
    }
  }
}

/** A scripted planner for demos and tests. */
export class MockPlanner implements Planning {
  async plan(a: PlanAsk, cwd: string, emit: (e: ChatWire) => void): Promise<void> {
    if (/no plan/.test(a.question)) return emit({ type: "failed", message: "Claude Code couldn't write a plan for that." });
    emit({ type: "phase", phase: "thinking", label: "Thinking" });
    emit({ type: "step", id: "p1", status: "start", icon: "file", label: "Reading a file", detail: "dates.ts", now: "Reading dates.ts" });
    emit({ type: "step", id: "p1", status: "end", icon: "check", label: "Done", past: "Read dates.ts" });
    const again = /<change>/.test(a.question);
    emit({ type: "text", text: JSON.stringify({
      title: "Fix the date bug", steps: ["Find where midnight goes wrong in dates.ts", again ? "Fix it without touching the calendar" : "Fix it there", "Run the date tests"],
      result: "Dates near midnight show the right day", note: again ? "" : `Read in ${basename(cwd)}. The calendar uses the same code`,
    }) });
    emit({ type: "done", stopReason: "end_turn", elapsedMs: 5 });
  }
}
