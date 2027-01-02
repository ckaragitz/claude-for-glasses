// Code mode server: lets the glasses start, follow and steer Claude Code.
// Run it on your Mac (to reach the sessions you left at the keyboard) or on an
// always-on VM (so new sessions never need your laptop awake).
import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import { timingSafeEqual } from "node:crypto";
import { createReadStream, readFileSync, statSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, join } from "node:path";
import { Chats, MockChats, type Ask, type Chatting } from "./chat.ts";
import { MockPlanner, ProjectPlanner, type Planning } from "./plan.ts";
import { ClaudeCodeRunner } from "./runner.ts";
import { MockRunner } from "./mock.ts";
import { ideas, outline } from "./aside.ts";
import { ClaudeCloud } from "./cloud.ts";
import { ClaudeDesktop } from "./cowork.ts";
import { GitHubIssues, MockIssues, report, type Reporting } from "./feedback.ts";
import { isMain } from "./main.ts";
import { ASK, askClaudeApp, daily, linkMemory } from "./memory-link.ts";
import { Memory } from "./memory.ts";
import { Boards, LEAD } from "./boards.ts";
import { answerFor, makeReports } from "./reports.ts";
import { demoBoards } from "./demo-boards.ts";
import { lookUp } from "./pulls.ts";
import { ClaudeRoster } from "./roster.ts";
import { idleSeconds } from "./presence.ts";
import { bridgeKey, reportsKey } from "./secrets.ts";
import { PRIVATE_PORT, REPORTS_PORT, shares, TUNNEL_PORT, type Shares } from "./share.ts";
import { homeOf, makeTunnel, type Home } from "./tunnel.ts";
import { HttpError, Sessions, type Config, type SessionSummary } from "./sessions.ts";

const env = process.env;
const mock = env.CODE_SERVER_MOCK === "1";
const token = env.CODE_SERVER_TOKEN ?? (mock ? "demo" : "");
if (token.length < 16 && !mock) {
  console.error("Set CODE_SERVER_TOKEN to a long random string (openssl rand -hex 24). The app pairs with it.");
  process.exit(1);
}
// Claude Code inherits this process's environment, and has no business with either of these. It runs as
// the same user, so this keeps it from stumbling on them; it isn't a wall. runner.ts also refuses steps that go looking.
const githubToken = env.GITHUB_TOKEN;
delete env.CODE_SERVER_TOKEN;
delete env.GITHUB_TOKEN;
const expand = (p: string) => p.replace(/^~(?=$|\/)/, homedir());
const roots = (env.CODE_ROOTS ?? (mock ? "" : "~/code")).split(",").map((s) => s.trim()).filter(Boolean).map(expand);

/** Folders the wearer calls something else: {"~/code/api2": "Shop"}. Read again when the file changes. */
/** Not ~/.claude-glasses-projects.json: that one belongs to `claude-glasses projects`. */
const BOARDS = expand(env.BOARDS_FILE ?? "~/.claude-glasses-boards.json");
const NAMES = expand(env.PROJECT_NAMES ?? "~/.claude-glasses-names.json");
let named: { at: number; names: Record<string, string> } = { at: 0, names: {} };
export function names(file = NAMES): Record<string, string> {
  try {
    const at = statSync(file).mtimeMs;
    if (at !== named.at) {
      const said = JSON.parse(readFileSync(file, "utf8")) as Record<string, unknown>;
      named = { at, names: Object.fromEntries(Object.entries(said).flatMap(([p, n]) => (typeof n === "string" && n.trim() ? [[expand(p).replace(/\/+$/, ""), n.trim()]] : []))) };
    }
  } catch { named = { at: 0, names: {} }; }
  return named.names;
}

const demoSessions: SessionSummary[] = [
  { id: "demo-keyboard-1", title: "Add motion to the glasses app", project: "claude-for-glasses", cwd: "/tmp", lastModified: Date.now() - 6 * 60_000, status: "idle", state: "earlier", origin: "keyboard", branch: "animations" },
  { id: "demo-keyboard-2", title: "Speed up the photo upload", project: "family-photos", cwd: "/tmp", lastModified: Date.now() - 3 * 3600_000, status: "idle", state: "earlier", origin: "keyboard" },
];

