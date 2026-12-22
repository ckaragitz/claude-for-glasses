/**
 * A tiny stand-in for the Claude API, used by the tests to drive the relay's
 * LIVE code paths (Messages streaming and Managed Agents sessions) through the
 * real Anthropic SDK, without an API key. Point the SDK at it with
 * ANTHROPIC_BASE_URL.
 */
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";

function sse(res: ServerResponse) {
  res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-store" });
  res.flushHeaders();
  return (data: { type: string } & Record<string, unknown>) =>
    res.write(`event: ${data.type}\ndata: ${JSON.stringify(data)}\n\n`);
}

async function body(req: IncomingMessage): Promise<any> {
  let s = "";
  for await (const c of req) s += c;
  return s ? JSON.parse(s) : {};
}

const MESSAGE_EVENTS = [
  {
    type: "message_start",
    message: {
      id: "msg_fake",
      type: "message",
      role: "assistant",
      model: "claude-opus-5-5",
      content: [],
      stop_reason: null,
      stop_sequence: null,
      usage: { input_tokens: 120, output_tokens: 0, cache_read_input_tokens: 900 },
    },
  },
  { type: "content_block_start", index: 0, content_block: { type: "thinking", thinking: "", signature: "" } },
  { type: "content_block_delta", index: 0, delta: { type: "thinking_delta", thinking: "Checking the forecast." } },
  { type: "content_block_delta", index: 0, delta: { type: "signature_delta", signature: "sig" } },
  { type: "content_block_stop", index: 0 },
  {
    type: "content_block_start",
    index: 1,
    content_block: { type: "server_tool_use", id: "srvtoolu_1", name: "web_search", input: {} },
  },
  { type: "content_block_delta", index: 1, delta: { type: "input_json_delta", partial_json: '{"query":"weath' } },
  { type: "content_block_delta", index: 1, delta: { type: "input_json_delta", partial_json: 'er today"}' } },
  { type: "content_block_stop", index: 1 },
  {
    type: "content_block_start",
    index: 2,
    content_block: {
      type: "web_search_tool_result",
      tool_use_id: "srvtoolu_1",
      content: [
        { type: "web_search_result", title: "Forecast", url: "https://www.weather.gov/x", encrypted_content: "e", page_age: null },
        { type: "web_search_result", title: "Hourly", url: "https://weather.gov/y", encrypted_content: "e", page_age: null },
        { type: "web_search_result", title: "Radar", url: "https://radar.example.com/", encrypted_content: "e", page_age: null },
      ],
    },
  },
  { type: "content_block_stop", index: 2 },
  { type: "content_block_start", index: 3, content_block: { type: "text", text: "" } },
  { type: "content_block_delta", index: 3, delta: { type: "text_delta", text: "Sunny, " } },
  { type: "content_block_delta", index: 3, delta: { type: "text_delta", text: "high of 71°F." } },
  { type: "content_block_stop", index: 3 },
  { type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 42 } },
  { type: "message_stop" },
];

export type FakeRequest = { method: string; path: string; query: string; body: any; headers: Record<string, string | undefined> };

export type FakeAnthropic = {
  url: string;
  requests: FakeRequest[];
  close(): Promise<void>;
};

