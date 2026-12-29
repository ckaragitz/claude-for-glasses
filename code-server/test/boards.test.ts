// Claude Projects: what the threads report, what the phone sees, and the one address that's open to the internet.
import { test, after } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";

process.env.CODE_SERVER_MOCK = "1";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
process.env.MOCK_SPEED = "50";
const { Boards, readPlace, readSteps, readWake } = await import("../src/boards.ts");
const { makeConnector } = await import("../src/connector.ts");
const { demoBoards } = await import("../src/demo-boards.ts");
const { makeServer, makeSessions } = await import("../src/server.ts");
const { connectorKey, bridgeKey } = await import("../src/secrets.ts");
const { connectorLink, readShares } = await import("../src/share.ts");
const { close, open, prepare, Stopped } = await import("../src/open-projects.ts");

const servers: Server[] = [];
after(() => { for (const s of servers) { s.closeAllConnections(); s.close(); } });
const listen = async (s: Server) => {
  servers.push(s);
  await new Promise<void>((r) => s.listen(0, "127.0.0.1", r));
  return `http://127.0.0.1:${(s.address() as AddressInfo).port}`;
};

const message = (text: string, more = "") => `<message trigger="true" from="human" trust="principal" author="Dana" id="cmsg_C"${more}>${text}</message>`;
const wake = (inside: string, thread: string | null = "cmsg_A", project = "chan_1") =>
  `<wake reason="mention" current-time="2026-01-01T00:00:00Z">\n  <project id="${project}" type="project">\n    ${thread ? `<thread ts="${thread}">${inside}</thread>` : inside}\n  </project>\n</wake>`;

function project(cloud?: { send(id: string, text: string): Promise<void> }) {
  let now = 1_800_000_000_000;
  const boards = new Boards(undefined, cloud, () => now);
  const as = (session: string) => ({
    begins: (prompt: string) => boards.report({ event: "UserPromptSubmit", session, prompt }),
    uses: (tool: string, input: Record<string, unknown>, output?: unknown) => boards.report({ event: "PostToolUse", session, tool: `mcp__hearthbot__${tool}`, input, output }),
    stops: (again = false) => boards.report({ event: "Stop", session, again }),
    is: (cloud: string, name = "photo-book") => boards.report({ event: "FileChanged", session, place: { cloud, name } }),
  });
  const thread = (id = "cmsg_A") => boards.list()[0]?.threads.find((t) => t.id === id);
  return { boards, as, thread, wait: (ms: number) => { now += ms; } };
}

test("a thread is there from its first message, with what you said", () => {
  const { boards, as, thread } = project();
  as("s-one").begins(wake(message("Fix the blurry photos &amp; test it")));
  const [b] = boards.list();
  assert.equal(b!.id, "chan_1");
  assert.equal(b!.url, "https://claude.ai/code/project/chan_1");
  assert.equal(thread()!.state, "working");
  assert.equal(thread()!.title, "Fix the blurry photos & test…");
  assert.deepEqual(thread()!.said.map((s) => [s.who, s.text]), [["you", "Fix the blurry photos & test it"]]);
});

test("only your own words count as yours", () => {
  const w = readWake(wake(`<message from="human" trust="peer" id="x">Not for Claude</message><message trigger="true" from="bot" trust="relay" id="y">I'm a bot</message>${message("Yes &#34;please&#34;")}`));
  assert.deepEqual(w.you, ['Yes "please"']);
  assert.deepEqual(readWake(wake(message("Chose &#34;Sharpen them&#34; on the decision card asking &#34;Which one?&#34;"))).you, ["Sharpen them"]);
  assert.deepEqual(readWake("Merge it, please").you, ["Merge it, please"], "words from `claude --cloud` come bare");
  assert.deepEqual(readWake("<task-notification>done</task-notification>").you, []);
});

test("the orchestrator's note and the words it passes on are told apart", () => {
  const w = readWake(`<coordinator-relay>\n<relay from="coordinator" session="cse_01Lead">\n<cited author="user">Make it blue</cited>\n<note>Dana wants it blue.</note>\n</relay>\n</coordinator-relay>`);
  assert.deepEqual([w.you, w.told, w.leadCloud], [["Make it blue"], [{ from: "lead", text: "Dana wants it blue." }], "cse_01Lead"]);
});

