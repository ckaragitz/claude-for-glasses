// `claude-glasses`: Claude Code as usual, linked to your glasses.
// Every argument is passed through (`claude-glasses --continue` works).
import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { bridgeKey } from "./secrets.ts";

const here = dirname(fileURLToPath(import.meta.url));
const EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "Notification", "Stop"];

/** What gets added to the `claude` command. Holds no secrets: those travel in the environment. */
export function claudeArgs(url: string, rest: string[]): string[] {
  const hook = {
    type: "http",
    url: `${url}/v1/bridge/hook`,
    timeout: 3,
    headers: { authorization: "Bearer $GLASSES_BRIDGE_KEY", "x-glasses-session": "$GLASSES_SESSION" },
    allowedEnvVars: ["GLASSES_BRIDGE_KEY", "GLASSES_SESSION"],
  };
  const settings = {
    hooks: Object.fromEntries(EVENTS.map((e) => [e, [{ hooks: [hook] }]])),
    permissions: { allow: ["mcp__glasses__ask_glasses"] },
  };
  const env = Object.fromEntries(["GLASSES_URL", "GLASSES_BRIDGE_KEY", "GLASSES_SESSION", "GLASSES_CWD"].map((k) => [k, `\${${k}}`]));
  const mcp = { mcpServers: { glasses: { command: join(here, "../node_modules/.bin/tsx"), args: [join(here, "channel.ts")], env } } };
  return [
    "--settings", JSON.stringify(settings),
    "--mcp-config", JSON.stringify(mcp),
    // Custom channels are a research preview, and this is how Claude Code loads one of your own.
    "--dangerously-load-development-channels", "server:glasses",
    ...rest,
  ];
}

export function launchEnv(token: string, url: string): NodeJS.ProcessEnv {
  const { CODE_SERVER_TOKEN: _, ...env } = process.env;
  return { ...env, GLASSES_URL: url, GLASSES_BRIDGE_KEY: bridgeKey(token), GLASSES_SESSION: randomUUID(), GLASSES_CWD: process.cwd() };
}

function pairingToken(): string | undefined {
  if (process.env.CODE_SERVER_TOKEN) return process.env.CODE_SERVER_TOKEN;
  const file = join(homedir(), ".claude-code-server.env");
  return existsSync(file) ? /^CODE_SERVER_TOKEN=(.+)$/m.exec(readFileSync(file, "utf8"))?.[1]?.trim() : undefined;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const token = pairingToken();
  if (!token) {
    console.error("Run code-server/deploy/mac/install.sh first, so this Mac is paired with your glasses.");
    process.exit(1);
  }
  const url = process.env.GLASSES_URL ?? `http://127.0.0.1:${process.env.PORT ?? 8787}`;
  const p = spawn(process.env.CLAUDE_BIN ?? "claude", claudeArgs(url, process.argv.slice(2)), { stdio: "inherit", env: launchEnv(token, url) });
  // The terminal sends Ctrl-C to both of us; Claude Code decides what it means.
  process.on("SIGINT", () => {});
  p.on("error", (e) => { console.error(e.message); process.exit(1); });
  p.on("exit", (code, signal) => process.exit(signal ? 1 : code ?? 0));
}
