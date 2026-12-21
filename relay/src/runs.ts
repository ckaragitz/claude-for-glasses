import { randomUUID } from "node:crypto";
import type { HudEvent, HudSink } from "./hud.ts";

/**
 * An agent run, as the glasses see it. Runs outlive any one HTTP connection:
 * the glasses can sleep, lose signal or close the app, then reattach and get
 * the full event history replayed before live events continue.
 */
export type RunStatus = "starting" | "running" | "waiting" | "idle" | "failed" | "stopped";

export type RunSummary = {
  id: string;
  title: string;
  status: RunStatus;
  createdAt: number;
  updatedAt: number;
  /** Last thing the agent did, for the runs list. */
  lastLine: string;
  sessionId?: string;
};

export interface RunController {
  interrupt(): Promise<void>;
  sendMessage(text: string): Promise<void>;
  decide(approvalId: string, allow: boolean): Promise<void>;
}

export class Run {
  readonly id = `run_${randomUUID().slice(0, 8)}`;
  readonly createdAt = Date.now();
  updatedAt = Date.now();
  status: RunStatus = "starting";
  lastLine = "Starting…";
  /** The agent's latest reply, so the run list can show how it ended. */
  private reply = "";
  sessionId?: string;
  controller?: RunController;

  private readonly history: HudEvent[] = [];
  private readonly listeners = new Set<HudSink>();

  constructor(readonly title: string) {}

  readonly emit: HudSink = (event) => {
    this.history.push(event);
    if (this.history.length > 2000) this.history.splice(0, this.history.length - 2000);
    this.updatedAt = Date.now();
    if (event.type === "step" && event.status === "start") {
      this.lastLine = event.label;
      this.reply = "";
    }
    if (event.type === "text") this.reply += event.delta;
    if (event.type === "approval") {
      this.status = "waiting";
      this.lastLine = `Needs approval: ${event.summary}`;
    }
    if (event.type === "phase") {
      if (event.phase === "done") {
        this.status = "idle";
        const first = this.reply.trim().split(/\n|(?<=[.!?])\s/)[0] ?? "";
        this.lastLine = first ? (first.length > 80 ? `${first.slice(0, 79)}…` : first) : event.label;
        this.reply = "";
      }
      else if (event.phase === "error") this.status = "failed";
      else if (event.phase !== "waiting") this.status = "running";
    }
    if (event.type === "error") {
      this.status = "failed";
      this.lastLine = event.message;
    }
    for (const l of this.listeners) l(event);
  };

  /** Replay history, then follow live. Returns an unsubscribe function. */
  subscribe(sink: HudSink): () => void {
    for (const e of this.history) sink(e);
    this.listeners.add(sink);
    return () => this.listeners.delete(sink);
  }

  summary(): RunSummary {
    return {
      id: this.id,
      title: this.title,
      status: this.status,
      createdAt: this.createdAt,
      updatedAt: this.updatedAt,
      lastLine: this.lastLine,
      sessionId: this.sessionId,
    };
  }
}

const runs = new Map<string, Run>();

export function createRun(title: string): Run {
  const run = new Run(title);
  runs.set(run.id, run);
  // Keep the 50 most recent.
  if (runs.size > 50) {
    const oldest = [...runs.values()].sort((a, b) => a.updatedAt - b.updatedAt)[0];
    if (oldest) runs.delete(oldest.id);
  }
  return run;
}

export function getRun(id: string): Run | undefined {
  return runs.get(id);
}

export function listRuns(): RunSummary[] {
  return [...runs.values()].sort((a, b) => b.createdAt - a.createdAt).map((r) => r.summary());
}

/** Shorten a spoken task into a list title. */
export function titleFor(task: string): string {
  const t = task.trim().replace(/\s+/g, " ");
  return t.length > 42 ? t.slice(0, 41) + "…" : t;
}
