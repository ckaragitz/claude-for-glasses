// How a pull request is doing, from GitHub's own command line tool on this computer. A thread says that it opened one, but
// not when its checks pass or someone merges it.
import { execFile } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";

/** "landing": it merges by itself once GitHub lets it. */
export interface Pull { url: string; number: number; title: string; state: "open" | "landing" | "merged" | "closed"; draft?: boolean; checks?: "passed" | "failed" | "running"; files?: number; /** When it was merged or closed. */ over?: number }

const PLACES = ["gh", "/opt/homebrew/bin/gh", "/usr/local/bin/gh", join(homedir(), ".local/bin/gh")];
const FIELDS = "number,title,state,isDraft,autoMergeRequest,statusCheckRollup,changedFiles,mergedAt,closedAt";

/** What `gh pr view --json` says. */
export function readPull(url: string, v: Record<string, any>): Pull | undefined {
  if (typeof v?.number !== "number") return undefined;
  const checks = Array.isArray(v.statusCheckRollup) ? v.statusCheckRollup.map((c: any) => String(c?.conclusion || c?.state || c?.status || "").toUpperCase()) : [];
  const bad = /^(FAILURE|ERROR|CANCELLED|TIMED_OUT|ACTION_REQUIRED|STARTUP_FAILURE)$/, good = /^(SUCCESS|NEUTRAL|SKIPPED)$/;
  return {
    url, number: v.number, title: String(v.title ?? "").slice(0, 200),
    state: v.state === "MERGED" ? "merged" : v.state === "CLOSED" ? "closed" : v.autoMergeRequest ? "landing" : "open",
    ...(Date.parse(v.mergedAt ?? v.closedAt ?? "") ? { over: Date.parse(v.mergedAt ?? v.closedAt) } : {}),
    ...(v.isDraft ? { draft: true } : {}), ...(typeof v.changedFiles === "number" ? { files: v.changedFiles } : {}),
    ...(checks.length ? { checks: checks.some((c: string) => bad.test(c)) ? "failed" as const : checks.every((c: string) => good.test(c)) ? "passed" as const : "running" as const } : {}),
  };
}

export async function lookUp(url: string): Promise<Pull | undefined> {
  if (!/^https:\/\/github\.com\/[\w.-]+\/[\w.-]+\/pull\/\d+$/.test(url)) return undefined;
  for (const bin of PLACES) {
    const out = await new Promise<string | undefined | null>((done) => {
      execFile(bin, ["pr", "view", url, "--json", FIELDS], { timeout: 20_000, maxBuffer: 5_000_000, env: { ...process.env, GH_PROMPT_DISABLED: "1", GH_NO_UPDATE_NOTIFIER: "1" } },
        (err, text) => done(err ? ((err as NodeJS.ErrnoException).code === "ENOENT" ? null : undefined) : String(text)));
    });
    if (out === null) continue; // not here, so try the next place
    try { return out ? readPull(url, JSON.parse(out)) : undefined; } catch { return undefined; }
  }
  return undefined;
}
