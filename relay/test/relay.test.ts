import { spawn, type ChildProcess } from "node:child_process";
import { after, before, describe, it } from "node:test";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import type { HudEvent } from "../src/hud.ts";
import { startFakeAnthropic, type FakeAnthropic } from "./fake-anthropic.ts";

const relayDir = join(dirname(fileURLToPath(import.meta.url)), "..");

async function startRelay(port: number, env: Record<string, string>): Promise<ChildProcess> {
  const child = spawn(process.execPath, ["--import", "tsx", "src/server.ts"], {
    cwd: relayDir,
    env: { PATH: process.env.PATH ?? "", PORT: String(port), ...env },
    stdio: ["ignore", "pipe", "pipe"],
  });
  let errOut = "";
  child.stderr?.on("data", (d) => (errOut += d));
  if (process.env.DEBUG_RELAY) child.stderr?.on("data", (d) => process.stderr.write(d));
  for (let i = 0; i < 100; i++) {
    try {
      const r = await fetch(`http://127.0.0.1:${port}/api/health`);
      if (r.ok) return child;
    } catch {
      /* not up yet */
    }
    await new Promise((r) => setTimeout(r, 100));
  }
  child.kill();
  throw new Error(`relay did not start: ${errOut}`);
}

/** POST/GET and collect HUD events from an SSE response until `until` matches. */
async function collect(
  url: string,
  init: RequestInit,
  until: (e: HudEvent) => boolean = (e) => e.type === "done",
  onEvent?: (e: HudEvent) => void,
): Promise<HudEvent[]> {
  const controller = new AbortController();
  const res = await fetch(url, { ...init, signal: controller.signal });
  if (res.status !== 200) assert.fail(`HTTP ${res.status}: ${await res.text()}`);
  const events: HudEvent[] = [];
  const decoder = new TextDecoder();
  let buf = "";
  read: for await (const chunk of res.body as unknown as AsyncIterable<Uint8Array>) {
    buf += decoder.decode(chunk, { stream: true });
    let i: number;
    while ((i = buf.indexOf("\n\n")) >= 0) {
      const frame = buf.slice(0, i);
      buf = buf.slice(i + 2);
      const data = frame.split("\n").find((l) => l.startsWith("data: "));
      if (!data) continue;
      const e = JSON.parse(data.slice(6)) as HudEvent;
      events.push(e);
      onEvent?.(e);
      if (until(e)) break read;
    }
  }
  controller.abort();
  return events;
}

const token = "a-long-random-test-token";
const signedIn = { authorization: `Bearer ${token}` };

const text = (events: HudEvent[]) =>
  events.map((e) => (e.type === "text" ? e.delta : "")).join("");

describe("what an approval shows", () => {
  it("is all of it, or says what's missing", async () => {
    const { exactTarget } = await import("../src/agents.ts");
    assert.equal(exactTarget("bash", { command: "npm test", restart: true }), "npm test\n# restart: true");
    assert.equal(exactTarget("edit", { file_path: "a.ts", old_string: "1", new_string: "2\n3" }), "a.ts\n- 1\n+ 2\n+ 3");
    assert.match(exactTarget("bash", { command: "x".repeat(5000) })!, /1000 more characters, not shown$/);
    assert.equal(exactTarget("odd", {}), undefined);
  });
});

describe("a relay with a key", () => {
  it("won't start without a token", async () => {
    const child = spawn(process.execPath, ["--import", "tsx", "src/server.ts"], { cwd: relayDir, env: { ...process.env, ANTHROPIC_API_KEY: "test", PORT: "0", RELAY_TOKEN: "short", CLAUDE_GLASSES_MOCK: "" }, stdio: "ignore" });
    const code = await new Promise((r) => child.on("exit", r));
    assert.equal(code, 1);
  });
});

describe("mock mode", () => {
  const port = 20000 + Math.floor(Math.random() * 20000);
  let relay: ChildProcess;
  const base = `http://127.0.0.1:${port}`;
  before(async () => {
    relay = await startRelay(port, { CLAUDE_GLASSES_MOCK: "1", MOCK_SPEED: "40", RELAY_TOKEN: "s3cret" });
  });
  after(() => relay.kill());

  it("reports mock mode on /api/health", async () => {
    const h = await (await fetch(`${base}/api/health`)).json();
    assert.equal(h.mode, "mock");
    assert.equal(h.authRequired, true);
  });

  it("rejects calls without the relay token", async () => {
    const r = await fetch(`${base}/api/runs`);
    assert.equal(r.status, 401);
  });

  it("streams a chat turn: thinking -> search -> answer -> done", async () => {
    const events = await collect(`${base}/api/chat`, {
      method: "POST",
      headers: { authorization: "Bearer s3cret", "content-type": "application/json" },
      body: JSON.stringify({ conversationId: "t1", text: "Do I need an umbrella today?" }),
    });
    const phases = events.filter((e) => e.type === "phase").map((e) => (e as any).phase);
    assert.deepEqual([...new Set(phases)], ["thinking", "searching", "writing", "done"]);
    assert.ok(events.some((e) => e.type === "thinking"));
    assert.ok(events.some((e) => e.type === "sources"));
    assert.match(text(events), /umbrella/);
    assert.equal(events.at(-1)?.type, "done");
  });

  it("runs an agent with an approval round-trip", async () => {
    const headers = { authorization: "Bearer s3cret", "content-type": "application/json" };
    const created = await (
      await fetch(`${base}/api/runs`, { method: "POST", headers, body: JSON.stringify({ task: "Fix the failing test" }) })
    ).json();
    const id = created.run.id as string;
    const events = await collect(`${base}/api/runs/${id}/events`, { headers }, undefined, (e) => {
      if (e.type === "approval") {
        void fetch(`${base}/api/runs/${id}/decision`, {
          method: "POST",
          headers,
          body: JSON.stringify({ approvalId: e.id, allow: true }),
        });
      }
    });
    const approval = events.find((e) => e.type === "approval");
    assert.ok(approval && approval.type === "approval");
    assert.equal(approval.code, "npm test");
    assert.ok(events.filter((e) => e.type === "step" && e.status === "start").length >= 4);
    assert.match(text(events), /48 pass/);
    const list = await (await fetch(`${base}/api/runs`, { headers })).json();
    assert.equal(list.runs[0].status, "idle");
  });
});

