// The "glasses" connector in the Claude app: how a Cowork session talks to the wearer.
// The Claude app starts this on the Mac. It only talks to the server on this machine, with
// the bridge key, which can post updates and questions but can't approve anything.
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";
import { pairingToken } from "./pair.ts";
import { bridgeKey } from "./secrets.ts";

const base = process.env.GLASSES_URL ?? "http://127.0.0.1:8787";
const token = pairingToken();

async function call(action: string, body: unknown) {
  let text: string;
  try {
    const r = await fetch(`${base}/v1/bridge/cowork/${action}`, {
      method: "POST",
      headers: { authorization: `Bearer ${token ? bridgeKey(token) : ""}`, "content-type": "application/json" },
      body: JSON.stringify(body),
    });
    const j = (await r.json()) as { said?: string[]; error?: string };
    text = !r.ok ? `The glasses can't be reached: ${j.error ?? r.status}. Carry on without them.`
      : j.said?.length ? `From the wearer, spoken aloud:\n${j.said.map((s) => `- ${s}`).join("\n")}`
      : action === "update" ? "Shown on the glasses."
      : "Nothing yet. Call wait_for_me again, up to about ten times in a row, then stop and finish your turn.";
  } catch {
    text = "The glasses can't be reached. Carry on without them.";
  }
  return { content: [{ type: "text" as const, text }] };
}

const session = z.string().describe("The session code from the wearer's first message");
const mcp = new McpServer({ name: "glasses", version: "0.1.0" }, {
  instructions: "Reaches the user on their smart glasses. Use it only when their message gives you a glasses session code. The display is tiny, so keep everything short.",
});
mcp.registerTool("send_update", {
  description: "Show the wearer how it's going. One short sentence. Returns anything they've said since.",
  inputSchema: { session, text: z.string(), finished: z.boolean().optional().describe("True when this turn's work is ready to look at") },
}, (a) => call("update", a));
mcp.registerTool("ask_me", {
  description: "Ask the wearer something only they can decide, then wait for the answer.",
  inputSchema: { session, question: z.string().describe("One short question"), options: z.array(z.string()).max(3).optional().describe("Up to three short answers, best first") },
}, (a) => call("ask", a));
mcp.registerTool("wait_for_me", {
  description: "Wait up to 50 seconds for the wearer to say something, such as a change they want.",
  inputSchema: { session },
}, (a) => call("wait", a));

await mcp.connect(new StdioServerTransport());
process.stdin.on("end", () => process.exit(0));
