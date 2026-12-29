// Runs one Claude Code turn and reports it as glasses events.
import { randomUUID } from "node:crypto";
import { query, type CanUseTool, type EffortLevel, type SDKMessage } from "@anthropic-ai/claude-agent-sdk";
import { Aside, ending, ideasFrom, Plan, questionsIn, starting, type Question, type Wire } from "./events.ts";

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
- They follow along on a tiny heads-up display. If the job has three or more parts, keep a to-do list as you go: it's shown there.
- They read your final message there too. At first they only see its first paragraph: the outcome or the answer, in one or two
  short sentences that make sense alone. Anything more goes after a blank line, with a short heading over each part if it's long.
  Light Markdown only (**bold** for the key fact, short "-" bullets). Put long output in files and name them.
- End your final message with a line like [[next: Run the tests again | Commit this | Show me the diff]]: one to three things they
  may want to tell you next, likeliest first, in their words, each under nine words. Every one is sent to you as it stands when they
  pick it, so it has to be clear by itself. If you ask them something, these are the answers. The app turns the line into buttons.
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
  constructor(private opts: { model?: string; maxEffort?: EffortLevel } = {}) {}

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
      if (/claude-code-server\.env|glasses-reports-key|\/environ\b|CODE_SERVER_TOKEN/.test(JSON.stringify(input))) {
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
        promptSuggestions: true,
        // Without this, newer models get no tools to keep a list of what's to do, and there's no plan to show.
        env: { ...process.env, CLAUDE_CODE_ENABLE_TODO_TOOLS: "1" },
        // Load the project's CLAUDE.md and settings, the same as `claude` in that folder.
        settingSources: ["user", "project", "local"],
        systemPrompt: { type: "preset", preset: "claude_code", append: GLASSES_APPEND + (req.desk ? DESK_APPEND : "") + (req.called ? calledThis(req.called, req.cwd) : "") + (req.about ? aboutThem(req.about) : "") },
        ...(this.opts.model ? { model: this.opts.model } : {}),
        // Someone's own Claude Code may be set to think for minutes before each step. That's long to wait for on a display.
        ...(this.opts.maxEffort ? { settings: { maxEffortLevel: this.opts.maxEffort } } : {}),
      },
    });

    const map = new TurnMapper(req.emit);
    let stopReason = "end_turn";
    try {
      for (;;) {
        const { value: m, done } = await q.next();
        if (done) break;
        const r = map.handle(m);
        if (r) stopReason = r;
        // What it guesses they'll say next comes after the result. It's not worth waiting for, unless
        // something it left running may still have more to say.
        if (m.type === "result" && !map.leftRunning) {
          void guess(q, map, abortController);
          break;
        }
      }
    } catch (err) {
      if (req.signal.aborted) return { stopReason: "interrupted" };
      throw err;
    }
    return { stopReason };
  }
}

/** Claude Code's own suggestion for the next prompt, the one it shows in gray at the keyboard. */
async function guess(q: AsyncIterator<SDKMessage>, map: TurnMapper, controller: AbortController) {
  const late = setTimeout(() => controller.abort(), 20_000);
  try {
    for (;;) {
      const { value, done } = await q.next();
      if (done) return;
      map.handle(value);
    }
  } catch { /* there's just no suggestion */ } finally { clearTimeout(late); }
}

/** Turns Claude Code's SDK messages into glasses events. */
export class TurnMapper {
  private streamed = new Set<string>();
  private currentMessage = "";
  private wrote = false;
  private plan = new Plan();
  /** Which tool each open step is, and what it was given. */
  private open = new Map<string, { tool: string; input: Record<string, unknown> }>();
  private ideas: string[] = [];
  private words = new Aside((text) => this.emit({ type: "text", text }), (ideas) => { this.ideas = ideas; this.emit({ type: "next", ideas }); });
  /** It started something that goes on after its turn. */
  leftRunning = false;
  constructor(private emit: (e: Wire) => void) {}

  private paragraph() {
    if (this.wrote) this.emit({ type: "text", text: "\n\n" });
    else this.emit({ type: "phase", phase: "writing", label: "Writing" });
    this.wrote = true;
  }

  /** Returns a stop reason when the turn ends. */
  handle(m: SDKMessage): string | undefined {
    switch (m.type) {
      case "system": {
        const subtype = (m as { subtype?: string }).subtype;
        if (subtype === "init") this.emit({ type: "phase", phase: "thinking", label: "Starting Claude Code" });
        if (subtype === "thinking_tokens") this.emit({ type: "alive", thinking: true });
        return;
      }
      case "tool_progress":
        this.emit({ type: "alive" });
        return;
      case "prompt_suggestion": {
        // After Claude's own, so nothing they're about to pick changes places.
        const guess = ideasFrom([(m as { suggestion?: unknown }).suggestion ?? ""]);
        const known = (i: string) => i.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
        if (guess[0] && !this.ideas.some((i) => known(i) === known(guess[0]!))) this.emit({ type: "next", ideas: [...this.ideas.slice(0, 2), guess[0]] });
        return;
      }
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
          this.words.add(ev.delta.text);
        }
        if (ev.type === "content_block_stop") this.words.end();
        return;
      }
      case "assistant": {
        for (const b of m.message.content as Array<{ type: string; name?: string; input?: { run_in_background?: unknown } }>) {
          if (b.type === "tool_use" && (b.input?.run_in_background === true || /^(Agent|Task|Workflow|Monitor)$/.test(b.name ?? ""))) this.leftRunning = true;
        }
        if (m.parent_tool_use_id) return;
        const streamed = this.streamed.has(m.message.id);
        for (const b of m.message.content as Array<{ type: string; text?: string; id?: string; name?: string; input?: unknown }>) {
          if (b.type === "text" && b.text && !streamed) {
            this.paragraph();
            this.words.add(b.text);
          }
          if (b.type === "text") this.words.end();
          if (b.type === "tool_use" && b.id && b.name) {
            const input = (b.input ?? {}) as Record<string, unknown>;
            this.ideas = [];
            if (Plan.keeps(b.name)) {
              const items = this.plan.use(b.id, b.name, input);
              if (items) this.emit({ type: "plan", items });
              continue;
            }
            this.open.set(b.id, { tool: b.name, input });
            for (const e of starting(b.id, b.name, input)) this.emit(e);
          }
        }
        return;
      }
      case "user": {
        if (m.parent_tool_use_id) return;
        const content = m.message.content;
        if (!Array.isArray(content)) return;
        for (const b of content as Array<{ type: string; tool_use_id?: string; is_error?: boolean; content?: unknown }>) {
          if (b.type !== "tool_result" || !b.tool_use_id) continue;
          this.plan.result(b.tool_use_id, b.content);
          const step = this.open.get(b.tool_use_id);
          if (!step) continue;
          this.open.delete(b.tool_use_id);
          this.emit(ending(b.tool_use_id, !!b.is_error, step.tool, b.content, step.input));
        }
        return;
      }
      case "result": {
        this.words.end();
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
