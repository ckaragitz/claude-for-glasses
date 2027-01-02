import { test, after } from "node:test";
import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";

process.env.CODE_SERVER_MOCK = "1";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeServer, makeSessions } = await import("../src/server.ts");
const { Chats, chatOptions, planEnv } = await import("../src/chat.ts");

const headers = { authorization: "Bearer test-token-1234567890", "content-type": "application/json" };
const servers: Server[] = [];
async function serve(chats?: any) {
  const s = makeServer(makeSessions(), chats);
  servers.push(s);
  await new Promise<void>((r) => s.listen(0, "127.0.0.1", r));
  return `http://127.0.0.1:${(s.address() as AddressInfo).port}/v1/chat`;
}
after(() => servers.forEach((s) => { s.closeAllConnections(); s.close(); }));

const ask = (more = {}) => ({ chat: "c1", question: "how long do I boil an egg", system: "Be brief.", history: [], web: true, ...more });
async function post(url: string, b: unknown, h: Record<string, string> = headers) {
  const r = await fetch(url, { method: "POST", headers: h, body: JSON.stringify(b) });
  const t = await r.text();
  return { status: r.status, events: t.split("\n\n").filter((f) => f.startsWith("data: ")).map((f) => JSON.parse(f.slice(6))) };
}
const text = (es: any[]) => es.filter((e) => e.type === "text").map((e) => e.text).join("");

/** Stands in for Claude Code: answers each message, and remembers how it was started. */
function fake(script: (said: any, n: number) => any[] = (s, n) => reply(`Answer ${n}`)) {
  const started: Array<{ options: any; said: any[]; closed: boolean }> = [];
  const start: any = (prompt: AsyncIterable<any>, options: any) => {
    const me = { options, said: [] as any[], closed: false };
    started.push(me);
    async function* run() {
      for await (const m of prompt) {
        me.said.push(m.message.content);
        for (const e of script(m.message.content, me.said.length)) { if (e === "hang") await new Promise(() => {}); yield e; }
      }
    }
    return Object.assign(run(), { close() { me.closed = true; } });
  };
  return { started, start };
}
const reply = (t: string) => [
  { type: "system", subtype: "init" },
  { type: "assistant", parent_tool_use_id: null, message: { id: "m" + Math.random(), content: [{ type: "text", text: t }] } },
  { type: "result", subtype: "success", is_error: false, stop_reason: "end_turn" },
];

test("chat needs the pairing token and a question", async () => {
  const url = await serve();
  assert.equal((await post(url, ask(), { "content-type": "application/json" })).status, 401);
  assert.equal((await post(url, ask({ question: " " }))).status, 400);
  assert.equal((await post(url, ask({ photo: "not base64!" }))).status, 400);
});

test("streams an answer, and takes a photo bigger than other requests allow", async () => {
  const r = await post(await serve(), ask({ photo: "A".repeat(400_000) }));
  assert.equal(r.status, 200);
  assert.match(text(r.events), /with a photo/);
  assert.equal(r.events.at(-1).type, "done");
});

test("keeps Claude Code warm for a follow-up, and only sends what's new", async () => {
  const f = fake();
  const url = await serve(new Chats({ start: f.start }));
  assert.equal(text((await post(url, ask())).events), "Answer 1");
  const two = await post(url, ask({ question: "and hard boiled", history: [{ q: "how long do I boil an egg", a: "Answer 1" }] }));
  assert.equal(text(two.events), "Answer 2");
  assert.equal(f.started.length, 1);
  assert.deepEqual(f.started[0]!.said[1], [{ type: "text", text: "and hard boiled" }, { type: "text", text: "(Answer the wearer's question above.)" }]);
});

test("starts over with the conversation when it missed some of it", async () => {
  const f = fake();
  const url = await serve(new Chats({ start: f.start }));
  await post(url, ask());
  await post(url, ask({ question: "why", history: [{ q: "a", a: "b" }, { q: "asked elsewhere", a: "answered elsewhere" }] }));
  assert.equal(f.started.length, 2);
  assert.ok(f.started[0]!.closed);
  assert.match(f.started[1]!.said[0][0].text, /asked elsewhere[\s\S]*answered elsewhere/);
});

test("a question on its own leaves the conversation alone", async () => {
  const f = fake();
  const url = await serve(new Chats({ start: f.start }));
  await post(url, ask());
  await post(url, ask({ chat: "other", once: true, question: "describe this" }));
  await post(url, ask({ history: [{ q: "how long do I boil an egg", a: "y" }] }));
  assert.equal(f.started.length, 2);
  assert.ok(f.started[1]!.closed && !f.started[0]!.closed);
});

