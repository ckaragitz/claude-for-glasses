// "Chat on my Mac": answers questions from the glasses with the Claude Code that's signed in here,
// so they count toward your Claude plan. It can only answer and search the web: it gets no files,
// no commands, none of your settings or connectors, and nothing is written to disk.
import { mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { query, type Options, type Query, type SDKMessage, type SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import type { Wire } from "./events.ts";
import { TurnMapper } from "./runner.ts";

export interface Ask {
  /** The conversation, and how many exchanges it already has. */
  chat: string;
  history: Array<{ q: string; a: string }>;
  question: string;
  system: string;
  context?: string;
  /** A JPEG, as base64. */
  photo?: string;
  web: boolean;
  /** A question on its own, which shouldn't take the conversation's place. */
  once: boolean;
}

/** `failed` means there's no answer from here, so the phone may ask somewhere else. */
export type ChatWire = Wire | { type: "failed"; message: string };

export interface Chatting {
  ask(a: Ask, emit: (e: ChatWire) => void, signal: AbortSignal): Promise<void>;
  close(): void;
}

/** Your plan pays, so a key lying around in the environment must not be used instead. */
export function planEnv(from: NodeJS.ProcessEnv = process.env): NodeJS.ProcessEnv {
  const { ANTHROPIC_API_KEY: _, ANTHROPIC_AUTH_TOKEN: __, ...env } = from;
  return { ...env, CLAUDE_CODE_DISABLE_AUTO_MEMORY: "1" };
}

export function chatOptions(a: Pick<Ask, "system" | "web">, model: string, cwd: string): Options {
  const tools = a.web ? ["WebSearch"] : [];
  return {
    cwd, model, tools, allowedTools: tools,
    systemPrompt: a.system,
    effort: "low",
    // Anything that isn't on the list above is refused.
    permissionMode: "dontAsk",
    settingSources: [],
    strictMcpConfig: true,
    persistSession: false,
    includePartialMessages: true,
    env: planEnv(),
  };
}

/** What Claude reads for one question. `replay` tells a fresh start what was said before. */
export function content(a: Ask, replay: boolean) {
  const parts: Array<Record<string, unknown>> = [];
  if (replay && a.history.length) {
    parts.push({ type: "text", text: `<earlier>\nThis conversation so far:\n\n${a.history.map((t) => `Wearer: ${t.q}\nYou: ${t.a}`).join("\n\n")}\n</earlier>` });
  }
  if (a.context) parts.push({ type: "text", text: `<context>\n${a.context}\n</context>` });
  if (a.photo) parts.push({ type: "image", source: { type: "base64", media_type: "image/jpeg", data: a.photo } });
  parts.push({ type: "text", text: a.question });
  return parts;
}

type Start = (prompt: AsyncIterable<SDKUserMessage>, options: Options) => Query;

/** One Claude Code process, kept warm so a follow-up starts answering in about half a second. */
class Live {
  readonly key: string;
  turns = 0;
  busy = false;
  closed = false;
  private waiting: SDKUserMessage[] = [];
  private wake?: () => void;
  private q: Query;

  constructor(start: Start, key: string, options: Options) {
    this.key = key;
    this.q = start(this.input(), options);
  }

  private async *input(): AsyncGenerator<SDKUserMessage> {
    while (!this.closed) {
      const next = this.waiting.shift();
      if (next) yield next;
      else await new Promise<void>((r) => { this.wake = r; });
    }
  }

  async *say(parts: unknown): AsyncGenerator<SDKMessage> {
    this.waiting.push({ type: "user", parent_tool_use_id: null, message: { role: "user", content: parts } } as SDKUserMessage);
    this.wake?.();
    for (;;) {
      const { value, done } = await this.q.next();
      if (done) return;
      yield value;
      if (value.type === "result") return;
    }
  }

  close() {
    if (this.closed) return;
    this.closed = true;
    this.wake?.();
    try { this.q.close(); } catch { /* already gone */ }
  }
}

export class Chats implements Chatting {
  private live?: Live;
  private idle?: NodeJS.Timeout;

  constructor(private opts: { model?: string; idleMs?: number; start?: Start } = {}) {}

  close() {
    clearTimeout(this.idle);
    this.live?.close();
    this.live = undefined;
  }

  async ask(a: Ask, emit: (e: ChatWire) => void, signal: AbortSignal): Promise<void> {
    const started = Date.now();
    emit({ type: "phase", phase: "thinking", label: a.photo ? "Looking" : "Thinking" });
    const key = JSON.stringify([a.chat, a.web, a.system]);
    let live = a.once ? undefined : this.live;
    // Only carry on when it has heard exactly what the phone has. Otherwise start over and tell it.
    const fits = live && !live.busy && !live.closed && live.key === key && live.turns === a.history.length;
    if (!live || !fits) {
      if (!a.once) this.close();
      const cwd = join(tmpdir(), "claude-glasses-chat");
      mkdirSync(cwd, { recursive: true, mode: 0o700 });
      live = new Live(this.opts.start ?? ((prompt, options) => query({ prompt, options })), key, chatOptions(a, this.opts.model ?? "sonnet", cwd));
      live.turns = a.history.length;
      if (!a.once) this.live = live;
    }
    clearTimeout(this.idle);
    live.busy = true;
    const mine = live;
    const stop = () => mine.close();
    if (signal.aborted) stop();
    signal.addEventListener("abort", stop, { once: true });

    let wrote = false;
    let ended = false;
    const map = new TurnMapper((e) => { if (e.type === "text") wrote = true; emit(e); });
    try {
      for await (const m of live.say(content(a, !fits))) {
        if (m.type === "system") continue; // "Starting Claude Code" means nothing here
        // A limit, a missing sign-in or a refused request comes as an assistant message with an error on it.
        if (m.type === "assistant" && m.error) throw new Error(reason(m.error));
        if (m.type === "result") {
          ended = true;
          if (m.subtype !== "success" || m.is_error) throw new Error(reason(""));
          if (m.stop_reason === "refusal") {
            emit({ type: "text", text: wrote ? "\n\nI can't help with that one." : "I can't help with that one." });
            mine.close();
            return emit({ type: "done", stopReason: "refusal", elapsedMs: Date.now() - started });
          }
          if (!wrote) throw new Error(reason(""));
          break;
        }
        map.handle(m);
      }
      if (!ended) throw new Error("Claude Code stopped before it finished.");
      mine.turns += 1;
      mine.busy = false;
      emit({ type: "done", stopReason: "end_turn", elapsedMs: Date.now() - started });
    } catch (err) {
      mine.close();
      if (!signal.aborted) emit({ type: "failed", message: err instanceof Error ? err.message : reason("") });
    } finally {
      signal.removeEventListener("abort", stop);
      if (a.once) mine.close();
      else if (this.live === mine) {
        if (mine.closed) this.live = undefined;
        else (this.idle = setTimeout(() => this.close(), this.opts.idleMs ?? 15 * 60_000)).unref();
      }
    }
  }
}

function reason(error: string): string {
  switch (error) {
    case "authentication_failed":
    case "oauth_org_not_allowed": return "Claude Code isn't signed in on your computer. Run `claude` there and sign in.";
    case "billing_error":
    case "rate_limit": return "You've reached your Claude plan's limit for now.";
    case "overloaded":
    case "server_error": return "Claude is busy right now.";
    default: return "Claude Code couldn't answer that.";
  }
}

/** A scripted chat for demos and tests. It says what it was given, so tests can see it. */
export class MockChats implements Chatting {
  close() {}
  async ask(a: Ask, emit: (e: ChatWire) => void): Promise<void> {
    if (/no answer/.test(a.question)) return emit({ type: "failed", message: reason("rate_limit") });
    emit({ type: "phase", phase: "writing", label: "Writing" });
    const text = `From your Mac: ${a.question}. Heard ${a.history.length} before${a.photo ? ", with a photo" : ""}${a.context ? `, knowing ${a.context}` : ""}.`;
    for (const w of text.split(/(?<= )/)) emit({ type: "text", text: w });
    if (/cut off/.test(a.question)) return;
    emit({ type: "done", stopReason: "end_turn", elapsedMs: 5 });
  }
}