/** How hard jobs from the glasses may think, whatever Claude Code here is set to. */
export function effortCap(said: string | undefined) {
  return (["low", "medium", "high", "xhigh", "max"] as const).find((e) => e === said?.trim().toLowerCase()) ?? "high";
}

export function makeSessions(extra: Partial<Config> = {}) {
  return new Sessions(mock ? new MockRunner(Number(env.MOCK_SPEED ?? 1)) : new ClaudeCodeRunner({ ...(env.CLAUDE_MODEL ? { model: env.CLAUDE_MODEL } : {}), maxEffort: effortCap(env.MAX_EFFORT) }), {
    roots: mock && roots.length === 0 ? ["/tmp"] : roots,
    reposDir: expand(env.REPOS_DIR ?? join(homedir(), "glasses-repos")),
    workDir: expand(env.WORK_DIR ?? join(mock ? tmpdir() : homedir(), "glasses-work")),
    ...(githubToken ? { githubToken } : {}),
    approvalTimeoutMs: Number(env.APPROVAL_TIMEOUT_S ?? 1800) * 1000,
    awayAfterS: Number(env.AWAY_AFTER_S ?? 45),
    ...(mock ? {
      listExisting: async () => demoSessions,
      cowork: { locked: async () => false, allowed: async () => true, linked: () => false, open: async () => ({ running: true }), send: async () => "sent" as const },
    } : { names, idleSeconds, roster: new ClaudeRoster(env.CLAUDE_BIN), cloud: new ClaudeCloud(env.CLAUDE_BIN), ...(process.platform === "darwin" ? { cowork: new ClaudeDesktop() } : {}) }),
    ...extra,
  });
}

function authorized(req: IncomingMessage, secret = token) {
  const got = Buffer.from((req.headers.authorization ?? "").replace(/^Bearer /, ""));
  const want = Buffer.from(secret);
  return got.length === want.length && timingSafeEqual(got, want);
}

async function body(req: IncomingMessage, limit = 64_000): Promise<Record<string, unknown>> {
  // Decoded in one go: a chunk can end in the middle of a letter.
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req as AsyncIterable<Buffer>) {
    chunks.push(chunk);
    if ((size += chunk.length) > limit) throw new HttpError(413, "Too large");
  }
  if (!size) return {};
  let v: unknown;
  try { v = JSON.parse(Buffer.concat(chunks).toString("utf8")); } catch { throw new HttpError(400, "Bad JSON"); }
  if (!v || typeof v !== "object" || Array.isArray(v)) throw new HttpError(400, "Expected a JSON object");
  return v as Record<string, unknown>;
}

/** Starts a server-sent event stream and returns how to write to it. With `alive`, whoever listens can tell that this computer is still there. */
function events(req: IncomingMessage, res: ServerResponse, onClose: () => void, until: IncomingMessage | ServerResponse = req, alive = false) {
  res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache", connection: "keep-alive" });
  res.write(": connected\n\n");
  const beat = setInterval(() => res.write(alive ? `data: ${JSON.stringify({ type: "alive", at: Date.now() })}\n\n` : ": keep-alive\n\n"), alive ? 10_000 : 15_000);
  // With a body, the request is over once it has been read, so those last until the answer is.
  until.on("close", () => { clearInterval(beat); onClose(); });
  return (e: unknown) => { res.write(`data: ${JSON.stringify(e)}\n\n`); };
}

function send(res: ServerResponse, status: number, data: unknown) {
  res.writeHead(status, { "content-type": "application/json", "cache-control": "no-store" });
  res.end(JSON.stringify(data));
}

const str = (v: unknown) => (typeof v === "string" && v.trim() ? v.trim() : undefined);

