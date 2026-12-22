import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";

process.env.CODE_SERVER_MOCK = "1";
process.env.MOCK_SPEED = "0.02";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeServer } = await import("../src/server.ts");
const { TurnMapper } = await import("../src/runner.ts");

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
  assert.deepEqual(out.find((e) => e.type === "step" && e.status === "start"), { type: "step", id: "tu1", status: "start", icon: "terminal", label: "Running a command", detail: "Run the tests" });
  assert.ok(out.some((e) => e.type === "step" && e.status === "end"));
  assert.ok(!JSON.stringify(out).includes("helper noise"));
});
