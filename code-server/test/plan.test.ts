import { test, after } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AddressInfo } from "node:net";
import type { Server } from "node:http";

process.env.CODE_SERVER_MOCK = "1";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeServer, makeSessions } = await import("../src/server.ts");
const { planOptions, ProjectPlanner, refused, UNREAD } = await import("../src/plan.ts");

const root = mkdtempSync(join(tmpdir(), "plan-"));
const book = join(root, "PhotoBook");
mkdirSync(join(book, "src"), { recursive: true });
mkdirSync(join(root, "Other"));
writeFileSync(join(root, "Other", "notes.txt"), "not yours");
writeFileSync(join(book, "src", "dates.ts"), "export {}");
symlinkSync(join(root, "Other"), join(book, "link"));

const headers = { authorization: "Bearer test-token-1234567890", "content-type": "application/json" };
const servers: Server[] = [];
async function serve(planner?: any) {
  const s = makeServer(makeSessions({ roots: [root] }), undefined, undefined, undefined, planner);
  servers.push(s);
  await new Promise<void>((r) => s.listen(0, "127.0.0.1", r));
  return `http://127.0.0.1:${(s.address() as AddressInfo).port}/v1/plan`;
}
after(() => servers.forEach((s) => { s.closeAllConnections(); s.close(); }));

const schema = { type: "object", properties: { steps: { type: "array", items: { type: "string" } } } };
const ask = (more = {}) => ({ system: "Write a plan.", question: "<task>fix the dates</task>", project: "photo book", schema, ...more });
async function post(url: string, b: unknown, h: Record<string, string> = headers) {
  const r = await fetch(url, { method: "POST", headers: h, body: JSON.stringify(b) });
  const t = await r.text();
  return { status: r.status, text: t, events: t.split("\n\n").filter((f) => f.startsWith("data: ")).map((f) => JSON.parse(f.slice(6))) };
}

test("a plan needs the pairing token, a task and a project that's there", async () => {
  const url = await serve();
  assert.equal((await post(url, ask(), { "content-type": "application/json" })).status, 401);
  assert.equal((await post(url, ask({ question: " " }))).status, 400);
  assert.equal((await post(url, ask({ schema: "x" }))).status, 400);
  assert.equal((await post(url, ask({ project: undefined }))).status, 400);
  assert.equal((await post(url, ask({ project: "zebra crossing" }))).status, 404);
});

test("shows what it reads, then gives the plan in one piece, and starts no session", async () => {
  const url = await serve();
  const before = await (await fetch(url.replace("/plan", "/sessions"), { headers })).json() as any;
  const r = await post(url, ask());
  assert.equal(r.status, 200);
  assert.equal(r.events.find((e) => e.type === "step").now, "Reading dates.ts");
  const texts = r.events.filter((e) => e.type === "text");
  assert.equal(texts.length, 1);
  assert.equal(JSON.parse(texts[0].text).steps.length, 3);
  assert.match(JSON.parse(texts[0].text).note, /PhotoBook/);
  assert.equal(r.events.at(-1).type, "done");
  const now = await (await fetch(url.replace("/plan", "/sessions"), { headers })).json() as any;
  assert.equal(now.data.length, before.data.length);
});

test("it can only read, only in the project, and never keys", () => {
  const ok = (tool: string, input: Record<string, unknown>) => assert.equal(refused(tool, input, book), undefined, JSON.stringify(input));
  const no = (tool: string, input: Record<string, unknown>) => assert.ok(refused(tool, input, book), JSON.stringify(input));
  ok("Read", { file_path: join(book, "src/dates.ts") });
  ok("Read", { file_path: "src/dates.ts" });
  ok("Read", { file_path: join(book, "src/not-there-yet.ts") });
  ok("Read", { file_path: join(book, ".env.example") });
  ok("Glob", { pattern: "**/*.ts" });
  ok("Grep", { pattern: "../up", path: book, glob: "*.{ts,tsx}" });
  no("Bash", { command: "ls" });
  no("Write", { file_path: join(book, "a.txt"), content: "" });
  no("Edit", { file_path: join(book, "src/dates.ts") });
  no("WebFetch", { url: "https://example.com" });
  no("Read", { file_path: join(root, "Other/notes.txt") });
  no("Read", { file_path: "../Other/notes.txt" });
  no("Read", { file_path: `${book}-old/a.txt` });
  no("Read", { file_path: "~/.ssh/config" });
  // Out through a link that's in the project.
  no("Read", { file_path: join(book, "link/notes.txt") });
  no("Read", { file_path: join(book, "link/new.txt") });
  no("Glob", { pattern: "../**/*.txt" });
  no("Glob", { pattern: "/etc/*" });
  no("Glob", { pattern: "*", path: root });
  no("Grep", { pattern: "x", path: "/" });
  no("Grep", { pattern: "x", glob: "{../*,*.ts}" });
  for (const f of [".env", ".env.local", "server.pem", "id_ed25519", "config/secrets.yml", "google-credentials.json"]) no("Read", { file_path: join(book, f) });
  no("Grep", { pattern: "KEY", glob: ".env" });
});

