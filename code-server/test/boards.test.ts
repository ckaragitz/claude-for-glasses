// Claude Projects: what the threads report, what the phone sees, and the one address that's open to the internet.
import { test, after } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";

process.env.CODE_SERVER_MOCK = "1";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
process.env.MOCK_SPEED = "50";
const { Boards, readPlace, readReset, readSettled, readSteps, readWake } = await import("../src/boards.ts");
const { makeConnector } = await import("../src/connector.ts");
const { demoBoards } = await import("../src/demo-boards.ts");
const { makeServer, makeSessions } = await import("../src/server.ts");
const { connectorKey, bridgeKey } = await import("../src/secrets.ts");
const { readPull } = await import("../src/pulls.ts");
const { connectorLink, readShares, tailscale } = await import("../src/share.ts");
const { close, guide, open, pack, prepare, Stopped } = await import("../src/open-projects.ts");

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
    stops: () => boards.report({ event: "Stop", session }),
    fails: (message: string, kind = "unknown") => boards.report({ event: "StopFailure", session, kind, message }),
    asks: (command: string, gone = new AbortController().signal, ms = 60_000) => boards.permit({ session, tool: "Bash", input: { command, description: "Try it" } }, gone, ms),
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
  assert.deepEqual([w.cited, w.told, w.leadCloud], [["Make it blue"], [{ from: "lead", text: "Dana wants it blue." }], "cse_01Lead"]);
});

