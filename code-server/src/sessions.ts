// Claude Code sessions as the glasses see them: the ones you started at the
// keyboard (read from Claude Code's own transcripts) and the ones started
// from the glasses, which this server runs and streams.
import { randomUUID } from "node:crypto";
import { existsSync, readdirSync, statSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { listSessions } from "@anthropic-ai/claude-agent-sdk";
import type { Runner } from "./runner.ts";
import { approvalAction, describeTool, exactTarget, titleFor, type Wire } from "./events.ts";

const run = promisify(execFile);

export interface SessionSummary {
  id: string;
  title: string;
  project: string;
  cwd: string;
  lastModified: number;
  /** running: working now. waiting: needs an Allow / Deny. idle: ready for a message. */
  status: "running" | "waiting" | "idle";
  /** glasses: started from the glasses. keyboard: started in a terminal or IDE. */
  origin: "glasses" | "keyboard";
  branch?: string;
}

export interface Config {
  /** Folders whose sub-folders are your projects, e.g. ~/code. */
  roots: string[];
  /** Where `owner/repo` projects get cloned. */
  reposDir: string;
  githubToken?: string;
  approvalTimeoutMs: number;
  /** Fake session list for demos and tests. */
  listExisting?: () => Promise<SessionSummary[]>;
}

type Seq = Wire & { seq: number };

class Live {
  events: Seq[] = [];
  listeners = new Set<(e: Seq) => void>();
  pending = new Map<string, (allow: boolean) => void>();
  controller?: AbortController;
  status: SessionSummary["status"] = "idle";
  lastModified = Date.now();
  constructor(public id: string, public title: string, public cwd: string, public origin: SessionSummary["origin"], public started: boolean) {}

  emit(e: Wire) {
    const s = { ...e, seq: this.events.length + 1 } as Seq;
    this.events.push(s);
    if (this.events.length > 2000) this.events.splice(0, this.events.length - 2000);
    this.lastModified = Date.now();
    for (const l of this.listeners) l(s);
  }
}

export class Sessions {
  private live = new Map<string, Live>();
  constructor(private runner: Runner, private cfg: Config) {}

  /** Projects you can name from the glasses: folders in your roots, and cloned repos. */
  projects(): { name: string; cwd: string }[] {
    const out: { name: string; cwd: string }[] = [];
    for (const root of [...this.cfg.roots, this.cfg.reposDir]) {
      if (!existsSync(root)) continue;
      for (const name of readdirSync(root)) {
        const cwd = join(root, name);
        try { if (statSync(cwd).isDirectory() && !name.startsWith(".")) out.push({ name, cwd }); } catch { /* skip */ }
      }
    }
    return out;
  }

  async list(): Promise<SessionSummary[]> {
    const existing = await (this.cfg.listExisting?.() ?? this.keyboardSessions());
    const mine = [...this.live.values()].map((l) => this.summary(l));
    const ids = new Set(mine.map((s) => s.id));
    return [...mine, ...existing.filter((s) => !ids.has(s.id))]
      .sort((a, b) => b.lastModified - a.lastModified)
      .slice(0, 30);
  }

  private async keyboardSessions(): Promise<SessionSummary[]> {
    const infos = await listSessions({ limit: 30 }).catch(() => []);
    return infos.map((i) => ({
      id: i.sessionId,
      title: i.customTitle ?? clean(i.summary || i.firstPrompt || "Claude Code session"),
      project: i.cwd ? basename(i.cwd) : "",
      cwd: i.cwd ?? "",
      lastModified: i.lastModified,
      status: "idle" as const,
      origin: "keyboard" as const,
      ...(i.gitBranch ? { branch: i.gitBranch } : {}),
    }));
  }

  private summary(l: Live): SessionSummary {
    return { id: l.id, title: l.title, project: basename(l.cwd), cwd: l.cwd, lastModified: l.lastModified, status: l.status, origin: l.origin };
  }

  /** Starts a new Claude Code session in a project. */
  async create(prompt: string, project: string | undefined, auto: boolean): Promise<SessionSummary> {
    const cwd = await this.resolveProject(project, prompt);
    const l = new Live(randomUUID(), titleFor(prompt), cwd, "glasses", false);
    this.live.set(l.id, l);
    l.emit({ type: "session", id: l.id, title: l.title });
    this.turn(l, prompt, auto);
    return this.summary(l);
  }

  /** Sends a message: a follow-up to a glasses run, or a new turn in a keyboard session. */
  async message(id: string, text: string, auto: boolean): Promise<SessionSummary> {
    let l = this.live.get(id);
    if (!l) {
      const found = (await this.list()).find((s) => s.id === id);
      if (!found) throw new HttpError(404, "No such session");
      if (!found.cwd || !existsSync(found.cwd)) throw new HttpError(409, "That session's folder isn't on this machine");
      l = new Live(id, found.title, found.cwd, "keyboard", true);
      this.live.set(id, l);
    }
    if (l.status !== "idle") throw new HttpError(409, "Claude Code is still working on this session");
    this.turn(l, text, auto);
    return this.summary(l);
  }

  private turn(l: Live, prompt: string, auto: boolean) {
    const controller = new AbortController();
    l.controller = controller;
    l.status = "running";
    const started = Date.now();
    const resume = l.started ? l.id : undefined;
    l.started = true;
    this.runner
      .turn({
        prompt,
        cwd: l.cwd,
        sessionId: l.id,
        ...(resume ? { resume } : {}),
        signal: controller.signal,
        emit: (e) => l.emit(e),
        decide: (req) => this.ask(l, req, auto),
      })
      .then(({ stopReason }) => {
        l.emit({ type: "phase", phase: "done", label: stopReason === "end_turn" ? "Done" : stopReason });
        l.emit({ type: "done", stopReason, elapsedMs: Date.now() - started });
      })
      .catch((err: unknown) => {
        l.emit({ type: "error", message: err instanceof Error ? err.message : String(err), retryable: true });
        l.emit({ type: "done", stopReason: "error", elapsedMs: Date.now() - started });
      })
      .finally(() => {
        l.status = "idle";
        l.controller = undefined;
        for (const [, settle] of l.pending) settle(false);
        l.pending.clear();
      });
  }

  private ask(l: Live, req: { id: string; tool: string; input: Record<string, unknown> }, auto: boolean): Promise<boolean> {
    const d = describeTool(req.tool, req.input);
    if (auto) {
      l.emit({ type: "note", text: `Auto mode allowed: ${d.detail ?? d.label}` });
      return Promise.resolve(true);
    }
    const code = exactTarget(req.tool, req.input);
    l.emit({
      type: "approval", id: req.id, tool: req.tool, action: approvalAction(req.tool),
      summary: d.detail ? `${d.label}: ${d.detail}` : d.label, ...(code ? { code } : {}),
    });
    l.emit({ type: "phase", phase: "waiting", label: "Needs your OK" });
    l.status = "waiting";
    return new Promise<boolean>((resolve) => {
      const timer = setTimeout(() => settle(false), this.cfg.approvalTimeoutMs);
      const settle = (allow: boolean) => {
        clearTimeout(timer);
        if (!l.pending.delete(req.id)) return;
        if (l.status === "waiting") l.status = "running";
        l.emit({ type: "phase", phase: "working", label: allow ? "Approved" : "Denied" });
        resolve(allow);
      };
      l.pending.set(req.id, settle);
    });
  }

  decide(id: string, approvalId: string, allow: boolean) {
    const settle = this.live.get(id)?.pending.get(approvalId);
    if (!settle) throw new HttpError(404, "No such approval");
    settle(allow);
  }

  interrupt(id: string) {
    const l = this.live.get(id);
    if (!l?.controller) return;
    l.emit({ type: "note", text: "Stopped by you" });
    l.controller.abort();
  }

  /** Stops a run and drops it from the glasses. Claude Code's transcript stays on disk. */
  forget(id: string) {
    this.interrupt(id);
    this.live.delete(id);
  }

  /** Subscribes to a session's events after `after` (sequence number). */
  subscribe(id: string, after: number, on: (e: Seq) => void): () => void {
    const l = this.live.get(id);
    if (!l) throw new HttpError(404, "This session isn't running here. Send it a message to pick it up.");
    for (const e of l.events) if (e.seq > after) on(e);
    l.listeners.add(on);
    return () => l.listeners.delete(on);
  }

  /** Finds the folder for a project name, `owner/repo`, or a project named in the task. */
  async resolveProject(project: string | undefined, prompt: string): Promise<string> {
    const projects = this.projects();
    if (project && /^[\w.-]+\/[\w.-]+$/.test(project)) return this.clone(project);
    const wanted = project?.toLowerCase() ?? projects
      .map((p) => p.name.toLowerCase())
      .filter((n) => n.length > 2 && prompt.toLowerCase().includes(n))
      .sort((a, b) => b.length - a.length)[0];
    const hit = projects.find((p) => p.name.toLowerCase() === wanted);
    if (hit) return hit.cwd;
    if (project) throw new HttpError(404, `No project called ${project} on this machine`);
    const fallback = this.cfg.roots[0];
    if (!fallback) throw new HttpError(400, "Say which project, or set CODE_ROOTS on the server");
    return resolve(fallback);
  }

  private async clone(slug: string): Promise<string> {
    const dir = join(this.cfg.reposDir, slug.split("/")[1]!);
    if (existsSync(dir)) {
      await run("git", ["-C", dir, "pull", "--ff-only"], { env: this.gitEnv() }).catch(() => undefined);
      return dir;
    }
    await run("git", ["clone", "--depth", "50", `https://github.com/${slug}.git`, dir], { env: this.gitEnv() });
    return dir;
  }

  /** Passes the GitHub token as a header, so it never lands in .git/config or the process list. */
  private gitEnv(): NodeJS.ProcessEnv {
    if (!this.cfg.githubToken) return process.env;
    const basic = Buffer.from(`x-access-token:${this.cfg.githubToken}`).toString("base64");
    return {
      ...process.env,
      GIT_CONFIG_COUNT: "1",
      GIT_CONFIG_KEY_0: "http.https://github.com/.extraheader",
      GIT_CONFIG_VALUE_0: `AUTHORIZATION: basic ${basic}`,
    };
  }
}

export class HttpError extends Error {
  constructor(public status: number, message: string) { super(message); }
}

function clean(s: string) {
  const t = s.replace(/\s+/g, " ").trim();
  return t.length > 70 ? t.slice(0, 69) + "…" : t;
}
