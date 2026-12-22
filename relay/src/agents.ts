import Anthropic from "@anthropic-ai/sdk";
import { setTimeout as sleep } from "node:timers/promises";
import { anthropic, config } from "./config.ts";
import { describeAgentTool } from "./hud.ts";
import { createRun, type Run, type RunController, titleFor } from "./runs.ts";

type StreamEvent = Anthropic.Beta.Sessions.BetaManagedAgentsStreamSessionEvents;
type ToolCall =
  | Anthropic.Beta.Sessions.BetaManagedAgentsAgentToolUseEvent
  | Anthropic.Beta.Sessions.BetaManagedAgentsAgentMCPToolUseEvent;

export function agentsConfigured(): boolean {
  return Boolean(config.agentId && config.environmentId);
}

/**
 * Start a Claude Managed Agents session for a spoken task and follow it.
 *
 * The agent and environment are created once, ahead of time, by
 * `npm run setup-agent`; this request path only creates sessions.
 */
export function startAgentRun(task: string): Run {
  const run = createRun(titleFor(task));
  const follower = new SessionFollower(run);
  run.controller = follower;
  void follower.start(task).catch((err: unknown) => {
    run.emit({ type: "error", message: errorMessage(err), retryable: false });
  });
  return run;
}

class SessionFollower implements RunController {
  private sessionId = "";
  private readonly seen = new Set<string>();
  private readonly previews = new Map<string, string>();
  private readonly pendingApprovals = new Map<string, (allow: boolean) => void>();
  private turnOver = false;
  private following = false;
  private startedAt = Date.now();
  private wroteText = false;

  constructor(private readonly run: Run) {}

  private get sessions() {
    return anthropic().withOptions({ maxRetries: 6 }).beta.sessions;
  }

  async start(task: string): Promise<void> {
    this.run.emit({ type: "phase", phase: "thinking", label: "Starting agent" });
    const session = await this.sessions.create({
      agent: config.agentId!,
      environment_id: config.environmentId!,
      async_tools: { type: "enabled" },
      title: `Glasses: ${this.run.title}`,
    });
    this.sessionId = session.id;
    this.run.sessionId = session.id;
    await this.sendUserMessage(task);
  }

  private async sendUserMessage(text: string): Promise<void> {
    this.turnOver = false;
    this.startedAt = Date.now();
    this.wroteText = false;
    // Stream-first: open the stream before sending, so no early event is batched.
    const stream = await this.sessions.events.stream(this.sessionId, {
      event_deltas: ["agent.message"],
    });
    await this.sessions.events.send(this.sessionId, {
      events: [{ type: "user.message", content: [{ type: "text", text }] }],
    });
    if (!this.following) void this.follow(stream);
    else stream.controller.abort();
  }

  /** Read the stream, reconnecting until the turn is over. */
  private async follow(
    first: Awaited<ReturnType<typeof this.sessions.events.stream>>,
  ): Promise<void> {
    this.following = true;
    let stream: typeof first | undefined = first;
    try {
      while (!this.turnOver) {
        try {
          stream ??= await this.sessions.events.stream(this.sessionId, {
            event_deltas: ["agent.message"],
          });
          // Catch up on anything persisted while we were disconnected.
          for await (const e of this.sessions.events.list(this.sessionId)) this.handle(e);
          if (this.turnOver) break;
          for await (const e of stream) {
            this.handle(e);
            if (this.turnOver) break;
          }
        } catch (err) {
          if (err instanceof Anthropic.APIError) {
            const status = err.status ?? 500;
            if (status < 500 && ![408, 409, 429].includes(status)) throw err;
          }
          // Streams can end or time out mid-turn: reconnect.
        } finally {
          stream?.controller.abort();
          stream = undefined;
        }
        if (!this.turnOver) await sleep(1000);
      }
    } catch (err) {
      this.run.emit({ type: "error", message: errorMessage(err), retryable: true });
    } finally {
      this.following = false;
    }
  }

