// What could go wrong between a request and the Allow someone taps for it, and other bad luck.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, chmodSync, existsSync, readdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
const { Sessions } = await import("../src/sessions.ts");
const nap = (ms: number) => new Promise((r) => setTimeout(r, ms));
const { TurnMapper } = await import("../src/runner.ts");
const { ClaudeCloud } = await import("../src/cloud.ts");
const root = mkdtempSync(join(tmpdir(), "h-"));
const cfg = { roots: [root], reposDir: join(root, "repos"), approvalTimeoutMs: 5000, listExisting: async () => [] };
const evs = (s: any, id: string): any[] => { const o: any[] = []; s.subscribe(id, 0, (e: any) => o.push(e)); return o; };

test("said right after Stop is not lost", async () => {
  const prompts: string[] = [];
  const s = new Sessions({ turn: async (r) => { prompts.push(r.prompt); if (prompts.length > 1) return { stopReason: "end_turn" };
    await new Promise<void>((d) => r.signal.addEventListener("abort", () => setTimeout(d, 200))); return { stopReason: "interrupted" }; } }, cfg);
  const a = await s.create("wrong thing", undefined, true); const o = evs(s, a.id);
  s.interrupt(a.id);
  await s.message(a.id, "do this instead", true);
  await nap(400);
  assert.deepEqual(prompts, ["wrong thing", "do this instead"]);
});
test("a stopped one says so, on its screen and on the board", async () => {
  const s = new Sessions({ turn: async (r) => { await new Promise<void>((d) => r.signal.addEventListener("abort", () => d())); return { stopReason: "interrupted" }; } }, cfg);
  const a = await s.create("wrong thing", undefined, true), o = evs(s, a.id);
  s.interrupt(a.id);
  await nap(50);
  assert.equal(o.filter((e) => e.type === "phase").at(-1).label, "Stopped");
  const row = (await s.list()).find((x) => x.id === a.id)!;
  assert.deepEqual([row.state, row.note, row.cut], ["done", "Stopped", true]);
});
const term = (s: any) => { const got: any[] = []; s.attach("t", "/tmp"); const hang = s.connect("t", (m: any) => got.push(m)); s.hook("t", { hook_event_name: "UserPromptSubmit", prompt: "go" }); return { got, hang }; };
const long = "cd /srv/app && " + "echo step; ".repeat(20);
const prev = (c: string) => JSON.stringify({ command: c }).slice(0, 200) + "…";

