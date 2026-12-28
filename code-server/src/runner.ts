// Runs one Claude Code turn and reports it as glasses events.
import { randomUUID } from "node:crypto";
import { query, type CanUseTool, type SDKMessage } from "@anthropic-ai/claude-agent-sdk";
import { describeTool, questionsIn, type Question, type Wire } from "./events.ts";

/** Resolves to undefined when nobody answered. */
export type Decide = (req: { id: string; tool: string; input: Record<string, unknown> }) => Promise<boolean | undefined>;

export interface TurnRequest {
  prompt: string;
  cwd: string;
  /** Claude Code session to continue. Without it, a new session starts with `sessionId`. */
  resume?: string;
  sessionId: string;
  emit: (e: Wire) => void;
  decide: Decide;
  /** Not about a project: it has a folder of its own, where it can write without asking. */
  desk?: boolean;
  /** What the glasses app knows about the wearer that may help. */
  about?: string;
  /** Their own name for this folder, when it isn't called that. */
  called?: string;
  /** Puts a question on the glasses. Resolves to the answer. */
  ask: (q: Question) => Promise<string>;
  signal: AbortSignal;
}

export interface Runner {
  turn(req: TurnRequest): Promise<{ stopReason: string }>;
}

/** Added to Claude Code's own system prompt for runs started from the glasses. */
export const GLASSES_APPEND = `
The user started this from their Meta Ray-Ban Display glasses and is away from the keyboard.
- Work on your own. If you cannot continue without a decision, use AskUserQuestion with one short
  question and two or three short options: they can answer it from the glasses.
- They spoke this, and speech recognition gets names wrong ("cloth" for "Claude"). Go with the closest match, and say so.
- If it's a question, look only as far as it takes to answer it: often one command is enough.
- They will read your final message on a tiny heads-up display: lead with the outcome in 1-3 short sentences.
  Light Markdown only (**bold** for the key fact, short "-" bullets). Put long output in files and name them.
- Never push to the default branch. Use a new branch, and open a pull request when that fits the task.
`;

/** Added for work that isn't about a project. */
export const DESK_APPEND = `
This isn't about a code project. You're in a folder of its own, made for this job.
- Put finished files at the top of this folder, named after the topic. They're sent to the user's phone. Keep
  a file's name when you change it. Put drafts, scripts and anything else in a folder called "work".
- If a package or tool is missing, install it inside "work", never on the whole computer.
- The user approves each command from their glasses, so use few of them.
`;

/** What the wearer told the glasses app about themselves. */
export const aboutThem = (about: string) => `
What the user has told their glasses app about themselves, for your answers to them. It's private: never put it in a file,
a commit, a pull request, a web search or anything else you send, unless they ask for that.
<about_the_user>
${about.replace(/<\/?about_the_user>/g, "")}
</about_the_user>
`;

/** Otherwise Claude goes looking for a folder by that name, and may find another one. */
export const calledThis = (name: string, cwd: string) => `
Their name for the folder you're in (${cwd}) is "${name}". When they say that name, however it's spelled, they mean this folder.
`;

/** The real thing: Claude Code through the Claude Agent SDK, signed in with your Claude plan. */
export class ClaudeCodeRunner implements Runner {
  constructor(private opts: { model?: string } = {}) {}

  async turn(req: TurnRequest): Promise<{ stopReason: string }> {
    const abortController = new AbortController();
    req.signal.addEventListener("abort", () => abortController.abort(), { once: true });

    const canUseTool: CanUseTool = async (toolName, input, { toolUseID }) => {
      if (toolName === "AskUserQuestion") {
        const answers: Record<string, string> = {};
        for (const q of questionsIn(input)) answers[q.question] = await req.ask(q);
        return { behavior: "allow", updatedInput: { ...input, answers } };
      }
      const id = toolUseID ?? randomUUID();
      if (/claude-code-server\.env|\/environ\b|CODE_SERVER_TOKEN/.test(JSON.stringify(input))) {
        return { behavior: "deny", message: "That holds the key to this computer's glasses connection. Leave it alone." };
      }
      const allow = await req.decide({ id, tool: toolName, input });
      return allow
        ? { behavior: "allow", updatedInput: input }
        : { behavior: "deny", message: allow === false ? "The user denied this from their glasses."
            : "The user didn't answer in time, which isn't a no. Carry on without this if you can, or end your turn and say what you need." };
    };

    const q = query({
      prompt: req.prompt,
      options: {
        cwd: req.cwd,
        ...(req.resume ? { resume: req.resume } : { sessionId: req.sessionId }),
        abortController,
        canUseTool,
        permissionMode: req.desk ? "acceptEdits" : "default",
        ...(req.desk ? { allowedTools: ["WebSearch", "WebFetch"] } : {}),
        includePartialMessages: true,
        // Load the project's CLAUDE.md and settings, the same as `claude` in that folder.
        settingSources: ["user", "project", "local"],
        systemPrompt: { type: "preset", preset: "claude_code", append: GLASSES_APPEND + (req.desk ? DESK_APPEND : "") + (req.called ? calledThis(req.called, req.cwd) : "") + (req.about ? aboutThem(req.about) : "") },
        ...(this.opts.model ? { model: this.opts.model } : {}),
      },
    });

    const map = new TurnMapper(req.emit);
    let stopReason = "end_turn";
    try {
      for await (const m of q) {
        const r = map.handle(m);
        if (r) stopReason = r;
      }
    } catch (err) {
      if (req.signal.aborted) return { stopReason: "interrupted" };
      throw err;
    }
    return { stopReason };
  }
}