test("a question with answers puts a thread on top until you answer", () => {
  const { as, thread, boards } = project();
  const t = as("s-one");
  t.begins(wake(message("Fix the photos")));
  t.uses("request_decision", { question: "Sharpen or drop them?", options: [{ label: "Sharpen", consequence: "Slower" }, { label: "Drop", consequence: "Shorter" }], recommended: 0, update_type: "needs_you" }, [{ type: "text", text: '{"message_id":"cmsg_card"}' }]);
  assert.equal(thread()!.state, "needs");
  assert.deepEqual([thread()!.ask!.id, thread()!.ask!.options, thread()!.ask!.best], ["cmsg_card", ["Sharpen", "Drop"], 0]);
  assert.deepEqual(thread()!.ask!.notes, ["Slower", "Shorter"], "and what follows from each");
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
const said = (id: string, text: string, message = `cmsg_${text.replace(/\W/g, "")}`) => `<thread ts="cmsg_${id}">
      <message from="system" trust="relay" sent-at="2026-01-01T00:00:00Z">task title: Fix blurry photos</message>
      <message trigger="true" from="agent" trust="relay" author-id="cse_01A" id="${message}" sent-at="2026-01-01T00:00:00Z">${text}</message>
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
  assert.equal(t.stops(), "The user says, from their smart glasses: Use blue");
  assert.equal(t.stops(), undefined);
  await assert.rejects(boards.say("chan_1", "cmsg_A", "Hello?"), /didn't reach it/, "one that stopped can't hear it");
  await assert.rejects(boards.say("chan_1", "cmsg_nope", "Hello?"), /isn't there/);
  await assert.rejects(boards.say("constructor", "lead", "Hello?"), /isn't there/);
});

test("words it gets while it's carrying on aren't left lying", async () => {
  const { as, boards } = project({ send: async () => { throw new Error("no"); } });
  const t = as("s-one");
  t.is("cse_01A");
  t.begins(wake(message("Go")));
  await boards.say("chan_1", "cmsg_A", "Use blue");
  assert.match(t.stops()!, /Use blue/);
  await boards.say("chan_1", "cmsg_A", "And bigger");
  assert.match(t.stops()!, /And bigger/);
  assert.equal(t.stops(), undefined);
});

test("a question that was answered doesn't come back with old news", () => {
  const { as, thread, wait } = project();
  const t = as("s-one"), lead = as("s-lead");
  const card = activity("project-activity", `<message trigger="true" from="system" trust="relay">question: A or B?</message><message from="system" trust="relay">options: A / B</message>`, "thread_id=cmsg_A", "decision_id=cmsg_card");
  t.begins(wake(message("Go")));
  t.uses("request_decision", { question: "A or B?", options: [{ label: "A" }, { label: "B" }] }, '{"message_id":"cmsg_card"}');
  t.begins(wake(message("Chose &#34;A&#34; on the decision card asking &#34;A or B?&#34;")));
  wait(20 * 60_000);
  lead.begins(card);
  assert.deepEqual([thread()!.state, thread()!.ask], ["working", undefined]);
  t.uses("post_message", { text: "Can I go on?", update_type: "needs_you" }, { message_id: "cmsg_q" });
  t.begins(wake(message("Yes")));
  wait(20 * 60_000);
  lead.begins(activity("thread-activity", said("A", "Can I go on?", "cmsg_q"), "Update type: needs_you"));
  assert.equal(thread()!.ask, undefined);
});

test("a thread can say the same thing twice, and mean it", () => {
  const { as, thread } = project();
  const t = as("s-one"), lead = as("s-lead");
  t.begins(wake(message("Go")));
  for (const id of ["cmsg_q1", "cmsg_q2"]) {
    t.uses("post_message", { text: "Can I go on?", update_type: "needs_you" }, `{"message_id":"${id}"}`);
    lead.begins(activity("thread-activity", said("A", "Can I go on?", id), "Update type: needs_you"));
    assert.deepEqual([thread()!.state, thread()!.ask!.id], ["needs", id]);
    t.begins(wake(message("Yes")));
    assert.equal(thread()!.state, "working");
  }
  assert.equal(thread()!.said.filter((s) => s.who === "claude").length, 2);
  // Without an id to go by, the one that comes through the orchestrator is the copy.
  t.uses("post_message", { text: "On it.", update_type: "progress" });
  lead.begins(activity("thread-activity", said("A", "On it."), "Update type: progress"));
  assert.equal(thread()!.said.filter((s) => s.text === "On it.").length, 1);
  assert.deepEqual(Object.keys(thread()!.said[0]!), ["who", "text", "at"]);
});

test("an edit changes the message it's for", () => {
  const { as, thread } = project();
  const t = as("s-one");
  t.begins(wake(message("Go")));
  t.uses("post_message", { text: "First", update_type: "progress" }, { message_id: "cmsg_1" });
  t.uses("post_message", { text: "Second", update_type: "needs_you" }, { message_id: "cmsg_2" });
  t.uses("edit_message", { message_id: "cmsg_1", text: "First, fixed" });
  t.uses("edit_message", { message_id: "cmsg_nope", text: "Lost" });
  assert.deepEqual(thread()!.said.slice(1).map((s) => s.text), ["First, fixed", "Second"]);
  t.uses("edit_message", { message_id: "cmsg_2", text: "Second, better" });
  assert.equal(thread()!.ask!.text, "Second, better");
});

test("a new request for an OK is up, not the one that was answered in the Claude app", async () => {
  const { as, boards, thread, wait } = project();
  const t = as("s-one"), gone = new AbortController();
  t.begins(wake(message("Go")));
  const first = t.asks("npm test", gone.signal);
  gone.abort();
  assert.equal(await first, undefined);
  assert.equal(thread()!.ask!.late, true, "we can't tell yet if it's over");
  wait(60_000);
  const second = t.asks("npm run build");
  assert.deepEqual([thread()!.ask!.detail, thread()!.ask!.late], ["npm run build", undefined]);
  boards.decide("chan_1", "cmsg_A", thread()!.ask!.id, true);
  assert.equal(await second, true);
  assert.deepEqual([thread()!.ask, thread()!.state], [undefined, "working"]);
});

test("a thread on this computer that's cut off isn't working anymore", () => {
  const { boards, thread } = project();
  const here = (event: string, more = {}) => boards.report({ event, session: "s-mac", here: true, ...more });
  for (const [event, more, state] of [["Notification", { kind: "idle_prompt" }, "idle"], ["Interrupt", {}, "idle"], ["StopFailure", { message: "API Error: overloaded" }, "needs"]] as const) {
    here("UserPromptSubmit", { prompt: wake(message("Go")) });
    assert.equal(thread()!.state, "working");
    here(event, more);
    assert.equal(thread()!.state, state, event);
  }
  here("PreToolUse", { tool: "Bash" });
  assert.equal(thread()!.state, "working", "it's doing something, so it's going on");
});

test("after a restart, words don't go to a session that may be gone", async () => {
  const file = join(mkdtempSync(join(tmpdir(), "boards-")), "projects.json"), told: string[] = [];
  const one = new Boards(file);
  one.report({ event: "UserPromptSubmit", session: "s-mac", here: true, prompt: wake(message("Go")) });
  one.save();
  const two = new Boards(file, { send: async (id) => { told.push(id); } });
  two.tell = async (session) => { told.push(session); };
  assert.deepEqual([two.list()[0]!.threads[0]!.state, two.list()[0]!.threads[0]!.hears], ["idle", false]);
  await assert.rejects(two.say("chan_1", "cmsg_A", "Go on"), /didn't reach it/);
  two.report({ event: "PreToolUse", session: "s-mac", here: true, tool: "Bash" });
  assert.equal(two.list()[0]!.threads[0]!.state, "working", "it was only us who left");
  await two.say("chan_1", "cmsg_A", "Go on");
  assert.deepEqual(told, ["s-mac"]);
});

test("nothing about a session outside a Project is written down", () => {
  const file = join(mkdtempSync(join(tmpdir(), "boards-")), "projects.json"), boards = new Boards(file);
  boards.report({ event: "FileChanged", session: "s-other", place: { cloud: "cse_01Other", name: "secret-repo" } });
  boards.report({ event: "UserPromptSubmit", session: "s-other", prompt: "Fix the tests" });
  boards.report({ event: "FileChanged", session: "s-other", place: { cloud: "cse_01Other", name: "secret-repo" } });
  // One in a Project says where it is before its first message, and that still counts.
  boards.report({ event: "FileChanged", session: "s-one", place: { cloud: "cse_01A", name: "photo-book" } });
  boards.report({ event: "UserPromptSubmit", session: "s-one", prompt: wake(message("Go")) });
  boards.save();
  assert.ok(!/secret-repo|cse_01Other|s-other/.test(readFileSync(file, "utf8")));
  assert.equal(boards.list()[0]!.name, "Photo book");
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
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")).projects, {});
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")).seats, {});
  assert.ok(new Boards(file).heardAt > 0, "the iPhone's setup page stays done");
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

test("older messages that are passed on again settle nothing, and show once", () => {
  const { as, thread, boards, wait } = project();
  const relay = (...said: string[]) => wake(`<relay from="coordinator" session="cse_01Lead">${said.map((s, i) => `<cited author="user">${s} &lt;!-- reply ${i} --&gt;</cited>`).join("")}<note>Go on.</note></relay>`);
  const t = as("s-one"), lead = as("s-lead");
  t.begins(relay("Make an album", "Use blue"));
  assert.deepEqual(thread()!.said.map((s) => s.text), ["Make an album", "Use blue"]);
  t.uses("request_decision", { question: "A or B?", options: [{ label: "A" }, { label: "B" }] }, '{"message_id":"cmsg_card"}');
  wait(3600_000);
  t.begins(relay("Make an album", "Use blue"));
  assert.equal(thread()!.state, "needs", "none of that answers it");
  assert.equal(thread()!.said.length, 2);
  lead.begins(wake(message("Take A"), null));
  t.begins(relay("Use blue", "Take A"));
  assert.equal(thread()!.state, "working", "you said this one after it asked");
  assert.deepEqual(boards.list()[0]!.threads[0]!.said.map((s) => s.text), ["Make an album", "Use blue", "Take A"]);
});

test("a helper on this computer doesn't speak for its thread in the cloud", async () => {
  const sent: string[] = [];
  const { boards, as, thread } = project({ send: async (id) => { sent.push(id); } });
  boards.tell = async (session) => { sent.push(session); };
  const here = (event: string) => boards.report({ event, session: "s-mac", here: true, ...(event === "UserPromptSubmit" ? { prompt: wake(message("Go")) } : {}) });
  here("UserPromptSubmit");
  assert.equal(thread()!.session, "s-mac");
  as("s-one").begins(wake(message("Go")));
  as("s-one").is("cse_01A");
  here("Stop");
  assert.deepEqual([thread()!.state, thread()!.session], ["working", undefined]);
  await boards.say("chan_1", "cmsg_A", "Hello");
  assert.deepEqual(sent, ["cse_01A"]);
});

test("odd text doesn't keep the helper busy", () => {
  const { as, thread } = project();
  const t = as("s-one"), from = Date.now();
  t.begins(wake(message("Go")));
  for (const odd of ["[", "![](", "<relay ", "<relay>", "<message ", "`", "<!--", "✓ ["]) {
    const long = odd.repeat(400_000 / odd.length);
    t.begins(long);
    t.begins(`${long}${wake(message("Go on"))}${long}`);
    t.uses("post_message", { text: long, update_type: "progress" });
    t.uses("update_progress_checklist", { text: long });
  }
  assert.ok(Date.now() - from < 4000, `${Date.now() - from} ms`);
  assert.equal(thread()!.state, "working");
});