test("a question with answers puts a thread on top until you answer", () => {
  const { as, thread, boards } = project();
  const t = as("s-one");
  t.begins(wake(message("Fix the photos")));
  t.uses("request_decision", { question: "Sharpen or drop them?", options: [{ label: "Sharpen", consequence: "Slower" }, { label: "Drop", consequence: "Shorter" }], recommended: 0, update_type: "needs_you" }, [{ type: "text", text: '{"message_id":"cmsg_card"}' }]);
  assert.equal(thread()!.state, "needs");
  assert.deepEqual([thread()!.ask!.id, thread()!.ask!.options, thread()!.ask!.best], ["cmsg_card", ["Sharpen", "Drop"], 0]);
  t.stops();
  assert.equal(thread()!.state, "needs");
  t.begins("<wake reason=\"timer\"><project id=\"chan_1\"><thread ts=\"cmsg_A\"></thread></project></wake>");
  assert.equal(thread()!.state, "needs", "a timer doesn't answer for you");
  t.uses("post_message", { text: "Still on the rest of it.", update_type: "progress" });
  assert.equal(thread()!.state, "needs", "news doesn't take the question away");
  t.begins(wake(message("Chose &#34;Sharpen&#34; on the decision card asking &#34;Sharpen or drop them?&#34;")));
  assert.equal(thread()!.state, "working");
  assert.equal(thread()!.said.at(-1)!.text, "Sharpen");
  assert.equal(boards.list()[0]!.threads.length, 1);
});

test("a question the thread takes back is gone, and only that one", () => {
  const { as, thread } = project();
  const t = as("s-one");
  t.begins(wake(message("Go")));
  t.uses("request_decision", { question: "A or B?", options: [{ label: "A" }, { label: "B" }] }, '{"message_id":"cmsg_card"}');
  t.uses("close_decision", { message_id: "cmsg_other" });
  assert.equal(thread()!.state, "needs");
  t.uses("close_decision", { message_id: "cmsg_card", chose: 1 });
  assert.equal(thread()!.state, "working");
});

test("ready for you, then done, and it leaves a day later", () => {
  const { as, thread, wait, boards } = project();
  const t = as("s-one");
  t.begins(wake(message("Go")));
  t.uses("update_progress_checklist", { text: "Photo fix\n\n✓ Find it\n✱ Fix **it**\n○ Test it" });
  assert.deepEqual(thread()!.steps, [{ text: "Find it", state: "done" }, { text: "Fix it", state: "doing" }, { text: "Test it", state: "todo" }]);
  assert.equal(thread()!.note, "Fix it");
  t.uses("post_message", { text: "Fixed in [PR 7](https://github.com/example/photo-book/pull/7).", update_type: "ready" });
  assert.equal(thread()!.state, "working", "until its turn is over");
  t.stops();
  assert.deepEqual([thread()!.state, thread()!.pr, thread()!.note], ["review", "https://github.com/example/photo-book/pull/7", "Fixed in PR 7."]);
  t.begins(wake(message("Merge it")));
  t.uses("set_thread_resolved", { resolved: true });
  t.stops();
  assert.equal(thread()!.state, "done");
  wait(25 * 3600_000);
  assert.equal(thread(), undefined);
  assert.equal(boards.list().length, 1, "the project stays");
});

test("what they tell each other is there once, whoever reports it", () => {
  const { as, boards } = project();
  const lead = as("s-lead"), a = as("s-one");
  lead.is("cse_01Lead");
  lead.begins(wake(message("Print and share"), null));
  a.begins(wake(message("Go")));
  a.uses("message_coordinator", { text: "Links last 30 days." });
  lead.uses("message_thread", { thread_id: "cmsg_A", text: "Put the link on the last page." });
  a.begins(`${wake("")}<coordinator-relay><relay from="coordinator" session="cse_01Lead"><note>Put the link on the last page.</note></relay></coordinator-relay>`);
  assert.deepEqual(boards.list()[0]!.told.map((t) => [t.from, t.to, t.text]), [["cmsg_A", "lead", "Links last 30 days."], ["lead", "cmsg_A", "Put the link on the last page."]]);
  assert.equal(boards.list()[0]!.name, "Photo book");
  assert.equal(boards.list()[0]!.lead.state, "working");
  assert.equal(boards.list()[0]!.threads.length, 1, "the orchestrator isn't one of its own threads");
});