export async function startFakeAnthropic(): Promise<FakeAnthropic> {
  const requests: FakeRequest[] = [];
  let pushSessionEvent: ((e: any) => void) | undefined;
  let awaitingAnswer: ((said: string) => void) | undefined;
  let overloaded = 0;
  let stopping = 0;
  let awaitingMore: (() => void) | undefined;
  let awaitingConfirmation: ((allow: boolean) => void) | undefined;

  const server = createServer(async (req, res) => {
    const url = new URL(req.url ?? "/", "http://fake");
    const path = url.pathname;
    // Google's sign-in sends a form, everything else sends JSON.
    let raw = "";
    if (path === "/google/token") for await (const chunk of req) raw += chunk;
    if (path.startsWith("/v1/skills")) for await (const chunk of req) raw += chunk;
    const b = path.startsWith("/v1/skills") ? { files: [...raw.matchAll(/name="files\[\]"; filename="([^"]+)"/g)].map((m) => m[1]) } : req.method === "POST" && !path.startsWith("/google/") ? await body(req) : undefined;
    if (path === "/__requests") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify(requests));
      return;
    }
    requests.push({
      method: req.method ?? "GET",
      path,
      query: url.search,
      body: b,
      headers: {
        "x-api-key": req.headers["x-api-key"] as string | undefined,
        "anthropic-version": req.headers["anthropic-version"] as string | undefined,
        "anthropic-beta": req.headers["anthropic-beta"] as string | undefined,
      },
    });

    // What's deployed in the account, for the pickers.
    const lists: Record<string, any[]> = {
      "/v1/agents": [
        { id: "agent_research", name: "Research", description: "Finds and compares things", mcp_servers: [{ name: "notion" }], archived_at: null },
        { id: "agent_old", name: "Old one", archived_at: "2026-01-01T00:00:00Z" },
      ],
      "/v1/environments": [{ id: "env_research", name: "research" }, { id: "env_other", name: "other" }],
      "/v1/vaults": [{ id: "vlt_research", display_name: "Research" }],
    };
    if (req.method === "GET" && lists[path]) {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ data: lists[path], next_page: null }));
      return;
    }

    const key = String(req.headers["x-api-key"] ?? "");
    const json = (status: number, v: unknown) => {
      res.writeHead(status, { "content-type": "application/json" });
      res.end(JSON.stringify(v));
    };
    // Accounts in trouble.
    if (path.startsWith("/v1/m")) {
      if (key === "sk-bad") return json(401, { error: { type: "authentication_error", message: "invalid x-api-key" } });
      if (key === "sk-broke") return json(400, { error: { type: "invalid_request_error", message: "Your credit balance is too low to access the Anthropic API." } });
      if (key === "sk-capped") return json(429, { error: { type: "rate_limit_error", message: "limit", details: { error_code: "enforced_spend_limit_reached" } } });
      if (key === "sk-flaky" && overloaded++ < 2) return json(529, { error: { type: "overloaded_error", message: "Overloaded" } });
      if (path === "/v1/models") return json(200, { data: [] });
      if (key === "sk-refuse" && b.stream) {
        const send = sse(res);
        send({ type: "message_start", message: { usage: { input_tokens: 10 } } });
        send({ type: "message_delta", delta: { stop_reason: "refusal" }, usage: { output_tokens: 0 } });
        res.end();
        return;
      }
      if (key === "sk-refuse") return json(200, { stop_reason: "refusal", content: [] });
    }
    if (req.method === "POST" && /^\/v1\/(agents|environments)\/[^/]+\/archive$/.test(path)) return json(200, {});

    // A job from before the app was closed: one turn is over, the next is waiting for an OK.
    if (path === "/v1/sessions/sesn_past/events" && req.method === "GET") {
      const at = "2026-10-01T00:00:00Z";
      return json(200, { next_page: null, data: [
        { type: "user.message", id: "p1", processed_at: at },
        { type: "agent.message", id: "p2", content: [{ type: "text", text: "Old answer." }], processed_at: at },
        { type: "session.status_idle", id: "p3", stop_reason: { type: "end_turn" }, processed_at: at },
        { type: "user.message", id: "p4", processed_at: at },
        { type: "session.status_running", id: "p5", processed_at: at },
        { type: "agent.tool_use", id: "p6", name: "bash", input: { command: "ls" }, evaluated_permission: "ask", processed_at: at },
        { type: "session.status_idle", id: "p7", stop_reason: { type: "requires_action" }, processed_at: at },
        { type: "user.tool_confirmation", id: "p8", tool_use_id: "p6", result: "allow", processed_at: at },
        { type: "session.status_running", id: "p9", processed_at: at },
        { type: "agent.tool_use", id: "p10", name: "bash", input: { command: "make deploy" }, evaluated_permission: "ask", processed_at: at },
        { type: "session.status_idle", id: "p11", stop_reason: { type: "requires_action" }, processed_at: at },
      ] });
    }
    if (path === "/v1/sessions/sesn_past/events/stream") {
      const send = sse(res);
      awaitingConfirmation = () => {
        const at = "2026-10-01T00:01:00Z";
        send({ type: "agent.message", id: "p12", content: [{ type: "text", text: "Deployed." }], processed_at: at });
        send({ type: "session.status_idle", id: "p13", stop_reason: { type: "end_turn" }, processed_at: at });
      };
      return;
    }
    if (path === "/v1/sessions/sesn_past/events" && req.method === "POST") {
      json(200, { data: [] });
      if (b.events?.[0]?.type === "user.tool_confirmation") awaitingConfirmation?.(true);
      return;
    }
    // A session that needs a moment to stop before it can be deleted.
    if (path === "/v1/sessions/sesn_busy" && req.method === "DELETE") {
      return stopping++ < 2 ? json(400, { error: { type: "invalid_request_error", message: "Session is running" } }) : json(200, {});
    }
    if (path === "/v1/sessions/sesn_stuck" && req.method === "DELETE") return json(400, { error: { type: "invalid_request_error", message: "Session is running" } });
    if (path === "/v1/sessions/sesn_fake" && req.method === "POST") {
      json(200, {});
      awaitingMore?.();
      return;
    }

    if (path === "/v1/environments" && req.method === "POST") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "env_fake", type: "environment", name: b.name }));
      return;
    }

    if (path === "/v1/skills" || path === "/v1/skills/skill_old/versions") {
      const ok = req.headers["x-api-key"] !== "sk-no-skills";
      res.writeHead(ok ? 200 : 403, { "content-type": "application/json" });
      res.end(JSON.stringify(ok ? { id: path === "/v1/skills" ? "skill_studio" : "skillver_2" } : { error: { type: "permission_error", message: "no" } }));
      return;
    }

    if (path === "/v1/agents" && req.method === "POST") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "agent_fake", type: "agent", version: 1, name: b.name }));
      return;
    }

    if (path === "/v1/vaults" && req.method === "POST") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "vlt_fake", type: "vault", display_name: b.display_name }));
      return;
    }

    if (path === "/v1/vaults/vlt_fake/credentials" && req.method === "POST") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "vcrd_fake", type: "vault_credential", display_name: b.display_name }));
      return;
    }

    if (path.startsWith("/v1/vaults/") && req.method === "DELETE") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: path.split("/")[3], type: "vault_deleted" }));
      return;
    }

    if (path === "/v1/files" && req.method === "GET") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ data: [
        { id: "file_deck", filename: "Fall launch.pptx", downloadable: true },
        { id: "file_mounted", filename: "input.csv", downloadable: false },
      ] }));
      return;
    }
    if (path === "/v1/files/file_deck/content") { res.writeHead(200); res.end("a deck"); return; }
    if (path === "/v1/files/file_deck" && req.method === "DELETE") { res.writeHead(200); res.end("{}"); return; }

    // Google's side of saving to Drive.
    if (path === "/google/token") {
      const f = new URLSearchParams(raw);
      const ok = f.get("code") === "good/code" || f.get("refresh_token") === "refresh+1";
      res.writeHead(ok ? 200 : 400, { "content-type": "application/json" });
      res.end(JSON.stringify(ok ? { access_token: "access", refresh_token: "refresh+1", scope: "https://www.googleapis.com/auth/drive.file" } : { error: "invalid_grant" }));
      return;
    }
    if (path === "/google/files" || path === "/google/files/drive_old") {
      const ok = req.headers.authorization === "Bearer access";
      res.writeHead(ok ? 200 : 401, { location: `http://${req.headers.host}/google/put` }); res.end(); return;
    }
    if (path === "/google/files/drive_gone") { res.writeHead(404); res.end("{}"); return; }
    if (path === "/google/put") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "drive_1", webViewLink: "https://drive.google.com/file/d/drive_1/view" })); return;
    }

    if (path === "/v1/sessions/sesn_fake" && req.method === "DELETE") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "sesn_fake", type: "session_deleted" }));
      return;
    }

    if (path === "/v1/messages" && req.method === "POST" && b.output_config?.format) {
      const final = Boolean(b.output_config.format.schema.properties.memory);
      const out = final
        ? {
            title: "Fall launch",
            notes: "Shipping October 14.",
            memory: [
              { kind: "project", name: "Fall launch", note: "Ships October 14" },
              { kind: "person", name: "Priya", note: "Runs events" },
            ],
            links: [{ from: "Priya", to: "Fall launch", label: "works on" }],
          }
        : {
            title: "Fall launch",
            now: "Picking a date",
            points: ["Beta is done"],
            decisions: ["Ship October 14"],
            todos: [{ text: "Book the venue", owner: "Priya" }],
            people: [{ name: "Priya", about: "events" }],
            suggestion: "Who owns pricing?",
          };
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ type: "message", role: "assistant", stop_reason: "end_turn", content: [{ type: "text", text: JSON.stringify(out) }] }));
      return;
    }

    if (path === "/v1/messages" && req.method === "POST") {
      const send = sse(res);
      for (const e of MESSAGE_EVENTS) send(e);
      res.end();
      return;
    }

    if (path === "/v1/sessions" && req.method === "POST") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ id: "sesn_fake", type: "session", status: "idle" }));
      return;
    }

    if (path === "/v1/sessions/sesn_fake/events/stream") {
      const send = sse(res);
      pushSessionEvent = send;
      req.on("close", () => {
        if (pushSessionEvent === send) pushSessionEvent = undefined;
      });
      return;
    }

    if (path === "/v1/sessions/sesn_fake/events" && req.method === "GET") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ data: [], next_page: null }));
      return;
    }

    if (path === "/v1/sessions/sesn_fake/events" && req.method === "POST") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ data: [] }));
      const ev = b.events?.[0];
      const now = new Date().toISOString();
      if (ev?.type === "user.define_outcome") {
        void (async () => {
          const push = (e: any) => pushSessionEvent?.({ processed_at: now, ...e });
          await new Promise((r) => setTimeout(r, 30));
          push({ type: "session.status_running", id: "o1" });
          push({ type: "span.outcome_evaluation_start", id: "o2", iteration: 0 });
          push({ type: "span.outcome_evaluation_ongoing", id: "o3" });
          push({ type: "span.outcome_evaluation_end", id: "o4", outcome_evaluation_start_id: "o2", iteration: 0, result: "needs_revision", explanation: "Slide 3 is crowded" });
          push({ type: "span.outcome_evaluation_start", id: "o5", iteration: 1 });
          push({ type: "span.outcome_evaluation_end", id: "o6", outcome_evaluation_start_id: "o5", iteration: 1, result: "satisfied", explanation: "ok" });
          push({ type: "agent.message", id: "o7", content: [{ type: "text", text: "Your deck is ready." }] });
          push({ type: "session.status_idle", id: "o8", stop_reason: { type: "end_turn" } });
        })();
      } else if (ev?.type === "user.message") {
        void (async () => {
          const push = (e: any) => pushSessionEvent?.(e);
          await new Promise((r) => setTimeout(r, 30));
          push({ type: "session.status_running", id: "e1", processed_at: now });
          push({ type: "span.model_request_start", id: "e2", processed_at: now });
          if (ev.content[0].text.includes("expensive")) {
            push({ type: "session.usage", id: "b1", list_cost: { amount: "502", currency: "USD" }, processed_at: now });
            push({ type: "session.status_idle", id: "b2", stop_reason: { type: "budget_reached" }, processed_at: now });
            await new Promise<void>((r) => (awaitingMore = r));
            push({ type: "session.status_running", id: "b3", processed_at: now });
            push({ type: "agent.message", id: "b4", content: [{ type: "text", text: "Finished." }], processed_at: now });
            push({ type: "session.usage", id: "b5", list_cost: { amount: "610", currency: "USD" }, processed_at: now });
            push({ type: "session.status_idle", id: "b6", stop_reason: { type: "end_turn" }, processed_at: now });
            return;
          }
          if (ev.content[0].text.includes("ask me")) {
            push({ type: "agent.custom_tool_use", id: "tool_x", name: "send_invoice", input: {}, processed_at: now });
            push({ type: "agent.custom_tool_use", id: "tool_q", name: "ask_wearer", input: { question: "Which one?", options: ["Red", "Blue"] }, processed_at: now });
            push({ type: "session.status_idle", id: "e3", stop_reason: { type: "requires_action" }, processed_at: now });
            const said = await new Promise<string>((r) => (awaitingAnswer = r));
            push({ type: "agent.message", id: "msg_q", content: [{ type: "text", text: `Picked ${said}.` }], processed_at: now });
            push({ type: "session.status_idle", id: "e7", stop_reason: { type: "end_turn" }, processed_at: now });
            return;
          }
          push({
            type: "agent.tool_use",
            id: "tool_1",
            name: "bash",
            input: { command: "rm -rf build && npm test" },
            evaluated_permission: "ask",
            processed_at: now,
          });
          const allow = await new Promise<boolean>((r) => (awaitingConfirmation = r));
          push({ type: "agent.tool_result", id: "e4", tool_use_id: "tool_1", is_error: !allow, processed_at: now });
          push({ type: "event_start", event: { type: "agent.message", id: "msg_1" } });
          push({ type: "event_delta", event_id: "msg_1", delta: { type: "content_delta", index: 0, content: { type: "text", text: "All tests " } } });
          push({ type: "agent.message", id: "msg_1", content: [{ type: "text", text: "All tests pass." }], processed_at: now });
          push({ type: "span.model_request_end", id: "e6", processed_at: now });
          push({ type: "session.status_idle", id: "e7", stop_reason: { type: "end_turn" }, processed_at: now });
        })();
      } else if (ev?.type === "user.custom_tool_result") {
        if (!ev.is_error) awaitingAnswer?.(ev.content[0].text);
      } else if (ev?.type === "user.tool_confirmation") {
        awaitingConfirmation?.(ev.result === "allow");
      }
      return;
    }

    res.writeHead(404, { "content-type": "application/json" });
    res.end(JSON.stringify({ type: "error", error: { type: "not_found_error", message: path } }));
  });

  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  const { port } = server.address() as AddressInfo;
  return {
    url: `http://127.0.0.1:${port}`,
    requests,
    close: () =>
      new Promise((r) => {
        server.closeAllConnections();
        server.close(() => r());
      }),
  };
}