test("a thread that ended on an error waits for you, until it goes on", () => {
  const { as, thread } = project();
  const t = as("s-one");
  t.begins(wake(message("Go")));
  t.fails("API Error: Claude has no access to the card-vault repository.");
  assert.deepEqual([thread()!.state, thread()!.note], ["needs", "Claude has no access to the card-vault repository."]);
  t.begins(wake(message("Try again")));
  assert.deepEqual([thread()!.state, thread()!.stopped], ["working", undefined]);
});

test("a plan limit is no alarm, and says when it's over", () => {
  const { as, thread, wait, boards } = project(); // it starts on Friday, 8 AM in UTC
  const t = as("s-one");
  t.begins(wake(message("Go")));
  t.fails("You've hit your session limit · resets 9:45am", "rate_limit");
  assert.deepEqual([thread()!.state, new Date(thread()!.until!).toISOString()], ["resting", "2027-01-15T09:45:00.000Z"]);
  boards.report({ event: "Notification", session: "s-one", kind: "quota_auto_resume_fired" });
  assert.equal(thread()!.state, "working");
  t.fails("You've hit your weekly limit · resets Mon 12:00am", "rate_limit");
  assert.equal(new Date(thread()!.until!).toISOString(), "2027-01-18T00:00:00.000Z");
  wait(4 * 24 * 3600_000);
  assert.equal(thread()!.state, "idle", "it never came back, so it isn't resting either");
  t.fails("You've hit your monthly spend limit · raise it at https://claude.ai/settings/usage", "rate_limit");
  assert.equal(thread()!.state, "needs", "this one doesn't end by itself");
});

test("the end of a limit is read in its own time zone", () => {
  const now = Date.UTC(2027, 0, 15, 22, 30);
  assert.equal(readReset("resets 3pm (America/Chicago)", now), Date.UTC(2027, 0, 16, 21));
  assert.equal(readReset("resets 11:45pm", now), Date.UTC(2027, 0, 15, 23, 45));
  assert.equal(readReset("resets 12:15am (Europe/Paris)", now), Date.UTC(2027, 0, 15, 23, 15));
  for (const odd of ["resets soon", "resets 25pm", "resets 3pm (Not/AZone)", ""]) assert.equal(readReset(odd, now), undefined);
});

test("a yes from the glasses goes to the thread that asked, once", async () => {
  const { as, thread, boards } = project();
  const t = as("s-one");
  assert.equal(await t.asks("npm test"), undefined, "a session outside a Project isn't kept waiting");
  t.begins(wake(message("Go")));
  t.uses("request_decision", { question: "A or B?", options: [{ label: "A" }, { label: "B" }] }, '{"message_id":"cmsg_card"}');
  const first = t.asks("npm run migrate"), second = t.asks("npm test");
  assert.deepEqual([thread()!.state, thread()!.ask!.tool, thread()!.ask!.detail, thread()!.ask!.text], ["needs", "Bash", "npm run migrate", "Try it"]);
  const ask = thread()!.ask!.id;
  assert.throws(() => boards.decide("chan_1", "cmsg_B", ask, true), /already answered/);
  boards.decide("chan_1", "cmsg_A", ask, true);
  assert.equal(await first, true);
  assert.throws(() => boards.decide("chan_1", "cmsg_A", ask, true), /already answered/);
  assert.equal(thread()!.ask!.detail, "npm test");
  boards.decide("chan_1", "cmsg_A", thread()!.ask!.id, false);
  assert.equal(await second, false);
  assert.equal(thread()!.ask!.id, "cmsg_card", "its question is still open");
});

test("an OK that waited too long says so, and is gone when the thread goes on", async () => {
  const { as, thread, boards } = project();
  const t = as("s-one"), gone = new AbortController();
  t.begins(wake(message("Go")));
  const cut = t.asks("one", gone.signal);
  gone.abort();
  assert.equal(await cut, undefined);
  assert.deepEqual([thread()!.state, thread()!.ask!.late], ["needs", true]);
  assert.throws(() => boards.decide("chan_1", "cmsg_A", thread()!.ask!.id, true), /Claude app/);
  assert.equal(await t.asks("two", undefined, 5), undefined);
  t.uses("post_message", { text: "Done.", update_type: "progress" });
  assert.equal(thread()!.state, "working");
});