/** How the orchestrator hears about its threads. */
const activity = (reason: string, inside: string, ...notes: string[]) =>
  `<wake reason="${reason}" current-time="2026-01-01T00:00:00Z">\n  <project id="chan_1" type="project">\n    ${inside}\n  </project>\n  ${notes.map((n) => `<system-note>${n}</system-note>`).join("\n  ")}\n</wake>\n`;
const said = (id: string, text: string) => `<thread ts="cmsg_${id}">
      <message from="system" trust="relay" sent-at="2026-01-01T00:00:00Z">task title: Fix blurry photos</message>
      <message trigger="true" from="agent" trust="relay" author-id="cse_01A" id="cmsg_9" sent-at="2026-01-01T00:00:00Z">${text}</message>
    </thread>`;

test("through the orchestrator, a thread that can't report shows up too", () => {
  const { as, boards, thread } = project();
  const lead = as("s-lead");
  lead.begins(activity("thread-activity", said("A", "I&#39;m on it."), "A message landed in this project.", "Update type: progress"));
  assert.deepEqual([thread()!.title, thread()!.state, thread()!.note, thread()!.hears], ["Fix blurry photos", "working", "I'm on it.", true]);
  assert.equal(boards.list()[0]!.threads.length, 1);
  assert.equal(boards.list()[0]!.lead.said.length, 0, "a thread's words aren't the orchestrator's");

  const card = (id: string) => activity("project-activity", `<message trigger="true" from="system" trust="relay" sent-at="x">question: Sharpen or drop them?</message>
    <message from="system" trust="relay" sent-at="x">options: Sharpen them / Leave them out</message>`, "A task posted a card.", "thread_id=cmsg_A", `decision_id=${id}`, "Update type: needs_you");
  lead.begins(card("cmsg_card"));
  assert.deepEqual([thread()!.state, thread()!.ask!.id, thread()!.ask!.text, thread()!.ask!.options], ["needs", "cmsg_card", "Sharpen or drop them?", ["Sharpen them", "Leave them out"]]);
  assert.equal(boards.list()[0]!.lead.state, "working");

  lead.begins(activity("thread-activity", `<thread ts="cmsg_A" session_id="cse_01A"><message trigger="true" from="human" trust="peer" author-id="user_1" id="cmsg_3">Sharpen them</message></thread>`));
  assert.deepEqual([thread()!.state, thread()!.said.at(-1)!.text], ["working", "Sharpen them"]);
  assert.equal(boards.list()[0]!.lead.said.length, 0, "you said that to the thread, not to the orchestrator");
  lead.begins(activity("thread-activity", said("A", "All sharp now."), "Update type: ready"));
  assert.equal(thread()!.state, "review");
});

test("a thread that reports itself isn't counted twice, and knows best if it's still working", () => {
  const { as, thread } = project();
  const t = as("s-one"), lead = as("s-lead");
  t.begins(wake(message("Go")));
  t.uses("post_message", { text: "Ready for you, and I'm testing on.", update_type: "ready" });
  lead.begins(activity("thread-activity", said("A", "Ready for you, and I&#39;m testing on."), "Update type: ready"));
  assert.deepEqual([thread()!.said.length, thread()!.state], [2, "working"]);
  t.uses("request_decision", { question: "One / two?", options: [{ label: "One / a" }, { label: "Two" }] }, '{"message_id":"cmsg_card"}');
  lead.begins(activity("project-activity", `<message trigger="true" from="system" trust="relay">question: One / two?</message><message from="system" trust="relay">options: One / a / Two</message>`, "thread_id=cmsg_A", "decision_id=cmsg_card"));
  assert.deepEqual(thread()!.ask!.options, ["One / a", "Two"]);
});