/** Routes for Claude on this machine. They use the bridge key, which can't approve anything. */
async function bridge(sessions: Sessions, memory: Memory, boards: Boards, phone: { moved: () => Promise<object>; opened: () => void }, req: IncomingMessage, res: ServerResponse, [id, action]: string[]) {
  // Terminals are always on this machine, never across the network.
  if (req.headers["x-forwarded-for"] || !/^(127\.0\.0\.1|localhost|\[::1\])(:\d+)?$/.test(req.headers.host ?? "") || req.headers.origin) {
    throw new HttpError(403, "Only for terminals on this machine");
  }
  if (!authorized(req, bridgeKey(token))) throw new HttpError(401, "Wrong bridge key");
  if (id === "hook" && req.method === "POST") {
    return send(res, 200, sessions.hook(String(req.headers["x-glasses-session"] ?? ""), await body(req, 20_000_000)));
  }
  if (id === "thread" && req.method === "POST") {
    const h = await body(req, 20_000_000);
    const gone = new AbortController();
    res.on("close", () => gone.abort());
    const event = String(h.hook_event_name ?? ""), kind = h.notification_type ?? h.error, why = h.last_assistant_message;
    const words = boards.report({ event, session: String(h.session_id ?? ""), here: true, ...(typeof h.cwd === "string" ? { cwd: h.cwd } : {}),
      ...(typeof h.prompt === "string" ? { prompt: h.prompt } : {}), ...(typeof h.tool_name === "string" ? { tool: h.tool_name } : {}),
      ...(h.tool_input && typeof h.tool_input === "object" ? { input: h.tool_input as Record<string, unknown> } : {}), output: h.tool_response,
      ...(typeof kind === "string" ? { kind } : {}), ...(event === "StopFailure" && typeof why === "string" ? { message: why } : {}) });
    return send(res, 200, answerFor(event, words, await sessions.thread(h, gone.signal)));
  }
  // Whether the iPhone has moved to its new address, before the old one closes (open-projects.ts).
  if (id === "moved" && req.method === "POST") return send(res, 200, await phone.moved());
  if ((id === "opened" || id === "closed") && req.method === "POST") {
    if (id === "closed") boards.closed(); else boards.behind(reportsKey());
    phone.opened();
    return send(res, 200, { ok: true });
  }
  // `direct`: reports come straight from the plugin. An older helper wanted a connector for that.
  if (id === "projects" && req.method === "GET") return send(res, 200, { heard: boards.heardAt, direct: true });
  if (id === "cowork" && req.method === "POST") {
    const b = await body(req);
    const code = String(b.session ?? "").trim();
    if (action === "update") sessions.coworkUpdate(code, String(b.text ?? ""), b.finished === true);
    else if (action === "ask") sessions.coworkAsk(code, { question: String(b.question ?? ""), options: Array.isArray(b.options) ? b.options.map(String) : [] });
    else if (action !== "wait") throw new HttpError(404, "Not found");
    return send(res, 200, { said: await sessions.heard(code, action === "update" ? 0 : undefined) });
  }
  if (id === "memory" && req.method === "POST") {
    const b = await body(req, 2_000_000);
    if (action === "recall") return send(res, 200, { known: memory.recall(str(b.about)) ?? null });
    if (action === "remember") {
      const sync = memory.saves && memory.isTask(b.sync);
      return send(res, 200, { sent: memory.offer(b.facts, { sync, asked: b.asked === true }), saves: sync });
    }
    throw new HttpError(404, "Not found");
  }
  if (!id) throw new HttpError(404, "Not found");
  if (action === "inbox" && req.method === "GET") {
    let write: ((e: unknown) => void) | undefined;
    const hangUp = sessions.connect(id, (m) => write?.(m));
    write = events(req, res, hangUp);
    return;
  }
  if (req.method !== "POST") throw new HttpError(405, "Method not allowed");
  const b = await body(req);
  const text = (k: string) => String(b[k] ?? "");
  if (action === "hello") sessions.attach(id, text("cwd"));
  else if (action === "permission") {
    sessions.permission(id, { request_id: text("request_id"), tool_name: text("tool_name"), description: text("description"), input_preview: text("input_preview") });
  } else if (action === "question") {
    sessions.askFromTerminal(id, { id: text("id"), question: text("question"), options: Array.isArray(b.options) ? b.options.map(String) : [] });
  } else throw new HttpError(404, "Not found");
  send(res, 200, { ok: true });
}

