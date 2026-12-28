// Opens a new Cowork session in the Claude app on this Mac, with the message
// already filled in, and presses Return once the wearer has said to send it.
// Claude's link only fills the message in: https://support.claude.com/en/articles/14729294
//
// Cowork reports back through a small local connector (glasses-connector.ts), which
// `npm run cowork` adds to the Claude app. Without it, the glasses stop at "sent".
import { execFile } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, readFileSync, realpathSync, renameSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { isMain } from "./main.ts";

const run = promisify(execFile);
const CLAUDE = "com.anthropic.claudefordesktop";
/** Claude cuts the message off at roughly 14,000 characters. */
const LIMIT = 13_500;

export type Sent = "sent" | "locked" | "not-in-front" | "not-allowed";

export interface Cowork {
  /** Opens the session. `running` is false when the app had to launch first. */
  open(message: string, footer?: string): Promise<{ running: boolean }>;
  send(running: boolean): Promise<Sent>;
  /** A locked Mac can open Cowork but not send. */
  locked(): Promise<boolean>;
  /** Whether macOS lets this helper press Return in the Claude app. */
  allowed(): Promise<boolean>;
  /** Whether the Claude app has the connector that lets Cowork answer. */
  linked(): boolean;
}

/** Opens a new chat with the message filled in. A chat knows what Claude remembers about its user. */
export const chatLink = (message: string) => `claude://claude.ai/new?q=${encodeURIComponent([...message].slice(0, LIMIT).join(""))}`;

export function coworkLink(message: string, footer = ""): { url: string; cut: boolean } {
  const chars = [...message];
  const room = LIMIT - [...footer].length;
  const cut = chars.length > room;
  return { url: `claude://cowork/new?q=${encodeURIComponent((cut ? chars.slice(0, room).join("") : message) + footer)}`, cut };
}

/** "Send", "send it", "start", "yes, go ahead"… Anything unclear isn't a yes. */
export function choice(answer: string): "send" | "open" | "no" {
  const t = answer.toLowerCase().replace(/[^a-z' ]/g, " ").replace(/\s+/g, " ").trim();
  if (/\b(just|only) open\b|^(please )?open( it)?( please)?$/.test(t)) return "open";
  if (/\b(no|not|don't|dont|cancel|never|stop|wait|hold|but|back|over|change|first|instead|unless)\b/.test(t)) return "no";
  const yes = "yes|yeah|yep|yup|sure|ok|okay|please|absolutely|definitely|perfect|great|sounds good|looks good|go for it|go ahead|let's do it|lets do it|let's go|do it|send|send it|start|start it|go|begin|submit|submit it|now|right now|to cowork|thanks|claude";
  return new RegExp(`^(${yes})( (${yes}))*$`).test(t) ? "send" : "no";
}

const PRESS = `
tell application "System Events"
  set front to bundle identifier of (first application process whose frontmost is true)
  if front is not "${CLAUDE}" then return "not-in-front"
  key code 36
  return "sent"
end tell`;

const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));

export class ClaudeDesktop implements Cowork {
  constructor(private exec: (cmd: string, args: string[]) => Promise<string> = async (c, a) => (await run(c, a, { timeout: 15_000, maxBuffer: 4_000_000 })).stdout,
              private pause = wait) {}

  linked() { return isLinked(); }

  async locked() {
    const io = await this.exec("/usr/sbin/ioreg", ["-n", "Root", "-d", "1"]).catch(() => "");
    return /"CGSSessionScreenIsLocked"\s*=\s*Yes/.test(io);
  }

  async allowed() {
    // The first time, macOS asks on the Mac whether this helper may control System Events.
    try { return (await this.exec("/usr/bin/osascript", ["-e", 'tell application "System Events" to return UI elements enabled'])).trim() === "true"; } catch { return false; }
  }

  async open(message: string, footer = "") { return this.follow(coworkLink(message, footer).url); }

  async openChat(message: string) { return this.follow(chatLink(message)); }

  private async follow(url: string) {
    const running = (await this.exec("/usr/bin/lsappinfo", ["info", "-only", "pid", "-app", CLAUDE]).catch(() => "")).includes("pid");
    await this.exec("/usr/bin/open", ["-b", CLAUDE, url]);
    return { running };
  }

  async send(running: boolean): Promise<Sent> {
    // Give the new session time to appear, so Return lands in its message box.
    await this.pause(running ? 3000 : 10_000);
    // Never type at a lock screen.
    if (await this.locked()) return "locked";
    try {
      return (await this.exec("/usr/bin/osascript", ["-e", PRESS])).trim() === "sent" ? "sent" : "not-in-front";
    } catch {
      return "not-allowed"; // macOS hasn't been told this helper may press keys
    }
  }
}

/** Added to the end of the message, so Claude knows which run on the glasses is this one. */
export const footer = (code: string) => `

---
I'm away from my computer, wearing smart glasses. Use the "glasses" connector with session code ${code}: send_update as you make progress, ask_me when only I can decide, and when you finish a turn send_update with finished set to true, then wait_for_me for what I want changed.`;

// Setting up the connector ----------------------------------------------------

const CONFIG = join(homedir(), "Library/Application Support/Claude/claude_desktop_config.json");
const NAME = "glasses";
const here = dirname(fileURLToPath(import.meta.url));

function read(file: string): Record<string, any> {
  return existsSync(file) ? JSON.parse(readFileSync(file, "utf8") || "{}") : {};
}

export function isLinked(file = CONFIG): boolean {
  try { return Boolean(read(file).mcpServers?.[NAME]); } catch { return false; }
}

/** Homebrew keeps each version of Node in its own folder and removes old ones. Its link to the latest stays put. */
export function steady(node: string, real = realpathSync): string {
  const [, prefix] = /^(.+)\/Cellar\/node[^/]*\/[^/]+\/bin\/node$/.exec(node) ?? [];
  try { return prefix && real(`${prefix}/bin/node`) === node ? `${prefix}/bin/node` : node; } catch { return node; }
}

/** Adds the connector to the Claude app's config, keeping everything else and a copy of the old file. */
export function link(file = CONFIG) {
  const config = read(file); // a file we can't read throws here, before anything is written
  const entry = { command: steady(process.execPath), args: ["--import", join(here, "../node_modules/tsx/dist/loader.mjs"), join(here, "glasses-connector.ts")] };
  const had = Boolean(config.mcpServers?.[NAME]);
  config.mcpServers = { ...config.mcpServers, [NAME]: entry };
  mkdirSync(dirname(file), { recursive: true });
  // Only the first time, so the copy stays the one from before.
  if (existsSync(file) && !had) copyFileSync(file, `${file}.before-glasses`);
  writeFileSync(`${file}.new`, JSON.stringify(config, null, 2) + "\n", { mode: 0o600 });
  renameSync(`${file}.new`, file);
}

if (isMain(import.meta.url)) {
  if (process.platform !== "darwin") { console.error("Run this on the Mac with the Claude app."); process.exit(1); }
  link();
  console.log("Added the glasses connector to the Claude app. Quit Claude and open it again to load it.");
}
