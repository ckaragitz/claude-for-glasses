import { test } from "node:test";
import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import { chmodSync, existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.CODE_SERVER_MOCK = "1";
process.env.CODE_SERVER_TOKEN = "test-token";
const { makeServer, makeSessions } = await import("../src/server.ts");
const { GitHubIssues, REPO, report } = await import("../src/feedback.ts");

const R = { id: "1a2b3c4d", kind: "bug", title: "The timer doesn't ring", body: "### What happened\n\nIt didn't \"ring\" & $(whoami).\n\n### Where\n\nA bug, logged from the app (1a2b3c4d)." } as const;

/** Stands in for `gh`: writes down how it was called, and answers the way the test says. */
function fake(o: { list?: unknown; made?: unknown; fails?: { exit: number; says: string }; failsMaking?: { exit: number; says: string }; slow?: number } = {}) {
  const dir = mkdtempSync(join(tmpdir(), "gh-")), bin = join(dir, "gh"), log = join(dir, "log");
  writeFileSync(bin, `#!${process.execPath}
const fs = require("node:fs"), o = ${JSON.stringify(o)}, args = process.argv.slice(2), making = args.includes("POST");
const input = making ? fs.readFileSync(0, "utf8") : "";
fs.appendFileSync(${JSON.stringify(log)}, JSON.stringify({ args, input: input && JSON.parse(input), token: process.env.CODE_SERVER_TOKEN ?? null }) + "\\n");
const no = o.fails ?? (making ? o.failsMaking : undefined);
if (no) { console.error(no.says); process.exit(no.exit); }
setTimeout(() => console.log(JSON.stringify(making ? o.made ?? { number: 41, html_url: "https://github.com/${REPO}/issues/41" } : o.list ?? [])), o.slow ?? 0);
`);
  chmodSync(bin, 0o755);
  return { bin, calls: () => (existsSync(log) ? readFileSync(log, "utf8").trim().split("\n").map((l) => JSON.parse(l)) : []) };
}

test("a report becomes an issue in this project, word for word", async () => {
  const gh = fake();
  assert.deepEqual(await new GitHubIssues([gh.bin]).log(R), { number: 41, url: `https://github.com/${REPO}/issues/41` });
  const made = gh.calls().find((c) => c.args.includes("POST"));
  assert.deepEqual(made.args, ["api", "-X", "POST", "repos/ckaragitz/claude-for-glasses/issues", "--input", "-"]);
  assert.deepEqual(made.input, { title: R.title, body: R.body, labels: ["bug"] });
  assert.equal(made.token, null, "gh never sees the pairing token");
  const idea = fake();
  await new GitHubIssues([idea.bin]).log({ ...R, kind: "idea" });
  assert.deepEqual(idea.calls().at(-1).input.labels, ["feature-request"]);
});

test("the same report is never logged twice", async () => {
  // Asked again while the first one is still on its way.
  const gh = fake({ slow: 80 }), issues = new GitHubIssues([gh.bin]);
  const [a, b] = await Promise.all([issues.log(R), issues.log(R)]);
  assert.deepEqual(a, b);
  assert.equal(gh.calls().filter((c) => c.args.includes("POST")).length, 1);
  // The helper was restarted since, and only GitHub knows.
  const later = fake({ list: [{ number: 9, html_url: "https://x/9", body: "Something else" }, { number: 8, html_url: "https://x/8", body: R.body }, { number: 7, html_url: "https://x/7", body: null }] });
  assert.deepEqual(await new GitHubIssues([later.bin]).log(R), { number: 8, url: "https://x/8" });
  assert.equal(later.calls().some((c) => c.args.includes("POST")), false);
});

test("what only they can fix is told apart from what passes", async () => {
  const status = async (gh: string[]) => await new GitHubIssues(gh).log(R).then(() => 0, (e) => e.status);
  assert.equal(await status(["/nowhere/gh"]), 409, "no gh");
  assert.equal(await status([fake({ fails: { exit: 4, says: "To get started with GitHub CLI, please run:  gh auth login" } }).bin]), 409, "not signed in");
  assert.equal(await status([fake({ fails: { exit: 1, says: "gh: Bad credentials (HTTP 401)" } }).bin]), 409);
  assert.equal(await status([fake({ failsMaking: { exit: 1, says: "gh: Not Found (HTTP 404)" } }).bin]), 409);
  assert.equal(await status([fake({ failsMaking: { exit: 1, says: "gh: Resource not accessible (HTTP 403)" } }).bin]), 409);
  assert.equal(await status([fake({ failsMaking: { exit: 1, says: "gh: You have exceeded a secondary rate limit (HTTP 403)" } }).bin]), 502);
  assert.equal(await status([fake({ fails: { exit: 1, says: "error connecting to api.github.com" } }).bin]), 502);
  assert.equal(await status([fake({ made: { hello: 1 } }).bin]), 502);
  // A place without it is skipped for the next one.
  assert.equal(await status(["/nowhere/gh", fake().bin]), 0);
  // One that failed can be tried again.
  const gh = fake({ fails: { exit: 1, says: "error connecting to api.github.com" } }), issues = new GitHubIssues([gh.bin]);
  await assert.rejects(issues.log(R));
  await assert.rejects(issues.log(R));
  assert.equal(gh.calls().length, 2);
});

test("only a report is taken", () => {
  assert.deepEqual(report({ ...R, repo: "someone/else", labels: ["now"] }), R, "nothing else goes along");
  for (const bad of [{ id: "1a2b" }, { id: "../../x!" }, { kind: "spike" }, { title: " " }, { title: "x".repeat(251) }, { body: "x".repeat(10_001) }, { body: "without its mark" }, { body: 7 }]) {
    assert.throws(() => report({ ...R, ...bad }), /isn't a report/, JSON.stringify(bad).slice(0, 60));
  }
});

test("over the wire", async (t) => {
  const s = makeServer(makeSessions());
  await new Promise<void>((r) => s.listen(0, "127.0.0.1", r));
  t.after(() => s.close());
  const at = `http://127.0.0.1:${(s.address() as AddressInfo).port}/v1/feedback`;
  const post = (b: unknown, token = "test-token") => fetch(at, { method: "POST", headers: { authorization: `Bearer ${token}` }, body: JSON.stringify(b) });
  assert.equal((await post(R, "wrong")).status, 401);
  assert.equal((await post({ ...R, id: "x" })).status, 400);
  const res = await post(R);
  assert.equal(res.status, 201);
  assert.deepEqual(await res.json(), { number: 1, url: `https://github.com/${REPO}/issues/1` });
  assert.deepEqual(await (await post(R)).json(), { number: 1, url: `https://github.com/${REPO}/issues/1` });
  assert.equal((await fetch(at, { headers: { authorization: "Bearer test-token" } })).status, 404);
});