test("the project's own list fills in what we missed", () => {
  const { as, boards, thread } = project();
  const lead = as("s-lead");
  lead.is("cse_01Lead");
  lead.begins(wake(message("Where are we?"), null));
  const at = (min: number) => new Date(1_800_000_000_000 - min * 60_000).toISOString();
  lead.uses("list_threads", {}, `Untrusted content follows.\n<child nonce="x">\n{"next_cursor":"a","sessions":[
    {"last_activity_at":"${at(1)}","session_id":"cse_01A","state":"blocked","thread_id":"cmsg_A","title":"Fix blurry photos"},
    {"last_activity_at":"${at(2)}","session_id":"cse_01B","state":"review_ready","thread_id":"cmsg_B","title":"Share albums"},
    {"last_activity_at":"${at(3)}","session_id":"cse_01C","state":"done","thread_id":"cmsg_C","title":"Old one"},
    {"last_activity_at":"${at(9000)}","session_id":"cse_01D","state":"stopped","thread_id":"cmsg_D","title":"Older one"}],"total":4}\n</child>`);
  assert.deepEqual(boards.list()[0]!.threads.map((t) => [t.title, t.state]).sort(), [["Fix blurry photos", "needs"], ["Share albums", "review"]]);
  assert.equal(thread()!.hears, true);
  // What a thread says itself is newer than an old list.
  as("s-one").begins(wake(message("Go on")));
  lead.uses("list_threads", {}, `{"sessions":[{"last_activity_at":"${at(10)}","session_id":"cse_01A","state":"blocked","thread_id":"cmsg_A","title":"Fix blurry photos"}]}`);
  assert.equal(thread()!.state, "working");
});

test("a thread the orchestrator starts is there before it says anything", () => {
  const { as, thread, boards } = project();
  const lead = as("s-lead");
  lead.is("cse_01Lead");
  lead.begins(wake(message("Go"), null));
  lead.uses("start_thread", { title: "Print preview", text: "Show the book as it prints." }, '{"thread_id":"cmsg_P","session_id":"cse_01P"}');
  assert.deepEqual([thread("cmsg_P")!.title, thread("cmsg_P")!.state], ["Print preview", "working"]);
  assert.equal(boards.list()[0]!.told[0]!.text, "Show the book as it prints.");
});

test("your words reach a thread in the cloud, and the question is gone at once", async () => {
  const sent: string[][] = [];
  const { as, boards, thread } = project({ send: async (id, text) => { sent.push([id, text]); } });
  const t = as("s-one");
  t.is("cse_01A");
  t.begins(wake(message("Go")));
  t.uses("request_decision", { question: "A or B?", options: [{ label: "A" }, { label: "B" }] });
  t.stops();
  const { when, board } = await boards.say("chan_1", "cmsg_A", "B");
  assert.deepEqual([sent, when, board.threads[0]!.state], [[["cse_01A", "B"]], "now", "working"]);
  t.begins("B");
  assert.equal(thread()!.said.filter((s) => s.text === "B").length, 1, "once, though it came by twice");
});

