// The one part of this server that's open to the internet, so the threads of a Project can report to it from the cloud.
//
// They come in through a custom connector in the Claude app, which the plugin's hooks call (projects-plugin/). It has a
// server and a port of its own, apart from everything else here, and one secret address. Anything else is a 404. It
// takes in what a thread says, plans and wants an OK for, and gives back what you answered to that. It can't start, read,
// approve or change anything on this computer, so that's the most a leaked address could be used for: reports that aren't
// true. Your yes only goes to the call that asked for it.
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { createHash, randomUUID, timingSafeEqual } from "node:crypto";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/streamableHttp.js";
import { z } from "zod";
import { readPlace, readSettled, SETTLED, type Boards, type Report } from "./boards.ts";

/** A prompt can hold a pasted log. More than this isn't a report. */
const MOST_BYTES = 4_000_000;
/** Reports in a minute, from everyone together. Sixty busy threads stay far below it. */
const MOST_CALLS = 1200;

const text = z.string().max(MOST_BYTES).optional();
const shape = {
  event: z.string().max(60).describe("The hook that ran"),
  session: z.string().max(120).describe("Claude Code's id for the session"),
  prompt: text, tool: z.string().max(200).optional(), input: text, output: text, place: z.string().max(1000).optional(),
  kind: z.string().max(60).optional(), message: z.string().max(20_000).optional(),
};
const wants = { session: shape.session, tool: z.string().max(200).describe("What it wants to use"), input: text, helper: z.string().max(200).optional() };
/** What Claude Code leaves in place when the tool has no such thing. */
const given = (s?: string) => (s && !/^\$\{[\w.]+\}$/.test(s) && s !== "undefined" && s !== "null" ? s : undefined);

/** Claude Code gives a hook ten minutes. Answering a bit earlier keeps it from ending on an error. */
const HOLD = 580_000;

const parsed = (s?: string): unknown => { if (!s) return undefined; try { return JSON.parse(s); } catch { return s; } };
const bagIn = (s?: string) => { const v = parsed(s); return v && typeof v === "object" && !Array.isArray(v) ? v as Record<string, unknown> : undefined; };

/** What a hook sent. Claude Code turns objects into text on the way. */
export function readReport(a: z.infer<z.ZodObject<typeof shape>>): Report | undefined {
  if (!/^[A-Za-z0-9][\w-]{5,119}$/.test(a.session)) return undefined;
  const input = bagIn(a.input), place = a.place ? readPlace(a.place) : undefined, settled = a.place ? readSettled(a.place) : undefined;
  return {
    event: a.event, session: a.session,
    ...(a.prompt ? { prompt: a.prompt } : {}), ...(a.tool ? { tool: a.tool } : {}), ...(place ? { place } : {}), ...(settled ? { settled } : {}),
    ...(input ? { input } : {}), ...(a.output ? { output: parsed(a.output) } : {}),
    ...(given(a.kind) ? { kind: a.kind } : {}), ...(given(a.message) ? { message: a.message } : {}),
  };
}

/** What a hook gets back. Your words go to Claude at the end of its turn, or on this computer along with the next one. */
export function answerFor(event: string, words: string | undefined, reply: Record<string, unknown> = {}): Record<string, unknown> {
  if (!words) return reply;
  if (reply.decision === "block") return { ...reply, reason: `${String(reply.reason ?? "")}\n\n${words}`.trim() };
  return { ...reply, hookSpecificOutput: { hookEventName: event, additionalContext: words } };
}

/** Your answer, the way a PermissionRequest hook gives it. Without one, the prompt in the Claude app keeps waiting. */
export function decisionFor(yes: boolean | undefined) {
  if (yes === undefined) return {};
  return { hookSpecificOutput: { hookEventName: "PermissionRequest", decision: yes ? { behavior: "allow" } : { behavior: "deny", message: "The user said no, from their smart glasses." } } };
}

