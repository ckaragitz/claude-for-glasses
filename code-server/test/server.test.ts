import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";
import type { Chatting } from "../src/chat.ts";

process.env.CODE_SERVER_MOCK = "1";
process.env.MOCK_SPEED = "0.02";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeServer, effortCap } = await import("../src/server.ts");
const { TurnMapper } = await import("../src/runner.ts");
const { describeTool, ending } = await import("../src/events.ts");

let server: Server;
let base = "";
const auth = { authorization: "Bearer test-token-1234567890", "content-type": "application/json" };

before(async () => {
  server = makeServer();
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function call(method: string, path: string, body?: unknown) {
  const r = await fetch(base + path, { method, headers: auth, ...(body ? { body: JSON.stringify(body) } : {}) });
  return { status: r.status, json: (await r.json()) as any };
}

/** Reads a session's events until `done`, answering approvals with `allow`. */
async function follow(id: string, allow: boolean | undefined, after = 0) {
  const r = await fetch(`${base}/v1/sessions/${id}/stream?after=${after}`, { headers: auth });
  const reader = r.body!.getReader();
  const events: any[] = [];
  let buf = "";
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    buf += new TextDecoder().decode(value);
    let i;
    while ((i = buf.indexOf("\n\n")) >= 0) {
      const frame = buf.slice(0, i);
      buf = buf.slice(i + 2);
      if (!frame.startsWith("data: ")) continue;
      const e = JSON.parse(frame.slice(6));
      events.push(e);
      if (e.type === "approval" && allow !== undefined) await call("POST", `/v1/sessions/${id}/decisions`, { approvalId: e.id, allow });
      if (e.type === "done") { await reader.cancel(); return events; }
    }
  }
  return events;
}

const text = (events: any[]) => events.filter((e) => e.type === "text").map((e) => e.text).join("");

test("rejects requests without the pairing token", async () => {
  const r = await fetch(base + "/v1/sessions");
  assert.equal(r.status, 401);
  assert.equal((await fetch(base + "/v1/health")).status, 200);
});

test("starts a session, asks before running a command, and finishes", async () => {
  const { status, json } = await call("POST", "/v1/sessions", { prompt: "fix the date bug" });
  assert.equal(status, 201);
  assert.equal(json.origin, "glasses");
  const events = await follow(json.id, true);
  const approval = events.find((e) => e.type === "approval");
  assert.equal(approval.action, "Run a command");
  assert.equal(approval.code, "npm test");
  assert.match(text(events), /Fixed it/);
  assert.equal(events.at(-1).stopReason, "end_turn");
  assert.ok(events.every((e, i) => e.seq === events[0].seq + i), "sequence numbers are contiguous");
});

test("a denied step is reported honestly", async () => {
  const { json } = await call("POST", "/v1/sessions", { prompt: "fix it again" });
  const events = await follow(json.id, false);
  assert.match(text(events), /didn't run the tests/);
});

test("auto mode allows steps without asking", async () => {
  const { json } = await call("POST", "/v1/sessions", { prompt: "and again", auto: true });
  const events = await follow(json.id, undefined);
  assert.equal(events.filter((e) => e.type === "approval").length, 0);
  assert.ok(events.some((e) => e.type === "note" && /Auto mode allowed/.test(e.text)));
});

test("follow-ups continue the same session", async () => {
  const { json } = await call("POST", "/v1/sessions", { prompt: "first", auto: true });
  const first = await follow(json.id, undefined);
  await call("POST", `/v1/sessions/${json.id}/messages`, { text: "now add a test", auto: true });
  const second = await follow(json.id, undefined, first.at(-1).seq);
  assert.ok(second.some((e) => e.type === "phase" && e.label === "Picking up where you left off"));
});

test("lists sessions from the keyboard and picks one up from the glasses", async () => {
  const { json } = await call("GET", "/v1/sessions");
  const keyboard = json.data.find((s: any) => s.origin === "keyboard");
  assert.equal(keyboard.title, "Add motion to the glasses app");
  const r = await call("POST", `/v1/sessions/${keyboard.id}/messages`, { text: "could you look into the flicker?", auto: true });
  assert.equal(r.status, 200);
  const events = await follow(keyboard.id, undefined);
  assert.ok(events.some((e) => e.label === "Picking up where you left off"));
});

test("what you say while it's busy is next in line", async () => {
  const { json } = await call("POST", "/v1/sessions", { prompt: "slow one", auto: true, request: "tap-1" });
  // The phone lost the reply and asked again: same session.
  assert.equal((await call("POST", "/v1/sessions", { prompt: "slow one", auto: true, request: "tap-1" })).json.id, json.id);
  const r = await call("POST", `/v1/sessions/${json.id}/messages`, { text: "also add tests", auto: true });
  assert.equal(r.status, 200);
  const events: any[] = [];
  const ctrl = new AbortController();
  const stream = await fetch(`${base}/v1/sessions/${json.id}/stream`, { headers: auth, signal: ctrl.signal });
  let buf = "";
  for await (const c of stream.body!) {
    buf += new TextDecoder().decode(c as Uint8Array);
    for (let i; (i = buf.indexOf("\n\n")) >= 0; buf = buf.slice(i + 2)) if (buf.startsWith("data: ")) events.push(JSON.parse(buf.slice(6, i)));
    if (events.filter((e) => e.type === "done").length === 2) break;
  }
  ctrl.abort();
  assert.equal(events.filter((e) => e.type === "done").length, 2);
  // Numbers never start over, so a phone that reconnects misses nothing.
  assert.ok(events[0].seq > 1e12 && events.every((e, i) => !i || e.seq > events[i - 1].seq));
});

test("Stop while something waits for an OK ends the run", async () => {
  const { json } = await call("POST", "/v1/sessions", { prompt: "needs an ok" });
  const events: any[] = [];
  const stream = await fetch(`${base}/v1/sessions/${json.id}/stream`, { headers: auth });
  let buf = "";
  for await (const c of stream.body!) {
    buf += new TextDecoder().decode(c as Uint8Array);
    for (let i; (i = buf.indexOf("\n\n")) >= 0; buf = buf.slice(i + 2)) {
      if (!buf.startsWith("data: ")) continue;
      const e = JSON.parse(buf.slice(6, i));
      events.push(e);
      if (e.type === "phase" && e.phase === "waiting") await call("POST", `/v1/sessions/${json.id}/interrupt`);
    }
    if (events.some((e) => e.type === "done")) break;
  }
  const at = events.findIndex((e) => e.type === "phase" && e.phase === "waiting");
  assert.equal(events.slice(at + 1).some((e) => e.type === "phase" && e.phase === "working"), false);
  assert.equal(events.at(-1).type, "done");
});

test("maps Claude Code SDK messages to glasses events", () => {
  const out: any[] = [];
  const m = new TurnMapper((e) => out.push(e));
  m.handle({ type: "system", subtype: "init" } as any);
  m.handle({ type: "stream_event", parent_tool_use_id: null, event: { type: "message_start", message: { id: "msg1" } } } as any);
  m.handle({ type: "stream_event", parent_tool_use_id: null, event: { type: "content_block_start", content_block: { type: "text" } } } as any);
  m.handle({ type: "stream_event", parent_tool_use_id: null, event: { type: "content_block_delta", delta: { type: "text_delta", text: "Looking" } } } as any);
  m.handle({ type: "assistant", parent_tool_use_id: null, message: { id: "msg1", content: [
    { type: "text", text: "Looking" },
    { type: "tool_use", id: "tu1", name: "Bash", input: { command: "npm test", description: "Run the tests" } },
  ] } } as any);
  m.handle({ type: "user", parent_tool_use_id: null, message: { content: [{ type: "tool_result", tool_use_id: "tu1", is_error: false }] } } as any);
  m.handle({ type: "assistant", parent_tool_use_id: "tu9", message: { id: "x", content: [{ type: "text", text: "helper noise" }] } } as any);
  const stop = m.handle({ type: "result", subtype: "success" } as any);
  assert.equal(stop, "end_turn");
  assert.equal(out.filter((e) => e.type === "text").map((e) => e.text).join(""), "Looking", "streamed text isn't repeated");
  assert.deepEqual(out.find((e) => e.type === "step" && e.status === "start"), { type: "step", id: "tu1", status: "start", icon: "terminal", label: "Running a command", detail: "Run the tests", now: "Running the tests", past: "Ran the tests", small: "npm test", line: "Bash(npm test)" });
  assert.ok(out.some((e) => e.type === "step" && e.status === "end"));
  assert.ok(!JSON.stringify(out).includes("helper noise"));
});

test("suggestions are taken out of the answer, however it's cut up", () => {
  const say = (...parts: string[]) => {
    const out: any[] = [], m = new TurnMapper((e) => out.push(e));
    const ev = (event: object) => m.handle({ type: "stream_event", parent_tool_use_id: null, event } as any);
    ev({ type: "message_start", message: { id: "m" } });
    ev({ type: "content_block_start", content_block: { type: "text" } });
    for (const text of parts) ev({ type: "content_block_delta", delta: { type: "text_delta", text } });
    ev({ type: "content_block_stop" });
    return { text: out.filter((e) => e.type === "text").map((e) => e.text).join(""), ideas: out.find((e) => e.type === "next")?.ideas, m, out };
  };
  const whole = "Use `a[0]` and [[ -f x ]].\n\n[[next: Run the tests | Commit this | \"Show me\" | A fourth]]";
  for (const parts of [[whole], [...whole], whole.split(/(?<=\[)/)]) {
    const { text, ideas } = say(...parts);
    assert.equal(text, "Use `a[0]` and [[ -f x ]].\n\n");
    assert.deepEqual(ideas, ["Run the tests", "Commit this", "Show me"]);
  }
  assert.deepEqual(say("Fine. [[next: Commit").ideas, ["Commit"], "cut off");
  assert.equal(say("See [[").text, "See [[");
  // The one Claude Code makes up itself comes after those, once.
  const { m, out } = say("Fine. [[next: Commit this]]");
  assert.equal(m.handle({ type: "result", subtype: "success" } as any), "end_turn");
  m.handle({ type: "prompt_suggestion", suggestion: "commit this." } as any);
  m.handle({ type: "prompt_suggestion", suggestion: "push it" } as any);
  assert.deepEqual(out.filter((e) => e.type === "next").map((e) => e.ideas), [["Commit this"], ["Commit this", "push it"]]);
});

test("Claude's list of what's to do is a plan, not steps", () => {
  const out: any[] = [], m = new TurnMapper((e) => out.push(e));
  const use = (id: string, name: string, input: object) => m.handle({ type: "assistant", parent_tool_use_id: null, message: { id: "m", content: [{ type: "tool_use", id, name, input }] } } as any);
  const back = (id: string, content: unknown) => m.handle({ type: "user", parent_tool_use_id: null, message: { content: [{ type: "tool_result", tool_use_id: id, content }] } } as any);
  use("1", "TaskCreate", { subject: "Fix the date", description: "x" });
  use("2", "TaskCreate", { subject: "Test it", description: "x", activeForm: "Testing it" });
  back("2", [{ type: "text", text: "Task #2 created successfully: Test it" }]);
  back("1", "Task #1 created successfully: Fix the date");
  use("3", "TaskUpdate", { taskId: "1", status: "completed" });
  use("4", "TaskUpdate", { taskId: "2", status: "in_progress" });
  back("4", "Updated task #2 status");
  use("5", "TaskList", {});
  assert.deepEqual(out.at(-1), { type: "plan", items: [{ text: "Fix the date", state: "done" }, { text: "Test it", now: "Testing it", state: "doing" }] });
  assert.ok(out.every((e) => e.type === "plan"));
  use("6", "TodoWrite", { todos: [{ content: "One", status: "pending", activeForm: "Doing one" }] });
  assert.deepEqual(out.at(-1).items, [{ text: "One", now: "Doing one", state: "todo" }]);
});

test("steps say what's going on in plain words", () => {
  const d = (tool: string, input: Record<string, unknown>) => { const { now, past, small, line } = describeTool(tool, input); return [now, past, small, line]; };
  assert.deepEqual(d("Read", { file_path: "/a/display.cpp" }), ["Reading display.cpp", "Read display.cpp", undefined, "Read(display.cpp)"]);
  assert.deepEqual(d("Edit", { file_path: "/a/b.ts", old_string: "a\nb\nc", new_string: "a\nx\ny\nc" }), ["Editing b.ts", "Edited b.ts", "2 lines added, 1 removed", "Update(b.ts)"]);
  assert.deepEqual(d("Write", { file_path: "/a/b.ts", content: "a\nb\n" }), ["Writing b.ts", "Wrote b.ts", "2 lines", "Write(b.ts)"]);
  assert.deepEqual(d("Bash", { command: "ls -la\nx" }), ["Running a command", "Ran a command", "ls -la", "Bash(ls -la)"]);
  assert.deepEqual(d("Bash", { command: "x", description: "Verify the copy commits" }).slice(0, 2), ["Verifying the copy commits", "Verified the copy commits"]);
  assert.deepEqual(d("Bash", { command: "x", description: "Commit the fix" }).slice(0, 2), ["Committing the fix", "Committed the fix"]);
  assert.deepEqual(d("Bash", { command: "x", description: "Whoami for the box" }).slice(0, 2), ["Whoami for the box", "Whoami for the box"], "not a word it knows");
  assert.deepEqual(d("Bash", { command: "x", description: "Commit and push the fix" }).slice(0, 2), ["Committing and pushing the fix", "Committed and pushed the fix"]);
  assert.deepEqual(d("Bash", { command: "x", description: "Run the full test suite and show the final files" }).slice(0, 2), ["Running the full test suite", "Ran the full test suite"]);
  assert.deepEqual(d("Bash", { command: "x", description: "Compare cats and dogs" })[0], "Comparing cats and dogs");
  assert.equal(d("mcp__github__list_issues", {})[3], "github - list issues");
});

test("jobs from the glasses don't think harder than they're told to", () => {
  assert.deepEqual([undefined, "", "max", " XHigh ", "a lot"].map(effortCap), ["high", "high", "max", "xhigh", "high"]);
});

test("a command that's over says how it went", () => {
  const out = (command: string, said: string) => (ending("1", false, "Bash", said, { command }) as { out?: string }).out;
  assert.equal(out("npm test", "✔ adds (1ms)\n✖ averages (2ms)\nℹ tests 3\nℹ pass 2\nℹ fail 1\n\n✖ failing tests:\n  diff: 'simple'"), "1 of 3 tests failed");
  assert.equal(out("npm test", "ℹ pass 3\nℹ fail 0\nℹ duration_ms 41"), "3 tests passed");
  assert.equal(out("npx vitest run", " Test Files  1 failed (1)\n      Tests  1 failed | 41 passed (42)\n   Duration  1.2s"), "Tests  1 failed | 41 passed (42)");
  assert.equal(out("make", "cc main.c\nFound 3 errors in main.c\nmake: stopped"), "Found 3 errors in main.c");
  assert.equal(out("git commit -m x", "[main 1a2b3c] x\n 1 file changed"), "1 file changed");
  assert.equal(out("ls src", "a.js\nb.js"), undefined, "a list says nothing about how it went");
  assert.equal(out("cd app && cat notes.txt", "hello"), undefined);
});

test("a long task comes back as a short list, and a session keeps the title it was given", async () => {
  const { status, json } = await call("POST", "/v1/outline", { text: "fix the date and then test it" });
  assert.equal(status, 200);
  assert.equal(json.title, "From your Mac");
  assert.match(json.steps[0], /fix the date and then test it/);
  assert.equal((await call("POST", "/v1/outline", {})).status, 400);
  const s = (await call("POST", "/v1/sessions", { prompt: "please fix the date in the calendar and test it", title: "Date fix" })).json;
  assert.equal(s.title, "Date fix");
  assert.deepEqual((await call("GET", `/v1/sessions/${s.id}/ideas`)).json.ideas, [], "still working");
  const events = await follow(s.id, true);
  assert.equal(events[1].type, "began");
  assert.ok(events.every((e) => e.at > 0));
  assert.equal((await call("GET", `/v1/sessions/${s.id}/ideas`)).status, 200);
});

test("side questions keep only what fits, and give up in time", async () => {
  const { ideas, outline } = await import("../src/aside.ts");
  const says = (answer: string): Chatting => ({ close() {}, warm() {}, counts() {}, async ask(a, emit) { assert.ok(a.once); emit({ type: "text", text: answer }); } });
  assert.deepEqual(await outline(says(`{"title":"Date fix","steps":["Fix it"," ","Test it"],"project":"shop"}`), "x", ["shop", "Shop"]), { title: "Date fix", steps: ["Fix it", "Test it"], project: "shop" });
  assert.deepEqual(await outline(says(`{"title":"Date fix","steps":["Fix it"],"project":"made up"}`), "x", ["shop"]), { title: "Date fix", steps: ["Fix it"] });
  assert.equal(await outline(says("Sorry"), "x", []), undefined);
  assert.deepEqual(await ideas(says(`{"ideas":["Commit this","Commit this","${"long ".repeat(30)}"]}`), "x"), ["Commit this"]);
  const never: Chatting = { close() {}, warm() {}, counts() {}, ask: (_a, _e, signal) => new Promise((r) => signal.addEventListener("abort", () => r())) };
  assert.deepEqual(await ideas(never, "x", 20), []);
});