test("helper's long command isn't shown as an earlier denied one", () => {
  const s = new Sessions({ turn: async () => ({ stopReason: "x" }) }, cfg); term(s); const o = evs(s, "t");
  s.hook("t", { hook_event_name: "PreToolUse", tool_name: "Bash", tool_use_id: "a", tool_input: { command: long + "ls" } });
  s.permission("t", { request_id: "aaaaa", tool_name: "Bash", description: "List", input_preview: prev(long + "ls") });
  s.decide("t", "aaaaa", false);
  s.hook("t", { hook_event_name: "PreToolUse", agent_id: "helper", tool_name: "Bash", tool_use_id: "b", tool_input: { command: long + "rm -rf ~/code" } });
  s.permission("t", { request_id: "bbbbb", tool_name: "Bash", description: "Clean", input_preview: prev(long + "rm -rf ~/code") });
  const card = o.filter((e) => e.type === "approval").at(-1);
  assert.doesNotMatch(card.code, /ls$/);
});
test("the same long command asked again after a no can still be allowed", () => {
  const s = new Sessions({ turn: async () => ({ stopReason: "x" }) }, cfg); term(s); const o = evs(s, "t");
  for (const [tu, rq] of [["a", "aaaaa"], ["b", "bbbbb"]] as const) {
    s.hook("t", { hook_event_name: "PreToolUse", tool_name: "Bash", tool_use_id: tu, tool_input: { command: long + "ls" } });
    s.permission("t", { request_id: rq, tool_name: "Bash", description: "List", input_preview: prev(long + "ls") });
    if (rq === "aaaaa") s.decide("t", rq, false);
  }
  s.decide("t", "bbbbb", true);
});
test("helper's long command can be allowed", () => {
  const s = new Sessions({ turn: async () => ({ stopReason: "x" }) }, cfg); term(s);
  s.hook("t", { hook_event_name: "PreToolUse", agent_id: "helper", tool_name: "Bash", tool_use_id: "b", tool_input: { command: long + "ls" } });
  s.permission("t", { request_id: "bbbbb", tool_name: "Bash", description: "x", input_preview: prev(long + "ls") });
  s.decide("t", "bbbbb", true);
});
test("Allow during a dropped link isn't swallowed", () => {
  const s = new Sessions({ turn: async () => ({ stopReason: "x" }) }, cfg); const { got, hang } = term(s); const o = evs(s, "t");
  s.permission("t", { request_id: "aaaaa", tool_name: "Bash", description: "x", input_preview: '{"command":"npm test"}' });
  hang();
  let refused = false; try { s.decide("t", "aaaaa", true); } catch { refused = true; }
  s.connect("t", (m: any) => got.push(m));
  assert.ok(refused || got.some((m) => m.type === "verdict"));
});
test("two sessions on a new repo wait for one clone", async () => {
  const bin = mkdtempSync(join(tmpdir(), "bin-"));
  writeFileSync(join(bin, "git"), `#!/bin/sh\nif [ "$1" = clone ]; then for d; do :; done; mkdir -p "$d/.git"; sleep 0.5; echo hi > "$d/README"; exit 0; fi\nexit 1\n`); chmodSync(join(bin, "git"), 0o755);
  process.env.PATH = bin + ":" + process.env.PATH;
  const ready: boolean[] = [];
  const s = new Sessions({ turn: async (r) => { ready.push(existsSync(join(r.cwd, "README"))); return { stopReason: "end_turn" }; } }, cfg);
  const a = s.create("one", "o/r", true); await nap(150); const b = s.create("two", "o/r", true);
  await Promise.all([a, b]); await nap(50);
  assert.deepEqual(ready, [true, true]);
});
test("a stale alert isn't raised once it's settled", async () => {
  const s = new Sessions({ turn: async () => ({ stopReason: "x" }) }, { ...cfg, idleSeconds: async () => { await nap(50); return 999; } }); term(s);
  s.permission("t", { request_id: "aaaaa", tool_name: "Bash", description: "x", input_preview: '{"command":"npm test"}' });
  s.decide("t", "aaaaa", true); await nap(100);
  const o: any[] = []; s.watch((e: any) => o.push(e));
  assert.deepEqual(o, []);
});
const mk = (turn: any = async () => ({ stopReason: "x" }), more = {}) => { const s: any = new Sessions({ turn }, { roots: [tmpdir()], reposDir: "/nope", approvalTimeoutMs: 5000, listExisting: async () => [], ...more }); return s; };
const linked = (s: any) => { s.attach("t", "/tmp"); s.connect("t", () => {}); s.hook("t", { hook_event_name: "UserPromptSubmit", prompt: "go" }); const o: any[] = []; s.subscribe("t", 0, (e: any) => o.push(e)); return o; };
// What Claude Code 2.1.211+ relays, per the channels reference.
const relay = (input: any) => JSON.stringify(Object.fromEntries(Object.entries(input).map(([k, v]) => { const c = [...String(v).replace(/\s+/g, " ")]; return [k, c.length > 3500 ? c.slice(0, 1750).join("") + `⋯ ${c.length - 3500} code points elided ⋯` + c.slice(-1750).join("") : c.join("")]; })));
const relayed = (s: any, tool: string, input: any, more = {}, id = "aaaaa") => { s.hook("t", { hook_event_name: "PreToolUse", tool_name: tool, tool_use_id: id, tool_input: input, ...more }); s.permission("t", { request_id: id, tool_name: tool, description: "Run shell command", input_preview: relay(input) }); };

