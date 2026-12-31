// Every session on the machine on one board: open in a terminal, in the background, needing an answer.
import { test } from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

process.env.CODE_SERVER_MOCK = "1";
process.env.MOCK_SPEED = "0.02";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeSessions } = await import("../src/server.ts");
const { ClaudeRoster, latest, parseRoster } = await import("../src/roster.ts");
const { plainRun } = await import("../src/launch.ts");
type Seat = import("../src/roster.ts").Seat;
type Doing = import("../src/roster.ts").Doing;
type PlanItem = import("../src/events.ts").PlanItem;

// Many short waits and not one long one, so what looks every 10 ms also gets its turns when the computer is busy.
const pause = async (ms = 60) => { for (let i = 0; i < ms / 5; i++) await new Promise((r) => setTimeout(r, 5)); };
const seat = (sessionId: string, state: Seat["state"], more: Partial<Seat> = {}): Seat =>
  ({ sessionId, state, cwd: "/tmp", background: true, id: sessionId.slice(0, 4), startedAt: Date.now(), ...more });

function machine(first: Seat[], peekMs = 10) {
  const m = {
    seats: first as Seat[] | undefined, sent: [] as string[], stopped: [] as string[], idle: 600,
    list: async () => m.seats, lastWords: async (id: string) => `**Done** with ${id}`,
    now: [] as Doing[], plan: [] as PlanItem[], since: undefined as number | undefined, looks: 0, doing: async () => { m.looks++; return { steps: m.now, plan: m.plan, since: m.since }; },
    send: async (_: Seat, text: string) => { m.sent.push(text); }, stop: async (s: Seat) => { m.stopped.push(s.id!); },
  };
  const sessions = makeSessions({ roster: m, rosterPollMs: 10, peekMs, awayPollMs: 10, idleSeconds: async () => m.idle, listExisting: async () => [
    { id: "bbbb-2", title: "Fix the checkout", project: "tmp", cwd: "/tmp", lastModified: Date.now(), status: "idle", state: "earlier", origin: "keyboard" },
    { id: "old-1", title: "Last week", project: "tmp", cwd: "/tmp", lastModified: 5, status: "idle", state: "earlier", origin: "keyboard" },
  ] });
  return { m, sessions };
}
async function follow(sessions: ReturnType<typeof makeSessions>, id: string) {
  await sessions.open(id);
  const got: any[] = [];
  sessions.subscribe(id, 0, (e) => got.push(e));
  return got;
}

test("reads what Claude Code prints, and shrugs at what it doesn't know", () => {
  const seats = parseRoster(JSON.stringify([
    { sessionId: "a", cwd: "/x", kind: "interactive", status: "waiting", waitingFor: "permission prompt", startedAt: 5, pid: 1 },
    { sessionId: "b", cwd: "/x", kind: "interactive", status: "busy", startedAt: 5 },
    { sessionId: "c", cwd: "/x", kind: "interactive", status: "idle", startedAt: 5 },
    { sessionId: "d", cwd: "/x", kind: "background", state: "blocked", id: "d1", startedAt: 5 },
    { sessionId: "e", cwd: "/x", kind: "background", state: "stopped", startedAt: 5 },
    { sessionId: "f", cwd: "/x", kind: "background", state: "failed", startedAt: 5 },
    { sessionId: "g", cwd: "/x", kind: "something-new", startedAt: 5 },
    { cwd: "/x", kind: "background" }, null,
  ]));
  assert.deepEqual(seats.map((s) => [s.sessionId, s.state, s.background]), [
    ["a", "needs", false], ["b", "working", false], ["c", "done", false], ["d", "needs", true], ["e", "done", true], ["f", "failed", true]]);
  assert.equal(seats[0]!.waitingFor, "permission prompt");
});

test("the board puts what needs you first, with names, and one line each", async () => {
  const { sessions } = machine([
    seat("aaaa-1", "done", { name: "tmp-2b", background: false }), seat("bbbb-2", "working"),
    seat("cccc-3", "needs", { name: "auth rewrite", waitingFor: "permission prompt" }), seat("dddd-4", "done", { startedAt: Date.now() - 3 * 86400_000 }),
  ]);
  const list = await sessions.list();
  assert.deepEqual(list.map((s) => [s.id, s.state, s.origin]), [
    ["cccc-3", "needs", "background"], ["bbbb-2", "working", "background"], ["aaaa-1", "done", "open"], ["dddd-4", "earlier", "background"], ["old-1", "earlier", "keyboard"]]);
  assert.deepEqual([list[0]!.title, list[0]!.note, list[1]!.title, list[2]!.note], ["auth rewrite", "Wants a yes or no", "Fix the checkout", "Done with aaaa-1"]);
});

