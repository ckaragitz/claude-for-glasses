// The one part of this server that's open to the internet, so the threads of a Project can report to it from the cloud.
//
// They come in through a custom connector in the Claude app, which the plugin's hooks call (projects-plugin/). It has a
// server and a port of its own, apart from everything else here, and one secret address. Anything else is a 404. It
// takes in what a thread says and plans, and gives back what you said to that thread. It can't start, read, approve or
// change anything on this computer, so that's the most a leaked address could be used for: reports that aren't true.
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { createHash, timingSafeEqual } from "node:crypto";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/streamableHttp.js";
import { z } from "zod";
import { readPlace, type Boards, type Report } from "./boards.ts";

/** A prompt can hold a pasted log. More than this isn't a report. */
const MOST_BYTES = 4_000_000;
/** Reports in a minute, from everyone together. Sixty busy threads stay far below it. */
const MOST_CALLS = 1200;

const text = z.string().max(MOST_BYTES).optional();
const shape = {
  event: z.string().max(60).describe("The hook that ran"),
  session: z.string().max(120).describe("Claude Code's id for the session"),
  prompt: text, tool: z.string().max(200).optional(), input: text, output: text, place: z.string().max(1000).optional(), again: z.string().max(10).optional(),
};

/** What a hook sent. Claude Code turns objects into text on the way. */
export function readReport(a: z.infer<z.ZodObject<typeof shape>>): Report | undefined {
  if (!/^[A-Za-z0-9][\w-]{5,119}$/.test(a.session)) return undefined;
  const parsed = (s?: string): unknown => { if (!s) return undefined; try { return JSON.parse(s); } catch { return s; } };
  const input = parsed(a.input), place = a.place ? readPlace(a.place) : undefined;
  return {
    event: a.event, session: a.session, again: a.again === "true",
    ...(a.prompt ? { prompt: a.prompt } : {}), ...(a.tool ? { tool: a.tool } : {}), ...(place ? { place } : {}),
    ...(input && typeof input === "object" && !Array.isArray(input) ? { input: input as Record<string, unknown> } : {}), ...(a.output ? { output: parsed(a.output) } : {}),
  };
}

/** What a hook gets back. Your words go to Claude at the end of its turn, or along with the next one. */
export function answerFor(event: string, words: string | undefined) {
  return words ? { hookSpecificOutput: { hookEventName: event, additionalContext: words } } : {};
}

function mcp(boards: Boards) {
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

export function makeConnector(boards: Boards, key: string): Server {
  let minute = 0, calls = 0;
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
      const s = mcp(boards), t = new StreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true });
      res.on("close", () => { void t.close(); void s.close(); });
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
