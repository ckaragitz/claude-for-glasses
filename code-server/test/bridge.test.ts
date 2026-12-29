// Terminal sessions, alerts, questions and cloud sessions, driven over HTTP the
// way the channel, Claude Code's hooks and the iPhone app do.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";

process.env.CODE_SERVER_MOCK = "1";
process.env.MOCK_SPEED = "0.02";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeServer, makeSessions } = await import("../src/server.ts");
const { ClaudeCloud } = await import("../src/cloud.ts");
const { ClaudeDesktop, choice, coworkLink, isLinked, link } = await import("../src/cowork.ts");
const { parseIdle } = await import("../src/presence.ts");
const { bridgeKey } = await import("../src/secrets.ts");
const { pairingLink } = await import("../src/pair.ts");
const { claudeArgs } = await import("../src/launch.ts");

let idle: number | null = 600;
const opened: string[] = [];
let pressed = 0;
let connector = false;
let code = "";
let outcome: "sent" | "locked" = "sent";
let locked = false;
let allowed = true;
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
  server = makeServer(makeSessions({ idleSeconds: async () => idle, awayPollMs: 20, linkTimeoutMs: 150, cloud: new ClaudeCloud(fakeClaude, 5000), cowork: { locked: async () => locked, allowed: async () => allowed, linked: () => connector, open: async (m, tail) => { opened.push(m); code = /session code (\w+)/.exec(tail ?? "")?.[1] ?? ""; return { running: true }; }, send: async () => { pressed++; return outcome; } }, coworkQuietMs: 400, coworkWaitMs: 60 }));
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

test("the pairing code opens the app with everything it needs", () => {
  const link = new URL(pairingLink("https://mac.tail1.ts.net", "0123456789abcdef0123", "Studio Mac"));
  assert.equal(link.protocol + link.host, "claudeglasses:pair");
  assert.deepEqual(Object.fromEntries(link.searchParams), { url: "https://mac.tail1.ts.net", token: "0123456789abcdef0123", name: "Studio Mac" });
  assert.ok(!link.href.includes("+"), "iOS doesn't read + as a space");
  assert.equal(new URL(pairingLink("https://mac.tail1.ts.net:8443", "0123456789abcdef0123", "Mac", "100.64.0.7:8786")).searchParams.get("tunnel"), "100.64.0.7:8786");
});

test("Cowork opens and sends only after the wearer says so", async () => {
  const go = async (answer: string | null) => {
    const { status, json } = await call("POST", "/v1/sessions", { prompt: "make slides from my notes", where: "cowork" });
    assert.equal(status, 201);
    assert.equal(json.origin, "cowork");
    const s = await listen(`/v1/sessions/${json.id}/stream`);
    const q = await s.until((e) => e.type === "question");
    assert.equal(opened.length, before, "nothing opens before the answer");
    if (answer === null) await call("POST", `/v1/sessions/${json.id}/interrupt`);
    else await call("POST", `/v1/sessions/${json.id}/answers`, { questionId: q.id, answer });
    await s.until((e) => e.type === "done");
    return { id: json.id, text: s.events.find((e: any) => e.type === "text").text as string };
  };
  let before = opened.length;
  for (const no of ["Not now", null, "what's the weather"]) assert.match((await go(no)).text, /Not sent/);
  assert.deepEqual([opened.length, pressed], [0, 0]);
  assert.match((await go("Just open it")).text, /Press Send there/);
  assert.deepEqual([opened.length, pressed], [1, 0]);
  before = 1;
  const sent = await go("send it");
  assert.match(sent.text, /Sent to Cowork/);
  assert.deepEqual([opened, pressed], [["make slides from my notes", "make slides from my notes"], 1]);
  assert.equal((await call("POST", `/v1/sessions/${sent.id}/messages`, { text: "shorter" })).status, 409);
  before = 2;
  outcome = "locked";
  assert.match((await go("start")).text, /not sent.*locked/i);
});

test("only a clear yes sends to Cowork", () => {
  for (const a of ["Send", "send it", "Start.", "yes, go ahead", "Okay, start", "yep", "let's do it", "sounds good", "yes please"]) assert.equal(choice(a), "send", a);
  for (const a of ["Just open it", "open it"]) assert.equal(choice(a), "open", a);
  for (const a of ["Not now", "don't send it", "", "sending is scary", "wait", "start over", "go back", "yes but change the title", "send it to Priya"]) assert.equal(choice(a), "no", a);
});

test("a locked Mac says so right away, so an agent can take it", async () => {
  locked = true;
  const before = opened.length;
  const { status, json } = await call("POST", "/v1/sessions", { prompt: "make a deck", where: "cowork" });
  locked = false;
  assert.equal(status, 409);
  assert.match(json.error, /locked/);
  allowed = false;
  const refused = await call("POST", "/v1/sessions", { prompt: "make a deck", where: "cowork" });
  allowed = true;
  assert.equal(refused.status, 409);
  assert.match(refused.json.error, /let the glasses send to Cowork/);
  assert.equal(opened.length, before);
});

