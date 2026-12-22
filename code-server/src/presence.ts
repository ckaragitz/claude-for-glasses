// Is the wearer at the keyboard? Alerts for terminal sessions wait until they
// step away, so the glasses stay quiet while they're sitting at the Mac.
import { execFile } from "node:child_process";
import { promisify } from "node:util";

const run = promisify(execFile);

/** Seconds since the last key press or mouse move, or null when it can't be known (treated as away). */
export async function idleSeconds(): Promise<number | null> {
  if (process.platform !== "darwin") return null;
  try {
    const { stdout } = await run("/usr/sbin/ioreg", ["-c", "IOHIDSystem", "-d", "4", "-r"], { timeout: 3000, maxBuffer: 4_000_000 });
    return parseIdle(stdout);
  } catch {
    return null;
  }
}

export function parseIdle(ioreg: string): number | null {
  const ns = /"HIDIdleTime"\s*=\s*(\d+)/.exec(ioreg)?.[1];
  return ns ? Number(ns) / 1e9 : null;
}