/** Turns Claude Code's SDK messages into glasses events. */
export class TurnMapper {
  private streamed = new Set<string>();
  private currentMessage = "";
  private wrote = false;
  constructor(private emit: (e: Wire) => void) {}

  private paragraph() {
    if (this.wrote) this.emit({ type: "text", text: "\n\n" });
    else this.emit({ type: "phase", phase: "writing", label: "Writing" });
    this.wrote = true;
  }

  /** Returns a stop reason when the turn ends. */
  handle(m: SDKMessage): string | undefined {
    switch (m.type) {
      case "system":
        if ((m as { subtype?: string }).subtype === "init") this.emit({ type: "phase", phase: "thinking", label: "Starting Claude Code" });
        return;
      case "stream_event": {
        const ev = m.event as { type: string; message?: { id?: string }; content_block?: { type?: string }; delta?: { type?: string; text?: string } };
        if (m.parent_tool_use_id) return; // helpers' own chatter stays off the glasses
        if (ev.type === "message_start") this.currentMessage = ev.message?.id ?? "";
        if (ev.type === "content_block_start" && ev.content_block?.type === "thinking") {
          this.emit({ type: "phase", phase: "thinking", label: "Thinking" });
        }
        if (ev.type === "content_block_start" && ev.content_block?.type === "text") this.paragraph();
        if (ev.type === "content_block_delta" && ev.delta?.type === "text_delta" && ev.delta.text) {
          this.streamed.add(this.currentMessage);
          this.emit({ type: "text", text: ev.delta.text });
        }
        return;
      }
      case "assistant": {
        if (m.parent_tool_use_id) return;
        const streamed = this.streamed.has(m.message.id);
        for (const b of m.message.content as Array<{ type: string; text?: string; id?: string; name?: string; input?: unknown }>) {
          if (b.type === "text" && b.text && !streamed) {
            this.paragraph();
            this.emit({ type: "text", text: b.text });
          }
          if (b.type === "tool_use" && b.id && b.name) {
            const d = describeTool(b.name, (b.input ?? {}) as Record<string, unknown>);
            const searching = b.name === "WebSearch" || b.name === "WebFetch";
            this.emit({ type: "phase", phase: searching ? "searching" : "working", label: d.label });
            this.emit({ type: "step", id: b.id, status: "start", icon: d.icon, label: d.label, ...(d.detail ? { detail: d.detail } : {}) });
          }
        }
        return;
      }
      case "user": {
        if (m.parent_tool_use_id) return;
        const content = m.message.content;
        if (!Array.isArray(content)) return;
        for (const b of content as Array<{ type: string; tool_use_id?: string; is_error?: boolean }>) {
          if (b.type === "tool_result" && b.tool_use_id) {
            const failed = !!b.is_error;
            this.emit({ type: "step", id: b.tool_use_id, status: failed ? "error" : "end", icon: "check", label: failed ? "Step failed" : "Done" });
          }
        }
        return;
      }
      case "result": {
        if (m.subtype === "success" && m.is_error) {
          this.emit({ type: "error", message: m.result || "Claude Code hit an error.", retryable: true });
          return "error";
        }
        if (m.subtype === "success") return "end_turn";
        this.emit({ type: "error", message: errorText(m.subtype), retryable: m.subtype !== "error_max_budget_usd" });
        return m.subtype;
      }
      default:
        return;
    }
  }
}

function errorText(subtype: string) {
  switch (subtype) {
    case "error_max_turns": return "Claude Code hit its turn limit.";
    case "error_max_budget_usd": return "Claude Code hit its spending limit.";
    default: return "Claude Code hit an error.";
  }
}