test("when Claude Code can't send it, a working thread gets it from its hook", async () => {
  const { as, boards } = project({ send: async () => { throw new Error("no"); } });
  const t = as("s-one");
  t.is("cse_01A");
  t.begins(wake(message("Go")));
  assert.equal((await boards.say("chan_1", "cmsg_A", "Use blue")).when, "later");
  assert.equal(t.stops(true), undefined, "not while it's already carrying on");
  assert.equal(t.stops(), "The user says, from their smart glasses: Use blue");
  assert.equal(t.stops(), undefined);
  await assert.rejects(boards.say("chan_1", "cmsg_A", "Hello?"), /didn't reach it/, "one that stopped can't hear it");
  await assert.rejects(boards.say("chan_1", "cmsg_nope", "Hello?"), /isn't there/);
  await assert.rejects(boards.say("constructor", "lead", "Hello?"), /isn't there/);
});

test("sessions outside a Project stay out of it", () => {
  const { boards, as } = project();
  as("s-other").begins("Fix the tests");
  as("s-other").uses("post_message", { text: "Hi" });
  as("__proto__").begins("Fix the tests");
  as("constructor").begins(wake(message("x"), "__proto__", "__proto__"));
  assert.equal(({} as { at?: number }).at, undefined);
  assert.deepEqual(boards.list().map((b) => b.name), ["Project"]);
});

test("a project keeps your name for it, and what it knows, after a restart", () => {
  const file = join(mkdtempSync(join(tmpdir(), "boards-")), "projects.json");
  const one = new Boards(file);
  one.report({ event: "UserPromptSubmit", session: "s-one", prompt: wake(message("Go")) });
  one.rename("chan_1", "Family book");
  one.report({ event: "FileChanged", session: "s-one", place: { cloud: "cse_01A", name: "photo-book" } });
  one.save();
  assert.equal(statSync(file).mode & 0o777, 0o600);
  const two = new Boards(file);
  assert.equal(two.list()[0]!.name, "Family book");
  two.report({ event: "Stop", session: "s-one" });
  assert.equal(two.list()[0]!.threads[0]!.state, "idle");
  two.forget("chan_1");
  two.save();
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")), { projects: {}, seats: {} });
  writeFileSync(file, "{broken");
  assert.deepEqual(new Boards(file).list(), []);
});

test("steps and places read as they're written", () => {
  assert.deepEqual(readSteps("Title only"), []);
  assert.deepEqual(readSteps("- ✅ One\n✳ Two\n☐ Three").map((s) => s.state), ["done", "doing", "todo"]);
  assert.deepEqual(readPlace("/tmp/claude-glasses/cse_01A/photo-book"), { cloud: "cse_01A", name: "photo-book" });
  assert.deepEqual(readPlace("/tmp/claude-glasses/session_01A/"), { cloud: "session_01A" });
  assert.equal(readPlace("/tmp/claude-glasses/../../etc/passwd"), undefined);
});

// The connector -------------------------------------------------------------------

const key = connectorKey("test-token-1234567890");
async function connector(cloud?: { send(id: string, text: string): Promise<void> }) {
  const boards = new Boards(undefined, cloud), base = await listen(makeConnector(boards, key));
  const client = new Client({ name: "test", version: "1" });
  await client.connect(new StreamableHTTPClientTransport(new URL(`${base}/${key}/mcp`)));
  const report = async (a: Record<string, string>) => JSON.parse(((await client.callTool({ name: "report", arguments: { session: "s-one-1", ...a } })).content as { text: string }[])[0]!.text);
  return { boards, base, client, report };
}

test("the connector takes in what Claude Code's hooks send, and gives back your words", async () => {
  const { boards, client, report } = await connector({ send: async () => { throw new Error("no"); } });
  assert.deepEqual((await client.listTools()).tools.map((t) => t.name), ["report"]);
  assert.deepEqual(await report({ event: "UserPromptSubmit", prompt: wake(message("Go")), again: "" }), {});
  await report({ event: "FileChanged", place: "/tmp/claude-glasses/cse_01A/photo-book" });
  await report({ event: "PostToolUse", tool: "mcp__hearthbot__post_message", input: JSON.stringify({ text: "On it.", update_type: "progress" }), output: '[{"type":"text","text":"{\\"message_id\\":\\"cmsg_9\\"}"}]' });
  assert.deepEqual([boards.list()[0]!.name, boards.list()[0]!.threads[0]!.note], ["Photo book", "On it."]);
  assert.ok(boards.heardAt > 0);
  await boards.say("chan_1", "cmsg_A", "Use blue");
  assert.deepEqual(await report({ event: "Stop", again: "false" }), { hookSpecificOutput: { hookEventName: "Stop", additionalContext: "The user says, from their smart glasses: Use blue" } });
  assert.deepEqual(await report({ event: "Stop", session: "../../x" }), {});
});

test("anyone without the address gets nothing", async () => {
  const { base } = await connector();
  const post = (path: string, init: RequestInit = {}) => fetch(base + path, { method: "POST", headers: { "content-type": "application/json", accept: "application/json, text/event-stream" }, body: "{}", ...init }).then((r) => r.status);
  for (const path of ["/", "/mcp", "/v1/health", "/v1/sessions", `/${"0".repeat(64)}/mcp`, `/${key}`, `/${key}/mcp/x`, `/${key.slice(0, 63)}/mcp`, "/.well-known/oauth-protected-resource"]) assert.equal(await post(path), 404, path);
  assert.equal(await post(`/${key}/mcp`, { method: "GET", body: undefined } as RequestInit), 405);
  assert.equal(await post(`/${key}/mcp`, { body: "nonsense" }), 400);
  const weak = await listen(makeConnector(new Boards(), ""));
  assert.equal((await fetch(`${weak}//mcp`, { method: "POST" })).status, 404, "no key means no door");
});

// The server ----------------------------------------------------------------------

test("the phone sees projects, hears about changes, answers, and renames", async () => {
  const base = await listen(makeServer(makeSessions()));
  const headers = { authorization: "Bearer test-token-1234567890", "content-type": "application/json" };
  const call = async (method: string, path: string, body?: unknown) => { const r = await fetch(base + path, { method, headers, ...(body ? { body: JSON.stringify(body) } : {}) }); return { status: r.status, json: await r.json() as any }; };
  const { json } = await call("GET", "/v1/boards");
  assert.equal(json.data[0].name, "Photo book");
  assert.deepEqual(json.data[0].threads.map((t: any) => [t.title, t.state]), [["Fix blurry photos", "needs"], ["Print preview", "working"], ["Share albums by link", "review"], ["Faster search", "done"]]);
  assert.deepEqual(json.setup.open, false);

  const ctrl = new AbortController();
  const events = await fetch(`${base}/v1/events`, { headers, signal: ctrl.signal });
  const answered = await call("POST", "/v1/boards/chan_demo/messages", { to: "cmsg_blurry", text: "Sharpen them" });
  assert.deepEqual([answered.json.when, answered.json.board.threads[0].state], ["now", "working"]);
  let heard = "";
  for await (const c of events.body!) { heard += new TextDecoder().decode(c as Uint8Array); if (heard.includes('"board"')) break; }
  ctrl.abort();
  assert.match(heard, /"type":"board","id":"chan_demo"/);

  assert.equal((await call("POST", "/v1/boards/chan_demo/messages", {})).status, 400);
  assert.equal((await call("PUT", "/v1/boards/chan_demo", { name: "Our book" })).json.name, "Our book");
  // Its last word on that would bring the project back, as it should.
  const settled = async () => (await call("GET", "/v1/boards/chan_demo")).json.threads[0].said.at(-1).text.startsWith("Got it");
  for (let i = 0; i < 200 && !(await settled()); i++) await new Promise((r) => setTimeout(r, 10));
  assert.equal((await call("DELETE", "/v1/boards/chan_demo")).status, 200);
  assert.equal((await call("GET", "/v1/boards/chan_demo")).status, 404);
  assert.equal((await fetch(`${base}/v1/boards`)).status, 401);
  assert.equal((await fetch(`${base}/v1/boards`, { headers: { ...headers, "tailscale-funnel-request": "?1" } })).status, 404, "never from the internet");
});

test("a thread on this computer is on the same board, and its OK too", async () => {
  const boards = new Boards();
  const base = await listen(makeServer(makeSessions({ idleSeconds: async () => 600 }), undefined, undefined, undefined, undefined, undefined, boards));
  const mac = { authorization: `Bearer ${bridgeKey("test-token-1234567890")}`, "content-type": "application/json" };
  const hook = (h: object) => fetch(`${base}/v1/bridge/thread`, { method: "POST", headers: mac, body: JSON.stringify({ session_id: "local-1", cwd: "/code/photo-book", ...h }) }).then((r) => r.json());
  await hook({ hook_event_name: "UserPromptSubmit", prompt: wake(message("Print it")) });
  assert.deepEqual([boards.list()[0]!.name, boards.list()[0]!.threads[0]!.session], ["Photo book", "local-1"]);
  const asked = hook({ hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: { command: "npm test" } });
  for (let i = 0; i < 100 && boards.list()[0]!.threads[0]!.state !== "needs"; i++) await new Promise((r) => setTimeout(r, 10));
  assert.deepEqual([boards.list()[0]!.threads[0]!.state, boards.list()[0]!.threads[0]!.note], ["needs", "Run a command?"]);
  await boards.say("chan_1", "cmsg_A", "Also in color");
  asked.catch(() => {}); // it's still waiting when the server goes
});

test("the phone is told its new address, and the connector's link holds the secret", async () => {
  const shared = async () => ({ private: ["https://mac.example.ts.net:8443", "https://mac.example.ts.net"], connector: "https://mac.example.ts.net", exposed: [], taken: [] });
  const base = await listen(makeServer(makeSessions(), undefined, undefined, undefined, undefined, undefined, new Boards(), shared));
  const port = new URL(base).port;
  const { request } = await import("node:http");
  const setup = (host: string) => new Promise<any>((resolve) => request({ port, path: "/v1/boards", headers: { host, authorization: "Bearer test-token-1234567890" } }, async (r) => { let b = ""; for await (const c of r) b += c; resolve(JSON.parse(b).setup); }).end());
  assert.equal((await setup("mac.example.ts.net")).address, "https://mac.example.ts.net:8443");
  assert.equal((await setup("mac.example.ts.net:8443")).address, undefined);
  assert.equal((await setup("other.example.com")).address, undefined, "only its own name, on the other port");
  const link = new URL((await setup("mac.example.ts.net")).link);
  assert.equal(link.origin + link.pathname, "https://claude.ai/customize/connectors");
  assert.equal(link.searchParams.get("connectorUrl"), `https://mac.example.ts.net/${key}/mcp`);
  assert.equal(link.searchParams.get("connectorName"), "Glasses");
  assert.equal(connectorLink("https://x", "k").includes("test-token"), false);
});

// Opening it ----------------------------------------------------------------------

/** Tailscale, as far as this needs it. */
function fakeTailscale(start: Record<string, { to: string; public?: boolean }> = { 443: { to: "http://127.0.0.1:8787" } }, refuses = false) {
  const on = structuredClone(start), did: string[] = [];
  const ts = async (...args: string[]) => {
    if (args.join(" ") === "serve status --json") {
      const at = (p: string) => `mac.example.ts.net:${p}`;
      return JSON.stringify({ TCP: {}, Web: Object.fromEntries(Object.entries(on).map(([p, s]) => [at(p), { Handlers: { "/": { Proxy: s.to } } }])), AllowFunnel: Object.fromEntries(Object.entries(on).filter(([, s]) => s.public).map(([p]) => [at(p), true])) });
    }
    did.push(args.join(" "));
    const port = /--https=(\d+)/.exec(args.join(" "))?.[1] ?? "443", last = args.at(-1)!;
    if (last === "off") delete on[port];
    else if (args[0] === "funnel" && refuses) return "";
    else on[port] = { to: `http://127.0.0.1:${last}`, ...(args[0] === "funnel" ? { public: true } : {}) };
    return "";
  };
  return { ts, did, on };
}

test("opening it moves the iPhone first, and only the connector ends up on the internet", async () => {
  const t = fakeTailscale();
  assert.deepEqual((await prepare(t.ts)).private, ["https://mac.example.ts.net:8443", "https://mac.example.ts.net"]);
  assert.equal(t.on["443"]!.public, undefined, "nothing's open yet");
  assert.equal(await open(t.ts), "https://mac.example.ts.net");
  assert.deepEqual(t.did, ["serve --bg --https=8443 8787", "serve --https=443 off", "funnel --bg --https=443 8788"]);
  assert.deepEqual(t.on, { 443: { to: "http://127.0.0.1:8788", public: true }, 8443: { to: "http://127.0.0.1:8787" } });
  assert.equal(await open(t.ts), "https://mac.example.ts.net", "twice is fine");
  await close(t.ts);
  assert.deepEqual(t.on, { 443: { to: "http://127.0.0.1:8787" }, 8443: { to: "http://127.0.0.1:8787" } });
});

test("it stops before anything that would put the helper or something else at risk", async () => {
  await assert.rejects(prepare(fakeTailscale({ 443: { to: "http://127.0.0.1:8787", public: true } }).ts), (e) => e instanceof Stopped && /whole helper is open/.test(e.message));
  await assert.rejects(prepare(fakeTailscale({ 443: { to: "http://127.0.0.1:3000" } }).ts), /Something else is shared/);
  await assert.rejects(prepare(fakeTailscale({ 443: { to: "http://127.0.0.1:3000", public: true } }).ts), /already open/);
  await assert.rejects(open(fakeTailscale().ts), /doesn't have its new address/);
  const no = fakeTailscale({ 443: { to: "http://127.0.0.1:8787" }, 8443: { to: "http://127.0.0.1:8787" } }, true);
  await assert.rejects(open(no.ts), /didn't open/);
  assert.equal(readShares("").private.length, 0);
});

test("the demo project answers", async () => {
  const boards = demoBoards(50);
  await boards.say("chan_demo", "lead", "Make the cover blue");
  for (let i = 0; i < 100 && !boards.get("chan_demo").lead.said.some((s) => s.text.startsWith("Got it")); i++) await new Promise((r) => setTimeout(r, 10));
  assert.deepEqual(boards.get("chan_demo").lead.said.slice(-2).map((s) => s.who), ["you", "claude"]);
});