test("a plan limit or missing sign-in is a failure, never an answer", async () => {
  for (const [error, says] of [["rate_limit", /limit/], ["authentication_failed", /signed in/]] as const) {
    const f = fake(() => [{ type: "assistant", error, parent_tool_use_id: null, message: { id: "m", content: [{ type: "text", text: "raw error text" }] } }]);
    const r = await post(await serve(new Chats({ start: f.start })), ask());
    assert.equal(text(r.events), "");
    assert.equal(r.events.at(-1).type, "failed");
    assert.match(r.events.at(-1).message, says);
  }
});

test("a declined question is an answer, so it isn't asked again somewhere paid", async () => {
  const f = fake(() => [{ type: "assistant", error: "invalid_request", parent_tool_use_id: null, message: { id: "m", stop_reason: "refusal", content: [{ type: "text", text: "raw" }] } }]);
  const r = await post(await serve(new Chats({ start: f.start })), ask());
  assert.match(text(r.events), /^I can't help/);
  assert.equal(r.events.at(-1).stopReason, "refusal");
});

test("won't answer with an account that's billed by use", async () => {
  const f = fake(() => [{ type: "system", subtype: "init", apiKeySource: "/login managed key" }, ...reply("hi")]);
  const r = await post(await serve(new Chats({ start: f.start })), ask());
  assert.equal(text(r.events), "");
  assert.match(r.events.at(-1).message, /not a Claude plan/);
});

test("two phones don't cut each other off, and only a few stay warm", async () => {
  const f = fake();
  const url = await serve(new Chats({ start: f.start }));
  for (const chat of ["a", "b"]) await post(url, ask({ chat }));
  for (const chat of ["a", "b"]) assert.equal(text((await post(url, ask({ chat, question: "more", history: [{ q: ask().question, a: "x" }] }))).events), "Answer 2");
  assert.equal(f.started.length, 2);
  for (const chat of ["c", "d", "e"]) await post(url, ask({ chat }));
  assert.deepEqual(f.started.map((s) => s.closed), [true, true, false, false, false]);
});

test("the same number of questions isn't the same conversation", async () => {
  const f = fake();
  const url = await serve(new Chats({ start: f.start }));
  await post(url, ask());
  await post(url, ask({ question: "why", history: [{ q: "something else", a: "b" }] }));
  assert.equal(f.started.length, 2);
});

test("a warm one that died is replaced without the wearer noticing", async () => {
  const f = fake((_, n) => { if (n === 2) throw new Error("terminated by signal SIGKILL"); return reply("Answer " + n); });
  const url = await serve(new Chats({ start: f.start }));
  await post(url, ask());
  const r = await post(url, ask({ question: "why", history: [{ q: ask().question, a: "x" }] }));
  assert.equal(text(r.events), "Answer 1");
  assert.equal(r.events.at(-1).type, "done");
});

test("a photo to remember doesn't keep the conversation's process forever", async () => {
  const f = fake();
  const url = await serve(new Chats({ start: f.start, idleMs: 60 }));
  await post(url, ask());
  await post(url, ask({ chat: "z", once: true }));
  await new Promise((r) => setTimeout(r, 150));
  assert.ok(f.started.every((s) => s.closed));
});

test("hanging up stops Claude Code", async () => {
  const f = fake(() => ["hang"]);
  const url = await serve(new Chats({ start: f.start }));
  const c = new AbortController();
  const p = fetch(url, { method: "POST", headers, body: JSON.stringify(ask()), signal: c.signal }).then((r) => r.text());
  while (!f.started[0]?.said.length) await new Promise((r) => setTimeout(r, 5));
  c.abort();
  await assert.rejects(p);
  for (let i = 0; i < 100 && !f.started[0]!.closed; i++) await new Promise((r) => setTimeout(r, 5));
  assert.ok(f.started[0]!.closed);
});

/** Stands in for a Claude Code that can be told to stop. A question with a "…" is one it's still busy with then. */
function stoppable(ms = 5) {
  const started: Array<{ said: any[]; closed: boolean; stops: number }> = [];
  const start: any = (prompt: AsyncIterable<any>) => {
    const me = { said: [] as any[], closed: false, stops: 0 };
    started.push(me);
    let halt = () => {};
    async function* run() {
      for await (const m of prompt) {
        me.said.push(m.message.content);
        yield { type: "system", subtype: "init" };
        if (JSON.stringify(m.message.content).includes("…")) {
          yield { type: "assistant", parent_tool_use_id: null, message: { id: "half", content: [{ type: "text", text: "Half an" }] } };
          await new Promise<void>((r) => { halt = r; });
          yield { type: "result", subtype: "error_during_execution", is_error: true };
        } else yield* reply(`Answer ${me.said.length}`).slice(1);
      }
    }
    return Object.assign(run(), { close() { me.closed = true; }, async interrupt() { me.stops++; setTimeout(() => halt(), ms).unref(); } });
  };
  return { started, start };
}
/** Asks something, and hangs up once Claude Code is at it. */
async function hangUp(url: string, b: unknown, said: () => number) {
  const c = new AbortController(), before = said();
  const p = fetch(url, { method: "POST", headers, body: JSON.stringify(b), signal: c.signal }).then((r) => r.text());
  while (said() === before) await new Promise((r) => setTimeout(r, 5));
  c.abort();
  await assert.rejects(p);
}

test("a question that's dropped leaves Claude Code ready for the whole one", async () => {
  const f = stoppable(), chats = new Chats({ start: f.start }), url = await serve(chats);
  const history = [{ q: "first", a: "one" }], said = () => f.started[0]?.said.length ?? 0;
  for (let i = 0; i < 2; i++) await hangUp(url, ask({ history, question: "the weather…" }), said);
  const r = await post(url, ask({ history, question: "the weather in Rome" }));
  assert.equal(text(r.events), "Answer 3");
  assert.equal(r.events.at(-1).type, "done");
  assert.equal(f.started.length, 1);
  assert.equal(f.started[0]!.stops, 2);
  assert.ok(!f.started[0]!.closed);
  // It may not have got to what was said earlier, so it hears that again. After an answer it knows.
  assert.match(JSON.stringify(f.started[0]!.said[2]), /took back[\s\S]*Wearer: first/);
  assert.doesNotMatch(JSON.stringify(f.started[0]!.said[0]), /took back/);
  await post(url, ask({ history: [...history, { q: "the weather in Rome", a: "Answer 3" }], question: "and tomorrow" }));
  assert.equal(f.started.length, 1);
  assert.doesNotMatch(JSON.stringify(f.started[0]!.said[3]), /Wearer: first|took back/);
  chats.close();
});

test("one that's taken back after its answer keeps Claude Code ready too", async () => {
  const f = fake(), url = await serve(new Chats({ start: f.start }));
  const history = [{ q: "first", a: "one" }];
  await post(url, ask({ history, question: "the weather in Rome" }));
  // The phone hasn't got that one.
  await post(url, ask({ history, question: "the weather in Rome on Friday" }));
  assert.equal(f.started.length, 1);
  assert.match(JSON.stringify(f.started[0]!.said[1]), /took back/);
  await post(url, ask({ history: [...history, { q: "the weather in Rome on Friday", a: "x" }], question: "and tomorrow" }));
  assert.equal(f.started.length, 1);
  assert.doesNotMatch(JSON.stringify(f.started[0]!.said[2]), /took back/);
});

test("of three questions right after each other, the last one is answered", async () => {
  const f = stoppable(), chats = new Chats({ start: f.start }), url = await serve(chats);
  const [one, two, three] = await Promise.all(["the…", "the weather…", "the weather in Rome"].map(async (question, i) => {
    await new Promise((r) => setTimeout(r, i * 20));
    return post(url, ask({ question }));
  }));
  // Nothing more comes for the others, and the phone isn't told that something failed.
  for (const r of [one!, two!]) assert.ok(!r.events.some((e) => ["done", "failed"].includes(e.type)));
  assert.equal(text(three!.events), "Answer 3");
  assert.equal(f.started.length, 1);
  chats.close();
});

test("a question that may still go on holds its web search until it counts", async () => {
  /** Stands in for a Claude Code that searches first, if the hook lets it. */
  const searched: string[] = [], waiting: string[] = [];
  const start: any = (prompt: AsyncIterable<any>, options: any) => {
    async function* run() {
      for await (const m of prompt) {
        const q = m.message.content.find((p: any) => /rome|oslo/i.test(p.text)).text;
        yield { type: "system", subtype: "init" };
        waiting.push(q);
        const r = await options.hooks.PreToolUse[0].hooks[0]({}, undefined, {});
        if (r.hookSpecificOutput?.permissionDecision === "deny") { yield { type: "result", subtype: "error_during_execution", is_error: true }; continue; }
        searched.push(q);
        yield* reply("Sunny").slice(1);
      }
    }
    return Object.assign(run(), { close() {}, async interrupt() {} });
  };
  const chats = new Chats({ start }), url = await serve(chats);
  const counts = (early: string) => fetch(`${url}/counts`, { method: "POST", headers, body: JSON.stringify({ early }) });
  // One that's taken back is never searched for.
  await hangUp(url, ask({ question: "weather in Rome", early: "a" }), () => waiting.length);
  const later = post(url, ask({ question: "weather in Oslo", early: "b" }));
  while (waiting.length < 2) await new Promise((r) => setTimeout(r, 5));
  await new Promise((r) => setTimeout(r, 50));
  assert.deepEqual(searched, []);
  assert.equal((await counts("nobody")).status, 200);
  assert.equal((await counts("")).status, 400);
  await new Promise((r) => setTimeout(r, 50));
  assert.deepEqual(searched, []);
  await counts("b");
  assert.equal(text((await later).events), "Sunny");
  assert.deepEqual(searched, ["weather in Oslo"]);
  // The phone sends both at almost the same time, so this may get here first.
  await counts("c");
  assert.equal(text((await post(url, ask({ question: "Oslo or Rome", early: "c", history: [{ q: "weather in Oslo", a: "Sunny" }] }))).events), "Sunny");
  // One that counts from the start doesn't wait, and neither does one from an older app.
  assert.equal(text((await post(url, ask({ question: "Rome again", history: [{ q: "weather in Oslo", a: "Sunny" }] }))).events), "Sunny");
  chats.close();
});

test("one that doesn't stop is replaced", async () => {
  const f = stoppable(60_000), chats = new Chats({ start: f.start }), url = await serve(chats);
  await hangUp(url, ask({ question: "the weather…" }), () => f.started[0]?.said.length ?? 0);
  const r = await post(url, ask({ question: "the weather in Rome" }));
  assert.equal(text(r.events), "Answer 1");
  assert.equal(f.started.length, 2);
  assert.ok(f.started[0]!.closed);
  chats.close();
});

test("it can only answer and search, on the plan and not a key", async () => {
  const on = chatOptions({ system: "s", web: true }, "sonnet", "/tmp"), off = chatOptions({ system: "s", web: false }, "sonnet", "/tmp");
  assert.deepEqual(on.tools, ["WebSearch"]);
  assert.deepEqual(off.tools, []);
  assert.deepEqual(on.settingSources, []);
  assert.equal(on.persistSession, false);
  assert.equal(on.permissionMode, "dontAsk");
  const env = planEnv({ PATH: "/bin", ANTHROPIC_API_KEY: "x", ANTHROPIC_AUTH_TOKEN: "y" });
  assert.equal(env.PATH, "/bin");
  assert.ok(!("CLAUDE_CODE_USE_BEDROCK" in planEnv({ CLAUDE_CODE_USE_BEDROCK: "1" })));
  assert.ok(!("ANTHROPIC_API_KEY" in env) && !("ANTHROPIC_AUTH_TOKEN" in env));
});

test("getting ready early saves the start, and what was said before still gets told", async () => {
  const f = fake();
  const chats = new Chats({ start: f.start });
  const url = await serve(chats);
  const history = [{ q: "first", a: "one" }];
  const warm = () => fetch(`${url}/warm`, { method: "POST", headers, body: JSON.stringify({ chat: "c1", system: "Be brief.", web: true, history }) });
  assert.equal((await warm()).status, 200);
  await warm();
  assert.equal(f.started.length, 1, "asking twice starts one");
  const r = await post(url, ask({ history }));
  assert.equal(text(r.events), "Answer 1");
  assert.equal(f.started.length, 1, "the one that was waiting answers");
  assert.match(JSON.stringify(f.started[0]!.said[0]), /Wearer: first/);
  // From then on it knows, so it isn't told again.
  await post(url, ask({ question: "and hard boiled", history: [...history, { q: "how long do I boil an egg", a: "Answer 1" }] }));
  assert.equal(f.started.length, 1);
  assert.doesNotMatch(JSON.stringify(f.started[0]!.said[1]), /Wearer: first/);
  chats.close();
});

test("an answer in a set shape comes as JSON, in one piece", async () => {
  const schema = { type: "object", properties: { title: { type: "string" } } };
  const f = fake(() => [
    { type: "system", subtype: "init" },
    { type: "assistant", parent_tool_use_id: null, message: { id: "a", content: [{ type: "text", text: "Here it is." }] } },
    { type: "result", subtype: "success", is_error: false, stop_reason: "end_turn", structured_output: { title: "Launch" } },
  ]);
  const r = await post(await serve(new Chats({ start: f.start })), ask({ once: true, schema, careful: true, photos: ["AAAA", "BBBB"] }));
  assert.deepEqual(JSON.parse(text(r.events)), { title: "Launch" });
  assert.deepEqual([f.started[0]!.options.outputFormat, f.started[0]!.options.effort], [{ type: "json_schema", schema }, "medium"]);
  assert.equal(f.started[0]!.said[0].filter((p: any) => p.type === "image").length, 2);
  assert.equal((await post(await serve(), ask({ photos: ["not base64!"] }))).status, 400);
});
