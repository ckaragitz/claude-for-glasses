import { createHmac, randomBytes } from "node:crypto";
import { readFileSync, renameSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

/**
 * Terminal sessions report in with this derived key, never the pairing token.
 * It can post progress, raise a question, and read what the wearer shares of their
 * memory, but it can't approve anything, so Claude couldn't use it to say yes to itself.
 */
export function bridgeKey(pairingToken: string) {
  return createHmac("sha256", pairingToken).update("glasses-bridge-v1").digest("hex");
}

/**
 * Shows that facts come from the daily task that keeps the two memories in step. Only that task's own instructions
 * have it, so a chat that read a web page can't get something saved without a yes.
 */
export function syncCode(pairingToken: string) {
  return createHmac("sha256", pairingToken).update("glasses-memory-sync-v1").digest("hex").slice(0, 16);
}

const reportsFile = () => process.env.REPORTS_KEY_FILE ?? join(homedir(), ".claude-glasses-reports-key");

/**
 * The secret part of the one address that's open to the internet (reports.ts). It only takes in reports from the
 * threads of your Projects. It's in the plugin, so it's no good for anything else, and `npm run projects new-key`
 * replaces it. Empty until you've set up Projects, and then nothing gets in.
 */
export function reportsKey(): string {
  try { return readFileSync(reportsFile(), "utf8").trim(); } catch { return ""; }
}

/** Makes a new one. The helper takes only that from then on. */
export function newReportsKey(): string {
  const key = randomBytes(32).toString("hex"), file = reportsFile(), next = `${file}.${process.pid}`;
  writeFileSync(next, `${key}\n`, { mode: 0o600, flag: "wx" });
  renameSync(next, file);
  return key;
}