// A search through the whole project names no file, so Claude Code itself has to leave these out.
test("a search through everything leaves out the same files", () => {
  const left = UNREAD.map((r) => new RegExp(`^${r.slice("Read(**/".length, -1).replaceAll(".", "\\.").replaceAll("*", ".*")}$`));
  for (const f of [".env", ".env.local", "prod.env", ".npmrc", ".netrc", ".pypirc", "secrets.yml", "Secrets.plist", "google-credentials.json", "CREDENTIALS.JSON", "server.pem", "a.pfx", "b.keystore", "id_ecdsa", "AuthKey_1.p8", "prod.tfvars"]) {
    assert.ok(refused("Read", { file_path: join(book, f) }, book), f);
    assert.ok(left.some((r) => r.test(f)), f);
  }
  for (const f of ["dates.ts", "secretary.ts", "app.yml", "keys.ts", "environment.md"]) {
    assert.equal(refused("Read", { file_path: join(book, f) }, book), undefined, f);
    assert.ok(!left.some((r) => r.test(f)), f);
  }
  // A folder of keys is shut. One with code about them isn't.
  for (const f of [".aws/credentials", ".ssh/config", "deploy/.AWS/credentials"]) assert.ok(refused("Read", { file_path: join(book, f) }, book), f);
  assert.ok(refused("Glob", { pattern: ".ssh/*" }, book));
  assert.ok(refused("Grep", { pattern: "x", path: join(book, ".aws") }, book));
  assert.equal(refused("Read", { file_path: join(book, "src/credentials/store.ts") }, book), undefined);
  assert.ok(!UNREAD.some((r) => /\/(\[..\])+\)$/.test(r)), "a bare word would shut a folder of that name too");
  assert.deepEqual(planOptions({ system: "S", question: "q", schema }, "sonnet", book).disallowedTools, UNREAD);
});

test("starts Claude Code on the plan, with nothing but reading", async () => {
  process.env.ANTHROPIC_API_KEY = "sk-ant-not-this";
  const o = planOptions({ system: "S", question: "q", schema }, "sonnet", book);
  delete process.env.ANTHROPIC_API_KEY;
  assert.deepEqual(o.tools, ["Read", "Glob", "Grep"]);
  assert.equal(o.permissionMode, "dontAsk");
  assert.equal(o.allowedTools, undefined);
  assert.deepEqual(o.settingSources, []);
  assert.equal(o.strictMcpConfig, true);
  assert.equal(o.persistSession, false);
  assert.equal(o.env?.ANTHROPIC_API_KEY, undefined);
  const hook = o.hooks!.PreToolUse![0]!.hooks[0]!;
  const asked = (tool_name: string, tool_input: unknown) => hook({ hook_event_name: "PreToolUse", tool_name, tool_input } as any, "t", { signal: new AbortController().signal }) as Promise<any>;
  assert.equal((await asked("Read", { file_path: "/etc/passwd" })).hookSpecificOutput.permissionDecision, "deny");
  assert.deepEqual(await asked("Read", { file_path: join(book, "src/dates.ts") }), {});
});

/** Stands in for Claude Code. */
function fake(messages: any[], hang = false) {
  const seen: { options?: any; said?: any; closed: boolean } = { closed: false };
  const start: any = (prompt: AsyncIterable<any>, options: any) => {
    seen.options = options;
    let stop = () => {};
    const over = new Promise<void>((r) => { stop = r; });
    async function* run() {
      for await (const m of prompt) { seen.said = m.message.content; break; }
      for (const m of messages) yield m;
      if (hang) await over;
    }
    return Object.assign(run(), { close() { seen.closed = true; stop(); } });
  };
  return { seen, start };
}
const result = (more = {}) => ({ type: "result", subtype: "success", is_error: false, stop_reason: "end_turn", ...more });
const says = (content: any[], more = {}) => ({ type: "assistant", parent_tool_use_id: null, message: { id: "m1", content }, ...more });

test("the task can't open files or run commands by the way it's worded, and only the plan is passed on", async () => {
  const f = fake([
    { type: "system", subtype: "init", apiKeySource: "none" },
    says([{ type: "text", text: "Let me look." }, { type: "tool_use", id: "t1", name: "Read", input: { file_path: join(book, "src/dates.ts") } }]),
    // Handing in the plan isn't a step of the work.
    says([{ type: "tool_use", id: "t2", name: "StructuredOutput", input: { steps: ["Fix it"] } }]),
    result({ structured_output: { steps: ["Fix it"] } }),
  ]);
  const r = await post(await serve(new ProjectPlanner({ start: f.start })), ask({ question: "/clear @src/dates.ts" }));
  assert.equal(f.seen.options.cwd, book);
  assert.equal(f.seen.said[0].text, "/clear @src/dates.ts");
  assert.match(f.seen.said.at(-1).text, /^\(Look at the project/);
  assert.equal(r.events.filter((e) => e.type === "text").map((e) => e.text).join(""), '{"steps":["Fix it"]}');
  assert.equal(r.events.filter((e) => e.type === "step").length, 1);
  assert.equal(f.seen.closed, true);
});

test("says why there's no plan", async () => {
  const last = async (messages: any[], opts = {}, hang = false) => {
    const f = fake(messages, hang);
    const r = await post(await serve(new ProjectPlanner({ start: f.start, ...opts })), ask());
    assert.equal(f.seen.closed, true);
    return r.events.at(-1);
  };
  assert.match((await last([says([], { error: "rate_limit" })])).message, /plan's limit/);
  assert.match((await last([{ type: "system", subtype: "init", apiKeySource: "ANTHROPIC_API_KEY" }])).message, /API account/);
  assert.equal((await last([result({ subtype: "error_max_turns" })])).type, "failed");
  assert.equal((await last([])).type, "failed");
  assert.match((await last([], { timeoutMs: 60 }, true)).message, /too long/);
});