test("chat from the glasses isn't a session on the board, and doesn't alert", async () => {
  const chat = (state: Seat["state"]) => seat("chat-1", state, { background: false, cwd: join(tmpdir(), "claude-glasses-chat"), name: "current weather" });
  const { m, sessions } = machine([chat("working"), seat("aaaa-1", "working")]);
  const got: any[] = [];
  const stop = sessions.watch((e) => got.push(e));
  await pause();
  m.seats = [chat("needs"), seat("aaaa-1", "working")];
  await pause(100);
  stop();
  assert.equal(got.length, 0);
  assert.equal((await sessions.list()).some((s) => s.id === "chat-1"), false);
  assert.equal((await sessions.list())[0]!.id, "aaaa-1");
});

test("the board stands when Claude Code can't answer", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "working")]);
  await sessions.list();
  m.seats = undefined;
  assert.equal((await sessions.list())[0]!.id, "aaaa-1");
});

test("one that's open on the computer shows what it's doing, only while someone looks", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "working", { background: false })]);
  await sessions.list();
  await sessions.open("aaaa-1");
  await pause();
  assert.equal(m.looks, 0);
  m.now = [{ id: "t1", tool: "Bash", input: { command: "npm test" }, state: "going" }];
  const got: any[] = [], stop = sessions.subscribe("aaaa-1", 0, (e) => got.push(e));
  await pause();
  m.now = [{ ...m.now[0]!, state: "done" }, { id: "t2", tool: "Read", input: { file_path: "/tmp/a.md" }, state: "going" }];
  await pause();
  assert.deepEqual(got.filter((e) => e.type === "step").map((e) => [e.id, e.status]), [["t1", "start"], ["t1", "end"], ["t2", "start"]], "each once");
  assert.equal(got.find((e) => e.id === "t1").detail, "npm test");
  assert.deepEqual(got.filter((e) => e.type === "phase").map((e) => e.label).slice(-2), ["Running a command", "Reading a file"], "the next step had already started");
  m.now = [];
  await pause();
  assert.deepEqual(got.slice(-2).map((e) => [e.type, e.status ?? e.label]), [["step", "end"], ["phase", "Thinking"]], "told something new before the step's end was seen");
  await assert.rejects(sessions.stop("aaaa-1"), /Claude app or a terminal/);
  stop();
  const looks = m.looks;
  await pause();
  assert.ok(m.looks <= looks + 1);
  m.seats = [seat("aaaa-1", "done", { background: false })];
  await sessions.list();
});

test("whoever opens one sees its steps right away, and not at the next look", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "working", { background: false })], 20_000);
  m.now = [{ id: "s1", tool: "Read", input: { file_path: "/tmp/a.ts" }, state: "going", at: Date.now() }];
  const first = await follow(sessions, "aaaa-1");
  await pause();
  assert.ok(first.some((e) => e.type === "step"));
  // Also when it had been opened before, and nobody was looking for a while.
  const looks = m.looks;
  await follow(sessions, "aaaa-1");
  await pause();
  assert.equal(m.looks, looks + 1);
});

test("a watched session shows its plan, its words between steps, and since when", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "working", { background: false })]);
  Object.assign(m, { since: 5000, plan: [{ text: "Fix it", state: "doing" }], now: [
    { id: "w1", tool: "", input: {}, state: "done", said: "Let me look.", at: 6000 },
    { id: "t1", tool: "Bash", input: { command: "npm test", description: "Run the tests" }, state: "done", at: 7000, ended: 9000, out: "ok\n42 passed" }] });
  await sessions.list();
  const got = await follow(sessions, "aaaa-1");
  await pause();
  const kinds = (t: string) => got.filter((e) => e.type === t);
  assert.deepEqual(kinds("began").map((e) => e.at), [5000]);
  assert.deepEqual(kinds("said").map((e) => [e.text, e.at]), [["Let me look.", 6000]], "once");
  assert.deepEqual(kinds("plan").map((e) => e.items), [[{ text: "Fix it", state: "doing" }]], "once");
  assert.deepEqual(kinds("step").map((e) => [e.now ?? e.out, e.at]), [["Running the tests", 7000], ["42 passed", 9000]]);
  m.seats = [seat("aaaa-1", "done", { background: false })];
  await sessions.list();
});