  private handle(event: StreamEvent): void {
    // Persisted events have ids; previews (event_start/event_delta) do not.
    if ("id" in event && event.id && "processed_at" in event) {
      if (this.seen.has(event.id)) return;
      if (event.processed_at) this.seen.add(event.id);
    }
    const emit = this.run.emit;
    switch (event.type) {
      case "session.status_running":
      case "span.model_request_start":
        emit({ type: "phase", phase: "thinking", label: "Thinking" });
        break;
      case "agent.thinking":
        emit({ type: "phase", phase: "thinking", label: "Thinking" });
        break;
      case "event_start":
        if (event.event.type === "agent.message") {
          this.beginText();
          this.previews.set(event.event.id, "");
        }
        break;
      case "event_delta": {
        const prev = this.previews.get(event.event_id);
        const text = event.delta.content.type === "text" ? event.delta.content.text : "";
        if (prev !== undefined && text) {
          this.previews.set(event.event_id, prev + text);
          emit({ type: "text", delta: text });
        }
        break;
      }
      case "agent.message": {
        const full = event.content.map((b) => (b.type === "text" ? b.text : "")).join("");
        const preview = this.previews.get(event.id);
        this.previews.delete(event.id);
        if (preview === undefined) {
          this.beginText();
          emit({ type: "text", delta: full });
        } else if (full.startsWith(preview)) {
          // Previews are a prefix; deltas can be shed under load.
          if (full.length > preview.length) emit({ type: "text", delta: full.slice(preview.length) });
        }
        break;
      }
      case "agent.tool_use":
      case "agent.mcp_tool_use": {
        const d = describeAgentTool(event.name, event.input);
        emit({ type: "phase", phase: phaseForTool(event.name), label: d.label });
        emit({ type: "step", id: event.id, status: "start", ...d });
        if (event.evaluated_permission === "ask") void this.askWearer(event);
        break;
      }
      case "agent.tool_result":
        emit({
          type: "step",
          id: event.tool_use_id,
          status: event.is_error ? "error" : "end",
          icon: "check",
          label: event.is_error ? "Step failed" : "Done",
        });
        break;
      case "agent.mcp_tool_result":
        emit({
          type: "step",
          id: event.mcp_tool_use_id,
          status: event.is_error ? "error" : "end",
          icon: "check",
          label: event.is_error ? "Step failed" : "Done",
        });
        break;
      case "session.status_idle": {
        const reason = event.stop_reason.type;
        if (reason === "requires_action") {
          emit({ type: "phase", phase: "waiting", label: "Waiting for you" });
          break;
        }
        this.turnOver = true;
        if (reason === "retries_exhausted" || reason === "refusal") {
          emit({
            type: "error",
            message: reason === "refusal" ? "The agent declined this task." : "The agent hit repeated errors.",
            retryable: reason !== "refusal",
          });
        }
        emit({ type: "phase", phase: "done", label: reason === "end_turn" ? "Done" : reason });
        emit({ type: "done", stopReason: reason, elapsedMs: Date.now() - this.startedAt });
        break;
      }
      case "session.status_terminated":
        this.turnOver = true;
        emit({ type: "phase", phase: "done", label: "Session ended" });
        emit({ type: "done", stopReason: "terminated", elapsedMs: Date.now() - this.startedAt });
        break;
      case "session.error":
        emit({ type: "note", text: "The agent hit an error and is retrying" });
        break;
      default:
        break;
    }
  }

  private beginText(): void {
    if (!this.wroteText) {
      this.run.emit({ type: "phase", phase: "writing", label: "Reporting back" });
    } else {
      this.run.emit({ type: "text", delta: "\n\n" });
    }
    this.wroteText = true;
  }