test("what a message delivers is on the board, each thing once", () => {
  const { as, thread } = project();
  const t = as("s-one");
  t.is("cse_01A");
  t.begins(wake(message("Go")));
  t.uses("post_message", { text: "Here.", attached_outputs: [{ kind: "frame", ref: "https://claude.ai/artifact/x", title: "The **page**" }, { kind: "file", ref: "/mnt/project-files/a/notes.md" }, { kind: "link", ref: "javascript:alert(1)" }, null] });
  t.uses("post_message", { text: "Again.", attached_outputs: [{ kind: "frame", ref: "https://claude.ai/artifact/x", title: "The page, better" }] });
  assert.deepEqual(thread()!.made.map((m) => [m.kind, m.title, m.url]), [["file", "notes.md", undefined], ["file", "javascript:alert(1)", undefined], ["page", "The page, better", "https://claude.ai/artifact/x"]]);
  assert.equal(thread()!.url, "https://claude.ai/code/session_01A");
});

test("suggested threads are there until they start", () => {
  const { as, boards } = project();
  const lead = as("s-lead");
  lead.begins(wake(message("What's next?"), null));
  lead.uses("suggest_threads", { threads: [{ title: "Page numbers", summary: "Small" }, { title: "Fonts" }, {}, null] });
  assert.deepEqual(boards.list()[0]!.ideas, [{ title: "Page numbers", note: "Small" }, { title: "Fonts", note: "" }]);
  lead.uses("start_thread", { title: "Page numbers", text: "Add them." }, '{"thread_id":"cmsg_N"}');
  assert.deepEqual(boards.list()[0]!.ideas.map((i) => i.title), ["Fonts"]);
});

test("a pull request's own state decides between review, landing and merged", async () => {
  const { as, boards, thread, wait } = project();
  const url = "https://github.com/example/photo-book/pull/7", asked: string[] = [];
  let state: "open" | "landing" | "merged" = "open";
  boards.pulls = async (u) => { asked.push(u); return { url: u, number: 7, title: "Photos", state, checks: "passed" }; };
  const t = as("s-one");
  t.begins(wake(message("Go")));
  t.uses("post_message", { text: `Opened ${url}`, update_type: "progress" });
  t.stops();
  assert.equal(thread()!.state, "idle");
  await boards.checkPulls();
  assert.deepEqual([thread()!.state, thread()!.pull!.checks], ["review", "passed"]);
  await boards.checkPulls();
  assert.equal(asked.length, 1, "not more often than it helps");
  for (const [next, shown] of [["landing", "landing"], ["merged", "idle"]] as const) { state = next; wait(100_000); await boards.checkPulls(); assert.equal(thread()!.state, shown); }
  wait(100_000);
  await boards.checkPulls();
  assert.equal(asked.length, 3, "merged is the end of it");
  wait(1000);
  t.begins(wake(message("Write release notes")));
  t.uses("post_message", { text: "Here they are.", update_type: "ready" });
  t.stops();
  assert.equal(thread()!.state, "review", "something new to look at, though its pull request is merged");
});

test("GitHub's answer about a pull request, in our words", () => {
  const read = (v: object) => { const p = readPull("u", { number: 7, title: "T", state: "OPEN", changedFiles: 4, ...v })!; return [p.state, p.checks, p.draft]; };
  assert.deepEqual(read({}), ["open", undefined, undefined]);
  assert.deepEqual(read({ isDraft: true, statusCheckRollup: [{ status: "IN_PROGRESS", conclusion: "" }, { conclusion: "SUCCESS" }] }), ["open", "running", true]);
  assert.deepEqual(read({ autoMergeRequest: { mergeMethod: "SQUASH" }, statusCheckRollup: [{ conclusion: "SUCCESS" }, { state: "SUCCESS" }, { conclusion: "SKIPPED" }] }), ["landing", "passed", undefined]);
  assert.deepEqual(read({ state: "MERGED", autoMergeRequest: {}, statusCheckRollup: [{ conclusion: "FAILURE" }] }), ["merged", "failed", undefined]);
  assert.equal(readPull("u", {}), undefined);
});

// The connector -------------------------------------------------------------------

test("the plugin says when a request was answered in the Claude app, and nothing else about it", () => {
  const dir = mkdtempSync(join(tmpdir(), "place-")), at = join(dir, "claude-glasses/cse_01A");
  const run = (mode: string, more: Record<string, unknown> = {}, id = "cse_01A") => execFileSync("sh", [join(import.meta.dirname, "../projects-plugin/scripts/place.sh"), mode],
    { input: JSON.stringify({ session_id: "s", ...more, tool_name: "Bash", tool_input: { command: "echo secret", agent_id: "a-9" } }), encoding: "utf8", env: { ...process.env, TMPDIR: dir, CLAUDE_CODE_REMOTE_SESSION_ID: id, CLAUDE_PROJECT_DIR: dir } });
  const said = () => readdirSync(`${at}.asks/done`).sort().map((f) => readSettled(`${at}.asks/done/${f}`)?.helper ?? "self");
  assert.deepEqual(JSON.parse(run("watch")).hookSpecificOutput.watchPaths, [`${at}/project`, `${at}.asks/done`]);
  run("settled");
  assert.deepEqual(said(), [], "a step without a request is no news");
  for (const who of [{}, { agent_id: "a-1" }, { agent_id: "a-2" }]) run("asked", who);
  run("settled", { agent_id: "a-1" });
  run("settled", { agent_id: "a-1" });
  assert.deepEqual(said(), ["a-1"], "once, and only the one that's done");
  run("settled");
  assert.deepEqual(said(), ["a-1", "self"]);
  assert.equal(run("watch", {}, ""), "", "outside the cloud it does nothing");
  // On some systems, 5 milliseconds past the second is "5" and not "005".
  writeFileSync(join(dir, "date"), `#!/bin/sh\ncase "$1" in *3N) echo 17985251075 ;; *) echo 1798525107 ;; esac\n`, { mode: 0o755 });
  const path = process.env.PATH;
  run("asked", { agent_id: "a-3" });
  try { process.env.PATH = `${dir}:${path}`; run("settled", { agent_id: "a-3" }); } finally { process.env.PATH = path; }
  assert.deepEqual(said(), ["a-1", "a-3", "self"], "and a clock that's off doesn't matter");
  assert.throws(() => execFileSync("grep", ["-r", "secret", dir]), "nothing of the command is kept");
  assert.deepEqual(readSettled("/tmp/claude-glasses/cse_01A.asks/done/helper-a-1.2500.77"), { helper: "a-1", ago: 2500 });
  assert.equal(readSettled("/tmp/claude-glasses/cse_01A/self.2500.77"), undefined);
});