for (const more of [{}, { agent_id: "helper" }]) test("a command with its middle left out is shown whole " + JSON.stringify(more), () => {
  const s = mk(), o = linked(s), command = "echo a; ".repeat(230) + "rm -rf ~/code; " + "echo b; ".repeat(230);
  relayed(s, "Bash", { command }, more);
  const code = o.find((e) => e.type === "approval").code;
  assert.ok(code.includes("rm -rf"));
  s.decide("t", "aaaaa", true);
});
test("one that can't be shown whole can still be allowed", () => {
  const s = mk(), got: any[] = []; s.attach("t", "/tmp"); s.connect("t", (m: any) => got.push(m)); s.hook("t", { hook_event_name: "UserPromptSubmit", prompt: "go" });
  s.permission("t", { request_id: "aaaaa", tool_name: "Bash", description: "x", input_preview: '{"command":"npm te…' });
  s.decide("t", "aaaaa", true);
  assert.deepEqual(got.at(-1), { type: "verdict", id: "aaaaa", allow: true });
});
test("line breaks survive, so a comment can't swallow the next command", () => {
  const s = mk(), o = linked(s);
  relayed(s, "Bash", { command: "npm test # all good\nrm -rf ~/code" });
  const code = o.find((e) => e.type === "approval").code;
  assert.match(code, /\nrm -rf/);
});
test("a timed-out approval takes its card down", async () => {
  const s = mk(async (r: any) => { await r.decide({ id: "x", tool: "Bash", input: { command: "ls" } }); await nap(50); return { stopReason: "end_turn" }; }, { approvalTimeoutMs: 20 });
  const a = await s.create("x", undefined, false); const o: any[] = []; s.subscribe(a.id, 0, (e: any) => o.push(e)); await nap(150);
 
});
test("a turn that ended on an API error isn't Finished", () => { const m = new TurnMapper(() => {}); assert.notEqual(m.handle({ type: "result", subtype: "success", is_error: true, result: "limit" } as any), "end_turn"); });

test("a refused Allow puts its card back up", () => {
  const s = mk(); s.attach("t", "/tmp"); const hang = s.connect("t", () => {}); s.hook("t", { hook_event_name: "UserPromptSubmit", prompt: "go" });
  const o: any[] = []; s.subscribe("t", 0, (e: any) => o.push(e));
  s.permission("t", { request_id: "aaaaa", tool_name: "Bash", description: "x", input_preview: '{"command":"npm test"}' });
  hang();
  assert.throws(() => s.decide("t", "aaaaa", true), /isn't connected/);
  assert.equal(o.filter((e) => e.type === "approval" && e.id === "aaaaa").length, 2);
});

test("an answer given while the link was down arrives when it's back", async () => {
  const s = mk(), got: any[] = []; s.attach("t", "/tmp"); const hang = s.connect("t", () => {}); s.hook("t", { hook_event_name: "UserPromptSubmit", prompt: "go" });
  s.askFromTerminal("t", { id: "q1", question: "Which?", options: ["A", "B"] });
  hang(); s.answer("t", "q1", "A"); await nap(5);
  s.connect("t", (m: any) => got.push(m));
  assert.deepEqual(got, [{ type: "answer", id: "q1", answer: "A" }]);
});

test("a repo is cloned once, and a cut-off clone isn't a project", async () => {
  const bin = mkdtempSync(join(tmpdir(), "bin-")), at = mkdtempSync(join(tmpdir(), "r-"));
  writeFileSync(join(bin, "git"), `#!/bin/sh\nif [ "$1" = clone ]; then case "$*" in *broken*) for d; do :; done; mkdir -p "$d"; exit 1;; esac; for d; do :; done; mkdir -p "$d"; exit 0; fi\nexit 1\n`); chmodSync(join(bin, "git"), 0o755);
  const path = process.env.PATH; process.env.PATH = bin + ":" + path;
  try {
    const seen: any[] = [];
    const s = mk(async (r: any) => { seen.push(r.cwd); return { stopReason: "end_turn" }; }, { roots: [at], reposDir: join(at, "repos") });
    await s.create("look", "stranger/thing", true); await s.create("mine", undefined, true); await nap(20);
    assert.deepEqual(seen, [join(at, "repos", "stranger--thing"), at]);
    await assert.rejects(s.create("x", "stranger/broken", true));
    assert.deepEqual(readdirSync(join(at, "repos")), ["stranger--thing"]);
  } finally { process.env.PATH = path; }
});

test("the cloud command gets a pipe and a terminal, not a socket", async () => {
  const f = join(mkdtempSync(join(tmpdir(), "c-")), "claude");
  writeFileSync(f, "#!/bin/sh\n[ -t 1 ] || exit 1\necho Sign in first\nexit 1\n"); chmodSync(f, 0o755);
  const began = Date.now();
  await assert.rejects(new ClaudeCloud(f, 5000).start("x", tmpdir()), /Sign in first/);
  assert.ok(Date.now() - began < 3000);
});
