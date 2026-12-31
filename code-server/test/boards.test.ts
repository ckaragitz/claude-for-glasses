// Claude Projects: what the threads report, what the phone sees, and the one address that's open to the internet.
import { test, after } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { execFile, execFileSync } from "node:child_process";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import { createServer, type Server } from "node:http";

process.env.CODE_SERVER_MOCK = "1";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
process.env.MOCK_SPEED = "50";
process.env.REPORTS_KEY_FILE = join(mkdtempSync(join(tmpdir(), "key-")), "key");
const { Boards, readPlace, readReset, readSettled, readSteps, readWake } = await import("../src/boards.ts");
const { makeReports, readHook } = await import("../src/reports.ts");
const { stepFor } = await import("../src/events.ts");
const { demoBoards } = await import("../src/demo-boards.ts");
const { makeServer, makeSessions } = await import("../src/server.ts");
const { reportsKey, newReportsKey, bridgeKey } = await import("../src/secrets.ts");
const { readPull } = await import("../src/pulls.ts");
const { readShares, tailscale } = await import("../src/share.ts");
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

test("since when a thread is at work starts again with new work, not with each report", () => {
  const { as, thread, wait } = project(), one = as("s-one");
  one.begins(wake(message("Fix the photos")));
  const first = thread()!.began!;
  wait(5000);
  one.uses("post_message", { text: "Halfway" });
  assert.equal(thread()!.began, first);
  assert.equal(thread()!.at, first + 5000);
  one.stops();
  assert.equal(thread()!.began, undefined);
  wait(60_000);
  one.begins(wake(message("One more")));
  assert.equal(thread()!.began, first + 65_000);
  assert.equal(thread()!.since, first);
  // Its end never came, and the next day it gets something new to do.
  wait(24 * 3600_000);
  assert.equal(thread()!.state, "idle");
  one.begins(wake(message("And this")));
  assert.equal(thread()!.began, first + 65_000 + 24 * 3600_000);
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
  assert.deepEqual([thread()!.state, thread()!.finished], ["review", undefined], "it waits for a go-ahead");
  lead.begins(activity("thread-activity", said("A", "They're on the site now."), "Update type: result"));
  assert.deepEqual([thread()!.state, thread()!.finished], ["review", true], "it only says what came of it");
  lead.begins(activity("thread-activity", said("A", "Have a look: https://github.com/example/photo-book/pull/7"), "Update type: result"));
  assert.deepEqual([thread()!.state, thread()!.finished], ["review", undefined], "nobody knows if that one still has to go in");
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
  // The list doesn't say what for. It's no news to anyone that something is wanted, so that's all this says.
  assert.deepEqual([thread()!.ask!.late, thread()!.ask!.text], [true, "It's waiting for you in the Claude app. It can't say here what for."]);
  assert.equal(thread("cmsg_B")!.finished, true, "and it doesn't say that this one waits for a review");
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
  const two = new Boards(file, { send: async (id) => { told.push(id); } }, () => Date.now() + 60_000);
  two.tell = async (session) => { told.push(session); };
  assert.deepEqual([two.list()[0]!.threads[0]!.state, two.list()[0]!.threads[0]!.hears], ["idle", false]);
  await assert.rejects(two.say("chan_1", "cmsg_A", "Go on"), /didn't reach it/);
  two.report({ event: "PreToolUse", session: "s-mac", here: true, tool: "Bash" });
  assert.equal(two.list()[0]!.threads[0]!.state, "working", "it was only us who left");
  assert.ok(two.list()[0]!.threads[0]!.began! > Date.now() + 30_000, "at work since then, as far as we know");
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
  assert.deepEqual(readSteps("**Bold title**\n\n* One").map((s) => [s.text, s.state]), [["One", "doing"]]);
  assert.deepEqual(readSteps("- ✅ One\n✳ Two\n☐ Three").map((s) => s.state), ["done", "doing", "todo"]);
  assert.deepEqual(readPlace("/tmp/claude-glasses/cse_01A/photo-book"), { cloud: "cse_01A", name: "photo-book" });
  assert.deepEqual(readPlace("/tmp/claude-glasses/session_01A/"), { cloud: "session_01A" });
  assert.deepEqual(readPlace("/tmp/claude-glasses/cse_01A/photo-book@chan_1@cmsg_A"), { cloud: "cse_01A", name: "photo-book", project: "chan_1", thread: "cmsg_A" });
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

test("a request says what it's about in plain words", () => {
  const says: [string, Record<string, unknown>, string][] = [
    ["mcp__claude-artifacts__delete_artifact", { artifact_title: "Trip plan", slug: "0f3a" }, "Delete the artifact “Trip plan”"],
    ["mcp__github__merge_pull_request", { owner: "example", repo: "photo-book", pullNumber: 12 }, "Merge pull request 12 in GitHub"],
    ["mcp__github__create_issue", { title: "The cover\nis late", repo: "example/photo-book" }, "Create an issue “The cover is late” in GitHub"],
    ["mcp__claude_ai_Gmail__send_message", { to: ["sam@example.com", "kim@example.com"], subject: "Dinner" }, "Send a message “Dinner” to sam@example.com and 1 more in Gmail"],
    ["mcp__slack__slack_send_message", { channel: "#general", text: "Hi" }, "Send a message to #general in Slack"],
    ["mcp__Google_Calendar__list_events", {}, "List events in Google Calendar"],
    ["mcp__0f3a8b11-22__createCustomer", { name: "Sam" }, "Create a customer “Sam”"],
    ["mcp__files__delete_file", { path: "/home/user/book/old.txt" }, "Delete the file “old.txt” in Files"],
    ["mcp__till__refund", { order: 7 }, "Use Till: refund"],
    ["Edit", { file_path: "/home/user/book/cart.ts" }, "Edit the file cart.ts"], ["Edit", {}, "Edit a file"],
    ["WebFetch", { url: "https://www.example.com/a?b=c" }, "Open a page on example.com"], ["Bash", { command: "ls" }, "Run a command"], ["Skill", {}, "Use Skill"], ["", {}, "Use a tool"],
  ];
  for (const [tool, input, words] of says) assert.equal(stepFor(tool, input), words);
  assert.ok(stepFor("mcp__x__delete_page", { title: "long ".repeat(100) }).length < 90);
});

test("in auto mode, a connector's step can only get its yes in the Claude app", async () => {
  const { as, thread, boards } = project();
  const t = as("s-one"), gone = new AbortController().signal, ask = { session: "s-one", tool: "mcp__claude-artifacts__delete_artifact", input: { artifact_title: "Trip plan" } };
  t.begins(wake(message("Go")));
  assert.equal(await boards.permit({ ...ask, auto: true }, gone, 60_000), undefined, "nobody waits here");
  assert.deepEqual([thread()!.state, thread()!.ask!.late, thread()!.ask!.text], ["needs", true, "Delete the artifact “Trip plan”"]);
  boards.report({ event: "FileChanged", session: "s-one", settled: { ago: 0 } });
  assert.equal(thread()!.state, "working", "it was answered there");
  const yes = boards.permit(ask, gone, 60_000);
  assert.equal(thread()!.ask!.late, undefined);
  boards.decide("chan_1", "cmsg_A", thread()!.ask!.id, true);
  assert.equal(await yes, true);
  void boards.permit({ session: "s-one", tool: "Bash", input: { command: "ls" }, auto: true }, gone, 60_000);
  assert.equal(thread()!.ask!.late, undefined, "a hook can say yes to a command");
});

test("a helper that waits in the Claude app still does while its thread goes on", async () => {
  const { as, thread, boards, wait } = project();
  const t = as("s-one"), ask = (helper?: string) => boards.permit({ session: "s-one", tool: "mcp__claude-artifacts__delete_artifact", input: { artifact_title: `By ${helper ?? "itself"}` }, auto: true, helper }, new AbortController().signal, 60_000);
  t.begins(wake(message("Go")));
  await ask("a1");
  wait(20_000);
  t.uses("post_message", { text: "Half of it is done.", update_type: "progress" });
  t.stops();
  assert.deepEqual([thread()!.state, thread()!.ask!.text], ["needs", "Delete the artifact “By a1”"]);
  await ask("b2");
  boards.report({ event: "FileChanged", session: "s-one", settled: { helper: "a1", ago: 0 } });
  assert.equal(thread()!.ask!.text, "Delete the artifact “By b2”", "each of them has its own");
  wait(11 * 60_000);
  t.uses("post_message", { text: "And the rest.", update_type: "progress" });
  assert.equal(thread()!.state, "working", "when the news of the answer got lost, it doesn't stay up for good");
});

test("a thread that never reports here doesn't look busy for hours", async () => {
  const { as, boards, thread, wait } = project({ send: async () => {} });
  const t = as("s-one"), at = new Date(1_800_000_000_000).toISOString();
  t.begins(wake(message("Go")));
  t.uses("list_threads", {}, `{"sessions":[{"last_activity_at":"${at}","session_id":"cse_01B","state":"blocked","thread_id":"cmsg_B","title":"Share albums"}]}`);
  assert.equal(thread("cmsg_B")!.silent, true);
  await boards.say("chan_1", "cmsg_B", "Do you need anything from me?");
  assert.equal(thread("cmsg_B")!.state, "working");
  wait(16 * 60_000);
  assert.deepEqual([thread("cmsg_B")!.state, thread()!.state, thread()!.silent], ["idle", "working", undefined]);
  as("s-lead").begins(wake(message("Where are we?"), null));
  assert.equal(thread("cmsg_B")!.silent, undefined, "the orchestrator tells what it says");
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

// What comes in from the cloud ----------------------------------------------------

/** The plugin's own news, next to a script that keeps what would go out. */
function placed() {
  const dir = mkdtempSync(join(tmpdir(), "place-")), sent = join(dir, "sent");
  execFileSync("cp", [join(import.meta.dirname, "../projects-plugin/scripts/place.sh"), dir]);
  writeFileSync(join(dir, "send.sh"), 'cd "$(dirname "$0")"; if [ -e lost ]; then cat > /dev/null; else cat >> sent; echo >> sent; echo "{}"; fi\n');
  const run = (mode: string, input: Record<string, unknown> = {}, id = "cse_01A") => execFileSync("sh", [join(dir, "place.sh"), mode],
    { input: JSON.stringify({ session_id: "s-one-1", ...input }), encoding: "utf8", env: { ...process.env, TMPDIR: dir, CLAUDE_CODE_REMOTE_SESSION_ID: id, CLAUDE_PROJECT_DIR: dir } });
  const news = () => { try { return readFileSync(sent, "utf8").trim().split("\n").map((l) => readHook(JSON.parse(l))!); } catch { return []; } };
  return { dir, run, news };
}

test("the plugin says which project and thread it's in, from the first prompt that does", () => {
  const where = (...prompts: string[]) => {
    const { run, news } = placed();
    for (const p of prompts) assert.equal(run("began", { prompt: `"session_id":"no" ${p}` }), "", "Claude isn't told anything");
    assert.deepEqual([news().length, news()[0]!.session, news()[0]!.event], [prompts.length, "s-one-1", "FileChanged"]);
    return news().at(-1)!.place;
  };
  const at = (thread?: string) => ({ cloud: "cse_01A", name: "project", ...(thread ? { project: "chan_1", thread } : {}) });
  assert.deepEqual(where("Hi"), at());
  assert.deepEqual(where('<relay from="coordinator"><note>Go on</note></relay>', wake(message("Go")), wake(message("Go"), "cmsg_B")), at("cmsg_A"), "which one it is never changes");
  assert.deepEqual(where(wake(message("Go"), null)), at("lead"));
  assert.deepEqual(where(`${wake("", "cmsg_OLD", "chan_OLD")}\n${wake(message("Go"))}`), at("cmsg_A"), "the newest one counts");
  assert.deepEqual(where(activity("thread-activity", said("A", "On it."))), at("lead"));
  assert.deepEqual(where(activity("project-activity", '<message trigger="true" from="system" trust="relay">question: A or B?</message>')), at("lead"));
  assert.deepEqual(where(activity("project-activity", '<thread ts="cmsg_A"><message trigger="true" from="agent" role="initiator" id="cmsg_A">Fix it</message></thread>')), at("cmsg_A"), "a new thread hears about itself");
  assert.deepEqual(where(activity("project-activity", '<thread ts="cmsg_A"><message trigger="true" from="agent" role="initiator" id="cmsg_B">Fix it</message></thread>')), at("lead"));
  // Its first message along with something newer: the orchestrator can get that, and maybe the thread as well.
  const either = activity("project-activity", '<thread ts="cmsg_A"><message from="agent" role="initiator" id="cmsg_A">Fix it</message><message trigger="true" from="human" id="cmsg_C">Go on</message></thread>');
  assert.deepEqual([where(either), where(either, wake(message("Go"))), where(either, wake(message("Go"), null))], [at(), at("cmsg_A"), at("lead")], "so the next one decides");
  const { boards, as } = project();
  as("s-one").begins(either);
  assert.equal(boards.list().length, 0);
  as("s-one").begins(wake(message("Go")));
  as("s-one").begins(either);
  assert.deepEqual(boards.list()[0]!.threads.map((t) => t.id), ["cmsg_A"]);
});

test("the plugin says when a request was answered in the Claude app, and nothing else about it", () => {
  const { dir, run: hook, news } = placed();
  const run = (mode: string, more: Record<string, unknown> = {}, id?: string) => hook(mode, { ...more, tool_name: "Bash", tool_input: { command: "echo secret", agent_id: "a-9" }, tool_response: "x".repeat(300_000) }, id);
  const said = () => news().map((r) => r.settled?.helper ?? "self");
  run("settled");
  assert.deepEqual(said(), [], "a step without a request is no news");
  for (const who of [{}, { agent_id: "a-1" }, { agent_id: "a-2" }]) run("asked", who);
  run("settled", { agent_id: "a-1" });
  run("settled", { agent_id: "a-1" });
  assert.deepEqual(said(), ["a-1"], "once, and only the one that's done");
  run("settled");
  assert.deepEqual(said(), ["a-1", "self"]);
  run("asked", {}, "");
  run("settled", {}, "");
  assert.equal(said().length, 2, "outside the cloud it does nothing");
  // On some systems, 5 milliseconds past the second is "5" and not "005".
  writeFileSync(join(dir, "date"), `#!/bin/sh\ncase "$1" in *3N) echo 17985251075 ;; *) echo 1798525107 ;; esac\n`, { mode: 0o755 });
  const path = process.env.PATH;
  run("asked", { agent_id: "a-3" });
  try { process.env.PATH = `${dir}:${path}`; run("settled", { agent_id: "a-3" }); } finally { process.env.PATH = path; }
  assert.deepEqual(said(), ["a-1", "self", "a-3"], "and a clock that's off doesn't matter");
  writeFileSync(join(dir, "lost"), "");
  run("asked");
  run("settled");
  rmSync(join(dir, "lost"));
  run("settled");
  run("settled");
  assert.deepEqual(said().slice(3), ["self"], "what got lost is said again, once");
  run("asked");
  run("began", { prompt: "Go on" });
  run("settled");
  assert.deepEqual(news().slice(4).map((r) => [!!r.place, !!r.settled]), [[true, false]], "a new turn is past what was asked before");
  assert.throws(() => execFileSync("grep", ["-r", "secret", join(dir, "sent"), join(dir, "claude-glasses")]), "nothing of the command is kept");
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

const key = newReportsKey();
async function door(cloud?: { send(id: string, text: string): Promise<void> }) {
  const boards = new Boards(undefined, cloud), base = await listen(makeReports(boards, () => key));
  /** The plugin's script and Claude Code itself both send every hook, and either can be the one that gets through. */
  const by = (agent: string) => async (h: Record<string, unknown>, init: RequestInit = {}) =>
    (await fetch(`${base}/${key}/hook`, { method: "POST", headers: { "content-type": "application/json", "user-agent": agent, "x-glasses-cloud": "cse_01A" }, body: JSON.stringify({ session_id: "s-one-1", ...h }), ...init })).json() as Promise<any>;
  const ask = () => boards.list()[0]!.threads[0]!.ask;
  const waits = async () => { for (let i = 0; i < 200 && !ask(); i++) await new Promise((r) => setTimeout(r, 5)); return ask()!; };
  return { boards, base, report: by("curl/8"), direct: by("claude-code"), ask, waits };
}

test("a hook's report gets on the board, and brings back your words", async () => {
  const { boards, base, report } = await door({ send: async () => { throw new Error("no"); } });
  assert.deepEqual(await report({ hook_event_name: "UserPromptSubmit", prompt: wake(message("Go")) }), {});
  await report({ hook_event_name: "FileChanged", file_path: "/tmp/claude-glasses/cse_01A/photo-book" });
  await report({ hook_event_name: "PostToolUse", tool_name: "mcp__hearthbot__post_message", tool_input: { text: "On it.", update_type: "progress" }, tool_response: [{ type: "text", text: '{"message_id":"cmsg_9"}' }] });
  assert.deepEqual([boards.list()[0]!.name, boards.list()[0]!.threads[0]!.note], ["Photo book", "On it."]);
  assert.ok(boards.heardAt > 0);
  await boards.say("chan_1", "cmsg_A", "Use blue");
  assert.deepEqual(await report({ hook_event_name: "Stop" }), { hookSpecificOutput: { hookEventName: "Stop", additionalContext: "The user says, from their smart glasses: Use blue" } });
  assert.equal((await fetch(`${base}/${key}/hook`, { method: "POST", body: JSON.stringify({ hook_event_name: "Stop", session_id: "../../x" }) })).status, 400);
  // What a tool gives back can come as an object too.
  const lead = { session_id: "s-lead-1", tool_name: "mcp__hearthbot__start_thread" };
  await report({ ...lead, hook_event_name: "UserPromptSubmit", prompt: wake(message("Go"), null) });
  await report({ ...lead, hook_event_name: "PostToolUse", tool_input: { title: "Covers" }, tool_response: '{"thread_id":"cmsg_P","session_id":"cse_01P"}' });
  await report({ ...lead, hook_event_name: "PostToolUse", tool_input: { title: "Maps" }, tool_response: { content: [{ type: "text", text: '{"thread_id":"cmsg_Q"}' }] } });
  assert.deepEqual(boards.list()[0]!.threads.map((t) => t.title), ["Go", "Covers", "Maps"]);
});

test("a yes is only for the one request it was given to", async () => {
  const { boards, report, direct, waits } = await door();
  await report({ hook_event_name: "UserPromptSubmit", prompt: wake(message("Go")) });
  const wants = (tool_name: string, by = report) => by({ hook_event_name: "PermissionRequest", prompt_id: "p-1", tool_name, tool_input: { path: "/photos" } });
  const list = wants("mcp__disk__list"), first = await waits();
  const wipe = wants("mcp__disk__wipe");
  await new Promise((r) => setTimeout(r, 100));
  boards.decide("chan_1", "cmsg_A", first.id, true);
  assert.equal((await list).hookSpecificOutput.decision.behavior, "allow");
  const second = await waits();
  assert.match(second.text, /wipe/, "the same input, but another tool");
  boards.decide("chan_1", "cmsg_A", second.id, false);
  assert.equal((await wipe).hookSpecificOutput.decision.behavior, "deny");
  // Right after a yes, the same thing again is a new request.
  const again = wants("mcp__disk__list"), third = await waits();
  assert.notEqual(third.id, first.id);
  // And two at once that look the same go to the Claude app, because you'd only see one.
  const twin = wants("mcp__disk__list");
  assert.deepEqual([await again, await twin, await wants("mcp__disk__list", direct)], [{}, {}, {}]);
});

test("what isn't in the cloud doesn't count, unless it says so a moment later", async () => {
  const { boards, base } = await door();
  const report = (h: Record<string, unknown>, cloud = "", agent = "claude-code") => fetch(`${base}/${key}/hook`, { method: "POST", headers: { "user-agent": agent, "x-glasses-cloud": cloud }, body: JSON.stringify({ session_id: "s-one-1", ...h }) }).then((r) => r.json());
  const go = { hook_event_name: "UserPromptSubmit", prompt_id: "p-1", prompt: wake(message("Go")) };
  assert.deepEqual([await report(go), await report({ hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: { command: "ls" } }), boards.list().length, boards.heardAt], [{}, {}, 0, 0], "Claude Code on this computer has the plugin too");
  await report({ hook_event_name: "FileChanged", file_path: "/tmp/claude-glasses/cse_01A/photo-book@chan_1@cmsg_A" });
  await report(go, "cse_01A", "curl/8");
  assert.deepEqual(boards.list()[0]!.threads.map((t) => [t.id, t.state, t.said.map((s) => s.text)]), [["cmsg_A", "working", ["Go"]]]);
  assert.ok(boards.heardAt > 0);
});

test("where a thread is only says that a turn began when nothing else did", () => {
  const { boards, as, thread, wait } = project();
  const place = () => boards.report({ event: "FileChanged", session: "s-one", place: { cloud: "cse_01A", project: "chan_1", thread: "cmsg_A" } });
  as("s-one").begins(wake(message("Go")));
  as("s-one").stops();
  place();
  assert.equal(thread()!.state, "idle", "it comes a moment after the prompt, and a short turn is over by then");
  wait(60_000);
  place();
  assert.equal(thread()!.state, "working");
});

test("the same hook sent both ways counts once, and your answer goes to both", async () => {
  const { boards, report, direct, waits } = await door({ send: async () => { throw new Error("no"); } });
  const both = (h: Record<string, unknown>) => Promise.all([report(h), direct(h)]);
  await both({ hook_event_name: "UserPromptSubmit", prompt_id: "p-1", prompt: wake(message("Go")) });
  await both({ hook_event_name: "PostToolUse", tool_use_id: "t-1", tool_name: "mcp__hearthbot__message_coordinator", tool_input: { text: "Which size?", update_type: "needs_you" } });
  const thread = () => boards.list()[0]!.threads[0]!;
  assert.deepEqual([thread().said.length, boards.list()[0]!.told.length], [1, 1]);
  await boards.say("chan_1", "cmsg_A", "Use blue");
  const words = await both({ hook_event_name: "Stop", prompt_id: "p-1", last_assistant_message: "Done" });
  assert.equal(words.filter((w) => w.hookSpecificOutput).length, 1, "or Claude reads them twice");
  // It goes on because of them, and stops again.
  await both({ hook_event_name: "Stop", prompt_id: "p-1", stop_hook_active: true, last_assistant_message: "Blue now" });
  assert.equal(thread().state, "idle");
  const asked = both({ hook_event_name: "PermissionRequest", prompt_id: "p-2", tool_name: "Bash", tool_input: { command: "npm test" } }), card = await waits();
  boards.decide("chan_1", "cmsg_A", card.id, true);
  assert.deepEqual((await asked).map((a) => a.hookSpecificOutput.decision.behavior), ["allow", "allow"]);
  assert.equal(thread().ask, undefined);
});

test("a new thread is called after its checklist, and its project after the folder", async () => {
  const { boards, report } = await door();
  // What a new thread really reports first. The message with its title and the project's name starts no turn, so no hook gets it.
  const cwd = "/home/claude/photo-book", names = () => [boards.list()[0]!.name, boards.list()[0]!.threads[0]!.title];
  await report({ cwd, hook_event_name: "UserPromptSubmit", prompt: '<wake reason="thread-computer-status" current-time="x">\n  <project id="chan_1" type="project">\n    <thread ts="cmsg_A"></thread>\n  </project>\n  <system-note>Begin the work in the message above.</system-note>\n</wake>\n' });
  assert.deepEqual(names(), ["Photo book", "New thread"]);
  const list = (text: string) => report({ cwd: `${cwd}/src`, hook_event_name: "PostToolUse", tool_name: "mcp__hearthbot__update_progress_checklist", tool_input: { text } });
  await list("✱ Look at one\n○ Fix it");
  assert.equal(names()[1], "New thread", "a list without a header says nothing");
  await list("**Fix the photos that are blurry on old phones**\n\n✱ Look at one\n○ Fix it");
  assert.equal(names()[1], "Fix the photos that are blurry on old phones");
  await list("Almost there\n\n✓ Look at one\n✱ Fix it");
  assert.equal(names()[1], "Fix the photos that are blurry on old phones", "it keeps the first one");
  await report({ cwd, hook_event_name: "PostToolUse", tool_name: "mcp__hearthbot__rename_thread", tool_input: { title: "Fix blurry photos" } });
  await report({ cwd, hook_event_name: "FileChanged", file_path: "/tmp/claude-glasses/cse_01A/photo-book-app" });
  assert.deepEqual(names(), ["Photo book app", "Fix blurry photos"]);
  // With several repositories, a thread works in the folder above them.
  const two = { session_id: "s-two-two", prompt: wake(message("Go"), "cmsg_B", "chan_2") };
  await report({ ...two, cwd: "/home/claude", hook_event_name: "UserPromptSubmit" });
  await report({ ...two, cwd: "/home/claude/old-photos", hook_event_name: "Stop" });
  await report({ ...two, cwd: "/home/claude/.cache/x", hook_event_name: "UserPromptSubmit" });
  assert.equal(boards.list().find((b) => b.id === "chan_2")!.name, "Project");
});

test("a thread whose first report got lost is known from any later one", async () => {
  const { boards, report } = await door();
  await report({ hook_event_name: "Stop" });
  assert.equal(boards.list().length, 0);
  await report({ hook_event_name: "FileChanged", file_path: "/tmp/claude-glasses/cse_01A/photo-book@chan_1@cmsg_A" });
  assert.equal(boards.list()[0]!.threads[0]!.state, "working", "it says that as a turn begins");
  await report({ hook_event_name: "PostToolUse", tool_name: "mcp__hearthbot__rename_thread", tool_input: { title: "Fix blurry photos" } });
  assert.deepEqual([boards.list()[0]!.id, boards.list()[0]!.name, boards.list()[0]!.threads[0]!.id, boards.list()[0]!.threads[0]!.title], ["chan_1", "Photo book", "cmsg_A", "Fix blurry photos"]);
  await report({ session_id: "s-lead-1", hook_event_name: "FileChanged", file_path: "/tmp/claude-glasses/cse_01B/photo-book@chan_1@lead" });
  assert.equal(boards.list()[0]!.threads.length, 1, "the orchestrator isn't one of its threads");
});

test("a new thread hears about itself, which doesn't make it the orchestrator", async () => {
  const { boards, report } = await door();
  // The way it looks in the Claude app: what it's for, its own first message, then a note that starts its turn.
  const about = (reason: string, inside: string, name = "") => `<wake reason="${reason}" current-time="x">\n  <project id="chan_1"${name} type="project">\n    <thread ts="cmsg_A">\n      ${inside}\n    </thread>\n  </project>\n</wake>`;
  await report({ hook_event_name: "UserPromptSubmit", prompt: about("project-activity", '<message trigger="true" from="agent" trust="relay" role="initiator" id="cmsg_A">Fix blurry photos</message>', ' name="Photo Book &amp; more"') });
  await report({ hook_event_name: "UserPromptSubmit", prompt: about("thread-computer-status", "") });
  assert.deepEqual([boards.list()[0]!.name, boards.list()[0]!.threads.map((t) => t.id)], ["Photo Book & more", ["cmsg_A"]]);
  await report({ hook_event_name: "FileChanged", file_path: "/tmp/claude-glasses/cse_01A/photos" });
  assert.equal(boards.list()[0]!.name, "Photo Book & more", "the name it has in the Claude app says more than its repository's");
});

test("a request for an OK waits until you answer, and gets that back like a hook", async () => {
  const { boards, report, waits } = await door();
  await report({ hook_event_name: "UserPromptSubmit", prompt: wake(message("Go")) });
  const ask = (tool_input: unknown, tool_name = "Bash") => report({ hook_event_name: "PermissionRequest", tool_name, tool_input });
  const yes = ask({ command: "npm test" }), a = await waits();
  assert.deepEqual([a.text, a.detail], ["Run a command", "npm test"]);
  boards.decide("chan_1", "cmsg_A", a.id, true);
  assert.deepEqual(await yes, { hookSpecificOutput: { hookEventName: "PermissionRequest", decision: { behavior: "allow" } } });
  const no = ask({ command: "rm -rf build" });
  boards.decide("chan_1", "cmsg_A", (await waits()).id, false);
  assert.equal((await no).hookSpecificOutput.decision.behavior, "deny");
  const other = ask({ order: 1234, dollars: 500 }, "mcp__till__refund"), card = await waits();
  assert.deepEqual([card.text, card.detail], ["Use Till: refund", "dollars: 500\norder: 1234"], "a yes is never for something you can't see");
  boards.decide("chan_1", "cmsg_A", card.id, false);
  await other;
  assert.deepEqual(await ask("too long to pass on", "mcp__till__refund"), {}, "so without that, it's for the Claude app");
  assert.equal((await waits()).late, true);
});

test("a request nobody waits for anymore stays up, for the Claude app", async () => {
  const { report, direct, waits, ask } = await door();
  await report({ hook_event_name: "UserPromptSubmit", prompt: wake(message("Go")) });
  const h = { hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: { command: "npm test" } }, one = new AbortController(), two = new AbortController();
  const asked = [report(h, { signal: one.signal }), direct(h, { signal: two.signal })].map((p) => p.catch(() => "gone"));
  await waits();
  await new Promise((r) => setTimeout(r, 50));
  one.abort();
  await new Promise((r) => setTimeout(r, 50));
  assert.equal(ask()?.late, undefined, "the other way still waits");
  two.abort();
  assert.deepEqual(await Promise.all(asked), ["gone", "gone"]);
  for (let i = 0; i < 200 && !ask()?.late; i++) await new Promise((r) => setTimeout(r, 5));
  assert.equal(ask()?.late, true);
});

test("the plugin's script sends a hook, and stops trying when it can't get through", async () => {
  const dir = mkdtempSync(join(tmpdir(), "send-")), scripts = join(import.meta.dirname, "../projects-plugin/scripts"), got: { cloud: unknown; body: string }[] = [];
  const said = JSON.stringify({ prompt: 'Say "hi"', long: "x".repeat(300_000) }) + "\n";
  let answer = [200, "  {\"ok\":true}"] as [number, string];
  const mac = await listen(createServer(async (q, r) => { let b = ""; for await (const c of q) b += c; got.push({ cloud: q.headers["x-glasses-cloud"], body: b }); if (answer[0]) r.writeHead(answer[0]).end(answer[1]); else r.destroy(); }));
  // Like the network of a cloud thread that doesn't allow the address.
  const guard = await listen(createServer().on("connect", (_q, socket) => { got.push({ cloud: "refused", body: "" }); socket.end("HTTP/1.1 403 Forbidden\r\n\r\n"); }));
  execFileSync("cp", [join(scripts, "send.sh"), dir]);
  const run = (id = "cse_01A", more: Record<string, string> = {}, most = "4") => new Promise<string>((resolve, fail) => {
    const env = { PATH: process.env.PATH!, TMPDIR: dir, CLAUDE_CODE_REMOTE_SESSION_ID: id, ...more };
    execFile("sh", [join(dir, "send.sh"), most], { env }, (e, out) => (e ? fail(e) : resolve(out))).stdin!.on("error", fail).end(said);
  });
  const marks = (id: string) => readdirSync(join(dir, "claude-glasses")).filter((f) => f.startsWith(id));
  assert.equal(await run(), "", "without an address it does nothing");
  writeFileSync(join(dir, "address"), `url = "${mac}/key/hook"\n`);
  assert.equal(await run(""), "", "nor outside the cloud");
  assert.deepEqual(JSON.parse(await run()), { ok: true });
  assert.deepEqual(got, [{ cloud: "cse_01A", body: said }]);
  answer = [500, "{}"];
  assert.deepEqual([await run(), await run(), got.length], ["", "", 3], "a no to one of them says nothing about the next");
  answer = [0, ""];
  await run();
  answer = [200, "{}"];
  assert.deepEqual([await run(), marks("cse_01A")], ["{}\n", []], "nor does one that got lost");
  answer = [0, ""];
  assert.deepEqual([await run(), await run(), await run(), got.length, marks("cse_01A")], ["", "", "", 7, ["cse_01A.missed", "cse_01A.off"]], "after two, the next one doesn't wait for it too");
  answer = [200, '{"yes":1}'];
  assert.deepEqual([await run("cse_01A", {}, "590"), marks("cse_01A")], ['{"yes":1}\n', []], "but one that needs your answer always goes out");
  writeFileSync(join(dir, "address"), 'url = "https://glasses.invalid/key/hook"\n');
  const shut = { HTTPS_PROXY: guard };
  assert.deepEqual([await run("cse_01B", shut), await run("cse_01B", shut), got.length, marks("cse_01B")], ["", "", 9, ["cse_01B.shut"]], "a network that says no isn't asked all the time");
  assert.deepEqual([await run("cse_01B", shut, "590"), got.length], ["", 10]);
  writeFileSync(join(dir, "address"), `url = "${mac}/key/hook"\n`);
  assert.deepEqual([await run("cse_01B", {}, "9"), marks("cse_01B")], ['{"yes":1}\n', []], "and it can change its mind");
  answer = [0, ""];
  await Promise.all([run("cse_01C"), run("cse_01C")]);
  assert.deepEqual(marks("cse_01C"), ["cse_01C.missed"], "two at the same time are one miss");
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
  const { base } = await door();
  const post = (path: string, init: RequestInit = {}) => fetch(base + path, { method: "POST", headers: { "content-type": "application/json" }, body: "{}", ...init }).then((r) => r.status);
  for (const path of ["/", "/hook", "/v1/health", "/v1/sessions", `/${"0".repeat(64)}/hook`, `/${key}`, `/${key}/hook/x`, `/${key.slice(0, 63)}/hook`, `/${key}/mcp`]) assert.equal(await post(path), 404, path);
  assert.equal(await post(`/${key}/hook`, { method: "GET", body: undefined } as RequestInit), 405);
  assert.equal(await post(`/${key}/hook`, { body: "nonsense" }), 400);
  assert.equal(await post(`/${key}/hook`, { body: "[]" }), 400);
  const weak = await listen(makeReports(new Boards(), () => ""));
  assert.equal((await fetch(`${weak}//hook`, { method: "POST" })).status, 404, "no key means no door");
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

test("the phone is told its new address", async () => {
  const shared = async () => ({ private: ["https://mac.example.ts.net:8443", "https://mac.example.ts.net"], reports: "https://mac.example.ts.net", tunnel: "100.64.0.7:8786", exposed: [], taken: [] });
  const base = await listen(makeServer(makeSessions(), undefined, undefined, undefined, undefined, undefined, new Boards(), shared));
  const port = new URL(base).port;
  const { request } = await import("node:http");
  const setup = (host: string) => new Promise<any>((resolve) => request({ port, path: "/v1/boards", headers: { host, authorization: "Bearer test-token-1234567890" } }, async (r) => { let b = ""; for await (const c of r) b += c; resolve(JSON.parse(b).setup); }).end());
  assert.equal((await setup("mac.example.ts.net")).address, "https://mac.example.ts.net:8443");
  assert.equal((await setup("mac.example.ts.net:8443")).address, undefined);
  assert.deepEqual([(await setup("mac.example.ts.net")).tunnel, (await setup("mac.example.ts.net:8443")).tunnel], ["100.64.0.7:8786", "100.64.0.7:8786"], "and the way there that needs no name");
  assert.deepEqual([(await setup("other.example.com")).address, (await setup("other.example.com")).tunnel], [undefined, undefined], "only its own name, on the other port");
  assert.equal((await setup("mac.example.ts.net")).host, "mac.example.ts.net", "for the network settings in the Claude app");
  assert.ok(!JSON.stringify(await setup("mac.example.ts.net")).includes(key), "the key is only in the plugin");
  // An app that's already open doesn't ask by itself, so it's told.
  let through = false;
  const boards = new Boards(), heard: string[] = [], other = await listen(makeServer(makeSessions(), undefined, undefined, undefined, undefined, undefined, boards, shared, () => through));
  boards.watch((e) => heard.push(e.type));
  const moved = () => fetch(`${other}/v1/bridge/moved`, { method: "POST", headers: { authorization: `Bearer ${bridgeKey("test-token-1234567890")}` } }).then((r) => r.json());
  assert.deepEqual([await moved(), await moved(), heard], [{ moved: false }, { moved: false }, ["boards"]]);
  const comes = (token: string, way?: string) => fetch(`${other}/v1/boards`, { headers: { authorization: `Bearer ${token}`, ...(way ? { "x-glasses-way": way } : {}) } });
  await comes("test-token-1234567890", "tunnel");
  assert.deepEqual(await moved(), { moved: false }, "nobody came through the tunnel, so it found the name after all");
  through = true;
  await comes("another-token-0987654321", "tunnel");
  await comes("test-token-1234567890");
  assert.deepEqual(await moved(), { moved: false }, "one that isn't paired, and an older app");
  await comes("test-token-1234567890", "tunnel");
  assert.deepEqual(await moved(), { moved: true });
  // Once the address is open, it hears that too.
  await fetch(`${other}/v1/bridge/opened`, { method: "POST", headers: { authorization: `Bearer ${bridgeKey("test-token-1234567890")}` } });
  assert.deepEqual(heard, ["boards", "boards"]);
});

test("the setup says what's left, and when it worked", async () => {
  const run = async (...answers: number[]) => {
    const said: string[] = [], pages: string[] = [];
    let i = 0;
    await guide({
      address: "https://mac.example.ts.net", plugin: "/Downloads/glasses-projects.zip", now: async () => ({ heard: answers[Math.min(i++, answers.length - 1)]! }),
      show: (p) => pages.push(p), say: (s) => said.push(s), wait: async () => {}, patience: 10 * 60_000,
    });
    return { said, pages };
  };
  const works = 1_800_000_000_000, plugins = "https://claude.ai/customize/plugins";
  const all = await run(0, 0, works);
  assert.deepEqual([all.pages, all.said.length], [[plugins], 2]);
  assert.match(all.said[0]!, /^1\. The plugin[\s\S]*remove that one first[\s\S]*2\. The network[\s\S]*Allowed domains:\n   mac\.example\.ts\.net\n[\s\S]*new thread/);
  assert.match(all.said[1]!, /^It works/);
  const done = await run(works);
  assert.deepEqual([done.pages, done.said.length], [[], 1]);
  assert.match(done.said[0]!, /^It works[\s\S]*glasses-projects\.zip[\s\S]*Allowed domains/);
  const never = await run(0);
  assert.match(never.said[1]!, /^Nothing yet[\s\S]*uses that environment/, "what may be in the way");
  assert.match(never.said.at(-1)!, /Run this again/);
});

test("the helper knows when a thread has reported", async () => {
  const file = join(mkdtempSync(join(tmpdir(), "boards-")), "boards.json"), boards = new Boards(file);
  const base = await listen(makeServer(makeSessions(), undefined, undefined, undefined, undefined, undefined, boards)), at = await listen(makeReports(boards, reportsKey));
  const mac = { headers: { authorization: `Bearer ${bridgeKey("test-token-1234567890")}` } };
  const how = () => fetch(`${base}/v1/bridge/projects`, mac).then((r) => r.json()) as Promise<any>;
  const report = (secret: string) => fetch(`${at}/${secret}/hook`, { method: "POST", headers: { "x-glasses-cloud": "cse_01A" }, body: JSON.stringify({ session_id: "s-one-1", hook_event_name: "UserPromptSubmit", prompt: wake(message("Go")) }) }).then((r) => r.status);
  await report("x".repeat(64));
  assert.deepEqual(await how(), { heard: 0, direct: true }, "a stranger");
  await report(key);
  assert.ok((await how()).heard > 0);
  boards.save();
  makeReports(new Boards(file), reportsKey);
  assert.ok(new Boards(file).heardAt > 0, "also after the helper starts again");
  assert.equal(statSync(process.env.REPORTS_KEY_FILE!).mode & 0o777, 0o600);
  const next = newReportsKey();
  makeReports(new Boards(file), reportsKey);
  assert.equal(new Boards(file).heardAt, 0, "the plugin holds the old key");
  await fetch(`${base}/v1/bridge/opened`, { method: "POST", ...mac });
  assert.deepEqual(await how(), { heard: 0, direct: true }, "and the helper that's running hears about it");
  assert.equal(await report(key), 404, "nobody gets in with the old one");
  assert.equal(await report(next), 200);
  await fetch(`${base}/v1/bridge/closed`, { method: "POST", ...mac });
  assert.deepEqual(await how(), { heard: 0, direct: true }, "closed, it starts over");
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
  let tunnel = false;
  const ts = async (...args: string[]) => {
    if (args.join(" ") === "status --json") return JSON.stringify({ Self: { DNSName: "mac.example.ts.net.", TailscaleIPs: ["fd7a:115c:a1e0::7", "100.64.0.7"] } });
    if (args.join(" ") === "serve status --json") {
      const at = (p: string) => `mac.example.ts.net:${p}`;
      return JSON.stringify({ TCP: tunnel ? { 8786: { TCPForward: "127.0.0.1:8786" }, 8443: { HTTPS: true } } : {}, Web: Object.fromEntries(Object.entries(on).map(([p, s]) => [at(p), { Handlers: { "/": { Proxy: s.to } } }])), AllowFunnel: Object.fromEntries(Object.entries(on).filter(([, s]) => s.public).map(([p]) => [at(p), true])) });
    }
    did.push(args.join(" "));
    if (args.includes("--tcp=8786")) { tunnel = !refuses; return ""; }
    const port = /--https=(\d+)/.exec(args.join(" "))?.[1] ?? "443", last = args.at(-1)!;
    if (last === "off") delete on[port];
    else if (args[0] === "funnel" && refuses) return "";
    else on[port] = { to: `http://127.0.0.1:${last}`, ...(args[0] === "funnel" ? { public: true } : {}) };
    return "";
  };
  return { ts, did, on };
}

test("opening it moves the iPhone first, and only the reports' address ends up on the internet", async () => {
  const t = fakeTailscale();
  const s = await prepare(t.ts);
  assert.deepEqual([s.private, s.tunnel], [["https://mac.example.ts.net:8443", "https://mac.example.ts.net"], "100.64.0.7:8786"]);
  assert.equal(t.on["443"]!.public, undefined, "nothing's open yet");
  assert.equal(await open(t.ts), "https://mac.example.ts.net");
  assert.deepEqual(t.did, ["serve --bg --https=8443 8787", "serve --bg --tcp=8786 8786", "serve --https=443 off", "funnel --bg --https=443 8788"]);
  assert.deepEqual(t.on, { 443: { to: "http://127.0.0.1:8788", public: true }, 8443: { to: "http://127.0.0.1:8787" } });
  assert.equal(await open(t.ts), "https://mac.example.ts.net", "twice is fine");
  const before = t.did.length;
  await prepare(t.ts);
  assert.equal(t.did.length, before, "nothing's left to prepare");
  const older = fakeTailscale({ 443: { to: "http://127.0.0.1:8788", public: true }, 8443: { to: "http://127.0.0.1:8787" } });
  assert.deepEqual([(await prepare(older.ts)).tunnel, older.did], ["100.64.0.7:8786", ["serve --bg --tcp=8786 8786"]], "set up before there was a tunnel");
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
  await assert.rejects(prepare(fakeTailscale(undefined, true).ts), /didn't share the helper on its new ports/);
  const plain = readShares(JSON.stringify({ TCP: { 443: { TCPForward: "127.0.0.1:8787" } }, AllowFunnel: { "mac.example.ts.net:443": true } }));
  assert.deepEqual(plain.exposed, [{ address: "https://mac.example.ts.net", to: ["127.0.0.1:8787"], off: "tailscale funnel --tcp=443 off" }], "the helper is open without a web page too");
  assert.deepEqual(readShares(JSON.stringify({ AllowFunnel: { "mac.example.ts.net:443": true } })).exposed, [], "Tailscale keeps this for one that's closed");
  const window = { Foreground: { a1: { TCP: { 8443: { HTTPS: true } }, Web: { "mac.example.ts.net:8443": { Handlers: { "/": { Proxy: "http://127.0.0.1:8787" } } } }, AllowFunnel: { "mac.example.ts.net:8443": true } } } };
  await assert.rejects(prepare(async () => JSON.stringify(window)), /whole helper is open[\s\S]*Ctrl\+C/, "also when it's only open as long as a Terminal window");
  const at = (to: string, more = {}) => ({ Web: { "mac.example.ts.net:443": { Handlers: { "/": { Proxy: `http://127.0.0.1:${to}` } } } }, ...more }), on = { AllowFunnel: { "mac.example.ts.net:443": true } };
  const look = (c: object) => { const s = readShares(JSON.stringify(c)); return [s.reports, s.private.length, s.exposed.length, s.taken.length]; };
  assert.deepEqual(look({ Foreground: { a1: at("8788", on) } }), [undefined, 0, 1, 0], "that window closes some day, and the reports would stop");
  assert.deepEqual(look({ Foreground: { a1: at("8787") } }), [undefined, 0, 0, 1]);
  assert.deepEqual(look({ ...on, Foreground: { a1: at("8787") } }), [undefined, 0, 1, 0], "left open from before");
  const around = async () => JSON.stringify({ TCP: { 10000: { TCPForward: "127.0.0.1:8786", TerminateTLS: "mac.example.ts.net" } }, AllowFunnel: { "mac.example.ts.net:10000": true } });
  await assert.rejects(prepare(around), /whole helper is open[\s\S]*funnel --tls-terminated-tcp=10000 off/, "the iPhone's way in leads there as well");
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
  const address = `https://mac.example.ts.net/${key}/hook`, file = await pack(address, mkdtempSync(join(tmpdir(), "plugin-")));
  await pack(address, join(file, ".."));
  const names = execFileSync("unzip", ["-Z1", file], { encoding: "utf8" }).split("\n"), inside = (f: string) => execFileSync("unzip", ["-p", file, f], { encoding: "utf8" });
  for (const f of [".claude-plugin/plugin.json", "hooks/hooks.json", "scripts/place.sh", "scripts/send.sh"]) assert.ok(names.includes(f), f);
  assert.equal(inside("scripts/address"), `url = "${address}"\n`);
  assert.ok(!inside("hooks/hooks.json").includes("http"), "only the scripts send, so it's quiet outside the cloud");
  assert.equal(statSync(file).mode & 0o077, 0, "it holds the key");
  assert.equal(names.filter((n) => n.endsWith("plugin.json")).length, 1);
});