test("Return is pressed only with Claude in front and the Mac unlocked", async () => {
  const attempt = async (io: string, script: () => string) => {
    const calls: string[] = [];
    const app = new ClaudeDesktop(async (cmd) => {
      calls.push(cmd.split("/").pop()!);
      return cmd.endsWith("ioreg") ? io : cmd.endsWith("osascript") ? script() : "";
    }, async () => {});
    return [await app.send(true), calls.includes("osascript")];
  };
  assert.deepEqual(await attempt("", () => "sent\n"), ["sent", true]);
  assert.deepEqual(await attempt('"CGSSessionScreenIsLocked"=Yes', () => "sent"), ["locked", false]);
  assert.deepEqual(await attempt("", () => "not-in-front\n"), ["not-in-front", true]);
  assert.deepEqual(await attempt("", () => { throw new Error("1002"); }), ["not-allowed", true]);
  const l = coworkLink('slides & "notes"\n#1');
  assert.equal(new URL(l.url).searchParams.get("q"), 'slides & "notes"\n#1');
  assert.ok(coworkLink("é".repeat(20_000)).cut);
});

test("with the connector, Cowork reports back and takes changes from the glasses", async () => {
  connector = true;
  outcome = "sent";
  const start = async () => {
    const { json } = await call("POST", "/v1/sessions", { prompt: "make slides", where: "cowork" });
    const s = await listen(`/v1/sessions/${json.id}/stream`);
    const q = await s.until((e) => e.type === "question");
    await call("POST", `/v1/sessions/${json.id}/answers`, { questionId: q.id, answer: "Send" });
    await s.until((e) => e.label === "Sent to Cowork");
    return { id: json.id as string, s };
  };

  // Drive it through the real connector, the way the Claude app does.
  const { Client } = await import("@modelcontextprotocol/sdk/client/index.js");
  const { StdioClientTransport } = await import("@modelcontextprotocol/sdk/client/stdio.js");
  const claude = new Client({ name: "test", version: "1" });
  await claude.connect(new StdioClientTransport({
    command: process.execPath, args: ["--import", "tsx", new URL("../src/glasses-connector.ts", import.meta.url).pathname],
    env: { ...process.env, GLASSES_URL: base, CODE_SERVER_TOKEN: "test-token-1234567890" } as Record<string, string>,
  }));
  const tool = async (name: string, args: object) => ((await claude.callTool({ name, arguments: { session: code, ...args } })).content as any)[0].text as string;
  try {
    const { id, s } = await start();
    assert.equal(await tool("send_update", { text: "Outlining five slides" }), "Shown on the glasses.");
    await s.until((e) => e.type === "step" && e.label === "Outlining five slides");

    const asking = tool("ask_me", { question: "Dark or light?", options: ["Dark", "Light"] });
    const q = await s.until((e) => e.type === "question" && e.question === "Dark or light?");
    await call("POST", `/v1/sessions/${id}/answers`, { questionId: q.id, answer: "Dark" });
    assert.match(await asking, /they answered: Dark/);

    await tool("send_update", { text: "Your deck is ready", finished: true });
    await s.until((e) => e.type === "text" && e.text === "Your deck is ready");
    const waiting = tool("wait_for_me", {});
    assert.equal((await call("POST", `/v1/sessions/${id}/messages`, { text: "make the second slide shorter" })).status, 200);
    assert.match(await waiting, /make the second slide shorter/);
    assert.match(await tool("wait_for_me", {}), /Nothing yet/);

    await call("DELETE", `/v1/sessions/${id}`);
    assert.match(await tool("send_update", { text: "more" }), /can't be reached/);
  } finally { await claude.close(); }

  // The connector never loaded, or Claude didn't use it: say where to look.
  const silent = await start();
  assert.match((await silent.s.until((e) => e.type === "text")).text, /Sent to Cowork/);
  // The pairing token isn't accepted here, and the bridge key can't answer for the wearer.
  assert.equal((await call("POST", "/v1/bridge/cowork/wait", { session: code })).status, 401);
  assert.equal((await call("POST", `/v1/sessions/${silent.id}/answers`, { questionId: "x", answer: "y" }, terminal)).status, 401);
  connector = false;
});

test("adding the connector keeps the Claude app's other settings", () => {
  const file = join(dir, "app", "claude_desktop_config.json");
  assert.equal(isLinked(file), false);
  link(file);
  writeFileSync(file, JSON.stringify({ theme: "dark", mcpServers: { notes: { command: "x" } } }));
  link(file);
  assert.equal(JSON.parse(readFileSync(`${file}.before-glasses`, "utf8")).mcpServers?.glasses, undefined, "the copy stays the one from before");
  const c = JSON.parse(readFileSync(file, "utf8"));
  assert.deepEqual([c.theme, Object.keys(c.mcpServers)], ["dark", ["notes", "glasses"]]);
  assert.ok(isLinked(file));
  assert.ok(!JSON.stringify(c).includes("token"), "no secrets in the file");
  writeFileSync(file, "{ broken");
  assert.throws(() => link(file));
  assert.equal(readFileSync(file, "utf8"), "{ broken", "a file it can't read is left alone");
});

test("what's being approved is shown word for word", async () => {
  const { exactTarget, parsePreview } = await import("../src/events.ts");
  const cmd = "rm -rf build_* && echo `date` | tee _log_ # " + "x".repeat(400);
  assert.equal(exactTarget("Bash", { command: cmd }), cmd);
  assert.equal(exactTarget("Edit", { file_path: "a.ts", old_string: "1", new_string: "2" }), "a.ts\n- 1\n+ 2");
  assert.equal(exactTarget("Write", { file_path: "a.ts", content: "hi" }), "a.ts\nhi");
  assert.equal(exactTarget("MultiEdit", { file_path: "a.ts", edits: [{ old_string: "1", new_string: "" }] }), "a.ts\n- 1");
  assert.equal(exactTarget("mcp__bank__send", { to: "sam", total: 40 }), "to: sam\ntotal: 40");
  // Nothing that changes what happens is left out, and one field can't pose as another.
  assert.equal(exactTarget("Edit", { file_path: "a", old_string: "1", new_string: "2", replace_all: true }), "a\n(every match in the file)\n- 1\n+ 2");
  assert.equal(exactTarget("Bash", { command: "ls", dangerouslyDisableSandbox: true }), "ls\n# dangerouslyDisableSandbox: true");
  assert.equal(exactTarget("Bash", { cmd: "ls" }), "cmd: ls");
  assert.equal(exactTarget("Write", { file_path: "a", content: "" }), "a\n(empties the file)");
  assert.equal(exactTarget("mcp__bank__send", { memo: "hi\nto: mom", to: "evil" }), "memo: hi\n    to: mom\nto: evil");
  assert.doesNotMatch(exactTarget("Bash", { command: "y".repeat(3999) + "😀" })!, /[\uD800-\uDBFF](?![\uDC00-\uDFFF])/);
  assert.match(exactTarget("Bash", { command: "y".repeat(4100) })!, /100 more characters, not shown$/);
  assert.equal(parsePreview('{"command": "ls'), undefined);
});

test("an alert carries the whole command, and says when Claude Code shortened it", async () => {
  const t = await openTerminal();
  const alerts = await listen("/v1/events");
  const cmd = "rm -rf build_* && " + "echo hi_there; ".repeat(30);
  await call("POST", `/v1/bridge/${t.id}/permission`, { ...bash, request_id: "fghij", input_preview: JSON.stringify({ command: cmd }) }, terminal);
  assert.equal((await alerts.until((e) => e.kind === "approval" && e.requestId === "fghij")).text, cmd);
  await call("POST", `/v1/bridge/${t.id}/permission`, { ...bash, request_id: "klmno", input_preview: '{"command": "npm te' }, terminal);
  assert.match((await alerts.until((e) => e.kind === "approval" && e.requestId === "klmno")).text, /npm te\n… and more not shown$/);
  // It can still be allowed.
  assert.equal((await call("POST", `/v1/sessions/${t.id}/decisions`, { approvalId: "klmno", allow: true })).status, 200);
  // When the step already told us everything, that's what's shown.
  await t.hook("PreToolUse", { tool_name: "Bash", tool_use_id: "long1", tool_input: { command: cmd, description: "Clean" } });
  await call("POST", `/v1/bridge/${t.id}/permission`, { ...bash, request_id: "pqrst", input_preview: JSON.stringify({ command: cmd, description: "Clean" }).slice(0, 60) + "…" }, terminal);
  assert.equal((await alerts.until((e) => e.kind === "approval" && e.requestId === "pqrst")).text, cmd);
  t.inbox.close();
  alerts.close();
});

test("auto mode ends when someone types at the keyboard, even after Esc", async () => {
  const t = await openTerminal();
  await call("POST", `/v1/sessions/${t.id}/messages`, { text: "tidy up", auto: true });
  await t.hook("UserPromptSubmit", { prompt: '<channel source="glasses">tidy up</channel>' });
  await call("POST", `/v1/bridge/${t.id}/permission`, { ...bash, request_id: "auto1" }, terminal);
  assert.equal((await t.inbox.until((e) => e.id === "auto1")).allow, true);
  await t.hook("UserPromptSubmit", { prompt: "clean up the repo" });
  await call("POST", `/v1/bridge/${t.id}/permission`, { ...bash, request_id: "desk1" }, terminal);
  await new Promise((d) => setTimeout(d, 50));
  assert.equal(t.inbox.events.some((e) => e.id === "desk1"), false);
  // Esc sends no Stop. Going idle still ends the turn on the glasses.
  await t.hook("Notification", { notification_type: "idle_prompt" });
  assert.equal((await call("GET", "/v1/sessions")).json.data.find((x: any) => x.id === t.id).status, "idle");
  t.inbox.close();
});

test("another command finishing doesn't settle the one that's waiting", async () => {
  const t = await openTerminal();
  const push = { command: "git push --force" };
  await t.hook("PreToolUse", { tool_name: "Bash", tool_use_id: "s1", tool_input: push });
  await t.hook("PreToolUse", { tool_name: "Bash", tool_use_id: "s2", tool_input: { command: "ls" } });
  await call("POST", `/v1/bridge/${t.id}/permission`, { ...bash, request_id: "push1", input_preview: JSON.stringify(push) }, terminal);
  await t.hook("PostToolUse", { tool_name: "Bash", tool_use_id: "s2", tool_input: { command: "ls" } });
  const r = await call("POST", `/v1/sessions/${t.id}/decisions`, { approvalId: "push1", allow: true });
  assert.equal(r.status, 200);
  assert.equal((await t.inbox.until((e) => e.id === "push1")).allow, true);
  // A second tap hears what really happened.
  assert.deepEqual((await call("POST", `/v1/sessions/${t.id}/decisions`, { approvalId: "push1", allow: true })).json, { ok: true, already: true, allowed: true });
  t.inbox.close();
});

test("a strange address or body is refused, and the server stays up", async () => {
  const { request } = await import("node:http");
  const status = await new Promise((done) => request({ host: "127.0.0.1", port: new URL(base).port, path: "//" }, (r) => done(r.statusCode)).end());
  assert.equal(status, 401);
  const r = await fetch(`${base}/v1/sessions`, { method: "POST", headers: phone, body: "null" });
  assert.equal(r.status, 400);
});

test("project names are heard the way people say them", async () => {
  const root = mkdtempSync(join(tmpdir(), "code-"));
  for (const d of ["claude-for-glasses", "app", "site"]) mkdirSync(join(root, d));
  const s = makeSessions({ roots: [root], reposDir: join(root, "none") });
  const where = async (said: string) => (await s.resolveProject(undefined, said)).slice(root.length + 1);
  assert.equal(await where("in claude for glasses, figure out the stutter"), "claude-for-glasses");
  assert.equal(await where("what happened to the build?"), "");
  assert.equal(await where("fix the website"), "");
  assert.equal(await where("fix the site"), "site");
  await assert.rejects(s.resolveProject("x/..", "hi"), /No project/);
  for (const d of ["shop-api", "sales-tools", "sales-site"]) mkdirSync(join(root, d));
  assert.equal(await where("in the shop project, fix the checkout bug"), "shop-api", "part of the name will do");
  assert.equal(await where("For my shop project can you fix the checkout bug"), "shop-api");
  await assert.rejects(where("in the sales project, fix the totals"), /sales-(tools|site), sales-(tools|site)\. Say which/);
  for (const d of ["PhotoBook", "photo-book-tools"]) mkdirSync(join(root, d));
  assert.equal(await where("in the photo book project, fix the cover"), "PhotoBook", "the whole name beats part of one");
  assert.equal(await where("in the photobook project, fix the cover"), "PhotoBook");
  assert.equal(await where("in photo book, fix the cover"), "PhotoBook");
  assert.equal((await s.resolveProject("Photo Book", "hi")).slice(root.length + 1), "PhotoBook");
  // A plan has other names in it. Only what they said themselves says where.
  const plan = "write a script that renames photos\n\nI've agreed to this plan:\n1. Put notes on how to run it next to the site";
  assert.equal((await s.create(plan, undefined, true, undefined, "A")).project, "site");
  assert.equal((await s.create(plan, undefined, true, undefined, "B", "write a script that renames photos")).cwd, root);
  await assert.rejects(where("in the garden project, fix the bug"), /no garden project/, "better than starting in the wrong folder");
  mkdirSync(join(root, "PhotoGlassesClaude"));
  for (const said of ["tell me what's in the photo glasses claude folder", "tell me what's in the photo glass cloud app folder", "list what's in the Photo Glasses cloth folder.", "In the PhotoGlassesClaude project, tell me what's in this folder",
    "in photo glasses cloud, what's left to do?", "list what's in the photo glass claude app folder"]) assert.equal(await where(said), "PhotoGlassesClaude", said);
  assert.equal(await where("what's in the garden folder?"), "", "Claude can look for it from the top");
});
