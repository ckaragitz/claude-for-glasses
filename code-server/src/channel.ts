// The live link to a Claude Code session that's open in your terminal.
//
// Claude Code starts this as an MCP server that is also a "channel"
// (https://code.claude.com/docs/en/channels-reference): what you say to the
// glasses is pushed into the running session, and its Allow / Deny prompts are
// relayed out. The prompt stays open in the terminal too; the first answer wins.
import { Server } from "@modelcontextprotocol/sdk/server/index.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { CallToolRequestSchema, ListToolsRequestSchema } from "@modelcontextprotocol/sdk/types.js";
import { randomUUID } from "node:crypto";
import { z } from "zod";

const base = process.env.GLASSES_URL ?? "http://127.0.0.1:8787";
const key = process.env.GLASSES_BRIDGE_KEY ?? "";
const session = process.env.GLASSES_SESSION ?? "";
const headers = { authorization: `Bearer ${key}`, "content-type": "application/json" };

type Inbox =
  | { type: "message"; text: string }
  | { type: "verdict"; id: string; allow: boolean }
  | { type: "answer"; id: string; answer: string };

const answers = new Map<string, (a: string) => void>();

const mcp = new Server(
  { name: "glasses", version: "0.1.0" },
  {
    capabilities: {
      experimental: { "claude/channel": {}, "claude/channel/permission": {} },
      tools: {},
    },
    instructions:
      "Messages in <channel source=\"glasses\"> are from the user, speaking to you from their smart glasses while away from this terminal. " +
      "Treat them like something typed here and carry on in this session. Speech recognition can garble names, so match them to the code. " +
      "Your final message is shown on a tiny display: lead with the outcome in one to three short sentences. " +
      "If you need a decision while they're away, call ask_glasses with short options instead of AskUserQuestion.",
  },
);

mcp.setRequestHandler(ListToolsRequestSchema, async () => ({
  tools: [{
    name: "ask_glasses",
    description: "Ask the user a question on their smart glasses and wait for the answer. Use it when they're away from the terminal and you can't continue without a decision.",
    inputSchema: {
      type: "object",
      properties: {
        question: { type: "string", description: "One short question" },
        options: { type: "array", items: { type: "string" }, maxItems: 3, description: "Up to three short answers, best first" },
      },
      required: ["question"],
    },
  }],
}));

mcp.setRequestHandler(CallToolRequestSchema, async (req) => {
  if (req.params.name !== "ask_glasses") throw new Error(`Unknown tool: ${req.params.name}`);
  const { question, options } = z.object({ question: z.string(), options: z.array(z.string()).optional() }).parse(req.params.arguments);
  const id = randomUUID();
  const answer = new Promise<string>((resolve) => {
    answers.set(id, resolve);
    setTimeout(() => resolve(""), 15 * 60_000).unref();
  });
  const sent = await post("question", { id, question, options: options ?? [] });
  const text = sent ? await answer : "";
  answers.delete(id);
  return { content: [{ type: "text", text: text || "No answer. Use your best judgement, or stop and wait for them." }] };
});

const PermissionRequest = z.object({
  method: z.literal("notifications/claude/channel/permission_request"),
  params: z.object({ request_id: z.string(), tool_name: z.string(), description: z.string(), input_preview: z.string() }),
});
mcp.setNotificationHandler(PermissionRequest, async ({ params }) => { await post("permission", params); });

async function post(path: string, body: unknown): Promise<boolean> {
  try {
    const r = await fetch(`${base}/v1/bridge/${session}/${path}`, { method: "POST", headers, body: JSON.stringify(body) });
    return r.ok;
  } catch {
    return false; // The server isn't running. The terminal works as usual without it.
  }
}

async function deliver(m: Inbox) {
  if (m.type === "message") {
    await mcp.notification({ method: "notifications/claude/channel", params: { content: m.text } });
  } else if (m.type === "verdict") {
    await mcp.notification({ method: "notifications/claude/channel/permission", params: { request_id: m.id, behavior: m.allow ? "allow" : "deny" } });
  } else {
    answers.get(m.id)?.(m.answer);
  }
}

/** Stays connected to the server for as long as this terminal session is open. */
async function link() {
  for (;;) {
    try {
      if (await post("hello", { cwd: process.env.GLASSES_CWD ?? process.cwd() })) {
        const r = await fetch(`${base}/v1/bridge/${session}/inbox`, { headers });
        let buf = "";
        const decoder = new TextDecoder();
        for await (const chunk of r.body!) {
          buf += decoder.decode(chunk as Uint8Array, { stream: true });
          for (let i; (i = buf.indexOf("\n\n")) >= 0; buf = buf.slice(i + 2)) {
            const frame = buf.slice(0, i);
            if (frame.startsWith("data: ")) await deliver(JSON.parse(frame.slice(6)) as Inbox);
          }
        }
      }
    } catch { /* dropped: try again */ }
    await new Promise((r) => setTimeout(r, 3000));
  }
}

if (!key || !session) {
  console.error("Start Claude Code with `claude-glasses` so this session can link to your glasses.");
  process.exit(1);
}
await mcp.connect(new StdioServerTransport());
process.stdin.on("end", () => process.exit(0));
void link();
