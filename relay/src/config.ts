import Anthropic from "@anthropic-ai/sdk";

export type Effort = "low" | "medium" | "high" | "xhigh" | "max";

function env(name: string): string | undefined {
  const v = process.env[name]?.trim();
  return v ? v : undefined;
}

function effort(name: string, fallback: Effort): Effort {
  const v = env(name);
  return v === "low" || v === "medium" || v === "high" || v === "xhigh" || v === "max"
    ? v
    : fallback;
}

const hasCredentials = Boolean(env("ANTHROPIC_API_KEY") || env("ANTHROPIC_AUTH_TOKEN"));

export const config = {
  port: Number(env("PORT") ?? 8787),
  /** The demo stays on this computer. With a key it has to be reachable, so it needs a token. */
  host: env("HOST"),
  /**
   * `mock` replays realistic, scripted Claude streams so the whole system can
   * be exercised without an API key. It turns on automatically when no
   * credential is set, or explicitly with CLAUDE_GLASSES_MOCK=1.
   */
  mock: env("CLAUDE_GLASSES_MOCK") === "1" || !hasCredentials,
  /** Shared secret the glasses send as `Authorization: Bearer <token>`. */
  relayToken: env("RELAY_TOKEN"),
  /**
   * Other websites allowed to call the relay from a browser (comma separated, `*` for any).
   * None by default: the relay serves the app itself, so it needs no other.
   */
  allowedOrigins: (env("ALLOWED_ORIGINS") ?? "").split(",").map((s) => s.trim()).filter(Boolean),

  model: env("CLAUDE_MODEL") ?? "claude-sonnet-5-6",
  /** Glasses chat is latency-sensitive: low effort keeps answers snappy. */
  chatEffort: effort("CLAUDE_CHAT_EFFORT", "low"),
  /** Let Claude search the web while answering. */
  webSearch: env("CLAUDE_WEB_SEARCH") !== "0",

  /** Managed Agents: created once by `npm run setup-agent`. */
  agentId: env("CLAUDE_AGENT_ID"),
  environmentId: env("CLAUDE_ENVIRONMENT_ID"),
  /** How long an approval prompt waits on the glasses before it is denied. */
  approvalTimeoutMs: Number(env("APPROVAL_TIMEOUT_MS") ?? 90_000),
  /** Auto mode: allow every step the agent would otherwise pause on. Commands run in Anthropic's cloud sandbox. */
  autoApprove: env("AGENT_AUTO_APPROVE") === "1",
};

let client: Anthropic | undefined;
export function anthropic(): Anthropic {
  // Zero-arg constructor: picks up ANTHROPIC_API_KEY / ANTHROPIC_AUTH_TOKEN / an `ant` profile.
  client ??= new Anthropic();
  return client;
}
