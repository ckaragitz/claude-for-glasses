// Starts Claude Code sessions in Anthropic's cloud with this machine's own
// `claude --cloud`, so they run on the wearer's plan and carry on with the
// laptop shut. The CLI wants a terminal for that, so it gets a pseudo one.
import { execFile, spawn } from "node:child_process";
import { promisify } from "node:util";

const run = promisify(execFile);
const URL_RE = /https:\/\/claude\.ai\/code\/((?:session|cse)_[A-Za-z0-9]+)/;
const ANSI = /\u001b(?:\[[0-?]*[ -/]*[@-~]|\][^\u0007]*(?:\u0007|\u001b\\)|[@-Z\\-_])/g;

export interface CloudSession { id: string; url: string }

export interface Cloud {
  start(task: string, cwd: string): Promise<CloudSession>;
  send(id: string, text: string): Promise<void>;
}

const quote = (s: string) => `'${s.replaceAll("'", `'\\''`)}'`;

export class ClaudeCloud implements Cloud {
  constructor(private bin = "claude", private timeoutMs = 90_000) {}

  start(task: string, cwd: string): Promise<CloudSession> {
    // BSD script (macOS) takes the command as arguments; util-linux takes one string.
    const args = process.platform === "darwin"
      ? ["-q", "/dev/null", this.bin, "--cloud", task]
      : ["-qec", [this.bin, "--cloud", task].map(quote).join(" "), "/dev/null"];
    return new Promise((resolve, reject) => {
      // Node's own pipes are sockets, and macOS's `script` won't start on one. `cat` gives it a real pipe that stays open.
      const p = spawn("/bin/sh", ["-c", 'cat | { script "$@"; kill 0; }', "sh", ...args], { cwd, stdio: ["pipe", "pipe", "pipe"], detached: true });
      let out = "";
      let settled = false;
      const stop = () => { try { process.kill(-p.pid!, "SIGTERM"); } catch { /* already gone */ } };
      const finish = (fn: () => void) => { if (settled) return; settled = true; clearTimeout(timer); fn(); };
      const timer = setTimeout(() => finish(() => { stop(); reject(new Error(why(out))); }), this.timeoutMs);
      const read = (d: Buffer) => {
        out = (out + d.toString()).slice(-20_000);
        const m = URL_RE.exec(out.replace(ANSI, ""));
        // The session exists once its link is printed. Give the CLI a moment to finish up, then let go.
        if (m) finish(() => { setTimeout(stop, 3000).unref(); resolve({ id: m[1]!, url: m[0] }); });
      };
      p.stdout.on("data", read);
      p.stderr.on("data", read);
      p.on("error", (e) => finish(() => reject(e)));
      p.on("close", () => finish(() => reject(new Error(why(out)))));
    });
  }

  async send(id: string, text: string): Promise<void> {
    // Words that start with a dash would be read as an option.
    await run(this.bin, ["-p", text.replace(/^-/, " -"), "--cloud", id, "--output-format", "json"], { timeout: 60_000 });
  }
}

/** The CLI's own last line, which usually says what to fix (sign in, connect GitHub…). */
function why(out: string) {
  const last = out.replace(ANSI, "").split(/[\r\n]+/).map((l) => l.trim()).filter(Boolean).pop();
  return `Couldn't start a cloud session${last ? `: ${last.slice(0, 160)}` : "."}`;
}