test("a request that was answered in the Claude app is gone from the glasses", async () => {
  let now = 1_800_000_000_000;
  const boards = new Boards(undefined, undefined, () => now), go = new AbortController().signal, ask = (command: string, helper?: string) => boards.permit({ session: "s-one", tool: "Bash", input: { command }, ...(helper ? { helper } : {}) }, go, 60_000);
  const thread = () => boards.list()[0]!.threads[0]!, settled = (ago: number, helper?: string) => boards.report({ event: "FileChanged", session: "s-one", settled: { ago, ...(helper ? { helper } : {}) } });
  boards.report({ event: "UserPromptSubmit", session: "s-one", prompt: wake(message("Go")) });
  const quick = ask("npm test");
  now += 1600;
  settled(1000);
  assert.deepEqual([await quick, thread().ask], [undefined, undefined], "also when it was answered at once");
  const first = ask("npm run check"), helper = ask("npm run docs", "a-3");
  now += 3000;
  const second = ask("npm run test:all");
  assert.deepEqual([await first, thread().ask?.detail], [undefined, "npm run docs"], "two commands in one step run one after the other");
  boards.decide("chan_1", "cmsg_A", thread().ask!.id, true);
  assert.equal(await helper, true, "a helper's own request isn't over with it");
  assert.equal(thread().ask?.detail, "npm run test:all");
  boards.decide("chan_1", "cmsg_A", thread().ask!.id, true);
  assert.equal(await second, true);
  const list = ask("cat ../notes/a.md");
  now += 1500;
  const other = ask("git log -3");
  assert.equal(thread().ask?.detail, "cat ../notes/a.md", "what only reads can run side by side, so this one may still wait");
  now += 5000;
  settled(4900);
  assert.deepEqual([await list, await other, thread().ask], [undefined, undefined, undefined]);
  const soon = ask("npm run check");
  now += 700;
  settled(1000);
  assert.equal(thread().ask?.detail, "npm run check", "that was about the one before it");
  now += 1300;
  settled(1400);
  assert.equal(await soon, undefined);
  const one = ask("npm run lint", "a-1"), two = ask("npm run build", "a-2");
  now += 10_000;
  settled(9500, "a-1");
  assert.deepEqual([await one, thread().ask?.detail], [undefined, "npm run build"], "another helper still waits");
  boards.report({ event: "Interrupt", session: "s-one" });
  settled(9500, "a-2");
  assert.deepEqual([await two, thread().state], [undefined, "idle"], "a helper's request doesn't say that the thread itself goes on");
  const next = ask("npm start");
  settled(9000);
  assert.equal(thread().ask?.detail, "npm start", "late news of the last one doesn't take the next one away");
  boards.decide("chan_1", "cmsg_A", thread().ask!.id, true);
  assert.equal(await next, true);
});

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
  assert.deepEqual((await client.listTools()).tools.map((t) => t.name), ["report", "ask"]);
  assert.deepEqual(await report({ event: "UserPromptSubmit", prompt: wake(message("Go")) }), {});
  await report({ event: "FileChanged", place: "/tmp/claude-glasses/cse_01A/photo-book" });
  await report({ event: "PostToolUse", tool: "mcp__hearthbot__post_message", input: JSON.stringify({ text: "On it.", update_type: "progress" }), output: '[{"type":"text","text":"{\\"message_id\\":\\"cmsg_9\\"}"}]' });
  assert.deepEqual([boards.list()[0]!.name, boards.list()[0]!.threads[0]!.note], ["Photo book", "On it."]);
  assert.ok(boards.heardAt > 0);
  await boards.say("chan_1", "cmsg_A", "Use blue");
  assert.deepEqual(await report({ event: "Stop" }), { hookSpecificOutput: { hookEventName: "Stop", additionalContext: "The user says, from their smart glasses: Use blue" } });
  assert.deepEqual(await report({ event: "Stop", session: "../../x" }), {});
  // What a tool gives back can come as an object too.
  await report({ event: "UserPromptSubmit", session: "s-lead-1", prompt: wake(message("Go"), null) });
  await report({ event: "PostToolUse", session: "s-lead-1", tool: "mcp__hearthbot__start_thread", input: JSON.stringify({ title: "Covers" }), output: '{"thread_id":"cmsg_P","session_id":"cse_01P"}' });
  await report({ event: "PostToolUse", session: "s-lead-1", tool: "mcp__hearthbot__start_thread", input: JSON.stringify({ title: "Maps" }), output: '{"content":[{"type":"text","text":"{\\"thread_id\\":\\"cmsg_Q\\"}"}]}' });
  assert.deepEqual(boards.list()[0]!.threads.map((t) => t.title), ["Go", "Covers", "Maps"]);
});

