// "Chat on my Mac": answers questions from the glasses with the Claude Code that's signed in here,
// so they count toward your Claude plan. It can only answer and search the web: it gets no files,
// no commands, none of your settings or connectors, and nothing is written to disk. If you turn that on,
// questions about your email go to another one, which can read your Gmail and nothing else (mail.ts).
import { createHash } from "node:crypto";
import { mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { query, type HookCallback, type Options, type Query, type SDKMessage, type SDKUserMessage } from "@anthropic-ai/claude-agent-sdk";
import type { Wire } from "./events.ts";
import { asksMail, findGmail, GMAIL_SIGN_IN, HIDDEN, MAIL_HINT, MAIL_RULES, mailOptions, MailWatch, NoMarks, type Mailbox } from "./mail.ts";
import { TurnMapper } from "./runner.ts";

/** Where chat runs. Claude Code lists it like any session someone opened, but it's no project of the wearer's. */
export const CHAT_FOLDER = "claude-glasses-chat";

/** One exchange. `mail` when the answer came from their email. */
export interface Said { q: string; a: string; mail?: boolean }

export interface Ask {
  /** The conversation, and how many exchanges it already has. */
  chat: string;
  history: Said[];
  question: string;
  system: string;
  context?: string;
  /** A JPEG, as base64. */
  photo?: string;
  web: boolean;
  /** A question on its own, which shouldn't take the conversation's place. */
  once: boolean;
  /** More pictures, each a JPEG as base64. */
  photos?: string[];
  /** The answer as JSON in this shape, all in one piece. */
  schema?: Record<string, unknown>;
  /** Worth thinking about for longer. */
  careful?: boolean;
  /** It went out while they may still go on, and this is what it's known by until `counts` says that they were done. */
  early?: string;
}

/** `failed` means there's no answer from here, so the phone may ask somewhere else. */
export type ChatWire = Wire | { type: "failed"; message: string } | { type: "done"; stopReason: string; elapsedMs: number; mail?: boolean };

export interface Chatting {
  ask(a: Ask, emit: (e: ChatWire) => void, signal: AbortSignal): Promise<void>;
  /** They're about to ask something, so get Claude Code ready. */
  warm(a: Conversation): void;
  /** They were done, so the question that went out early counts. */
  counts(early: string): void;
  close(): void;
}

export type Conversation = Pick<Ask, "chat" | "history" | "system" | "web">;

/** How a question is asked: `box` when it's about their mail, `hint` when it may turn out to be, `sure` when it may still be taken back. */
interface How { box?: Mailbox; hint?: boolean; sure?: Promise<boolean> }

/** Your plan pays, so a key or another provider set up in the environment must not be used instead. */
const PAID = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"];
export function planEnv(from: NodeJS.ProcessEnv = process.env): NodeJS.ProcessEnv {
  return { ...Object.fromEntries(Object.entries(from).filter(([k]) => !PAID.includes(k))), CLAUDE_CODE_DISABLE_AUTO_MEMORY: "1" };
}

export function chatOptions(a: Pick<Ask, "system" | "web" | "schema" | "careful">, model: string, cwd: string): Options {
  const tools = a.web ? ["WebSearch"] : [];
  return {
    cwd, model, tools, allowedTools: tools,
    systemPrompt: a.system,
    effort: a.careful ? "medium" : "low",
    ...(a.schema ? { outputFormat: { type: "json_schema" as const, schema: a.schema } } : {}),
    // Anything that isn't on the list above is refused.
    permissionMode: "dontAsk",
    settingSources: [],
    strictMcpConfig: true,
    persistSession: false,
    includePartialMessages: true,
    env: planEnv(),
  };
}

function folder() {
  const cwd = join(tmpdir(), CHAT_FOLDER);
  mkdirSync(cwd, { recursive: true, mode: 0o700 });
  return cwd;
}

/** What Claude reads for one question. `replay` tells a fresh start what was said before. `dropped` when the last thing it heard doesn't count. */
export function content(a: Ask, replay: boolean, dropped = false) {
  const parts: Array<Record<string, unknown>> = [];
  if (dropped) parts.push({ type: "text", text: "(The wearer took back what came right before this, and saw no answer to it. Go on as if it was never asked, and don't mention it.)" });
  if (replay && a.history.length) {
    parts.push({ type: "text", text: `<earlier>\nThis conversation so far:\n\n${a.history.map((t) => `Wearer: ${t.q}\nYou: ${t.a}`).join("\n\n")}\n</earlier>` });
  }
  if (a.context) parts.push({ type: "text", text: `<context>\n${a.context}\n</context>` });
  for (const data of [...(a.photo ? [a.photo] : []), ...(a.photos ?? [])]) parts.push({ type: "image", source: { type: "base64", media_type: "image/jpeg", data } });
  parts.push({ type: "text", text: a.question });
  // Claude Code opens files named with @ and runs /commands in the last thing said. That must never be the question.
  parts.push({ type: "text", text: a.schema ? "(Do what's asked above.)" : "(Answer the wearer's question above.)" });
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
  /** It was told to stop what it's answering. */
  stopping = false;
  /** Resolves once it's done with the question it has now. */
  free: Promise<void> = Promise.resolve();
  private done = () => {};
  /** The last question ended the way Claude Code ends one, so it can take another. */
  whole = true;
  /** It was stopped halfway through its last question, which isn't part of the conversation. */
  dropped = false;
  /** It has been asked something, so it knows what was said before that. */
  asked = false;
  /** Resolves once the question it has now counts, or is taken back. */
  sure?: Promise<boolean>;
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

  begin() {
    clearTimeout(this.idle);
    this.busy = true;
    this.whole = false;
    this.free = new Promise((r) => { this.done = r; });
  }

  end() {
    this.busy = this.stopping = false;
    this.done();
  }

  /** Stops what it's answering but stays, so the next question doesn't have to wait for a new one. */
  stop() {
    if (this.stopping || this.closed) return;
    this.stopping = true;
    const late = setTimeout(() => this.close(), STOPS_WITHIN);
    void this.free.then(() => clearTimeout(late));
    try { this.q.interrupt().catch(() => this.close()); } catch { this.close(); }
  }

  async *say(parts: unknown): AsyncGenerator<SDKMessage> {
    this.waiting.push({ type: "user", parent_tool_use_id: null, message: { role: "user", content: parts } } as SDKUserMessage);
    this.wake?.();
    for (;;) {
      const { value, done } = await this.q.next();
      if (done) return;
      if (value.type === "result") this.whole = true;
      yield value;
      if (value.type === "result") return;
    }
  }

  /** How one of its connectors is doing. */
  async connector(name: string) {
    return (await this.q.mcpServerStatus()).find((s) => s.name === name)?.status;
  }

  close() {
    if (this.closed) return;
    this.closed = true;
    clearTimeout(this.idle);
    this.wake?.();
    try { this.q.close(); } catch { /* already gone */ }
    // Nobody has to wait for it any more.
    this.done();
  }
}

/** How many conversations stay warm at once: one a phone, and a spare. */
const WARM = 3;
/** How long Claude Code gets to stop, in milliseconds. After that a new one is quicker. */
const STOPS_WITHIN = 1500;
/** How long a web search waits to hear that its question counts, in milliseconds. The phone hangs up on one that doesn't. */
const SURE_WITHIN = 4000;
/** Where Claude Code says it got a key that's billed by use. A plan sign-in isn't a key. */
export const KEYED = ["/login managed key", "ANTHROPIC_API_KEY", "apiKeyHelper"];

const keyOf = (a: Pick<Ask, "web" | "system">) => JSON.stringify([a.web, a.system]);

/** Something the wearer can be told in these words. */
export class Reason extends Error {}
/** The connector didn't let Claude Code in. */
class NoMail extends Error {}

const digest = (t: Said) => createHash("sha256").update(`${t.q.trim()}\0${t.a.trim()}`).digest("base64");

export class Chats implements Chatting {
  /** By conversation, least recently used first. */
  private kept = new Map<string, Live>();
  /** Which exchanges came from their mail, so the one that searches the web is never told what they said. */
  private mailed = new Set<string>();
  private box?: Promise<Mailbox | string>;
  /** The questions that may still be taken back. */
  private early = new Map<string, () => void>();
  /** The ones that counted before they got here. The phone sends both at almost the same time. */
  private counted = new Set<string>();

  /** `mail` lets it read Gmail. */
  constructor(private opts: { model?: string; idleMs?: number; start?: Start; mail?: boolean } = {}) {
    if (opts.mail) void this.gmail();
  }

  /** The Gmail connector. Finding it takes a few seconds, so that's done before the first question about mail. */
  gmail(): Promise<Mailbox | string> {
    const look = this.box ??= findGmail(this.starter, chatOptions({ system: "Wait.", web: false }, this.model, folder()));
    // What didn't work is looked up again the next time.
    const again = () => { if (this.box === look) this.box = undefined; };
    look.then((b) => { if (typeof b === "string") again(); }, again);
    return look;
  }

  private get starter(): Start { return this.opts.start ?? ((prompt, options) => query({ prompt, options })); }
  private get model() { return this.opts.model ?? "sonnet"; }

  /**
   * The conversation as the one without mail may know it. That's also so when mail is off here: another computer may have read it.
   * `hint` when it can pass the question on.
   */
  private apart<T extends Conversation>(a: T, hint: boolean): T {
    return { ...a, system: hint ? a.system + MAIL_HINT : a.system, history: a.history.map((t) => (t.mail || this.mailed.has(digest(t)) ? { q: t.q, a: HIDDEN } : t)) };
  }

  close() {
    for (const l of this.kept.values()) l.close();
    this.kept.clear();
  }

  private drop(chat: string, live: Live) {
    live.close();
    if (this.kept.get(chat) === live) this.kept.delete(chat);
  }

  /** The one that's waiting for this conversation, if it has heard exactly what the phone has. */
  private waiting(a: Conversation): Live | undefined {
    const old = this.kept.get(a.chat);
    // The phone hasn't got the last one any more: they took it back, or its answer never arrived.
    if (old && !old.busy && old.heard.length === a.history.length + 1) { old.heard.pop(); old.dropped = true; }
    const same = old?.heard.length === a.history.length && a.history.every((t, i) => t.q.trim() === old!.heard[i]);
    if (old && !old.busy && !old.closed && old.key === keyOf(a) && same) return old;
    // Otherwise start over and tell it.
    if (old) this.drop(a.chat, old);
    return undefined;
  }

  private keep(chat: string, live: Live) {
    this.kept.delete(chat);
    this.kept.set(chat, live);
    for (const [c, l] of this.kept) { if (this.kept.size > WARM && !l.busy && l !== live) this.drop(c, l); }
  }

  private rest(chat: string, live: Live) {
    clearTimeout(live.idle);
    (live.idle = setTimeout(() => this.drop(chat, live), this.opts.idleMs ?? 15 * 60_000)).unref();
  }

  warm(c: Conversation) {
    if (this.kept.get(c.chat)?.busy) return;
    const a = this.apart(c, !!this.opts.mail);
    const live = this.waiting(a) ?? this.start(a, keyOf(a));
    this.keep(a.chat, live);
    this.rest(a.chat, live);
  }

  counts(early: string) {
    const waiting = this.early.get(early);
    if (waiting) return waiting();
    this.counted.add(early);
    for (const e of this.counted) { if (this.counted.size > 50) this.counted.delete(e); }
  }

  /** Whether a question that went out early counts. */
  private sure(early: string, signal: AbortSignal): Promise<boolean> {
    if (this.counted.delete(early)) return Promise.resolve(true);
    return new Promise((r) => {
      const end = (yes: boolean) => { clearTimeout(late); this.early.delete(early); r(yes); };
      const late = setTimeout(() => end(true), SURE_WITHIN).unref();
      this.early.set(early, () => end(true));
      if (signal.aborted) end(false);
      signal.addEventListener("abort", () => end(false), { once: true });
    });
  }

  async ask(a: Ask, emit: (e: ChatWire) => void, signal: AbortSignal): Promise<void> {
    const started = Date.now();
    const sure = a.early ? this.sure(a.early, signal) : undefined;
    emit({ type: "phase", phase: "thinking", label: a.photo ? "Looking" : "Thinking" });
    // All the wearer gets to see of this answer. The phone sends it back with the next question.
    let text = "", gap = "";
    const tell = (e: ChatWire) => {
      if (e.type === "text") { e = { ...e, text: gap + e.text }; gap = ""; text += e.text; }
      emit(e);
    };
    const hint = !!this.opts.mail && !a.once && !a.schema;
    let end = hint && asksMail(a.question) ? "mail" : await this.turn(this.apart(a, hint), tell, signal, { hint, sure });
    let mail = false;
    if (end === "mail") {
      if (text) gap = "\n\n";
      ({ end, mail } = await this.readMail(a, tell, signal));
    }
    if (mail) this.mailed.add(digest({ q: a.question, a: text }));
    for (const d of this.mailed) { if (this.mailed.size > 500) this.mailed.delete(d); }
    if (end) emit({ type: "done", stopReason: end, elapsedMs: Date.now() - started, ...(mail ? { mail: true } : {}) });
  }

  /** Answers from their Gmail, and only from that. `mail` when it did, and not when it only said that it can't. */
  private async readMail(a: Ask, emit: (e: ChatWire) => void, signal: AbortSignal): Promise<{ end?: string; mail: boolean }> {
    emit({ type: "phase", phase: "searching", label: "Opening your email" });
    const instead = (text: string) => { emit({ type: "text", text }); return { end: "end_turn", mail: false }; };
    const box = await this.gmail().catch((err) => { console.error("mail:", err); return GMAIL_SIGN_IN; });
    if (signal.aborted) return { mail: false };
    if (typeof box === "string") return instead(box);
    const marks = new NoMarks();
    const only = (e: ChatWire) => {
      // Suggestions for what to say next would be an email's words, a press away from being said.
      if (e.type === "next") return;
      if (e.type !== "text") return emit(e);
      const text = marks.take(e.text);
      if (text) emit({ type: "text", text });
    };
    try {
      return { end: await this.turn({ ...a, chat: `${a.chat} mail`, system: a.system + MAIL_RULES, web: false }, only, signal, { box }), mail: true };
    } catch (err) {
      if (!(err instanceof NoMail)) throw err;
      this.box = undefined;
      return instead(GMAIL_SIGN_IN);
    }
  }

  /** One question to one Claude Code. Resolves to why it stopped, or to nothing when there's no answer and that has been said. */
  private async turn(a: Ask, emit: (e: ChatWire) => void, signal: AbortSignal, how: How): Promise<string | undefined> {
    // They went on after a pause. This can get here before the phone has hung up on the question it takes the place of.
    for (;;) {
      const held = a.once ? undefined : this.kept.get(a.chat);
      if (!held?.busy || held.closed) break;
      held.stop();
      await held.free;
    }
    const old = a.once ? undefined : this.waiting(a);

    // One that was left waiting may have died since. If it hasn't said anything yet, a new one can answer.
    for (const reused of old ? [old, undefined] : [undefined]) {
      if (signal.aborted) return undefined;
      const live = reused ?? this.start(a, keyOf(a), how.box);
      if (!a.once) this.keep(a.chat, live);
      const fresh = !live.asked;
      live.asked = true;
      live.sure = how.sure;
      live.begin();
      const stop = () => { if (a.once || how.box) live.close(); else live.stop(); };
      const tell = (e: ChatWire) => { if (!signal.aborted && !live.stopping) emit(e); };
      signal.addEventListener("abort", stop, { once: true });
      const said = { text: false };
      try {
        const stopReason = await this.answer(live, a, fresh, said, tell, how);
        if (stopReason === "refusal") this.drop(a.chat, live);
        else {
          live.heard.push(a.question.trim());
          live.dropped = false;
        }
        return stopReason;
      } catch (err) {
        const stopped = signal.aborted || live.stopping;
        if (stopped && live.whole && !live.closed) {
          // It may have stopped before it read what was said earlier, so it's told that again.
          if (fresh) live.asked = false;
          live.dropped = true;
          return undefined;
        }
        this.drop(a.chat, live);
        if (stopped) return undefined;
        if (reused && !said.text && !(err instanceof Reason)) continue;
        if (err instanceof NoMail) throw err;
        if (!(err instanceof Reason)) console.error("chat:", err);
        emit({ type: "failed", message: err instanceof Reason ? err.message : reason("") });
        return undefined;
      } finally {
        signal.removeEventListener("abort", stop);
        live.end();
        if (a.once) live.close();
        else if (!live.closed) this.rest(a.chat, live);
      }
    }
    return undefined;
  }

  private start(a: Conversation, key: string, box?: Mailbox): Live {
    const options = chatOptions(a, this.model, folder());
    // What they may not have finished saying isn't searched for yet. Claude can think about it meanwhile, and that's most of the wait.
    const hold: HookCallback = async () => (await live.sure) === false
      ? { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: "The wearer took the question back." } } : {};
    if (a.web) options.hooks = { PreToolUse: [{ matcher: "WebSearch", hooks: [hold] }] };
    const live: Live = new Live(this.starter, key, box ? mailOptions(options, box) : options);
    live.heard = a.history.map((t) => t.q.trim());
    return live;
  }

  /** Passes one answer along. Resolves to why it stopped, or throws when there's no whole answer. */
  private async answer(live: Live, a: Ask, fresh: boolean, said: { text: boolean }, emit: (e: ChatWire) => void, how: How): Promise<string> {
    // What's said on the way to an answer in a set shape isn't part of it.
    let plain = "";
    // It may turn out to be a question about their mail. The mark that says so is never shown.
    const watch = how.hint ? new MailWatch() : undefined;
    let writing = false;
    const say = (text: string) => {
      if (!text) return;
      said.text = true;
      if (watch && !writing) emit({ type: "phase", phase: "writing", label: "Writing" });
      writing = true;
      emit({ type: "text", text });
    };
    const map = new TurnMapper((e) => {
      if (e.type === "text" && a.schema) { plain += e.text; return; }
      if (e.type === "text") return say(watch ? watch.take(e.text) : e.text);
      if (e.type === "phase") {
        // That waits until there's something to show.
        if (watch && e.phase === "writing") return;
        writing = false;
      }
      emit(e);
    });
    const refused = () => {
      emit({ type: "text", text: said.text ? "\n\nI can't help with that one." : "I can't help with that one." });
      return "refusal";
    };
    let connecting = false;
    for await (const m of live.say(content(a, fresh, live.dropped))) {
      if (m.type === "system") {
        // The wearer is told this is on their plan and costs nothing more, so it has to be.
        if (m.subtype === "init" && KEYED.includes(m.apiKeySource)) {
          throw new Reason("Claude Code on your computer is signed in with an API account, not a Claude plan.");
        }
        if (m.subtype === "init" && how.box) {
          const status = m.mcp_servers?.find((s) => s.name === how.box!.name)?.status ?? "";
          if (!["connected", "pending"].includes(status)) throw new NoMail();
          connecting = status === "pending";
        }
        continue;
      }
      // Without its connector Claude could only guess, so look again before it says something.
      if (connecting && (m.type !== "stream_event" || m.event.type === "content_block_start")) {
        const status = await live.connector(how.box!.name).catch(() => undefined);
        if (status && !["connected", "pending"].includes(status)) throw new NoMail();
        connecting = status === "pending";
      }
      if (m.type === "assistant" && m.error) {
        // Declining isn't failing. Asking again somewhere else would only cost money.
        if (m.message.stop_reason === "refusal") return refused();
        throw new Reason(reason(m.error));
      }
      if (m.type === "result") {
        if (m.subtype === "success" && m.stop_reason === "refusal") return refused();
        if (a.schema && m.subtype === "success" && !m.is_error) {
          const text = m.structured_output ? JSON.stringify(m.structured_output) : plain.trim();
          if (text) { said.text = true; emit({ type: "text", text }); }
        }
        if (watch?.found && m.subtype === "success" && !m.is_error) return "mail";
        if (watch) say(watch.rest());
        if (m.subtype !== "success" || m.is_error || !said.text) throw new Reason(reason(""));
        return "end_turn";
      }
      map.handle(m);
    }
    throw new Error("Claude Code stopped before it finished.");
  }
}

