/**
 * One-time control-plane setup for Claude Managed Agents.
 *
 * Creates (1) a cloud environment and (2) a versioned "Glasses Agent", then
 * prints the IDs to put in the relay's environment. Run it once, not per request:
 *
 *   ANTHROPIC_API_KEY=... npm run setup-agent
 *   ANTHROPIC_API_KEY=... AGENT_WEB=1 npm run setup-agent   # let the agent use the web
 *
 * AGENT_WEB=1 turns on web_search/web_fetch AND gives the sandbox unrestricted
 * network egress (the web tools only reach hosts the environment allows).
 * Keep secrets out of the sandbox if you enable it.
 */
import Anthropic from "@anthropic-ai/sdk";

const client = new Anthropic();
const web = process.env.AGENT_WEB === "1";
const model = process.env.CLAUDE_MODEL ?? "claude-opus-5-5";

const SYSTEM = `You are a capable agent the wearer kicked off from their Meta Ray-Ban Display glasses.
They will glance at your progress on a tiny heads-up display, so:
- Work autonomously; do not ask clarifying questions unless the task is impossible without an answer.
- Your final message is read on the glasses: lead with the outcome in 1-3 short plain sentences, no markdown.
- Save any long output (reports, code, data) to files in /mnt/session/outputs/ and mention the file name.`;

const environment = await client.beta.environments.create({
  name: "claude-for-glasses",
  config: web
    ? { type: "cloud", networking: { type: "unrestricted" } }
    : { type: "cloud", networking: { type: "limited", allow_package_managers: true, allow_mcp_servers: true } },
});

const agent = await client.beta.agents.create({
  name: "Glasses Agent",
  description: "Agent launched by voice from Meta Ray-Ban Display glasses",
  model,
  system: SYSTEM,
  tools: [
    {
      type: "agent_toolset_20260401",
      // `auto`: the server lets safe calls through and pauses risky ones; the
      // relay turns a pause into an Allow / Deny card on the glasses.
      default_config: { enabled: true, permission_policy: { type: "auto" } },
      configs: [
        { name: "web_fetch", enabled: web },
        { name: "web_search", enabled: web },
      ],
    },
  ],
});

console.log("\nCreated. Add these to the relay's environment (.env):\n");
console.log(`CLAUDE_ENVIRONMENT_ID=${environment.id}`);
console.log(`CLAUDE_AGENT_ID=${agent.id}`);
console.log(`\nWeb tools: ${web ? "ON (unrestricted sandbox egress)" : "off (re-run with AGENT_WEB=1 to enable)"}`);