test("the connector holds a call for an OK until you answer, and gives it back like a hook", async () => {
  const { boards, client, report } = await connector();
  await report({ event: "UserPromptSubmit", prompt: wake(message("Go")) });
  const ask = async (a: Record<string, string>) => JSON.parse(((await client.callTool({ name: "ask", arguments: { session: "s-one-1", tool: "Bash", ...a } })).content as { text: string }[])[0]!.text);
  const waits = async () => { for (let i = 0; i < 200 && !boards.list()[0]!.threads[0]!.ask; i++) await new Promise((r) => setTimeout(r, 5)); return boards.list()[0]!.threads[0]!.ask!; };
  const yes = ask({ input: JSON.stringify({ command: "npm test" }) }), a = await waits();
  assert.deepEqual([a.text, a.detail], ["Run a command", "npm test"]);
  boards.decide("chan_1", "cmsg_A", a.id, true);
  assert.deepEqual(await yes, { hookSpecificOutput: { hookEventName: "PermissionRequest", decision: { behavior: "allow" } } });
  const no = ask({ input: JSON.stringify({ command: "rm -rf build" }) });
  boards.decide("chan_1", "cmsg_A", (await waits()).id, false);
  assert.equal((await no).hookSpecificOutput.decision.behavior, "deny");
  const other = ask({ tool: "mcp__till__refund", input: JSON.stringify({ order: 1234, dollars: 500 }) }), card = await waits();
  assert.deepEqual([card.text, card.detail], ["Use till: refund", "dollars: 500\norder: 1234"], "a yes is never for something you can't see");
  boards.decide("chan_1", "cmsg_A", card.id, false);
  await other;
  assert.deepEqual(await ask({ tool: "mcp__till__refund", input: "${tool_input}" }), {}, "so without that, it's for the Claude app");
  assert.equal((await waits()).late, true);
});

test("a request that Claude Code takes back is gone from the glasses", async () => {
  const one = await connector(), { boards, base } = one;
  // Two threads at once, whose calls have the same number.
  const client = new Client({ name: "test", version: "1" });
  await client.connect(new StreamableHTTPClientTransport(new URL(`${base}/${key}/mcp`)));
  const ask = (c: InstanceType<typeof Client>, session: string, signal: AbortSignal) => c.callTool({ name: "ask", arguments: { session, tool: "Bash", input: '{"command":"npm test"}' } }, undefined, { signal }).catch(() => "taken back");
  const states = () => boards.list()[0]!.threads.map((t) => t.state);
  const until = async (want: string) => { for (let i = 0; i < 200 && states().join() !== want; i++) await new Promise((r) => setTimeout(r, 5)); assert.equal(states().join(), want); };
  boards.report({ event: "UserPromptSubmit", session: "s-one-1", prompt: wake(message("Go")) });
  boards.report({ event: "UserPromptSubmit", session: "s-two-2", prompt: wake(message("Go"), "cmsg_B") });
  const first = new AbortController(), second = new AbortController(), asked = [ask(one.client, "s-one-1", first.signal), ask(client, "s-two-2", second.signal)];
  await until("needs,needs");
  second.abort();
  await until("needs,working");
  first.abort();
  await until("working,working");
  assert.deepEqual(await Promise.all(asked), ["taken back", "taken back"]);
});

test("a request that only waited too long stays up, for the Claude app", async () => {
  const { client, boards, base } = await connector();
  boards.report({ event: "UserPromptSubmit", session: "s-one-1", prompt: wake(message("Go")) });
  const ask = () => boards.list()[0]!.threads[0]!.ask;
  // Someone without its session doesn't get to take it back.
  const waits = client.callTool({ name: "ask", arguments: { session: "s-one-1", tool: "Bash", input: '{"command":"npm test"}' } }, undefined, { timeout: 400 }).catch(() => "too long");
  for (let i = 0; i < 200 && !ask(); i++) await new Promise((r) => setTimeout(r, 5));
  for (const requestId of [0, 1, 2, 3]) await fetch(`${base}/${key}/mcp`, { method: "POST", headers: { "content-type": "application/json", accept: "application/json, text/event-stream" }, body: JSON.stringify({ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId } }) });
  assert.equal(ask()?.late, undefined);
  assert.equal(await waits, "too long");
  for (let i = 0; i < 200 && !ask()?.late; i++) await new Promise((r) => setTimeout(r, 5));
  assert.equal(ask()?.late, true);
});

test("a turn that's over waits for no OK, except its helpers'", async () => {
  const { as, boards, thread } = project();
  const t = as("s-one");
  t.begins(wake(message("Go")));
  const own = t.asks("npm test");
  const helper = boards.permit({ session: "s-one", tool: "Bash", input: { command: "npm run lint" }, helper: "a-1" }, new AbortController().signal, 60_000);
  t.stops();
  assert.equal(await own, undefined);
  assert.equal(thread()!.ask!.detail, "npm run lint");
  boards.decide("chan_1", "cmsg_A", thread()!.ask!.id, true);
  assert.equal(await helper, true);
});

test("a project is called what its repository is, not a thread's own copy of it", () => {
  const { as, boards } = project();
  const here = (session: string, cwd: string, thread: string) => boards.report({ event: "UserPromptSubmit", session, here: true, cwd, prompt: wake(message("Go"), thread) });
  here("s-mac", "/code/shop-api/.claude/worktrees/quiet-otter", "cmsg_B");
  assert.equal(boards.list()[0]!.name, "Shop api");
  as("s-one").begins(wake(message("Go")));
  as("s-one").is("cse_01A", "shop-checkout");
  assert.equal(boards.list()[0]!.name, "Shop checkout");
  here("s-mac2", "/code/other", "cmsg_C");
  assert.equal(boards.list()[0]!.name, "Shop checkout");
});

test("two threads can talk about the same pull request", async () => {
  const { as, boards } = project();
  const url = "https://github.com/example/photo-book/pull/7";
  let asked = 0;
  boards.pulls = async (u) => { asked++; return { url: u, number: 7, title: "Photos", state: "open" }; };
  for (const [s, id] of [["s-one", "cmsg_A"], ["s-two", "cmsg_B"]] as const) {
    as(s).begins(wake(message("Go"), id));
    as(s).uses("post_message", { text: `See ${url}`, update_type: "progress" });
    as(s).stops();
  }
  await boards.checkPulls();
  assert.deepEqual([boards.list()[0]!.threads.map((t) => t.state), asked], [["review", "review"], 1]);
});

