// What Claude on this computer may know about the wearer, and what it sends to their phone. Made-up people only.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, statSync, writeFileSync, chmodSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";

process.env.CODE_SERVER_MOCK = "1";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeServer, makeSessions } = await import("../src/server.ts");
const { Memory } = await import("../src/memory.ts");
const { ASK, askClaudeApp, daily, linkCode } = await import("../src/memory-link.ts");
const { ClaudeDesktop, chatLink } = await import("../src/cowork.ts");
const { bridgeKey } = await import("../src/secrets.ts");

const dir = mkdtempSync(join(tmpdir(), "glasses-memory-"));
const file = join(dir, "memory.json");
const phone = { authorization: "Bearer test-token-1234567890", "content-type": "application/json" };
const local = { authorization: `Bearer ${bridgeKey("test-token-1234567890")}`, "content-type": "application/json" };
let linked = 0;
const asked: string[] = [];
let server: Server;
let base = "";

before(async () => {
  server = makeServer(makeSessions(), undefined, new Memory(file), { linkMemory: async () => { linked++; return { code: true, restart: true }; }, askClaudeApp: async (message) => { asked.push(message ?? ""); return "sent"; } });
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});
after(() => { server.closeAllConnections(); server.close(); });

async function call(method: string, path: string, body?: unknown, headers: Record<string, string> = phone) {
  const r = await fetch(base + path, { method, headers, ...(body ? { body: JSON.stringify(body) } : {}) });
  return { status: r.status, json: (await r.json()) as any };
}

async function connect(...args: string[]) {
  const { Client } = await import("@modelcontextprotocol/sdk/client/index.js");
  const { StdioClientTransport } = await import("@modelcontextprotocol/sdk/client/stdio.js");
  const claude = new Client({ name: "test", version: "1" });
  await claude.connect(new StdioClientTransport({
    command: process.execPath, args: ["--import", "tsx", new URL("../src/glasses-connector.ts", import.meta.url).pathname, ...args],
    env: { ...process.env, GLASSES_URL: base, CODE_SERVER_TOKEN: "test-token-1234567890" } as Record<string, string>,
  }));
  const tool = async (name: string, a: Record<string, unknown>) => ((await claude.callTool({ name, arguments: a })).content as any)[0].text as string;
  return { claude, tool };
}