/** A question for chat, checked. The phone sends the conversation each time, so nothing has to be kept here. */
function askFrom(b: Record<string, unknown>): Ask {
  const question = str(b.question), system = str(b.system), chat = str(b.chat);
  if (!question || !system || !chat) throw new HttpError(400, "Missing question, system or chat");
  const photo = str(b.photo), context = str(b.context);
  if (photo && !/^[A-Za-z0-9+/]+=*$/.test(photo)) throw new HttpError(400, "The photo should be base64");
  const photos = Array.isArray(b.photos) ? b.photos.map(String) : [];
  if (photos.some((p) => !/^[A-Za-z0-9+/]+=*$/.test(p))) throw new HttpError(400, "The photo should be base64");
  const schema = b.schema && typeof b.schema === "object" && !Array.isArray(b.schema) ? b.schema as Record<string, unknown> : undefined;
  const early = str(b.early);
  return { chat, question, system, history: said(b), web: b.web === true, once: b.once === true, ...(early ? { early } : {}), ...(photo ? { photo } : {}), ...(context ? { context } : {}),
    ...(photos.length ? { photos } : {}), ...(schema ? { schema } : {}), ...(b.careful === true ? { careful: true } : {}) };
}

const said = (b: Record<string, unknown>) => (Array.isArray(b.history) ? b.history : []).map((t) => ({ q: String(t?.q ?? ""), a: String(t?.a ?? ""), ...(t?.mail === true ? { mail: true } : {}) }));