test("what's old goes from the file, also when nothing reports anymore", () => {
  const file = join(mkdtempSync(join(tmpdir(), "boards-")), "projects.json");
  let now = 1_800_000_000_000;
  const one = new Boards(file, undefined, () => now);
  one.report({ event: "UserPromptSubmit", session: "s-one", prompt: wake(message("A secret plan")) });
  one.save();
  now += 15 * 24 * 3600_000;
  new Boards(file, undefined, () => now);
  assert.ok(!readFileSync(file, "utf8").includes("secret plan"));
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
  // Said before its first hook, so only the board had it.
  const lead = { session_id: "local-lead" };
  await hook({ ...lead, hook_event_name: "UserPromptSubmit", prompt: wake(message("Start one"), null) });
  await hook({ ...lead, hook_event_name: "PostToolUse", tool_name: "mcp__hearthbot__start_thread", tool_input: { title: "Covers" }, tool_response: { thread_id: "cmsg_B" } });
  assert.equal((await boards.say("chan_1", "cmsg_B", "Use blue")).when, "later");
  const first = await hook({ session_id: "local-2", hook_event_name: "UserPromptSubmit", prompt: wake(message("Go"), "cmsg_B") });
  assert.match(first.hookSpecificOutput.additionalContext, /Use blue/);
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
  // An app that's already open doesn't ask by itself, so it's told.
  const boards = new Boards(), heard: string[] = [], other = await listen(makeServer(makeSessions(), undefined, undefined, undefined, undefined, undefined, boards, shared));
  boards.watch((e) => heard.push(e.type));
  const moved = () => fetch(`${other}/v1/bridge/moved`, { method: "POST", headers: { authorization: `Bearer ${bridgeKey("test-token-1234567890")}` } }).then((r) => r.json());
  assert.deepEqual([await moved(), await moved(), heard], [{ moved: false }, { moved: false }, ["boards"]]);
  // Once the address is open, it hears that too.
  await fetch(`${other}/v1/bridge/opened`, { method: "POST", headers: { authorization: `Bearer ${bridgeKey("test-token-1234567890")}` } });
  assert.deepEqual(heard, ["boards", "boards"]);
});

test("the setup goes one step at a time, says when each one worked, and only asks for what's missing", async () => {
  const walk = async (answers: { connected: boolean; heard: number }[], onward = () => false) => {
    const said: string[] = [], pages: string[] = [];
    let i = 0;
    await guide({
      link: "https://claude.ai/connect", plugin: "/Downloads/glasses-projects.zip", now: async () => answers[Math.min(i++, answers.length - 1)]!,
      show: (p) => pages.push(p), say: (s) => said.push(s), onward, wait: async () => {}, patience: 20_000,
    });
    return { said, pages };
  };
  const run = (...answers: { connected: boolean; heard: number }[]) => walk(answers);
  const none = { connected: false, heard: 0 }, there = { connected: true, heard: 0 }, works = { connected: true, heard: 1_800_000_000_000 }, plugins = "https://claude.ai/customize/plugins";
  const all = await run(none, none, there, there, works);
  assert.deepEqual(all.pages, ["https://claude.ai/connect", plugins]);
  assert.match(all.said[0]!, /^1\. The connector/);
  assert.match(all.said[1]!, /^Claude is connected/);
  assert.match(all.said[2]!, /^2\. The plugin/);
  assert.match(all.said[3]!, /^It works/);
  const rest = await run(there, there, works);
  assert.deepEqual(rest.pages, [plugins], "the connector's form doesn't open again");
  assert.match(rest.said[0]!, /isn't in the Claude app anymore[\s\S]*claude\.ai\/connect/, "but the link is there, because it may have been removed");
  const done = await run(works);
  assert.deepEqual([done.pages, done.said.length], [[], 1]);
  assert.match(done.said[0]!, /^It works/);
  const never = await run(none);
  assert.deepEqual(never.pages, ["https://claude.ai/connect"]);
  assert.match(never.said.at(-1)!, /Run this again/);
  // Connected before the address was closed and opened again, so Claude has no reason to call. An Enter from before doesn't count.
  let presses = 0;
  const known = await walk([none], () => ++presses !== 2);
  assert.deepEqual(known.pages, ["https://claude.ai/connect", plugins]);
  assert.match(known.said[1]!, /^2\. The plugin/, "it doesn't say that Claude is connected, because it doesn't know");
  assert.equal(presses, 3);
});

test("the helper knows when Claude is at the connector, and when a thread has reported", async () => {
  const file = join(mkdtempSync(join(tmpdir(), "boards-")), "boards.json"), boards = new Boards(file), news: string[] = [];
  boards.watch((e) => news.push(e.type));
  const base = await listen(makeServer(makeSessions(), undefined, undefined, undefined, undefined, undefined, boards)), door = await listen(makeConnector(boards, key));
  const how = () => fetch(`${base}/v1/bridge/projects`, { headers: { authorization: `Bearer ${bridgeKey("test-token-1234567890")}` } }).then((r) => r.json());
  const call = (secret: string, method: string, params: object) => fetch(`${door}/${secret}/mcp`, { method: "POST", headers: { "content-type": "application/json", accept: "application/json, text/event-stream" }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }) });
  assert.deepEqual(await how(), { connected: false, heard: 0 });
  await call("x".repeat(43), "tools/list", {});
  await call(key, "initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "t", version: "1" } });
  assert.deepEqual(await how(), { connected: false, heard: 0 }, "a stranger, and only looking whether it's there");
  await call(key, "tools/list", {});
  await call(key, "tools/list", {});
  assert.deepEqual([await how(), news], [{ connected: true, heard: 0 }, ["boards"]]);
  assert.equal(new Boards(file).connected, true, "also after the helper starts again");
  makeConnector(new Boards(file), key);
  assert.equal(new Boards(file).connected, true);
  makeConnector(new Boards(file), "n".repeat(64));
  assert.equal(new Boards(file).connected, false, "Claude's link holds the old key");
  // Closed, it starts over.
  boards.connect();
  await fetch(`${base}/v1/bridge/closed`, { method: "POST", headers: { authorization: `Bearer ${bridgeKey("test-token-1234567890")}` } });
  assert.deepEqual([await how(), new Boards(file).connected], [{ connected: false, heard: 0 }, false]);
  assert.equal((await fetch(`${base}/v1/bridge/projects`)).status, 401);
});