export function reason(error: string): string {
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

/** The smallest thing in this shape that has the words in it. */
function sample(schema: Record<string, any>, said: string): unknown {
  switch (schema.type) {
    case "object": return Object.fromEntries(Object.entries(schema.properties ?? {}).map(([k, v]) => [k, sample(v as Record<string, any>, said)]));
    case "array": return schema.items?.type === "string" ? [`From your Mac: ${said.replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim().slice(0, 400)}`] : [];
    case "boolean": return false;
    default: return "From your Mac";
  }
}

/** A scripted chat for demos and tests. It says what it was given, so tests can see it. */
export class MockChats implements Chatting {
  close() {}
  warm() {}
  private early = new Map<string, () => void>();
  private counted = new Set<string>();
  counts(early: string) { this.counted.add(early); this.early.get(early)?.(); }
  async ask(a: Ask, emit: (e: ChatWire) => void, signal?: AbortSignal): Promise<void> {
    // One that would need a search waits until it counts.
    if (a.early && !this.counted.has(a.early) && /search for/.test(a.question)) {
      await new Promise<void>((r) => { this.early.set(a.early!, r); signal?.addEventListener("abort", () => r(), { once: true }); });
      this.early.delete(a.early);
    }
    if (/no answer/.test(a.question)) return emit({ type: "failed", message: reason("rate_limit") });
    emit({ type: "phase", phase: "writing", label: "Writing" });
    if (a.schema) {
      emit({ type: "text", text: JSON.stringify(sample(a.schema, a.question)) });
      return emit({ type: "done", stopReason: "end_turn", elapsedMs: 5 });
    }
    const text = `From your Mac: ${a.question}. Heard ${a.history.length} before${a.photo ? ", with a photo" : ""}${a.context ? `, knowing ${a.context}` : ""}.`;
    for (const w of text.split(/(?<= )/)) emit({ type: "text", text: w });
    if (/cut off/.test(a.question)) return;
    emit({ type: "done", stopReason: "end_turn", elapsedMs: 5, ...(asksMail(a.question) ? { mail: true } : {}) });
  }
}
