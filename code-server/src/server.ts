// Code mode server: lets the glasses start, follow and steer Claude Code.
// Run it on your Mac (to reach the sessions you left at the keyboard) or on an
// always-on VM (so new sessions never need your laptop awake).
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { timingSafeEqual } from "node:crypto";
import { homedir } from "node:os";
import { join } from "node:path";
import { ClaudeCodeRunner } from "./runner.ts";
import { MockRunner } from "./mock.ts";
import { HttpError, Sessions, type SessionSummary } from "./sessions.ts";

const env = process.env;
const mock = env.CODE_SERVER_MOCK === "1";
const token = env.CODE_SERVER_TOKEN ?? (mock ? "demo" : "");
if (token.length < 16 && !mock) {
  console.error("Set CODE_SERVER_TOKEN to a long random string (openssl rand -hex 24). The app pairs with it.");
  process.exit(1);
}
const expand = (p: string) => p.replace(/^~(?=$|\/)/, homedir());
const roots = (env.CODE_ROOTS ?? (mock ? "" : "~/code")).split(",").map((s) => s.trim()).filter(Boolean).map(expand);

const demoSessions: SessionSummary[] = [
  { id: "demo-keyboard-1", title: "Add motion to the glasses app", project: "claude-for-glasses", cwd: "/tmp", lastModified: Date.now() - 6 * 60_000, status: "idle", origin: "keyboard", branch: "animations" },
  { id: "demo-keyboard-2", title: "Speed up the photo upload", project: "family-photos", cwd: "/tmp", lastModified: Date.now() - 3 * 3600_000, status: "idle", origin: "keyboard" },
];

export function makeSessions() {
  return new Sessions(mock ? new MockRunner(Number(env.MOCK_SPEED ?? 1)) : new ClaudeCodeRunner(env.CLAUDE_MODEL ? { model: env.CLAUDE_MODEL } : {}), {
    roots: mock && roots.length === 0 ? ["/tmp"] : roots,
    reposDir: expand(env.REPOS_DIR ?? join(homedir(), "glasses-repos")),
    ...(env.GITHUB_TOKEN ? { githubToken: env.GITHUB_TOKEN } : {}),
    approvalTimeoutMs: Number(env.APPROVAL_TIMEOUT_S ?? 180) * 1000,
    ...(mock ? { listExisting: async () => demoSessions } : {}),
  });
}

function authorized(req: IncomingMessage) {
  const got = Buffer.from((req.headers.authorization ?? "").replace(/^Bearer /, ""));
  const want = Buffer.from(token);
  return got.length === want.length && timingSafeEqual(got, want);
}

async function body(req: IncomingMessage): Promise<Record<string, unknown>> {
  let raw = "";
  for await (const chunk of req) {
    raw += chunk;
    if (raw.length > 64_000) throw new HttpError(413, "Too large");
  }
  if (!raw) return {};
  try { return JSON.parse(raw) as Record<string, unknown>; } catch { throw new HttpError(400, "Bad JSON"); }
}

function send(res: ServerResponse, status: number, data: unknown) {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(data));
}

const str = (v: unknown) => (typeof v === "string" && v.trim() ? v.trim() : undefined);

export function makeServer(sessions = makeSessions()) {
  return createServer(async (req, res) => {
    const url = new URL(req.url ?? "/", "http://x");
    const parts = url.pathname.split("/").filter(Boolean); // v1, sessions, :id, action
    try {
      if (url.pathname === "/v1/health") return send(res, 200, { ok: true, mock });
      if (!authorized(req)) return send(res, 401, { error: "Pair the app with this server's token" });
      if (parts[0] !== "v1") throw new HttpError(404, "Not found");

      if (parts[1] === "projects" && req.method === "GET") return send(res, 200, { data: sessions.projects().map((p) => p.name) });
      if (parts[1] !== "sessions") throw new HttpError(404, "Not found");
      const id = parts[2];
      const action = parts[3];

      if (!id && req.method === "GET") return send(res, 200, { data: await sessions.list() });
      if (!id && req.method === "POST") {
        const b = await body(req);
        const prompt = str(b.prompt);
        if (!prompt) throw new HttpError(400, "Say what to do");
        return send(res, 201, await sessions.create(prompt, str(b.project), b.auto === true));
      }
      if (!id) throw new HttpError(405, "Method not allowed");

      if (!action && req.method === "DELETE") { sessions.forget(id); return send(res, 200, { ok: true }); }
      if (action === "messages" && req.method === "POST") {
        const b = await body(req);
        const text = str(b.text);
        if (!text) throw new HttpError(400, "Say something");
        return send(res, 200, await sessions.message(id, text, b.auto === true));
      }
      if (action === "decisions" && req.method === "POST") {
        const b = await body(req);
        const approvalId = str(b.approvalId);
        if (!approvalId) throw new HttpError(400, "Missing approvalId");
        sessions.decide(id, approvalId, b.allow === true);
        return send(res, 200, { ok: true });
      }
      if (action === "interrupt" && req.method === "POST") { sessions.interrupt(id); return send(res, 200, { ok: true }); }
      if (action === "stream" && req.method === "GET") {
        const after = Number(url.searchParams.get("after") ?? 0) || 0;
        const write = (e: unknown) => res.write(`data: ${JSON.stringify(e)}\n\n`);
        const stop = sessions.subscribe(id, after, (e) => {
          if (!res.headersSent) res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache", connection: "keep-alive" });
          write(e);
        });
        if (!res.headersSent) res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache", connection: "keep-alive" });
        res.write(": connected\n\n");
        const beat = setInterval(() => res.write(": keep-alive\n\n"), 15_000);
        req.on("close", () => { clearInterval(beat); stop(); });
        return;
      }
      throw new HttpError(404, "Not found");
    } catch (err) {
      const status = err instanceof HttpError ? err.status : 500;
      if (status === 500) console.error(err);
      if (!res.headersSent) send(res, status, { error: err instanceof Error ? err.message : "Error" });
      else res.end();
    }
  });
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const port = Number(env.PORT ?? 8787);
  const host = env.HOST ?? "127.0.0.1";
  // For test harnesses: stop when the parent closes our stdin.
  if (env.EXIT_WITH_PARENT === "1") process.stdin.on("end", () => process.exit(0)).resume();
  makeServer().listen(port, host, () => {
    console.log(`Claude Code server on http://${host}:${port}${mock ? " (demo mode)" : ""}`);
    if (host === "127.0.0.1") console.log("Expose it to your phone privately, e.g. `tailscale serve --bg " + port + "`.");
  });
}
