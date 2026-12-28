// "Chat on my Mac": answers questions from the glasses with the Claude Code that's signed in here,
// so they count toward your Claude plan. It can only answer and search the web: it gets no files,
// no commands, none of your settings or connectors, and nothing is written to disk.
import { mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { query, type Options, type Query, type SDKMessage, type SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import type { Wire } from "./events.ts";
import { TurnMapper } from "./runner.ts";

/** Where chat runs. Claude Code lists it like any session someone opened, but it's no project of the wearer's. */
export const CHAT_FOLDER = "claude-glasses-chat";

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

/** Your plan pays, so a key or another provider set up in the environment must not be used instead. */
const PAID = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"];
export function planEnv(from: NodeJS.ProcessEnv = process.env): NodeJS.ProcessEnv {
  return { ...Object.fromEntries(Object.entries(from).filter(([k]) => !PAID.includes(k))), CLAUDE_CODE_DISABLE_AUTO_MEMORY: "1" };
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
  // Claude Code opens files named with @ and runs /commands in the last thing said. That must never be the question.
  parts.push({ type: "text", text: "(Answer the wearer's question above.)" });
  return parts;
}

type Start = (prompt: AsyncIterable<SDKUserMessage>, options: Options) => Query;

/** One Claude Code process, kept warm so a follow-up starts answering in about half a second. */
class Live {
  readonly key: string;
  /** The questions it has been part of, or was told about. */
  heard: string[] = [];
  idle?: NodeJS.Timeout;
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
    clearTimeout(this.idle);
    this.wake?.();
    try { this.q.close(); } catch { /* already gone */ }
  }
}

/** How many conversations stay warm at once: one a phone, and a spare. */
const WARM = 3;
/** Where Claude Code says it got a key that's billed by use. A plan sign-in isn't a key. */
const KEYED = ["/login managed key", "ANTHROPIC_API_KEY", "apiKeyHelper"];

/** Something the wearer can be told in these words. */
class Reason extends Error {}

export class Chats implements Chatting {
  /** By conversation, least recently used first. */
  private warm = new Map<string, Live>();

  constructor(private opts: { model?: string; idleMs?: number; start?: Start } = {}) {}

  close() {
    for (const l of this.warm.values()) l.close();
    this.warm.clear();
  }

  private drop(chat: string, live: Live) {
    live.close();
    if (this.warm.get(chat) === live) this.warm.delete(chat);
  }

  async ask(a: Ask, emit: (e: ChatWire) => void, signal: AbortSignal): Promise<void> {
    const started = Date.now();
    const done = (stopReason: string) => emit({ type: "done", stopReason, elapsedMs: Date.now() - started });
    emit({ type: "phase", phase: "thinking", label: a.photo ? "Looking" : "Thinking" });
    const key = JSON.stringify([a.web, a.system]);
    let old = a.once ? undefined : this.warm.get(a.chat);
    // Only carry on when it has heard exactly what the phone has. Otherwise start over and tell it.
    const same = old?.heard.length === a.history.length && a.history.every((t, i) => t.q.trim() === old!.heard[i]);
    if (old && (old.busy || old.closed || old.key !== key || !same)) { this.drop(a.chat, old); old = undefined; }

    // One that was left waiting may have died since. If it hasn't said anything yet, a new one can answer.
    for (const reused of old ? [old, undefined] : [undefined]) {
      const live = reused ?? this.start(a, key);
      if (!a.once) {
        this.warm.delete(a.chat);
        this.warm.set(a.chat, live);
        for (const [chat, l] of this.warm) { if (this.warm.size > WARM && !l.busy && l !== live) this.drop(chat, l); }
      }
      clearTimeout(live.idle);
      live.busy = true;
      const stop = () => live.close();
      if (signal.aborted) stop();
      signal.addEventListener("abort", stop, { once: true });
      const said = { text: false };
      try {
        const stopReason = await this.answer(live, a, !reused, said, emit);
        if (stopReason === "refusal") this.drop(a.chat, live);
        else live.heard.push(a.question.trim());
        return done(stopReason);
      } catch (err) {
        this.drop(a.chat, live);
        if (signal.aborted) return;
        if (reused && !said.text && !(err instanceof Reason)) continue;
        if (!(err instanceof Reason)) console.error("chat:", err);
        return emit({ type: "failed", message: err instanceof Reason ? err.message : reason("") });
      } finally {
        signal.removeEventListener("abort", stop);
        live.busy = false;
        if (a.once) live.close();
        else if (!live.closed) (live.idle = setTimeout(() => this.drop(a.chat, live), this.opts.idleMs ?? 15 * 60_000)).unref();
      }
    }
  }

  private start(a: Ask, key: string): Live {
    const cwd = join(tmpdir(), CHAT_FOLDER);
    mkdirSync(cwd, { recursive: true, mode: 0o700 });
    const live = new Live(this.opts.start ?? ((prompt, options) => query({ prompt, options })), key, chatOptions(a, this.opts.model ?? "sonnet", cwd));
    live.heard = a.history.map((t) => t.q.trim());
    return live;
  }

  /** Passes one answer along. Resolves to why it stopped, or throws when there's no whole answer. */
  private async answer(live: Live, a: Ask, fresh: boolean, said: { text: boolean }, emit: (e: ChatWire) => void): Promise<string> {
    const map = new TurnMapper((e) => { if (e.type === "text") said.text = true; emit(e); });
    const refused = () => {
      emit({ type: "text", text: said.text ? "\n\nI can't help with that one." : "I can't help with that one." });
      return "refusal";
    };
    for await (const m of live.say(content(a, fresh))) {
      if (m.type === "system") {
        // The wearer is told this is on their plan and costs nothing more, so it has to be.
        if (m.subtype === "init" && KEYED.includes(m.apiKeySource)) {
          throw new Reason("Claude Code on your computer is signed in with an API account, not a Claude plan.");
        }
        continue;
      }
      if (m.type === "assistant" && m.error) {
        // Declining isn't failing. Asking again somewhere else would only cost money.
        if (m.message.stop_reason === "refusal") return refused();
        throw new Reason(reason(m.error));
      }
      if (m.type === "result") {
        if (m.subtype === "success" && m.stop_reason === "refusal") return refused();
        if (m.subtype !== "success" || m.is_error || !said.text) throw new Reason(reason(""));
        return "end_turn";
      }
      map.handle(m);
    }
    throw new Error("Claude Code stopped before it finished.");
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