test("what Claude suggests at the end of a session isn't part of what it said", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "done")]);
  m.lastWords = async () => "Fixed it.\n\n[[next: Run the tests | Commit this]]";
  assert.equal((await sessions.list())[0]!.note, "Fixed it.");
  const got = await follow(sessions, "aaaa-1");
  assert.equal(got.find((e) => e.type === "text").text, "Fixed it.");
  assert.deepEqual(got.find((e) => e.type === "next").ideas, ["Run the tests", "Commit this"]);
  assert.equal(await sessions.leftOff("aaaa-1"), "Fixed it.");
  m.seats = [seat("cccc-3", "done", { background: false })];
  await sessions.list();
  assert.equal(await sessions.leftOff("cccc-3"), "", "it can't be told anything");
});

test("what a session is doing is read from the end of its record", () => {
  const line = (type: string, content: unknown, more = {}) => JSON.stringify({ type, message: { content }, ...more });
  const use = (id: string, name = "Bash") => ({ type: "tool_use", id, name, input: { command: id } });
  const end = (id: string, bad = false) => ({ type: "tool_result", tool_use_id: id, ...(bad ? { is_error: true } : {}) });
  const said = [`cut off": 1}`, line("user", "the task before"), line("assistant", [use("old")]), line("user", "do this now"), line("assistant", [use("a"), use("b")]), line("user", [end("a")]),
    line("assistant", [use("inner")], { isSidechain: true }), line("user", [end("b", true)]), line("assistant", [{ type: "text", text: "Hm" }, use("c")]), `{"type":"assis`].join("\n");
  assert.deepEqual(latest(said).steps.map((d) => [d.said ?? d.id, d.state]), [["a", "done"], ["b", "failed"], ["Hm", "done"], ["c", "going"]]);
  assert.deepEqual(latest(""), { steps: [], plan: [] });

  // With its times, its plan, and a prompt that came with a picture.
  const at = (s: number) => ({ timestamp: new Date(s * 1000).toISOString(), uuid: `u${s}` });
  const now = latest([line("user", [{ type: "image" }, { type: "text", text: "look at this" }], at(100)),
    line("assistant", [{ type: "tool_use", id: "p1", name: "TaskCreate", input: { subject: "Fix the date", activeForm: "Fixing the date" } }], at(101)),
    line("user", [{ type: "tool_result", tool_use_id: "p1", content: "Task #4 created successfully: Fix the date" }], { ...at(102), toolUseResult: { task: { id: "4" } } }),
    line("assistant", [{ type: "tool_use", id: "p2", name: "TaskUpdate", input: { taskId: "4", status: "in_progress" } }], at(103)),
    line("assistant", [use("a")], at(104)), line("user", [{ ...end("a"), content: "x\n42 tests passed\n" }], at(110))].join("\n"));
  assert.equal(now.since, 100_000);
  assert.deepEqual(now.plan, [{ text: "Fix the date", now: "Fixing the date", state: "doing" }]);
  assert.deepEqual(now.steps.map((d) => [d.id, d.at, d.ended, d.out]), [["a", 104_000, 110_000, "x\n42 tests passed\n"]]);
});

test("alerts come from sessions nobody linked, once each, and clear themselves", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "working"), seat("bbbb-2", "done")]);
  const got: any[] = [];
  const stop = sessions.watch((e) => got.push(e));
  await pause();
  assert.equal(got.length, 0, "what had already finished isn't news");
  m.seats = [seat("aaaa-1", "needs", { waitingFor: "input needed" }), seat("bbbb-2", "done")];
  await pause(100);
  assert.deepEqual(got.map((e) => [e.type, e.kind, e.text]), [["attention", "waiting", "Has a question"]]);
  m.seats = [seat("aaaa-1", "working")];
  await pause();
  assert.equal(got.at(-1).type, "cleared");
  m.seats = [seat("aaaa-1", "done")];
  await pause();
  assert.deepEqual([got.at(-1).kind, got.at(-1).text], ["finished", "Done with aaaa-1"]);
  stop();
});

test("at the desk, alerts wait until they walk away", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "needs")]);
  m.idle = 1;
  const got: any[] = [];
  const stop = sessions.watch((e) => got.push(e));
  await pause();
  assert.equal(got.length, 0);
  m.idle = 600;
  await pause();
  assert.equal(got.length, 1);
  stop();
});

