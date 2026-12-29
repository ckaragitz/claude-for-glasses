// `claude-glasses`: Claude Code as usual, linked to your glasses.
// Every argument is passed through (`claude-glasses --continue` works).
//
// `claude-glasses projects`: lets your Projects in the Claude app work in this folder,
// with their threads on your glasses. It's `claude remote-control` with our hooks.
import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync, writeFileSync, chmodSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { isMain } from "./main.ts";
import { pairingToken } from "./pair.ts";
import { bridgeKey } from "./secrets.ts";

const here = dirname(fileURLToPath(import.meta.url));
const EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "Notification", "Stop"];

const THREAD_EVENTS = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest", "Notification", "Stop", "StopFailure", "Interrupt", "SessionEnd"];

/**
 * Settings for the threads a Project runs here. They take a file, and don't promise to pass on our environment,
 * so the bridge key goes in the file. It can report and ask, but never approve.
 */
export function threadSettings(url: string, key: string, rest: string[] = []) {
  const hook = (e: string) => ({
    type: "http", url: `${url}/v1/bridge/thread`, headers: { authorization: `Bearer ${key}` },
    // An approval waits for you. Everything else is over in a moment.
    timeout: e === "PermissionRequest" ? 3600 : e === "SessionEnd" ? 1 : 3,
  });
  return {
    hooks: Object.fromEntries(THREAD_EVENTS.map((e) => [e, [{ hooks: [hook(e)] }]])),
    // What a Project's threads get anyway, unless they're given a settings file.
    ...(rest.some((a) => a.startsWith("--permission-mode")) ? {} : { permissions: { defaultMode: "auto" } }),
  };
}

export function threadArgs(file: string, rest: string[], git: boolean): string[] {
  const own = rest.some((a) => /^(--spawn(=.*)?|-c|--continue|--session-id(=.*)?)$/.test(a));
  // Each thread gets its own copy of a git project, so two of them never trip over each other.
  return ["remote-control", "--settings", file, ...(own ? [] : ["--spawn", git ? "worktree" : "same-dir", "--no-create-session-in-dir"]), ...rest];
}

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
  if (/^(accept-program|agents|attach|auth|auto-mode|config|daemon|doctor|gateway|help|import|install|kill|logs|mcp|plugins?|purge|remote-control|respawn|rm|setup-token|stop|ultrareview|update|upgrade)$/.test(rest[0] ?? "")) return true;
  const flags = rest.includes("--") ? rest.slice(0, rest.indexOf("--")) : rest;
  return flags.some((a) => ["-p", "--print", "--bg", "--background", "--cloud", "-v", "--version", "-h", "--help"].includes(a));
}

export function launchEnv(token: string, url: string): NodeJS.ProcessEnv {
  const { CODE_SERVER_TOKEN: _, ...env } = process.env;
  return { ...env, GLASSES_URL: url, GLASSES_BRIDGE_KEY: bridgeKey(token), GLASSES_SESSION: randomUUID(), GLASSES_CWD: process.cwd() };
}

if (isMain(import.meta.url)) {
  const projects = process.argv[2] === "projects";
  const rest = process.argv.slice(projects ? 3 : 2);
  const plain = plainRun(rest);
  const token = pairingToken();
  if (!token && !plain) {
    console.error("Run code-server/deploy/mac/install.sh first, so this Mac is paired with your glasses.");
    process.exit(1);
  }
  const url = process.env.GLASSES_URL ?? `http://127.0.0.1:${process.env.PORT ?? 8787}`;
  const args = () => {
    if (!projects) return plain ? rest : claudeArgs(url, rest);
    if (plain) return ["remote-control", ...rest];
    const file = join(homedir(), ".claude-glasses-projects.json");
    writeFileSync(file, JSON.stringify(threadSettings(url, bridgeKey(token!), rest), null, 2), { mode: 0o600 });
    chmodSync(file, 0o600);
    console.log("Your Projects can work in this folder now, and you'll see their threads on your glasses.\nIn the Project, choose Work locally from the + menu and pick this folder. Leave this window open.\n");
    return threadArgs(file, rest, existsSync(join(process.cwd(), ".git")));
  };
  const p = spawn(process.env.CLAUDE_BIN ?? "claude", args(), { stdio: "inherit", env: plain || projects ? process.env : launchEnv(token!, url) });
  // The terminal sends Ctrl-C to both of us; Claude Code decides what it means.
  process.on("SIGINT", () => {});
  p.on("error", (e) => { console.error(e.message); process.exit(1); });
  p.on("exit", (code, signal) => process.exit(signal ? 1 : code ?? 0));
}