export function makeServer(sessions = makeSessions(), chats: Chatting = mock ? new MockChats() : new Chats({ ...(env.CHAT_MODEL ? { model: env.CHAT_MODEL } : {}), mail: env.CHAT_GMAIL === "1" }),
                           memory = new Memory(mock ? undefined : expand(env.MEMORY_FILE ?? "~/.claude-glasses-memory.json")),
                           claude = mock ? { linkMemory: async () => ({ code: true, restart: false }), askClaudeApp: async () => "sent" as const } : { linkMemory, askClaudeApp },
                           planner: Planning = mock ? new MockPlanner() : new ProjectPlanner(env.PLAN_MODEL ? { model: env.PLAN_MODEL } : {}),
                           reports: Reporting = mock ? new MockIssues() : new GitHubIssues(),
                           boards = mock ? demoBoards() : new Boards(BOARDS, new ClaudeCloud(env.CLAUDE_BIN)),
                           shared: () => Promise<Shares> = mock ? async () => ({ private: [], exposed: [], taken: [] }) : shares,
                           /** Whether anyone's coming through the tunnel. */
                           tunneled: () => boolean = () => false) {
  boards.tell = (session, text) => sessions.message(session, text, false);
  boards.look = (session) => sessions.standing(session);
  if (!mock) boards.pulls ??= lookUp;
  // Asking Tailscale takes a moment, and the answer hardly ever changes.
  let known: { at: number; shares: Promise<Shares | undefined> } | undefined;
  /** How often in a row it didn't answer. */
  let silent = 0;
  const ask = () => shared().then((s) => { silent = 0; return s; }, (e) => {
    if (!silent++) console.error(`Tailscale doesn't answer the helper: ${e instanceof Error ? e.message.split("\n")[0] : e}`);
    known = undefined; // so the next one asks again
    return undefined;
  });
  const sharing = () => (known && known.at > Date.now() - 30_000 ? known : (known = { at: Date.now(), shares: ask() })).shares;
  let movedAt = 0, nudged = 0;
  /** Whether the iPhone uses its own way in. If not, it's told that there's one, because an open app doesn't ask by itself. */
  const moved = async () => {
    const yes = movedAt > Date.now() - 24 * 3600_000;
    if (!yes && nudged < Date.now() - 10_000) { nudged = Date.now(); known = undefined; boards.nudge(); }
    // Without an answer from Tailscale there's no address to pass on, so waiting for the iPhone is no use.
    return yes || await sharing() || silent < 3 ? { moved: yes } : { moved: yes, blind: true };
  };
  /** Cloud threads can report from now on, or not anymore. The iPhone hears it too. */
  const opened = () => { known = undefined; boards.nudge(); };
  // A phone that lost the reply asks again with the same id, and gets the session it already started.
  const starts = new Map<string, Promise<SessionSummary>>();
  const once = (key: string | undefined, start: () => Promise<SessionSummary>) => {
    if (!key) return start();
    const known = starts.get(key);
    if (known) return known;
    const p = start();
    starts.set(key, p);
    p.catch(() => starts.delete(key));
    setTimeout(() => starts.delete(key), 15 * 60_000).unref();
    return p;
  };
  /** What's left to set up, and the iPhone's own address when it has a better one, with the way there. */
  const setup = async (host: string) => {
    const s = await sharing(), to = s?.private.find((p) => p.endsWith(`:${PRIVATE_PORT}`)), mine = !!to && !!host && to === `https://${host.split(":")[0]}:${PRIVATE_PORT}`;
    return {
      open: !!s?.reports, ...(s?.reports ? { host: new URL(s.reports).host } : {}), ...(boards.heardAt ? { heard: boards.heardAt } : {}),
      ...(mine && !host.endsWith(`:${PRIVATE_PORT}`) ? { address: to } : {}), ...(mine && s?.tunnel ? { tunnel: s.tunnel } : {}),
    };
  };
  return createServer(async (req, res) => {
    try {
      const url = new URL("http://x" + (req.url ?? "/")); // in here, because a strange address throws
      // Never from the internet, even if someone shares the wrong port by mistake. Only reports.ts is open to it.
      if (req.headers["tailscale-funnel-request"]) return send(res, 404, { error: "Not found" });
      const parts = url.pathname.split("/").filter(Boolean); // v1, sessions, :id, action
      if (url.pathname === "/v1/health") return send(res, 200, { ok: true, mock });
      if (parts[0] === "v1" && parts[1] === "bridge") return await bridge(sessions, memory, boards, { moved, opened }, req, res, parts.slice(2));
      if (!authorized(req)) return send(res, 401, { error: "Pair the app with this server's token" });
      if (parts[0] !== "v1") throw new HttpError(404, "Not found");
      // The app says when it's set up for that, and the tunnel knows if anyone's in there. Without it, the app got here by the name after all.
      if (req.headers["x-glasses-way"] === "tunnel" && tunneled()) movedAt = Date.now();

      if (parts[1] === "projects" && req.method === "GET") {
        const all = sessions.projects();
        // One they named themselves also says what its folder is called.
        const folders = Object.fromEntries(all.filter((p) => !p.cwd.endsWith(p.name)).map((p) => [p.name, basename(p.cwd)]));
        return send(res, 200, { data: all.map((p) => p.name), folders });
      }
      if (parts[1] === "events" && req.method === "GET") {
        let stop = () => {};
        const write = events(req, res, () => stop());
        const look = setInterval(() => void boards.checkPulls(), 120_000);
        const hangUp = [sessions.watch(write), memory.watch(write), boards.watch(write), () => clearInterval(look)];
        stop = () => hangUp.forEach((h) => h());
        return;
      }
      if (parts[1] === "chat" && parts[2] === "warm" && req.method === "POST") {
        const b = await body(req, 8_000_000), system = str(b.system), chat = str(b.chat);
        if (!system || !chat) throw new HttpError(400, "Missing system or chat");
        chats.warm({ chat, system, history: said(b), web: b.web === true });
        return send(res, 200, { ok: true });
      }
      if (parts[1] === "chat" && parts[2] === "counts" && req.method === "POST") {
        const early = str((await body(req, 1000)).early);
        if (!early) throw new HttpError(400, "Missing which question");
        chats.counts(early);
        return send(res, 200, { ok: true });
      }
      if (parts[1] === "chat" && req.method === "POST") {
        const ask = askFrom(await body(req, 8_000_000));
        const gone = new AbortController();
        res.on("close", () => gone.abort());
        const write = events(req, res, () => {}, res);
        await chats.ask(ask, write, gone.signal);
        res.end();
        return;
      }
      // The plan for a task, from a look at its project. Nothing is started or changed.
      if (parts[1] === "plan" && req.method === "POST") {
        const b = await body(req, 200_000), question = str(b.question), system = str(b.system), project = str(b.project);
        if (!question || !system || !project || !b.schema || typeof b.schema !== "object" || Array.isArray(b.schema)) throw new HttpError(400, "Missing question, system, project or schema");
        const cwd = await sessions.resolveProject(project, "");
        const gone = new AbortController();
        res.on("close", () => gone.abort());
        const write = events(req, res, () => {}, res);
        await planner.plan({ question, system, schema: b.schema as Record<string, unknown> }, cwd, write, gone.signal);
        res.end();
        return;
      }
      // A bug or an idea about the glasses, which the wearer has read and said yes to.
      if (parts[1] === "feedback" && !parts[2] && req.method === "POST") return send(res, 201, await reports.log(report(await body(req))));
      if (parts[1] === "outline" && req.method === "POST") {
        const said = str((await body(req)).text);
        if (!said) throw new HttpError(400, "Say what to do");
        const o = await outline(chats, said, sessions.projects().map((p) => p.name));
        if (!o) throw new HttpError(504, "Couldn't sum that up");
        return send(res, 200, o);
      }
      if (parts[1] === "memory") {
        // What's waiting for a yes on the phone, and whether this computer has a copy.
        if (!parts[2] && req.method === "GET") return send(res, 200, { shared: memory.shared, waiting: memory.waiting, daily: true });
        if (!parts[2] && req.method === "PUT") {
          const b = await body(req, 2_000_000), first = !memory.shared;
          memory.share(b.about, b.facts, b.saves, b.adds);
          return send(res, 200, { ok: true, ...(first ? await claude.linkMemory() : {}) });
        }
        if (!parts[2] && req.method === "DELETE") { memory.unshare(); return send(res, 200, { ok: true }); }
        if (parts[2] === "settled" && req.method === "POST") {
          const b = await body(req, 200_000);
          memory.settle(Array.isArray(b.ids) ? b.ids.map(String) : undefined);
          return send(res, 200, { ok: true });
        }
        // Has the Claude app here send what it remembers about them, once or every day.
        if (parts[2] === "ask" && req.method === "POST") {
          return send(res, 200, { outcome: await claude.askClaudeApp((await body(req)).daily === true ? daily(memory.taskCode()) : ASK) });
        }
        throw new HttpError(404, "Not found");
      }
      // Claude Projects: the orchestrator and threads of each.
      if (parts[1] === "boards") {
        const [, , board, what] = parts;
        if (req.method === "GET") void boards.checkPulls();
        if (!board && req.method === "GET") return send(res, 200, { data: boards.list(), setup: await setup(req.headers.host ?? "") });
        if (!board) throw new HttpError(405, "Method not allowed");
        if (!what && req.method === "GET") return send(res, 200, boards.get(board));
        if (!what && req.method === "DELETE") { boards.forget(board); return send(res, 200, { ok: true }); }
        if (!what && req.method === "PUT") {
          const name = str((await body(req)).name);
          if (!name) throw new HttpError(400, "Missing name");
          boards.rename(board, name);
          return send(res, 200, boards.get(board));
        }
        if (what === "decisions" && req.method === "POST") {
          const b = await body(req), ask = str(b.ask);
          if (!ask || typeof b.allow !== "boolean") throw new HttpError(400, "Say what you allow");
          return send(res, 200, { board: boards.decide(board, str(b.to) ?? LEAD, ask, b.allow) });
        }
        if (what === "messages" && req.method === "POST") {
          const b = await body(req), text = str(b.text);
          if (!text) throw new HttpError(400, "Say something");
          return send(res, 200, await boards.say(board, str(b.to) ?? LEAD, text));
        }
        throw new HttpError(404, "Not found");
      }
      if (parts[1] !== "sessions") throw new HttpError(404, "Not found");
      const id = parts[2];
      const action = parts[3];

      if (!id && req.method === "GET") return send(res, 200, { data: await sessions.list() });
      if (!id && req.method === "POST") {
        const b = await body(req);
        const prompt = str(b.prompt);
        if (!prompt) throw new HttpError(400, "Say what to do");
        return send(res, 201, await once(str(b.request), () =>
          b.where === "cloud" ? sessions.createInCloud(prompt, str(b.project), str(b.said))
            : b.where === "cowork" ? sessions.createInCowork(prompt)
            : b.where === "desk" ? Promise.resolve(sessions.createAtDesk(prompt, str(b.title) ?? "Job", b.auto === true))
            : sessions.create(prompt, str(b.project), b.auto === true, str(b.about)?.slice(0, 8000), str(b.title)?.slice(0, 80), str(b.said))));
      }
      if (!id) throw new HttpError(405, "Method not allowed");

      if (!action && req.method === "DELETE") { sessions.forget(id); return send(res, 200, { ok: true }); }
      if (action === "messages" && req.method === "POST") {
        const b = await body(req);
        const text = str(b.text);
        if (!text) throw new HttpError(400, "Say something");
        return send(res, 200, await sessions.message(id, text, b.auto === true));
      }
      if (action === "decisions" && req.method === "POST") {
        const b = await body(req);
        const approvalId = str(b.approvalId);
        if (!approvalId) throw new HttpError(400, "Missing approvalId");
        return send(res, 200, { ok: true, ...sessions.decide(id, approvalId, b.allow === true) });
      }
      if (action === "answers" && req.method === "POST") {
        const b = await body(req);
        const questionId = str(b.questionId);
        const answer = str(b.answer);
        if (!questionId || !answer) throw new HttpError(400, "Missing questionId or answer");
        sessions.answer(id, questionId, answer);
        return send(res, 200, { ok: true });
      }
      if (action === "ideas" && req.method === "GET") {
        const last = await sessions.leftOff(id);
        return send(res, 200, { ideas: last ? await ideas(chats, last) : [] });
      }
      if (action === "interrupt" && req.method === "POST") { await sessions.stop(id); return send(res, 200, { ok: true }); }
      if (action === "files" && parts[4] && req.method === "GET") {
        const path = await sessions.file(id, decodeURIComponent(parts[4]));
        res.writeHead(200, { "content-type": "application/octet-stream", "cache-control": "no-store" });
        createReadStream(path).on("error", () => res.destroy()).pipe(res);
        return;
      }
      if (action === "stream" && req.method === "GET") {
        const after = Number(url.searchParams.get("after") ?? 0) || 0;
        await sessions.open(id, after > 0);
        let write: ((e: unknown) => void) | undefined;
        const early: unknown[] = [];
        // Subscribing first means an unknown session is still a plain 404.
        const stop = sessions.subscribe(id, after, (e) => (write ? write(e) : early.push(e)));
        write = events(req, res, stop, req, true);
        early.forEach(write);
        return;
      }
      throw new HttpError(404, "Not found");
    } catch (err) {
      const status = err instanceof HttpError ? err.status : 500;
      if (status === 500) console.error(err);
      if (!res.headersSent) send(res, status, { error: err instanceof Error ? err.message : "Error" });
      else res.end();
    }
  });
}

