// Logs what the wearer reports ("Claude, I found a bug") as an issue on GitHub, as whoever is signed in to GitHub's
// own command line tool here. The iPhone holds no key for it, and only sends a report the wearer has read and said yes to.
import { execFile } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";
import { HttpError } from "./sessions.ts";

/** Where reports go: the project this helper comes from. Nothing that asks can send them anywhere else. */
export const REPO = "ckaragitz/claude-for-glasses";
const LABELS = { bug: "bug", idea: "feature-request" } as const;

/** `id` is in the text too, so the same report can be recognized on GitHub. */
export interface Report { id: string; kind: keyof typeof LABELS; title: string; body: string }
export interface Issue { number: number; url: string }
export interface Reporting { log(r: Report): Promise<Issue> }

export function report(b: Record<string, unknown>): Report {
  const { id, kind, title, body } = b;
  if (typeof id !== "string" || !/^[0-9a-f]{8}$/.test(id) || (kind !== "bug" && kind !== "idea") || typeof title !== "string" || !title.trim() || title.length > 250
    || typeof body !== "string" || body.length > 10_000 || !body.includes(`(${id})`)) throw new HttpError(400, "That isn't a report");
  return { id, kind, title: title.trim(), body };
}

class GhError extends Error {
  /** GitHub's answer, when it gave one. Without `gh` there's no `exit` either. */
  constructor(readonly status: number | undefined, readonly exit: number | undefined, readonly missing: boolean, said: string) { super(said); }
}

/** A login item doesn't always have the PATH of a terminal. */
const PLACES = ["gh", "/opt/homebrew/bin/gh", "/usr/local/bin/gh", join(homedir(), ".local/bin/gh")];

export class GitHubIssues implements Reporting {
  private going = new Map<string, Promise<Issue>>();
  constructor(private places = PLACES, private timeoutMs = 25_000) {}

  /** Asking again with the same report gets the issue that's there. The iPhone does that when it never heard back. */
  log(r: Report): Promise<Issue> {
    const known = this.going.get(r.id);
    if (known) return known;
    const p = this.once(r);
    this.going.set(r.id, p);
    p.catch(() => this.going.delete(r.id));
    return p;
  }

  private async once(r: Report): Promise<Issue> {
    try {
      const last = await this.gh(["-X", "GET", `repos/${REPO}/issues`, "-f", "state=all", "-f", "sort=created", "-f", "direction=desc", "-f", "per_page=50"]);
      const there = Array.isArray(last) ? last.find((i) => typeof i?.body === "string" && i.body.includes(`(${r.id})`)) : undefined;
      // GitHub drops the label by itself when they may not set one.
      const made = there ?? await this.gh(["-X", "POST", `repos/${REPO}/issues`, "--input", "-"], { title: r.title, body: r.body, labels: [LABELS[r.kind]] });
      if (typeof made?.number !== "number" || typeof made?.html_url !== "string") throw new HttpError(502, "GitHub's answer made no sense. I'll try again.");
      return { number: made.number, url: made.html_url };
    } catch (e) {
      if (!(e instanceof GhError)) throw e;
      // 409 is for what only they can change. The iPhone tries everything else again by itself.
      if (e.missing) throw new HttpError(409, "GitHub's command line tool isn't on your computer. Get it from cli.github.com and run gh auth login.");
      if (e.exit === 4 || e.status === 401) throw new HttpError(409, "GitHub isn't signed in on your computer. Run gh auth login there.");
      if ([404, 410, 422].includes(e.status ?? 0) || e.status === 403 && !/rate limit/i.test(e.message)) throw new HttpError(409, "GitHub didn't take it from the account on your computer.");
      throw new HttpError(502, "Couldn't reach GitHub from your computer. I'll try again.");
    }
  }

  private async gh(args: string[], input?: unknown): Promise<any> {
    for (const bin of this.places) {
      try { return JSON.parse(await this.run(bin, ["api", ...args], input)); } catch (e) {
        if (e instanceof SyntaxError) throw new GhError(undefined, undefined, false, "Not JSON");
        if (!(e instanceof GhError && e.missing)) throw e;
      }
    }
    throw new GhError(undefined, undefined, true, "No gh");
  }

  private run(bin: string, args: string[], input: unknown): Promise<string> {
    return new Promise((resolve, reject) => {
      const p = execFile(bin, args, { timeout: this.timeoutMs, maxBuffer: 20_000_000, env: { ...process.env, GH_PROMPT_DISABLED: "1", GH_NO_UPDATE_NOTIFIER: "1", GH_HOST: "github.com" } }, (err, out, said) => {
        if (!err) return resolve(out);
        const code = (err as NodeJS.ErrnoException).code as string | number | undefined;
        const status = /HTTP (\d{3})/.exec(said)?.[1];
        reject(new GhError(status ? Number(status) : undefined, typeof code === "number" ? code : undefined, code === "ENOENT" || code === "EACCES", said.slice(0, 500)));
      });
      // It may be gone before it has read this, and says why itself.
      p.stdin?.on("error", () => {});
      p.stdin?.end(input === undefined ? "" : JSON.stringify(input));
    });
  }
}

/** For the demo and for tests: nothing leaves this computer. */
export class MockIssues implements Reporting {
  private logged: string[] = [];
  async log(r: Report): Promise<Issue> {
    if (!this.logged.includes(r.id)) this.logged.push(r.id);
    const number = this.logged.indexOf(r.id) + 1;
    return { number, url: `https://github.com/${REPO}/issues/${number}` };
  }
}