  /** Put an Allow / Deny card on the glasses; deny if nobody answers in time. */
  private async askWearer(call: ToolCall): Promise<void> {
    const d = describeAgentTool(call.name, call.input);
    if (config.autoApprove) {
      await this.sessions.events.send(this.sessionId, {
        events: [{ type: "user.tool_confirmation", tool_use_id: call.id, result: "allow" }],
      });
      this.run.emit({ type: "note", text: `Auto mode allowed: ${d.detail ?? d.label}` });
      return;
    }
    this.run.emit({
      type: "approval",
      id: call.id,
      tool: call.name,
      summary: d.detail ? `${d.label}: ${d.detail}` : d.label,
      action: d.label,
      code: exactTarget(call.name, call.input),
    });
    this.run.emit({ type: "phase", phase: "waiting", label: "Needs your OK" });
    const allow = await new Promise<boolean>((resolve) => {
      const timer = setTimeout(() => resolve(false), config.approvalTimeoutMs);
      this.pendingApprovals.set(call.id, (v) => {
        clearTimeout(timer);
        resolve(v);
      });
    });
    this.pendingApprovals.delete(call.id);
    await this.sessions.events.send(this.sessionId, {
      events: [{ type: "user.tool_confirmation", tool_use_id: call.id, result: allow ? "allow" : "deny" }],
    });
    this.run.emit({ type: "phase", phase: "working", label: allow ? "Approved" : "Denied" });
  }

  async decide(approvalId: string, allow: boolean): Promise<void> {
    this.pendingApprovals.get(approvalId)?.(allow);
  }

  async interrupt(): Promise<void> {
    if (!this.sessionId) return;
    await this.sessions.events.send(this.sessionId, { events: [{ type: "user.interrupt" }] });
    this.run.emit({ type: "note", text: "Stopped by you" });
  }

  async sendMessage(text: string): Promise<void> {
    if (!this.sessionId) throw new Error("Session is not ready yet");
    await this.sendUserMessage(text);
  }
}

function phaseForTool(name: string) {
  return name === "web_search" || name === "web_fetch" ? ("searching" as const) : ("working" as const);
}

export function errorMessage(err: unknown): string {
  if (err instanceof Anthropic.AuthenticationError) return "The relay's Claude API key was rejected.";
  if (err instanceof Anthropic.RateLimitError) return "Claude is rate limited. Try again in a moment.";
  if (err instanceof Anthropic.APIError) return `Claude API error ${err.status ?? ""}`.trim();
  if (err instanceof Error) return err.message;
  return String(err);
}

/** Everything an approval is about, so nothing is allowed unseen. Far too long to read, and it says so. */
export function exactTarget(name: string, input: Record<string, unknown>): string | undefined {
  const text = (v: unknown) => (typeof v === "string" ? v : (JSON.stringify(v) ?? ""));
  const main = { bash: "command", web_fetch: "url", web_search: "query", read: "file_path", write: "file_path", edit: "file_path", glob: "pattern", grep: "pattern" }[name];
  const lines = main && input[main] ? [text(input[main])] : [];
  const used = new Set(lines.length ? [main!] : []);
  if (name === "write") lines.push(text(input.content) || "(empties the file)"), used.add("content");
  if (name === "edit") {
    if (input.replace_all === true) lines.push("(every match in the file)");
    const side = (mark: string, v: unknown) => (v ? text(v).split("\n").map((l) => `${mark} ${l}`) : []);
    lines.push(...side("-", input.old_string), ...side("+", input.new_string));
    for (const k of ["old_string", "new_string", "replace_all"]) used.add(k);
  }
  for (const k of Object.keys(input).sort()) {
    if (!used.has(k) && ![undefined, null, false, ""].includes(input[k] as never)) lines.push(`${name === "bash" ? "# " : ""}${k}: ${text(input[k])}`);
  }
  const all = lines.join("\n");
  if (!all) return undefined;
  return all.length > 4000 ? `${all.slice(0, 4000)}\n… and ${all.length - 4000} more characters, not shown` : all;
}
