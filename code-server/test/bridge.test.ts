// Terminal sessions, alerts, questions and cloud sessions, driven over HTTP the
// way the channel, Claude Code's hooks and the iPhone app do.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";

process.env.CODE_SERVER_MOCK = "1";
process.env.MOCK_SPEED = "0.02";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeServer, makeSessions } = await import("../src/server.ts");
const { ClaudeCloud } = await import("../src/cloud.ts");
const { parseIdle } = await import("../src/presence.ts");
const { bridgeKey } = await import("../src/secrets.ts");
const { pairingLink } = await import("../src/pair.ts");
const { claudeArgs } = await import("../src/launch.ts");

let idle: number | null = 600;
let server: Server;
let base = "";
const phone = { authorization: "Bearer test-token-1234567890", "content-type": "application/json" };
const terminal = { authorization: `Bearer ${bridgeKey("test-token-1234567890")}`, "content-type": "application/json" };

const dir = mkdtempSync(join(tmpdir(), "glasses-"));
const fakeClaude = join(dir, "claude");
writeFileSync(fakeClaude, `#!/bin/sh
if [ "$1" = "-p" ]; then echo '{"ok":true}'; exit 0; fi
[ -t 1 ] || { echo "needs a terminal"; exit 1; }
case "$2" in *broken*) echo "Connect GitHub first"; exit 1;; esac
printf 'Created cloud session\\n\\033[1mhttps://claude.ai/code/session_01ABCdef\\033[0m\\n'
`);
chmodSync(fakeClaude, 0o755);