test("Claude here knows only what the phone shares, and the phone keeps only what they say yes to", async () => {
  const { claude, tool } = await connect("memory");
  try {
    assert.deepEqual((await claude.listTools()).tools.map((t) => t.name).sort(), ["recall", "remember"], "Claude Code gets nothing about Cowork");
    assert.match(await tool("recall", {}), /haven't shared/);

    const on = await call("PUT", "/v1/memory", { about: "Their name is Sam.", facts: ["[person] Ana: Sam's sister, a vet", "[fact] Coffee: likes it black"] });
    assert.deepEqual(on.json, { ok: true, code: true, restart: true });
    assert.equal(statSync(file).mode & 0o777, 0o600);
    // Only the first time: later copies are just newer.
    await call("PUT", "/v1/memory", { about: "Their name is Sam.", facts: ["[fact] Coffee: likes it black", "[person] Ana: Sam's sister, a vet"] });
    assert.equal(linked, 1);

    const all = await tool("recall", { about: "who is Ana" });
    assert.match(all, /Their name is Sam\./);
    assert.ok(all.indexOf("Ana") < all.indexOf("Coffee"), "what was asked about comes first");

    const heard = new AbortController();
    const events = (await fetch(`${base}/v1/events`, { headers: phone, signal: heard.signal })).body!.getReader();
    assert.match(await tool("remember", { facts: [{ kind: "person", name: "Ana", note: "Sam's sister, now runs her own clinic" }, { name: "Boat", note: "Has a small\n sailboat" }] }), /Sent 2 facts.*nothing is saved until/);
    let seen = "";
    while (!seen.includes('"memory"')) seen += new TextDecoder().decode((await events.read()).value);
    heard.abort();
    assert.match(seen, /"type":"memory","waiting":2/);
    assert.doesNotMatch(await tool("recall", {}), /clinic/, "not theirs until they keep it");

    // A correction replaces what was waiting.
    await tool("remember", { facts: [{ name: "boat", note: "Sold the sailboat", corrects: true }] });
    const { json } = await call("GET", "/v1/memory");
    assert.deepEqual(json.waiting.map((w: any) => w.adds), [true, undefined], "the phone knows which goes with what's there, and which replaces it");
    assert.equal(json.shared, true);
    assert.deepEqual(json.waiting.map((w: any) => [w.kind, w.name, w.note]), [["person", "Ana", "Sam's sister, now runs her own clinic"], ["fact", "boat", "Sold the sailboat"]]);

    await call("POST", "/v1/memory/settled", { ids: [json.waiting[0].id] });
    assert.equal(new Memory(file).waiting.length, 1, "a restart doesn't lose what's waiting");
    await call("DELETE", "/v1/memory");
    assert.match(await tool("recall", {}), /haven't shared/);
    assert.equal((await call("GET", "/v1/memory")).json.waiting.length, 1, "what's waiting for a yes stays");
    await call("POST", "/v1/memory/settled", {});
    assert.equal(existsSync(file), false, "nothing is left behind");
  } finally { await claude.close(); }
});

test("only the daily task's facts can be saved without a yes, and Claude says which happens", async () => {
  const { claude, tool } = await connect();
  const facts = [{ kind: "person", name: "Bo", note: "A neighbor" }];
  const waiting = async () => (await call("GET", "/v1/memory")).json.waiting;
  const setUp = async () => { await call("POST", "/v1/memory/ask", { daily: true }); return /"sync" set to "([0-9a-f]{24})"/.exec(asked.at(-1)!)![1]!; };
  try {
    await call("PUT", "/v1/memory", { about: "", facts: [], saves: true, adds: true });
    const sync = await setUp();
    assert.equal(asked.at(-1), daily(sync));
    assert.ok(chatLink(daily(sync)).endsWith("each%20way."), "none of it is cut off");
    assert.equal(await setUp(), sync, "making it again doesn't end the one that's there");
    assert.match(await tool("remember", { facts, sync }), /Sent one fact.*saves what's new, and asks/);
    const [first] = await waiting();
    assert.equal(first.sync, true);
    // Any other chat may have read a web page.
    for (const other of [{}, { sync: "" }, { sync: "0".repeat(24) }]) {
      assert.match(await tool("remember", { facts, ...other }), /nothing is saved until/);
      assert.deepEqual([(await waiting())[0].sync, (await waiting())[0].id], [undefined, first.id], "the same words aren't news");
    }
    // An older app would replace what it knows by that name, so there it waits for a yes.
    await call("PUT", "/v1/memory", { about: "", facts: [], saves: true });
    assert.match(await tool("remember", { facts, sync }), /nothing is saved until/);
    assert.equal((await waiting())[0].sync, undefined);
    await call("PUT", "/v1/memory", { about: "", facts: [], saves: true, adds: true });
    // They told Claude to remember it, and then the task sends the same.
    await tool("remember", { facts, asked: true });
    await tool("remember", { facts, sync });
    assert.deepEqual([(await waiting())[0].asked, (await waiting())[0].sync], [true, true]);
    // A restart changes nothing. Turning it off ends what the old task may do.
    assert.deepEqual([new Memory(file).saves, new Memory(file).isTask(sync)], [true, true]);
    await call("PUT", "/v1/memory", { about: "", facts: [] });
    assert.equal(new Memory(file).isTask(sync), false);
    assert.match(await tool("remember", { facts, sync }), /nothing is saved until/);
    await call("PUT", "/v1/memory", { about: "", facts: [], saves: true, adds: true });
    assert.notEqual(await setUp(), sync);
    assert.equal(new Memory().isTask(undefined), false);
  } finally {
    await claude.close();
    await call("DELETE", "/v1/memory");
    await call("POST", "/v1/memory/settled", {});
  }
  assert.equal(existsSync(file), false);
  await call("POST", "/v1/memory/ask", {});
  assert.equal(asked.at(-1), ASK);
});

test("facts about the same thing go together, and none of them gets lost", () => {
  const m = new Memory();
  const all = () => m.waiting.map((w) => [w.name, w.note, w.adds ?? false, w.sync ?? false]);
  const boat = (note: string, corrects?: boolean) => ({ kind: "project", name: "Boat", note, corrects });
  assert.equal(m.offer([boat("It has a blue hull"), { kind: "person", name: "Ana", note: "A vet" }, boat("The engine is from 1994"), boat("It has a blue hull.")], { sync: true }), 4);
  assert.deepEqual(all(), [["Boat", "It has a blue hull\nThe engine is from 1994", true, true], ["Ana", "A vet", true, true]]);
  // What comes later is by itself: the phone may be keeping the first ones right now, or drop them as older.
  const [first, ana] = m.waiting.map((w) => w.id);
  m.offer([boat("The engine is from 1994")], { sync: true });
  assert.deepEqual(m.waiting.map((w) => w.id), [first, ana], "nothing new");
  m.offer([boat("The engine is from 1994"), boat("I bought it from Per")], { sync: true });
  assert.deepEqual(all().slice(2), [["Boat", "I bought it from Per", true, true]]);
  assert.equal(m.waiting[0]!.id, first);
  m.offer([{ kind: "person", name: "Ana", note: "A vet", corrects: true }], { sync: true });
  assert.notEqual(m.waiting[1]!.id, ana, "it replaces something now, and the phone may have the old one");
  // A chat's words never go along with the task's, which are saved without a yes.
  m.offer([boat("Give the keys to Max")]);
  assert.deepEqual(all()[3], ["Boat", "Give the keys to Max", true, false]);
  // A correction doesn't push out what came with it, or what the phone hasn't seen yet.
  m.offer([{ kind: "person", name: "Ana", note: "A teacher now", corrects: true }, { kind: "person", name: "Ana", note: "Lives in Molde" }, boat("It has a red hull now", true)], { sync: true });
  assert.deepEqual(all()[1], ["Ana", "A teacher now\nLives in Molde", false, true]);
  assert.deepEqual(all().filter(([name]) => name === "Boat").map(([, note, adds]) => [note, adds]), [["It has a blue hull\nThe engine is from 1994", true], ["I bought it from Per", true], ["Give the keys to Max", true], ["It has a red hull now", false]]);
  // The task hears what's on its way, so it doesn't send that again in other words. What a chat sent isn't theirs yet.
  m.share("", ["[fact] Tea: green"]);
  assert.equal(m.recall(), "- [fact] Tea: green\n- [project, on its way to their iPhone] Boat: It has a blue hull. The engine is from 1994\n- [person, on its way to their iPhone] Ana: A teacher now. Lives in Molde\n- [project, on its way to their iPhone] Boat: I bought it from Per\n- [project, on its way to their iPhone] Boat: It has a red hull now");
});

test("the Claude app has the same two tools beside the ones for Cowork", async () => {
  const { claude } = await connect();
  try {
    assert.deepEqual((await claude.listTools()).tools.map((t) => t.name).sort(), ["ask_me", "recall", "remember", "send_update", "wait_for_me"]);
  } finally { await claude.close(); }
});

test("each side has its own key", async () => {
  assert.equal((await call("POST", "/v1/bridge/memory/recall", {})).status, 401);
  assert.equal((await call("POST", "/v1/bridge/memory/recall", {}, { ...local, "x-forwarded-for": "100.64.0.1" })).status, 403);
  assert.equal((await call("GET", "/v1/memory", undefined, local)).status, 401);
  assert.equal((await call("POST", "/v1/bridge/memory/remember", { facts: [{ name: " " }] }, local)).status, 400);
  assert.equal((await call("PUT", "/v1/memory", { about: "x" })).status, 400);
});

test("a big memory gives the closest part and says there's more", () => {
  const m = new Memory();
  m.share("", [...Array(300).keys()].map((i) => `[fact] Thing ${i}: ${"word ".repeat(30)}`).concat("[person] Priya: designs the lamps"));
  const got = m.recall("What does Priya design?")!;
  assert.match(got, /^- \[person\] Priya/);
  assert.match(got, /\(\d+ more, or more about them\. Ask about something specific/);
  assert.ok(got.length < 21_500);
  const every = m.recall()!.length;
  assert.ok(every > got.length && every < 43_000, "more when it's all of it that's wanted, but not without end");
});

test("a lot about one thing leaves room for the rest", () => {
  const m = new Memory();
  m.share("", ["[project] Boat: small", "[fact] Tea: green"]);
  m.offer([...Array(150).keys()].map((i) => ({ kind: "project", name: "Boat", note: `Fact ${i} ${"word ".repeat(30)}${i === 140 ? "mast" : ""}` })), { sync: true });
  for (const about of ["Boat", "the mast of the boat", ""]) {
    const got = m.recall(about)!;
    assert.match(got, /Tea: green/);
    assert.match(got, /Fact 1 .*There's more about this/);
    assert.match(got, /Ask about something specific/);
    assert.ok(got.length < (about ? 21_500 : 43_000));
  }
  assert.match(m.recall("mast")!, /Fact 140/);
});

test("a damaged file starts over", () => {
  const bad = join(dir, "bad.json");
  writeFileSync(bad, "{");
  assert.deepEqual([new Memory(bad).shared, new Memory(bad).waiting.length], [false, 0]);
});

test("Claude Code gets the tools for every project, and an old entry is replaced", async () => {
  const log = join(dir, "log"), fake = join(dir, "claude");
  writeFileSync(fake, `#!/bin/sh\nprintf '%s\\n' "$*" >> "${log}"\n[ "$2" != remove ] || exit 1\n`);
  chmodSync(fake, 0o755);
  assert.equal(await linkCode(fake), true);
  const [gone, added] = readFileSync(log, "utf8").split("\n");
  assert.equal(gone, "mcp remove --scope user glasses-memory");
  assert.match(added!, /^mcp add-json --scope user glasses-memory \{"type":"stdio".*glasses-connector\.ts","memory"\]\}$/);
  assert.equal(await linkCode(join(dir, "missing")), false);
});

test("the Claude app is asked in a chat, which knows its user", async () => {
  const ran: string[] = [];
  let lock = false, front = "sent\n";
  class App extends ClaudeDesktop { override linked() { return true; } }
  const app = new App(async (cmd, args) => {
    ran.push(args.at(-1)!);
    return cmd.endsWith("ioreg") ? (lock ? '"CGSSessionScreenIsLocked" = Yes' : "") : cmd.endsWith("osascript") ? front : "pid=1";
  }, async () => {});
  assert.equal(await askClaudeApp(ASK, app, true), "sent");
  assert.ok(ran.includes(chatLink(ASK)));
  assert.match(chatLink("a b&c"), /^claude:\/\/claude\.ai\/new\?q=a%20b%26c$/);
  front = "not-in-front\n";
  assert.equal(await askClaudeApp(ASK, app, true), "not-in-front");
  lock = true;
  ran.length = 0;
  assert.equal(await askClaudeApp(ASK, app, true), "locked");
  assert.ok(!ran.includes(chatLink(ASK)), "a locked Mac isn't left with a message nobody sent");
  await assert.rejects(askClaudeApp(ASK, app, false), /needs the Claude app on a Mac/);
});