if (isMain(import.meta.url)) {
  const port = Number(env.PORT ?? 8787);
  const host = env.HOST ?? "127.0.0.1";
  // For test harnesses: stop when the parent closes our stdin.
  if (env.EXIT_WITH_PARENT === "1") process.stdin.on("end", () => process.exit(0)).resume();
  const boards = mock ? demoBoards() : new Boards(BOARDS, new ClaudeCloud(env.CLAUDE_BIN));
  let inTunnel = 0;
  const server = makeServer(undefined, undefined, undefined, undefined, undefined, undefined, boards, undefined, () => inTunnel > 0);
  for (const s of ["SIGTERM", "SIGINT"] as const) process.once(s, () => { boards.save(); process.exit(0); });
  if (!mock) {
    // Only this computer can reach it, until you open it with `npm run projects`.
    const reports = makeReports(boards, reportsKey), at = Number(env.REPORTS_PORT ?? REPORTS_PORT);
    reports.on("error", (e: NodeJS.ErrnoException) => console.error(e.code === "EADDRINUSE" ? `Port ${at} is taken, so your Projects in the cloud can't report here.` : e.message));
    reports.listen(at, "127.0.0.1");
    let known: { at: number; home: Home } | undefined;
    const home = async () => {
      if (known && known.at > Date.now() - 10 * 60_000) return known.home;
      const h = homeOf(await shares().catch(() => undefined)) ?? known?.home;
      if (h) known = { at: Date.now(), home: h };
      return h;
    };
    const tunnel = makeTunnel(home, (open) => { inTunnel = open; });
    tunnel.on("error", (e: NodeJS.ErrnoException) => console.error(e.code === "EADDRINUSE" ? `Port ${TUNNEL_PORT} is taken, so your iPhone may not find this computer while your Projects report to it.` : e.message));
    tunnel.listen(TUNNEL_PORT, "127.0.0.1");
  }
  server.on("error", (e: NodeJS.ErrnoException) => {
    console.error(e.code === "EADDRINUSE" ? `Port ${port} is already in use. The server may already be running.` : e.message);
    process.exit(1);
  });
  server.listen(port, host, () => {
    console.log(`Claude Code server on http://${host}:${port}${mock ? " (demo mode)" : ""}`);
    if (host === "127.0.0.1") console.log("Only this computer can reach it so far. `npm run pair` says how to share it with your iPhone, privately.");
  });
}