before(async () => {
  server = makeServer(makeSessions({ idleSeconds: async () => idle, awayPollMs: 20, linkTimeoutMs: 150, deskDir: join(dir, "desk"), cloud: new ClaudeCloud(fakeClaude, 5000) }));
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function call(method: string, path: string, body?: unknown, headers: Record<string, string> = phone) {
  const r = await fetch(base + path, { method, headers, ...(body ? { body: JSON.stringify(body) } : {}) });
  return { status: r.status, json: (await r.json()) as any };
}

/** Collects a stream's events. `until` waits for one that matches. */
async function listen(path: string, headers: Record<string, string> = phone) {
  const ctrl = new AbortController();
  const r = await fetch(base + path, { headers, signal: ctrl.signal });
  assert.equal(r.status, 200);
  const events: any[] = [];
  void (async () => {
    let buf = "";
    for await (const c of r.body!) {
      buf += new TextDecoder().decode(c as Uint8Array);
      for (let i; (i = buf.indexOf("\n\n")) >= 0; buf = buf.slice(i + 2)) {
        if (buf.startsWith("data: ")) events.push(JSON.parse(buf.slice(6, i)));
      }
    }
  })().catch(() => undefined);
  const until = async (ok: (e: any) => boolean) => {
    for (let i = 0; i < 200; i++) {
      const hit = events.find(ok);
      if (hit) return hit;
      await new Promise((d) => setTimeout(d, 10));
    }
    assert.fail(`never arrived. Got: ${JSON.stringify(events)}`);
  };
  return { events, until, close: () => ctrl.abort() };
}

let n = 0;
async function openTerminal() {
  const id = `term-${++n}`;
  assert.equal((await call("POST", `/v1/bridge/${id}/hello`, { cwd: "/tmp/shop" }, terminal)).status, 200);
  const inbox = await listen(`/v1/bridge/${id}/inbox`, terminal);
  const hook = (hook_event_name: string, more: object = {}) =>
    call("POST", "/v1/bridge/hook", { hook_event_name, session_id: `claude-${id}`, ...more }, { ...terminal, "x-glasses-session": id });
  return { id, inbox, hook };
}
const bash = { request_id: "abcde", tool_name: "Bash", description: "Run the tests", input_preview: JSON.stringify({ command: "npm test" }) };

test("what you say reaches the open terminal, and its approval comes back", async () => {
  const t = await openTerminal();
  const alerts = await listen("/v1/events");
  const listed = (await call("GET", "/v1/sessions")).json.data[0];
  assert.deepEqual([listed.id, listed.origin, listed.project], [t.id, "terminal", "shop"], "open terminals come first");

  await call("POST", `/v1/sessions/${t.id}/messages`, { text: "look into the auth middleware" });
  assert.equal((await t.inbox.until((e) => e.type === "message")).text, "look into the auth middleware");
  const feed = await listen(`/v1/sessions/${t.id}/stream`);
  await t.hook("UserPromptSubmit", { prompt: '<channel source="glasses">\nlook into the auth middleware\n</channel>' });
  assert.equal((await call("GET", "/v1/sessions")).json.data[0].title, "Look into the auth middleware");
  await t.hook("PreToolUse", { tool_name: "Bash", tool_input: { command: "npm test" }, tool_use_id: "tu1" });
  await call("POST", `/v1/bridge/${t.id}/permission`, bash, terminal);

  const a = await alerts.until((e) => e.kind === "approval" && e.sessionId === t.id);
  assert.equal(a.text, "npm test");
  await call("POST", `/v1/sessions/${t.id}/decisions`, { approvalId: "abcde", allow: true });
  assert.deepEqual(await t.inbox.until((e) => e.type === "verdict"), { type: "verdict", id: "abcde", allow: true });
  await alerts.until((e) => e.type === "cleared" && e.id === a.id);

  await t.hook("PostToolUse", { tool_name: "Bash", tool_use_id: "tu1" });
  await t.hook("Stop", { last_assistant_message: "**Fixed.** Tokens expire correctly now." });
  await feed.until((e) => e.type === "done" && e.stopReason === "end_turn");
  assert.equal((await alerts.until((e) => e.kind === "finished" && e.sessionId === t.id)).text, "Fixed. Tokens expire correctly now.");
  for (const s of [t.inbox, alerts, feed]) s.close();
});

test("the glasses stay quiet at the desk, and speak up when you walk away", async () => {
  idle = 2;
  const t = await openTerminal();
  const alerts = await listen("/v1/events");
  await t.hook("UserPromptSubmit", { prompt: "refactor this" });
  await call("POST", `/v1/bridge/${t.id}/permission`, bash, terminal);
  await new Promise((r) => setTimeout(r, 100));
  assert.ok(!alerts.events.some((e) => e.sessionId === t.id), "typing at the Mac: nothing on the glasses");
  idle = 120;
  await alerts.until((e) => e.kind === "approval" && e.sessionId === t.id);
  idle = 600;
  alerts.close(); t.inbox.close();
});

test("answering in the terminal clears the card on the glasses", async () => {
  const t = await openTerminal();
  const feed = await listen(`/v1/sessions/${t.id}/stream`);
  await t.hook("UserPromptSubmit", { prompt: "go" });
  await call("POST", `/v1/bridge/${t.id}/permission`, bash, terminal);
  await feed.until((e) => e.type === "approval");
  await t.hook("PostToolUse", { tool_name: "Bash", tool_use_id: "x" });
  assert.equal((await feed.until((e) => e.type === "resolved")).label, "Answered in the terminal");
  assert.equal((await call("POST", `/v1/sessions/${t.id}/decisions`, { approvalId: "abcde", allow: true })).status, 404);
  feed.close(); t.inbox.close();
});

test("a question from the terminal is answered on the glasses", async () => {
  const t = await openTerminal();
  const feed = await listen(`/v1/sessions/${t.id}/stream`);
  await call("POST", `/v1/bridge/${t.id}/question`, { id: "q1", question: "Keep the old API?", options: ["Keep it", "Remove it"] }, terminal);
  assert.deepEqual((await feed.until((e) => e.type === "question")).options, ["Keep it", "Remove it"]);
  await call("POST", `/v1/sessions/${t.id}/answers`, { questionId: "q1", answer: "Remove it" });
  assert.equal((await t.inbox.until((e) => e.type === "answer")).answer, "Remove it");
  feed.close(); t.inbox.close();
});

test("Claude Code's own questions work for sessions started from the glasses", async () => {
  const { json } = await call("POST", "/v1/sessions", { prompt: "ask me first", auto: true });
  const feed = await listen(`/v1/sessions/${json.id}/stream`);
  const q = await feed.until((e) => e.type === "question");
  await call("POST", `/v1/sessions/${json.id}/answers`, { questionId: q.id, answer: "Temporal" });
  await feed.until((e) => e.type === "note" && e.text === "Going with Temporal");
  feed.close();
});

test("stop from the glasses halts the terminal at its next step", async () => {
  const t = await openTerminal();
  await t.hook("UserPromptSubmit", { prompt: "go" });
  await call("POST", `/v1/sessions/${t.id}/interrupt`);
  assert.equal((await t.hook("PreToolUse", { tool_name: "Bash", tool_input: {}, tool_use_id: "a" })).json.continue, false);
  assert.deepEqual((await t.hook("PreToolUse", { tool_name: "Bash", tool_input: {}, tool_use_id: "b" })).json, {}, "only once");
  t.inbox.close();
});

test("says so when the terminal never picks the message up", async () => {
  const t = await openTerminal();
  await call("POST", `/v1/sessions/${t.id}/messages`, { text: "hello?" });
  const feed = await listen(`/v1/sessions/${t.id}/stream`);
  assert.match((await feed.until((e) => e.type === "error")).message, /channels may be turned off/);
  feed.close(); t.inbox.close();
});

test("a terminal's key can't approve anything, and the bridge is local only", async () => {
  const t = await openTerminal();
  await call("POST", `/v1/bridge/${t.id}/permission`, bash, terminal);
  assert.equal((await call("POST", `/v1/sessions/${t.id}/decisions`, { approvalId: "abcde", allow: true }, terminal)).status, 401);
  assert.equal((await call("POST", `/v1/bridge/${t.id}/hello`, {}, phone)).status, 401);
  assert.equal((await call("POST", `/v1/bridge/${t.id}/hello`, {}, { ...terminal, origin: "https://evil.example" })).status, 403);
  assert.equal((await call("POST", `/v1/bridge/${t.id}/hello`, {}, { ...terminal, "x-forwarded-for": "100.64.0.2" })).status, 403);
  assert.equal(process.env.CODE_SERVER_TOKEN, undefined, "Claude Code never inherits the pairing token");
  assert.ok(!JSON.stringify(claudeArgs(base, [])).includes(bridgeKey("test-token-1234567890")), "no secrets on the command line");
  t.inbox.close();
});

test("starts a cloud session and follows up on it", async () => {
  const { status, json } = await call("POST", "/v1/sessions", { prompt: "it's a big one", where: "cloud" });
  assert.equal(status, 201);
  assert.deepEqual([json.id, json.origin, json.url], ["session_01ABCdef", "cloud", "https://claude.ai/code/session_01ABCdef"]);
  assert.equal((await call("POST", `/v1/sessions/${json.id}/messages`, { text: "and add tests" })).status, 200);
  const bad = await call("POST", "/v1/sessions", { prompt: "broken", where: "cloud" });
  assert.equal(bad.status, 502);
  assert.match(bad.json.error, /Connect GitHub first/);
});

test("reads the Mac's idle time", () => {
  assert.equal(parseIdle('  | "HIDIdleTime" = 92000000000\n'), 92);
  assert.equal(parseIdle("nothing"), null);
});

test("documents and decks get their own folder, away from code", async () => {
  const { status, json } = await call("POST", "/v1/sessions", { prompt: "make a deck", where: "desk", auto: true });
  assert.equal(status, 201);
  assert.equal(json.project, "desk");
});

test("the pairing code opens the app with everything it needs", () => {
  const link = new URL(pairingLink("https://mac.tail1.ts.net", "0123456789abcdef0123", "Studio Mac"));
  assert.equal(link.protocol + link.host, "claudeglasses:pair");
  assert.deepEqual(Object.fromEntries(link.searchParams), { url: "https://mac.tail1.ts.net", token: "0123456789abcdef0123", name: "Studio Mac" });
  assert.ok(!link.href.includes("+"), "iOS doesn't read + as a space");
});
