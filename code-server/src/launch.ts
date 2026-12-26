// `claude-glasses`: Claude Code as usual, linked to your glasses.
// Every argument is passed through (`claude-glasses --continue` works).
import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { isMain } from "./main.ts";
import { pairingToken } from "./pair.ts";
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
    // First, or the channels flag below would take a prompt as one of its values.
    ...rest,
    "--settings", JSON.stringify(settings),
    "--mcp-config", JSON.stringify(mcp),
    // Custom channels are a research preview, and this is how Claude Code loads one of your own.
    "--dangerously-load-development-channels", "server:glasses",
  ];
}

/**
 * Claude Code's own commands and one-off questions run as they are, so `claude-glasses` can stand in for `claude`.
 * Background sessions don't take channels.
 */
export function plainRun(rest: string[]): boolean {
  if (/^(accept-program|agents|attach|auth|auto-mode|config|daemon|doctor|gateway|help|import|install|kill|logs|mcp|plugins?|purge|respawn|rm|setup-token|stop|ultrareview|update|upgrade)$/.test(rest[0] ?? "")) return true;
  const flags = rest.includes("--") ? rest.slice(0, rest.indexOf("--")) : rest;
  return flags.some((a) => ["-p", "--print", "--bg", "--background", "--cloud", "-v", "--version", "-h", "--help"].includes(a));
}

export function launchEnv(token: string, url: string): NodeJS.ProcessEnv {
  const { CODE_SERVER_TOKEN: _, ...env } = process.env;
  return { ...env, GLASSES_URL: url, GLASSES_BRIDGE_KEY: bridgeKey(token), GLASSES_SESSION: randomUUID(), GLASSES_CWD: process.cwd() };
}

if (isMain(import.meta.url)) {
  const rest = process.argv.slice(2);
  const plain = plainRun(rest);
  const token = pairingToken();
  if (!token && !plain) {
    console.error("Run code-server/deploy/mac/install.sh first, so this Mac is paired with your glasses.");
    process.exit(1);
  }
  const url = process.env.GLASSES_URL ?? `http://127.0.0.1:${process.env.PORT ?? 8787}`;
  const p = spawn(process.env.CLAUDE_BIN ?? "claude", plain ? rest : claudeArgs(url, rest), { stdio: "inherit", env: plain ? process.env : launchEnv(token!, url) });
  // The terminal sends Ctrl-C to both of us; Claude Code decides what it means.
  process.on("SIGINT", () => {});
  p.on("error", (e) => { console.error(e.message); process.exit(1); });
  p.on("exit", (code, signal) => process.exit(signal ? 1 : code ?? 0));
}