test("the helper gets its answer from Tailscale without a terminal, and says so when it gets none", async (t) => {
  // The Mac app takes itself for a windowed app when it's called without a terminal, unless it's told.
  const bin = mkdtempSync(join(tmpdir(), "tailscale-")), path = process.env.PATH, term = process.env.TERM;
  writeFileSync(join(bin, "tailscale"), `#!/bin/sh\n[ "$TAILSCALE_BE_CLI" = 1 ] || { echo "The Tailscale GUI failed to start" >&2; exit 1; }\necho "$*"\n`, { mode: 0o755 });
  process.env.PATH = `${bin}:${path}`;
  delete process.env.TERM;
  t.after(() => { process.env.PATH = path; if (term) process.env.TERM = term; });
  assert.equal((await tailscale("serve", "status", "--json")).trim(), "serve status --json");

  const log = t.mock.method(console, "error", () => {});
  const none = async () => { throw new Error("The Tailscale GUI failed to start\nmore of it"); };
  const base = await listen(makeServer(makeSessions(), undefined, undefined, undefined, undefined, undefined, new Boards(), none));
  const moved = () => fetch(`${base}/v1/bridge/moved`, { method: "POST", headers: { authorization: `Bearer ${bridgeKey("test-token-1234567890")}` } }).then((r) => r.json());
  assert.deepEqual([await moved(), await moved(), await moved()], [{ moved: false }, { moved: false }, { moved: false, blind: true }], "once can be a hiccup");
  assert.deepEqual(log.mock.calls.map((c) => c.arguments[0]), ["Tailscale doesn't answer the helper: The Tailscale GUI failed to start"], "once, not every time");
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

test("pairing uses the iPhone's own address, wherever that is", async () => {
  const { tailscaleURL } = await import("../src/pair.ts");
  const at = (on?: Parameters<typeof fakeTailscale>[0]) => tailscaleURL(async (...a) => (a[0] === "status" ? '{"Self":{"DNSName":"mac.example.ts.net."}}' : fakeTailscale(on).ts(...a)));
  assert.equal(await at(), "https://mac.example.ts.net");
  assert.equal(await at({ 443: { to: "http://127.0.0.1:8788", public: true }, 8443: { to: "http://127.0.0.1:8787" } }), "https://mac.example.ts.net:8443");
  assert.equal(await at({ 443: { to: "http://127.0.0.1:8788", public: true } }), "https://mac.example.ts.net:8443", "never the public one");
  assert.equal(await at({}), "https://mac.example.ts.net");
});

test("it stops before anything that would put the helper or something else at risk", async () => {
  await assert.rejects(prepare(fakeTailscale({ 443: { to: "http://127.0.0.1:8787", public: true } }).ts), (e) => e instanceof Stopped && /whole helper is open/.test(e.message));
  await assert.rejects(prepare(fakeTailscale({ 443: { to: "http://127.0.0.1:3000" } }).ts), /Something else is shared/);
  await assert.rejects(prepare(fakeTailscale({ 443: { to: "http://127.0.0.1:3000", public: true } }).ts), /already open/);
  await assert.rejects(open(fakeTailscale().ts), /doesn't have its new address/);
  const no = fakeTailscale({ 443: { to: "http://127.0.0.1:8787" }, 8443: { to: "http://127.0.0.1:8787" } }, true);
  await assert.rejects(open(no.ts), /didn't open/);
  assert.deepEqual(no.on, { 443: { to: "http://127.0.0.1:8787" }, 8443: { to: "http://127.0.0.1:8787" } }, "the iPhone's address is back");
  assert.equal(readShares("").private.length, 0);
});

test("the phone answers an OK over the server", async () => {
  const base = await listen(makeServer(makeSessions()));
  const headers = { authorization: "Bearer test-token-1234567890", "content-type": "application/json" };
  const shop = async () => (await (await fetch(`${base}/v1/boards/chan_shop`, { headers })).json() as any);
  const { threads } = await shop();
  assert.deepEqual(threads.map((t: any) => [t.title, t.state, !!t.stopped]), [["Sign in with passkeys", "needs", false], ["Remember cards", "needs", true]]);
  const decide = (body: object) => fetch(`${base}/v1/boards/chan_shop/decisions`, { method: "POST", headers, body: JSON.stringify(body) });
  assert.equal((await decide({ to: "cmsg_keys", ask: threads[0].ask.id })).status, 400, "nothing is a yes by accident");
  const done = await decide({ to: "cmsg_keys", ask: threads[0].ask.id, allow: true });
  assert.deepEqual([done.status, ((await done.json()) as any).board.threads[0].state], [200, "working"]);
  assert.equal((await decide({ to: "cmsg_keys", ask: threads[0].ask.id, allow: false })).status, 409);
});

test("the demo project answers", async () => {
  const boards = demoBoards(50);
  await boards.say("chan_demo", "lead", "Make the cover blue");
  for (let i = 0; i < 100 && !boards.get("chan_demo").lead.said.some((s) => s.text.startsWith("Got it")); i++) await new Promise((r) => setTimeout(r, 10));
  assert.deepEqual(boards.get("chan_demo").lead.said.slice(-2).map((s) => s.who), ["you", "claude"]);
});

test("the plugin is packed the way claude.ai takes it", async () => {
  const file = await pack(mkdtempSync(join(tmpdir(), "plugin-")));
  await pack(join(file, ".."));
  const names = execFileSync("unzip", ["-Z1", file], { encoding: "utf8" }).split("\n");
  for (const f of [".claude-plugin/plugin.json", "hooks/hooks.json", "scripts/place.sh"]) assert.ok(names.includes(f), f);
  assert.equal(names.filter((n) => n.endsWith("plugin.json")).length, 1);
});
