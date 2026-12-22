import { createReadStream, existsSync, statSync } from "node:fs";
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { extname, join, normalize, resolve, sep } from "node:path";
import { timingSafeEqual } from "node:crypto";
import { z } from "zod";
import { agentsConfigured, errorMessage, startAgentRun } from "./agents.ts";
import { resetConversation, runChatTurn } from "./chat.ts";
import { config } from "./config.ts";
import type { HudEvent } from "./hud.ts";
import { runMockChatTurn, startMockAgentRun } from "./mock.ts";
import { getRun, listRuns } from "./runs.ts";

const ChatBody = z.object({
  conversationId: z.string().min(1).max(100),
  text: z.string().trim().min(1).max(4000),
});
const ResetBody = z.object({ conversationId: z.string().min(1).max(100) });
const RunBody = z.object({ task: z.string().trim().min(1).max(4000) });
const MessageBody = z.object({ text: z.string().trim().min(1).max(4000) });
const DecisionBody = z.object({ approvalId: z.string().min(1), allow: z.boolean() });

/* --------------------------------- helpers -------------------------------- */

function cors(req: IncomingMessage, res: ServerResponse): void {
  const origin = req.headers.origin;
  if (!origin) return;
  if (config.allowedOrigins.includes("*") || config.allowedOrigins.includes(origin)) {
    res.setHeader("Access-Control-Allow-Origin", origin);
    res.setHeader("Vary", "Origin");
    res.setHeader("Access-Control-Allow-Headers", "authorization, content-type");
    res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
    res.setHeader("Access-Control-Max-Age", "600");
  }
}

function authorized(req: IncomingMessage): boolean {
  if (!config.relayToken) return true;
  const header = req.headers.authorization ?? "";
  const given = Buffer.from(header.replace(/^Bearer\s+/i, ""));
  const want = Buffer.from(config.relayToken);
  return given.length === want.length && timingSafeEqual(given, want);
}

function json(res: ServerResponse, status: number, body: unknown): void {
  res.writeHead(status, { "content-type": "application/json", "cache-control": "no-store" });
  res.end(JSON.stringify(body));
}

async function readJson(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += (chunk as Buffer).length;
    if (size > 64 * 1024) throw new Error("Body too large");
    chunks.push(chunk as Buffer);
  }
  return chunks.length ? JSON.parse(Buffer.concat(chunks).toString("utf8")) : {};
}

/** Open an SSE response. Returns `send` and an AbortSignal tied to the client. */
function openSse(req: IncomingMessage, res: ServerResponse) {
  res.writeHead(200, {
    "content-type": "text/event-stream; charset=utf-8",
    "cache-control": "no-store, no-transform",
    connection: "keep-alive",
    "x-accel-buffering": "no",
  });
  res.write(": connected\n\n");
  const controller = new AbortController();
  const heartbeat = setInterval(() => res.write(": hb\n\n"), 15_000);
  const close = () => {
    clearInterval(heartbeat);
    controller.abort();
  };
  req.on("close", close);
  res.on("close", close);
  return {
    signal: controller.signal,
    send(event: HudEvent) {
      if (!res.writableEnded) res.write(`event: hud\ndata: ${JSON.stringify(event)}\n\n`);
    },
    end() {
      clearInterval(heartbeat);
      if (!res.writableEnded) res.end();
    },
  };
}

/* ---------------------------------- static --------------------------------- */

const MIME: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".ico": "image/x-icon",
  ".woff2": "font/woff2",
  ".webmanifest": "application/manifest+json",
};

/** Optionally serve the built glasses Web App from the same origin (no CORS needed). */
function serveStatic(pathname: string, res: ServerResponse): boolean {
  const dir = process.env.STATIC_DIR;
  if (!dir) return false;
  const root = resolve(dir);
  let file = normalize(join(root, decodeURIComponent(pathname)));
  if (file !== root && !file.startsWith(root + sep)) return false;
  if (!existsSync(file) || statSync(file).isDirectory()) file = join(root, "index.html");
  if (!existsSync(file)) return false;
  const ext = extname(file);
  res.writeHead(200, {
    "content-type": MIME[ext] ?? "application/octet-stream",
    "cache-control": file.includes("/assets/") ? "public, max-age=31536000, immutable" : "no-cache",
  });
  createReadStream(file).pipe(res);
  return true;
}

/* ---------------------------------- routes --------------------------------- */

