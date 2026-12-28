// Threads of a Claude Project that work on this Mac: Claude Code's hooks on one side, the iPhone app on the other.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, statSync, writeFileSync, chmodSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";

process.env.CODE_SERVER_MOCK = "1";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeServer, makeSessions } = await import("../src/server.ts");
const { bridgeKey } = await import("../src/secrets.ts");
const { plainRun, threadArgs, threadSettings } = await import("../src/launch.ts");

const key = bridgeKey("test-token-1234567890");
const phone = { authorization: "Bearer test-token-1234567890", "content-type": "application/json" };
const mac = { authorization: `Bearer ${key}`, "content-type": "application/json" };
let server: Server, base = "";
before(async () => {
  server = makeServer(makeSessions({ idleSeconds: async () => 600, awayPollMs: 20 }));
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function call(method: string, path: string, body?: unknown, headers: Record<string, string> = phone, signal?: AbortSignal) {
  const r = await fetch(base + path, { method, headers, ...(signal ? { signal } : {}), ...(body ? { body: JSON.stringify(body) } : {}) });
  return { status: r.status, json: (await r.json()) as any };
}
let n = 0;
function thread(cwd = "/code/shop-api/.claude/worktrees/quiet-otter") {
  const id = `thread-${++n}`;
  const hook = (hook_event_name: string, more: object = {}, signal?: AbortSignal) => call("POST", "/v1/bridge/thread", { hook_event_name, session_id: id, cwd, ...more }, mac, signal).then((r) => r.json);
  const row = async () => (await call("GET", "/v1/sessions")).json.data.find((s: any) => s.id === id);
  const events = async (): Promise<any[]> => {
    const ctrl = new AbortController();
    const r = await fetch(`${base}/v1/sessions/${id}/stream`, { headers: phone, signal: ctrl.signal });
    let buf = "";
    setTimeout(() => ctrl.abort(), 40);
    try { for await (const c of r.body!) buf += new TextDecoder().decode(c as Uint8Array); } catch { /* seen enough */ }
    return buf.split("\n\n").filter((l) => l.startsWith("data: ")).map((l) => JSON.parse(l.slice(6)));
  };
  const until = async (type: string) => {
    for (let i = 0; i < 50; i++) {
      const hit = (await events()).filter((e) => e.type === type).at(-1);
      if (hit) return hit;
    }
    assert.fail(`no ${type}`);
  };
  return { id, hook, row, events, until };
}

test("a thread shows up by the project's name, and its approval waits for you", async () => {
  const t = thread();
  await t.hook("UserPromptSubmit", { prompt: "<task from=\"coordinator\">\nFix the checkout bug\n</task>" });
  const row = await t.row();
  assert.deepEqual([row.title, row.project, row.origin, row.state], ["Fix the checkout bug", "shop-api", "project", "working"]);

  await t.hook("PreToolUse", { tool_name: "Bash", tool_input: { command: "npm test" }, tool_use_id: "a" });
  const asked = t.hook("PermissionRequest", { tool_name: "Bash", tool_input: { command: "npm test" } });
  const card = await t.until("approval");
  assert.equal(card.code, "npm test");
  assert.equal((await t.row()).state, "needs");
  await call("POST", `/v1/sessions/${t.id}/decisions`, { approvalId: card.id, allow: true });
  assert.deepEqual((await asked).hookSpecificOutput, { hookEventName: "PermissionRequest", decision: { behavior: "allow" } });
  assert.equal((await t.row()).state, "working");

  await t.hook("Stop", { last_assistant_message: "Fixed. Every test passes." });
  assert.deepEqual([(await t.row()).state, (await t.row()).note], ["done", "Fixed. Every test passes."]);
});

test("a no is a no", async () => {
  const t = thread();
  const asked = t.hook("PermissionRequest", { tool_name: "Bash", tool_input: { command: "git push" } });
  await call("POST", `/v1/sessions/${t.id}/decisions`, { approvalId: (await t.until("approval")).id, allow: false });
  const { decision } = (await asked).hookSpecificOutput;
  assert.equal(decision.behavior, "deny");
  assert.equal(decision.interrupt, undefined, "it can carry on another way");
});

test("answers its questions, or leaves them to the Claude app", async () => {
  const t = thread();
  const input = { questions: [{ question: "Keep the old API?", options: [{ label: "Keep it" }, { label: "Remove it" }] }] };
  const asked = t.hook("PermissionRequest", { tool_name: "AskUserQuestion", tool_input: input });
  const q = await t.until("question");
  await call("POST", `/v1/sessions/${t.id}/answers`, { questionId: q.id, answer: "Remove it" });
  assert.deepEqual((await asked).hookSpecificOutput.decision, { behavior: "allow", updatedInput: { ...input, answers: { "Keep the old API?": "Remove it" } } });

  const again = t.hook("PermissionRequest", { tool_name: "AskUserQuestion", tool_input: input });
  while ((await t.row()).state !== "needs") { /* until it's up */ }
  await t.hook("PostToolUse", { tool_name: "AskUserQuestion", tool_use_id: "q" });
  assert.deepEqual(await again, {}, "no opinion: it was answered there");
  assert.equal((await t.row()).state, "working");
});

test("answered in the Claude app first: the card comes down", async () => {
  const t = thread();
  const ctrl = new AbortController();
  const asked = t.hook("PermissionRequest", { tool_name: "Bash", tool_input: { command: "npm test" } }, ctrl.signal).catch(() => "hung up");
  const card = await t.until("approval");
  ctrl.abort();
  assert.equal(await asked, "hung up");
  assert.equal((await t.until("resolved")).label, "Answered in the Claude app");
  assert.equal((await call("POST", `/v1/sessions/${t.id}/decisions`, { approvalId: card.id, allow: true })).status, 404);
});

test("what you say reaches it before it stops, and a finished one says where to go", async () => {
  const t = thread();
  await t.hook("UserPromptSubmit", { prompt: "Fix the checkout bug" });
  assert.equal((await call("POST", `/v1/sessions/${t.id}/messages`, { text: "and add a test" })).status, 200);
  const reply = await t.hook("Stop", { last_assistant_message: "Fixed." });
  assert.equal(reply.decision, "block");
  assert.match(reply.reason, /and add a test/);
  assert.equal((await t.row()).state, "working");
  assert.deepEqual(await t.hook("Stop", { last_assistant_message: "Added a test." }), {});
  const late = await call("POST", `/v1/sessions/${t.id}/messages`, { text: "one more thing" });
  assert.equal(late.status, 409);
  assert.match(late.json.error, /Claude app/);
});

test("stop ends it, even while it's asking", async () => {
  const t = thread();
  await t.hook("UserPromptSubmit", { prompt: "go" });
  const asked = t.hook("PermissionRequest", { tool_name: "Bash", tool_input: { command: "npm test" } });
  await t.until("approval");
  await call("POST", `/v1/sessions/${t.id}/messages`, { text: "never mind that" });
  await call("POST", `/v1/sessions/${t.id}/interrupt`);
  assert.equal((await asked).hookSpecificOutput.decision.interrupt, true);
  assert.equal((await t.row()).state, "done");
  assert.deepEqual(await t.hook("Stop", {}), {}, "nothing left to pass on");
  await t.hook("SessionEnd");
  assert.equal(await t.row(), undefined);
});

test("its key can report and ask, but never approve", async () => {
  assert.equal((await call("POST", "/v1/bridge/thread", { hook_event_name: "Stop", session_id: "x" }, phone)).status, 401);
  assert.equal((await call("POST", "/v1/bridge/thread", { hook_event_name: "Stop", session_id: "x" }, { ...mac, "x-forwarded-for": "100.64.0.2" })).status, 403);
});

test("claude-glasses projects runs Remote Control with our settings", () => {
  const dir = mkdtempSync(join(tmpdir(), "glasses-projects-"));
  mkdirSync(join(dir, ".git"));
  const fake = join(dir, "claude");
  writeFileSync(fake, "#!/bin/sh\necho \"$@\"\n");
  chmodSync(fake, 0o755);
  const launch = join(import.meta.dirname, "../src/launch.ts");
  const run = (...args: string[]) => spawnSync(process.execPath, ["--import", "tsx", launch, ...args], { encoding: "utf8", env: { ...process.env, HOME: dir, CLAUDE_BIN: fake, CODE_SERVER_TOKEN: "test-token-1234567890", INIT_CWD: dir } }).stdout;
  const file = join(dir, ".claude-glasses-projects.json");
  assert.match(run("projects", "--name", "Mac"), new RegExp(`remote-control --settings ${file} --spawn \\S+ --no-create-session-in-dir --name Mac`));
  assert.equal(statSync(file).mode & 0o777, 0o600);
  const saved = JSON.parse(readFileSync(file, "utf8"));
  assert.equal(saved.permissions.defaultMode, "auto");
  assert.equal(saved.hooks.PermissionRequest[0].hooks[0].timeout, 3600);
  assert.ok(!JSON.stringify(saved).includes("test-token"), "the pairing token stays out of it");
  assert.equal(run("remote-control", "--name", "x").trim(), "remote-control --name x", "yours to run as it is");

  assert.ok(threadArgs(file, [], true).includes("worktree"));
  assert.ok(!threadArgs(file, ["--continue"], true).includes("--spawn"), "can't be used together");
  assert.equal(threadSettings("http://x", "k", ["--permission-mode", "default"]).permissions, undefined);
  assert.ok(plainRun(["remote-control"]));
});