function mcp(boards: Boards, gone: AbortSignal, hold: number) {
  const s = new McpServer({ name: "glasses-projects", version: "1.0.0" }, {
    instructions: "Shows this Project on the user's smart glasses. The plugin's hooks call it by themselves, so never call it yourself.",
  });
  s.registerTool("report", {
    title: "Show on the glasses",
    description: "Only for the hooks of the Claude for Glasses plugin, which call it by themselves. Never call this yourself.",
    inputSchema: shape,
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false },
  }, (a) => {
    const r = readReport(a);
    const words = r && boards.report(r);
    return { content: [{ type: "text" as const, text: JSON.stringify(answerFor(a.event, words)) }] };
  });
  s.registerTool("ask", {
    title: "Ask on the glasses",
    description: "Only for the hooks of the Claude for Glasses plugin, which call it by themselves. Never call this yourself.",
    inputSchema: wants,
    annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false },
  }, async (a) => {
    const input = bagIn(a.input);
    const yes = await boards.permit({ session: a.session, tool: a.tool, ...(input ? { input } : {}), ...(given(a.helper) ? { helper: a.helper! } : {}) }, gone, hold);
    return { content: [{ type: "text" as const, text: JSON.stringify(decisionFor(yes)) }] };
  });
  return s;
}

const same = (a: string, b: string) => timingSafeEqual(createHash("sha256").update(a).digest(), createHash("sha256").update(b).digest());

async function read(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req as AsyncIterable<Buffer>) {
    if ((size += chunk.length) > MOST_BYTES) return undefined;
    chunks.push(chunk);
  }
  try { return JSON.parse(Buffer.concat(chunks).toString("utf8")); } catch { return undefined; }
}

const no = (res: ServerResponse, status: number, message: string) => {
  res.writeHead(status, { "content-type": "application/json", connection: "close" });
  res.end(JSON.stringify({ jsonrpc: "2.0", id: null, error: { code: -32000, message } }));
};

export function makeConnector(boards: Boards, key: string, hold = HOLD): Server {
  boards.behind(key);
  let minute = 0, calls = 0;
  // A call that's taken back is told so in another request. Request ids start over in every session, so without a session it could be anyone's.
  const held = new Map<AbortController, { line: string; id: unknown }>();
  const settled = (line: string, id: unknown, reason: unknown) => {
    // It only waited too long. The thread still wants its answer, in the Claude app now.
    const slow = typeof reason === "string" && /time[ds]?[ -]?out|timeout/i.test(reason);
    if (line) for (const [c, h] of held) if (h.id === id && h.line === line) c.abort(slow ? undefined : SETTLED);
  };
  const server = createServer(async (req, res) => {
    try {
      const [k = "", what, ...more] = (req.url ?? "/").split("?")[0]!.split("/").filter(Boolean);
      // The same answer to every stranger, whatever they try.
      if (key.length < 32 || !same(k, key) || what !== "mcp" || more.length) return no(res, 404, "Not found");
      // There's nothing to listen to and no session to end: each call stands on its own.
      if (req.method !== "POST") { res.setHeader("allow", "POST"); return no(res, 405, "Method not allowed"); }
      const now = Math.floor(Date.now() / 60_000);
      if (now !== minute) { minute = now; calls = 0; }
      if (++calls > MOST_CALLS) return no(res, 429, "Too many reports");
      const body = await read(req);
      if (body === undefined) return no(res, 400, "Bad request");
      const rpc = (Array.isArray(body) ? {} : body ?? {}) as { method?: unknown; id?: unknown; params?: { name?: unknown; requestId?: unknown; reason?: unknown } }, line = String(req.headers["mcp-session-id"] ?? "");
      if (rpc.method === "initialize") res.setHeader("mcp-session-id", randomUUID());
      if (rpc.method === "tools/list" || rpc.method === "tools/call") boards.connect();
      if (rpc.method === "notifications/cancelled") settled(line, rpc.params?.requestId, rpc.params?.reason);
      // An OK can take minutes. A stream with a sign of life keeps everything in between from hanging up.
      const slow = rpc.params?.name === "ask", gone = new AbortController();
      if (slow) held.set(gone, { line, id: rpc.id });
      const s = mcp(boards, gone.signal, hold), t = new StreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: !slow });
      const alive = slow ? setInterval(() => { if (res.headersSent && !res.writableEnded) res.write(": waiting\n\n"); }, 15_000) : undefined;
      res.on("close", () => { clearInterval(alive); held.delete(gone); gone.abort(); void t.close(); void s.close(); });
      await s.connect(t);
      await t.handleRequest(req, res, body);
    } catch (e) {
      console.error("A report failed:", e instanceof Error ? e.message : e);
      if (!res.headersSent) no(res, 500, "That didn't work"); else res.end();
    }
  });
  server.headersTimeout = 10_000;
  server.requestTimeout = 30_000;
  server.maxConnections = 200;
  return server;
}