async function handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
  cors(req, res);
  if (req.method === "OPTIONS") {
    res.writeHead(204).end();
    return;
  }
  const url = new URL(req.url ?? "/", "http://relay");
  const path = url.pathname;

  if (!path.startsWith("/api/")) {
    if (req.method === "GET" && serveStatic(path, res)) return;
    json(res, 404, { error: "not_found" });
    return;
  }

  if (path === "/api/health" && req.method === "GET") {
    json(res, 200, {
      ok: true,
      mode: config.mock ? "mock" : "live",
      model: config.model,
      agents: config.mock || agentsConfigured(),
      authRequired: Boolean(config.relayToken),
    });
    return;
  }

  if (!authorized(req)) {
    json(res, 401, { error: "unauthorized" });
    return;
  }

  // POST /api/chat -> SSE stream of HUD events for one turn.
  if (path === "/api/chat" && req.method === "POST") {
    const body = ChatBody.safeParse(await readJson(req));
    if (!body.success) return json(res, 400, { error: "bad_request", detail: body.error.issues });
    const sse = openSse(req, res);
    try {
      if (config.mock) await runMockChatTurn(body.data.text, sse.send, sse.signal);
      else await runChatTurn(body.data.conversationId, body.data.text, sse.send, sse.signal);
    } catch (err) {
      if (!sse.signal.aborted) {
        console.error("chat turn failed:", err);
        sse.send({ type: "phase", phase: "error", label: "Something went wrong" });
        sse.send({ type: "error", message: errorMessage(err), retryable: true });
      }
    } finally {
      sse.end();
    }
    return;
  }

  if (path === "/api/chat/reset" && req.method === "POST") {
    const body = ResetBody.safeParse(await readJson(req));
    if (!body.success) return json(res, 400, { error: "bad_request" });
    resetConversation(body.data.conversationId);
    return json(res, 200, { ok: true });
  }

  // Managed Agents runs.
  if (path === "/api/runs" && req.method === "GET") return json(res, 200, { runs: listRuns() });

  if (path === "/api/runs" && req.method === "POST") {
    const body = RunBody.safeParse(await readJson(req));
    if (!body.success) return json(res, 400, { error: "bad_request" });
    if (!config.mock && !agentsConfigured()) {
      return json(res, 409, {
        error: "agents_not_configured",
        detail: "Run `npm run setup-agent` and set CLAUDE_AGENT_ID and CLAUDE_ENVIRONMENT_ID.",
      });
    }
    const run = config.mock ? startMockAgentRun(body.data.task) : startAgentRun(body.data.task);
    return json(res, 201, { run: run.summary() });
  }

  const m = path.match(/^\/api\/runs\/([\w-]+)(?:\/(events|interrupt|message|decision))?$/);
  if (m) {
    const run = getRun(m[1]!);
    if (!run) return json(res, 404, { error: "run_not_found" });
    const action = m[2];
    if (!action && req.method === "GET") return json(res, 200, { run: run.summary() });
    if (action === "events" && req.method === "GET") {
      const sse = openSse(req, res);
      const unsubscribe = run.subscribe(sse.send);
      sse.signal.addEventListener("abort", unsubscribe);
      return;
    }
    if (req.method === "POST") {
      try {
        if (action === "interrupt") await run.controller?.interrupt();
        else if (action === "message") {
          const body = MessageBody.safeParse(await readJson(req));
          if (!body.success) return json(res, 400, { error: "bad_request" });
          await run.controller?.sendMessage(body.data.text);
        } else if (action === "decision") {
          const body = DecisionBody.safeParse(await readJson(req));
          if (!body.success) return json(res, 400, { error: "bad_request" });
          await run.controller?.decide(body.data.approvalId, body.data.allow);
        }
        return json(res, 200, { run: run.summary() });
      } catch (err) {
        return json(res, 502, { error: errorMessage(err) });
      }
    }
  }

  json(res, 404, { error: "not_found" });
}

export function startServer(port = config.port) {
  // With a key, whoever can reach this can spend it and start agents.
  if (!config.mock && (config.relayToken?.length ?? 0) < 16) {
    console.error("Set RELAY_TOKEN to a long random string first, like the output of: openssl rand -hex 24");
    process.exit(1);
  }
  const server = createServer((req, res) => {
    handle(req, res).catch((err: unknown) => {
      if (!res.headersSent) json(res, 500, { error: errorMessage(err) });
      else res.end();
    });
  });
  server.listen(port, config.host ?? (config.mock ? "127.0.0.1" : "0.0.0.0"), () => {
    const mode = config.mock ? "MOCK (no API key: scripted Claude streams)" : `LIVE (${config.model})`;
    console.log(`Claude for Glasses relay listening on http://localhost:${port}  mode=${mode}`);
    if (!config.relayToken) console.log("  warning: RELAY_TOKEN is not set; anyone who can reach this port can use it.");
  });
  return server;
}

if (import.meta.url === `file://${process.argv[1]}`) startServer();