describe("live mode against a fake Claude API", () => {
  const port = 40000 + Math.floor(Math.random() * 20000);
  let relay: ChildProcess;
  let fake: FakeAnthropic;
  const base = `http://127.0.0.1:${port}`;
  before(async () => {
    fake = await startFakeAnthropic();
    relay = await startRelay(port, {
      ANTHROPIC_API_KEY: "sk-ant-test",
      RELAY_TOKEN: token,
      ANTHROPIC_BASE_URL: fake.url,
      CLAUDE_AGENT_ID: "agent_fake",
      CLAUDE_ENVIRONMENT_ID: "env_fake",
    });
  });
  after(async () => {
    relay.kill();
    await fake.close();
  });

  it("maps a Messages API stream (thinking, web search, text) to HUD events", async () => {
    const events = await collect(`${base}/api/chat`, {
      method: "POST",
      headers: { "content-type": "application/json", ...signedIn },
      body: JSON.stringify({ conversationId: "live1", text: "weather?" }),
    });
    assert.equal(text(events), "Sunny, high of 71°F.");
    const start = events.find((e) => e.type === "step" && e.status === "start");
    assert.equal(start && start.type === "step" ? start.detail : undefined, "weather today");
    const sources = events.find((e) => e.type === "sources");
    assert.deepEqual(
      sources && sources.type === "sources" ? sources.items.map((s) => s.domain) : [],
      ["weather.gov", "radar.example.com"],
    );
    const done = events.at(-1);
    assert.equal(done?.type, "done");
    assert.deepEqual(done?.type === "done" ? done.usage : undefined, { inputTokens: 1020, outputTokens: 42 });

    // The request the relay sent: model, adaptive summarized thinking, fallbacks, web search.
    const req = fake.requests.find((r) => r.path === "/v1/messages")!.body;
    assert.equal(req.model, "claude-sonnet-5-6");
    assert.deepEqual(req.thinking, { type: "adaptive", display: "summarized" });
    assert.equal(req.fallbacks, "default");
    assert.equal(req.tools[0].type, "web_search_20260318");
    assert.equal(req.output_config.effort, "low");
  });

  it("keeps conversation history across turns", async () => {
    await collect(`${base}/api/chat`, {
      method: "POST",
      headers: { "content-type": "application/json", ...signedIn },
      body: JSON.stringify({ conversationId: "live1", text: "and tomorrow?" }),
    });
    const reqs = fake.requests.filter((r) => r.path === "/v1/messages");
    const last = reqs.at(-1)!.body;
    assert.equal(last.messages.length, 3);
    assert.equal(last.messages[1].role, "assistant");
    assert.ok(last.messages[1].content.some((b: any) => b.type === "thinking"), "thinking blocks are passed back");
  });

  it("follows a Managed Agents session, surfacing approvals and text", async () => {
    const created = await (
      await fetch(`${base}/api/runs`, {
        method: "POST",
        headers: { "content-type": "application/json", ...signedIn },
        body: JSON.stringify({ task: "run the tests" }),
      })
    ).json();
    const id = created.run.id as string;
    const events = await collect(`${base}/api/runs/${id}/events`, { headers: signedIn }, undefined, (e) => {
      if (e.type === "approval") {
        void fetch(`${base}/api/runs/${id}/decision`, {
          method: "POST",
          headers: { "content-type": "application/json", ...signedIn },
          body: JSON.stringify({ approvalId: e.id, allow: true }),
        });
      }
    });
    const approval = events.find((e) => e.type === "approval");
    assert.ok(approval && approval.type === "approval");
    assert.match(approval.summary, /Running a command: rm -rf build/);
    assert.equal(approval.code, "rm -rf build && npm test", "the exact command reaches the glasses unshortened");
    assert.equal(text(events), "All tests pass.", "preview + buffered message reconcile without duplication");
    const sessionCreate = fake.requests.find((r) => r.path === "/v1/sessions")!.body;
    assert.equal(sessionCreate.agent, "agent_fake");
    assert.deepEqual(sessionCreate.async_tools, { type: "enabled" });
    const confirm = fake.requests.find((r) => r.body?.events?.[0]?.type === "user.tool_confirmation");
    assert.equal(confirm?.body.events[0].result, "allow");
  });
});
