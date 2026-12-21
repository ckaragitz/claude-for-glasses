import Anthropic from "@anthropic-ai/sdk";
import { anthropic, config } from "./config.ts";
import { domainOf, type HudSink } from "./hud.ts";

/**
 * The system prompt is frozen (no timestamps, no per-user data) so the prompt
 * cache prefix stays stable across turns.
 */
export const GLASSES_SYSTEM_PROMPT = `You are Claude, speaking through Meta Ray-Ban Display smart glasses.
The wearer reads your words on a small heads-up display in the corner of their vision while going about their day, and they usually ask by voice.

How to answer:
- Lead with the answer in the first sentence. Most replies are 1-3 short sentences (under about 60 words).
- Write plain, short sentences. The display renders light Markdown: use **bold** for the one key fact, "-" bullets when a list truly helps (at most 4), and fenced code blocks only for code or commands. No headings or tables.
- Prefer concrete numbers, names, and times over hedging. If you are unsure, say so briefly.
- Speech-to-text can mishear words; infer the likely meaning instead of asking unless the request is truly ambiguous.
- Search the web when the question depends on current information (news, weather, scores, prices, hours, schedules).
- If the wearer asks for something long (a story, a plan, a detailed explanation), go ahead, but keep paragraphs short.`;

type Conversation = { messages: Anthropic.Beta.BetaMessageParam[]; updatedAt: number };

/** In-memory conversations, keyed by an id the client chooses. */
const conversations = new Map<string, Conversation>();
const MAX_CONVERSATIONS = 200;
const CONVERSATION_TTL_MS = 6 * 60 * 60 * 1000;

export function resetConversation(id: string): void {
  conversations.delete(id);
}

function conversationFor(id: string): Conversation {
  const now = Date.now();
  for (const [key, c] of conversations) {
    if (now - c.updatedAt > CONVERSATION_TTL_MS) conversations.delete(key);
  }
  let c = conversations.get(id);
  if (!c) {
    if (conversations.size >= MAX_CONVERSATIONS) {
      const oldest = [...conversations.entries()].sort((a, b) => a[1].updatedAt - b[1].updatedAt)[0];
      if (oldest) conversations.delete(oldest[0]);
    }
    c = { messages: [], updatedAt: now };
    conversations.set(id, c);
  }
  return c;
}

/**
 * Stream one chat turn from the Claude Messages API and translate it into HUD
 * events. Handles server-tool `pause_turn` continuations, refusals and the
 * server-side refusal fallback.
 */
export async function runChatTurn(
  conversationId: string,
  userText: string,
  emit: HudSink,
  signal: AbortSignal,
): Promise<void> {
  const started = Date.now();
  const convo = conversationFor(conversationId);
  // Work on a copy; commit to history only if the turn completes.
  const messages: Anthropic.Beta.BetaMessageParam[] = [
    ...convo.messages,
    { role: "user", content: userText },
  ];

  const tools: Anthropic.Beta.BetaToolUnion[] = config.webSearch
    ? [{ type: "web_search_20260318", name: "web_search", max_uses: 3 }]
    : [];

  emit({ type: "phase", phase: "thinking", label: "Thinking" });

  let inputTokens = 0;
  let outputTokens = 0;
  let stopReason = "end_turn";

  // A server tool (web search) can return `pause_turn`; resend to let it continue.
  for (let continuation = 0; continuation < 4; continuation++) {
    const stream = anthropic().beta.messages.stream(
      {
        model: config.model,
        max_tokens: 64000,
        betas: ["server-side-fallback-2026-07-01"],
        fallbacks: "default",
        // Opus 5.5 always thinks; ask for readable summaries so the HUD can show them.
        thinking: { type: "adaptive", display: "summarized" },
        output_config: { effort: config.chatEffort },
        cache_control: { type: "ephemeral" },
        system: GLASSES_SYSTEM_PROMPT,
        tools,
        messages,
      },
      { signal },
    );

    const toolInputs = new Map<number, { id: string; name: string; json: string }>();
    let wrote = false;

    for await (const event of stream) {
      switch (event.type) {
        case "content_block_start": {
          const block = event.content_block;
          if (block.type === "thinking") {
            emit({ type: "phase", phase: "thinking", label: "Thinking" });
          } else if (block.type === "server_tool_use") {
            toolInputs.set(event.index, { id: block.id, name: block.name, json: "" });
            emit({ type: "phase", phase: "searching", label: "Searching the web" });
          } else if (block.type === "web_search_tool_result") {
            const content = block.content;
            if (Array.isArray(content)) {
              emit({
                type: "step",
                id: block.tool_use_id,
                status: "end",
                icon: "search",
                label: `Found ${content.length} results`,
              });
              const seen = new Set<string>();
              const items = content
                .map((r) => ({ title: r.title, url: r.url, domain: domainOf(r.url) ?? r.url }))
                .filter((r) => !seen.has(r.domain) && seen.add(r.domain))
                .slice(0, 4);
              if (items.length) emit({ type: "sources", items });
            } else {
              emit({
                type: "step",
                id: block.tool_use_id,
                status: "error",
                icon: "search",
                label: "Search failed",
                detail: content.error_code,
              });
            }
          } else if (block.type === "text") {
            if (!wrote) emit({ type: "phase", phase: "writing", label: "Answering" });
            wrote = true;
          } else if (block.type === "fallback") {
            emit({ type: "note", text: `Answered by ${block.to.model}` });
          }
          break;
        }
        case "content_block_delta": {
          const d = event.delta;
          if (d.type === "thinking_delta") {
            if (d.thinking) emit({ type: "thinking", delta: d.thinking });
          } else if (d.type === "text_delta") {
            emit({ type: "text", delta: d.text });
          } else if (d.type === "input_json_delta") {
            const t = toolInputs.get(event.index);
            if (t) t.json += d.partial_json;
          }
          break;
        }
        case "content_block_stop": {
          const t = toolInputs.get(event.index);
          if (t) {
            let query: string | undefined;
            try {
              const parsed = JSON.parse(t.json || "{}") as { query?: unknown };
              if (typeof parsed.query === "string") query = parsed.query;
            } catch {
              // Tolerate a partial input; the label still works without the query.
            }
            emit({
              type: "step",
              id: t.id,
              status: "start",
              icon: "search",
              label: "Searching the web",
              detail: query,
            });
            toolInputs.delete(event.index);
          }
          break;
        }
      }
    }

    const message = await stream.finalMessage();
    inputTokens += message.usage.input_tokens + (message.usage.cache_read_input_tokens ?? 0);
    outputTokens += message.usage.output_tokens;
    stopReason = message.stop_reason ?? "end_turn";
    // Append the full content (thinking, tool and fallback blocks included).
    messages.push({ role: "assistant", content: message.content });

    if (message.stop_reason === "refusal") {
      emit({
        type: "text",
        delta: "\n\nI can't help with that one.",
      });
      break;
    }
    if (message.stop_reason !== "pause_turn") break;
  }

  convo.messages = messages;
  convo.updatedAt = Date.now();
  emit({ type: "phase", phase: "done", label: "Done" });
  emit({
    type: "done",
    stopReason,
    usage: { inputTokens, outputTokens },
    elapsedMs: Date.now() - started,
  });
}