test("a message never starts a second copy of a session that's open", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "done", { background: false })]);
  await assert.rejects(sessions.message("aaaa-1", "hello", true), /claude-glasses/);
  await follow(sessions, "aaaa-1");
  await assert.rejects(sessions.message("aaaa-1", "hello", true), /claude-glasses/);
  await assert.rejects(sessions.stop("aaaa-1"), /Stop it there/);
  // One from earlier that's since been opened at the desk counts too.
  await follow(sessions, "old-1");
  m.seats = [seat("old-1", "working", { background: false })];
  await assert.rejects(sessions.message("old-1", "hello", true), /claude-glasses/);
  assert.deepEqual(m.sent, []);
});

test("a background session takes a message now, or as soon as it can", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "done"), seat("bbbb-2", "working"), seat("cccc-3", "needs")]);
  assert.equal((await sessions.message("aaaa-1", "--add tests", true)).state, "working");
  assert.deepEqual(m.sent, ["--add tests"]);
  await sessions.message("bbbb-2", "then", true);
  await sessions.message("bbbb-2", "lint", true);
  assert.equal(m.sent.length, 1);
  m.seats = [seat("bbbb-2", "done"), seat("cccc-3", "needs")];
  await sessions.list(); await pause();
  assert.deepEqual(m.sent, ["--add tests", "then\n\nlint"]);
  await assert.rejects(sessions.message("cccc-3", "yes", true), /answer at your computer/);
});

test("opening one shows what it last said, and follows it", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "needs", { waitingFor: "permission prompt" })]);
  const got = await follow(sessions, "aaaa-1");
  assert.match(got.filter((e) => e.type === "text").map((e) => e.text).join(""), /yes or no[\s\S]*\*\*Done\*\* with aaaa-1/);
  m.seats = [seat("aaaa-1", "working")];
  await sessions.list(); await pause();
  assert.equal(got.at(-1).label, "Working in the background");
  m.seats = [];
  await sessions.list();
  assert.equal(got.at(-1).stopReason, "closed");
  assert.throws(() => sessions.subscribe("aaaa-1", 0, () => {}), /isn't running/);
  const old = await follow(sessions, "old-1");
  assert.equal(old.at(-1).type, "done");
  assert.equal((await sessions.list()).find((s) => s.id === "old-1")!.state, "earlier", "looking at it isn't using it");
});

test("stops a background session", async () => {
  const { m, sessions } = machine([seat("aaaa-1", "working")]);
  await sessions.stop("aaaa-1");
  assert.deepEqual(m.stopped, ["aaaa"]);
});

test("asks the real command line the right way", async () => {
  const dir = mkdtempSync(join(tmpdir(), "roster-")), bin = join(dir, "claude"), log = join(dir, "log");
  writeFileSync(bin, `#!/bin/sh\nprintf '%s|' "$@" >> ${log}\nprintf '\\n' >> ${log}\n[ "$1" = agents ] && echo '[]'\nexit 0\n`);
  chmodSync(bin, 0o755);
  const r = new ClaudeRoster(bin);
  assert.deepEqual(await r.list(), []);
  await r.send(seat("aaaa-1", "done"), "-p rm");
  await r.stop(seat("aaaa-1", "done"));
  assert.deepEqual(readFileSync(log, "utf8").trim().split("\n"), ["agents|--json|--all|", "--resume|aaaa-1|--bg|--|-p rm|", "stop|aaaa|"]);
  assert.equal(await new ClaudeRoster(join(dir, "missing")).list(), undefined);
});

test("claude-glasses can stand in for claude", () => {
  for (const a of [["agents"], ["-p", "hi"], ["--model", "x", "--bg", "do it"], ["mcp", "list"], ["--version"]]) assert.equal(plainRun(a), true, a.join(" "));
  for (const a of [[], ["--continue"], ["fix the agents page"], ["--resume", "abc"], ["--", "-p"]]) assert.equal(plainRun(a), false, a.join(" "));
});

test("one that was stopped at the computer isn't told as done after a restart", async () => {
  for (const [state, cut, end] of [["done", true, "closed"], ["done", false, "end_turn"], ["failed", true, "error"], ["needs", true, "end_turn"]] as const) {
    const { m, sessions } = machine([seat("aaaa-1", state, { background: false })]);
    Object.assign(m, { cutOff: async () => cut });
    await sessions.open("aaaa-1", true);
    const got: any[] = [];
    sessions.subscribe("aaaa-1", 0, (e) => got.push(e))();
    assert.equal(got.at(-1).stopReason, end, `${state}, ${cut ? "cut off" : "answered"}`);
  }
});
