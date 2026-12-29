// The one part of this server that's open to the internet, so the threads of a Project can report to it from the cloud.
//
// The plugin's hooks send what they were told straight here (projects-plugin/). It has a server and a port of its own,
// apart from everything else here, and one secret address. Anything else is a 404. It takes in what a thread says, plans
// and wants an OK for, and gives back what you answered to that. It can't start, read, approve or change anything on
// this computer, so that's the most a leaked address could be used for: reports that aren't true. Your yes only goes to
// the call that asked for it.
//
// Hooks could call a connector instead, which needs no address in the plugin. But in a Project's cloud threads Claude
// Code only connects to one when Claude uses it, and skips the hooks that call it until then.
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { createHash, timingSafeEqual } from "node:crypto";
import { readPlace, readSettled, type Boards, type Report } from "./boards.ts";

/** A prompt can hold a pasted log. More than this isn't a report. */
const MOST_BYTES = 4_000_000;
/** Reports in a minute, from everyone together. Sixty busy threads stay far below it. */
const MOST_CALLS = 1200;
/** Claude Code gives a hook ten minutes. Answering a bit earlier keeps it from ending on an error. */
const HOLD = 580_000;

/** What a hook was told, as Claude Code writes it. The plugin sends it as it is (projects-plugin/scripts/send.sh). */
export function readHook(h: Record<string, unknown>, cloud?: string): Report | undefined {
  const s = (v: unknown, most: number) => (typeof v === "string" && v.length <= most ? v : undefined);
  const session = s(h.session_id, 120) ?? "", event = s(h.hook_event_name, 60), at = s(h.file_path, 1000);
  if (!event || !/^[A-Za-z0-9][\w-]{5,119}$/.test(session)) return undefined;
  const place = (at && readPlace(at)) || (cloud && /^(?:cse|session)_[A-Za-z0-9]{1,80}$/.test(cloud) ? { cloud } : undefined), settled = at ? readSettled(at) : undefined;
  const prompt = s(h.prompt, MOST_BYTES), tool = s(h.tool_name, 200), kind = s(h.notification_type ?? h.error, 60), why = event === "StopFailure" ? s(h.last_assistant_message, 20_000) : undefined;
  return {
    event, session, ...(prompt ? { prompt } : {}), ...(tool ? { tool } : {}), ...(place ? { place } : {}), ...(settled ? { settled } : {}), ...(kind ? { kind } : {}), ...(why ? { message: why } : {}),
    ...(h.tool_input && typeof h.tool_input === "object" && !Array.isArray(h.tool_input) ? { input: h.tool_input as Record<string, unknown> } : {}), ...(h.tool_response === undefined ? {} : { output: h.tool_response }),
  };
}

/** What a hook gets back. Your words go to Claude at the end of its turn, or on this computer along with the next one. */
export function answerFor(event: string, words: string | undefined, reply: Record<string, unknown> = {}): Record<string, unknown> {
  if (!words) return reply;
  if (reply.decision === "block") return { ...reply, reason: `${String(reply.reason ?? "")}\n\n${words}`.trim() };
  return { ...reply, hookSpecificOutput: { hookEventName: event, additionalContext: words } };
}

/** Your answer, the way a PermissionRequest hook gives it. Without one, the prompt in the Claude app keeps waiting. */
export function decisionFor(yes: boolean | undefined) {
  if (yes === undefined) return {};
  return { hookSpecificOutput: { hookEventName: "PermissionRequest", decision: yes ? { behavior: "allow" } : { behavior: "deny", message: "The user said no, from their smart glasses." } } };
}

const same = (a: string, b: string) => timingSafeEqual(createHash("sha256").update(a).digest(), createHash("sha256").update(b).digest());

async function read(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req as AsyncIterable<Buffer>) {
    if ((size += chunk.length) > MOST_BYTES) return undefined;
    chunks.push(chunk);
  }
  try { return JSON.parse(Buffer.concat(chunks).toString("utf8")); } catch { return undefined; }
}

const no = (res: ServerResponse, status: number, message: string) => {
  res.writeHead(status, { "content-type": "application/json", connection: "close" });
  res.end(JSON.stringify({ error: message }));
};

/**
 * Takes in hooks. The plugin sends each one in two ways, because it depends on the thread's network which of them gets
 * through. When both do, only the first counts, and a yes or no goes to both.
 */
function hooks(boards: Boards, hold: number) {
  const done = new Map<string, number>(), asks = new Map<string, { answer: Promise<boolean | undefined>; gone: AbortController; waiting: number }>(), noted = new Set<string>();
  return async (h: Record<string, unknown>, by: { cloud?: string; way: string }, res: ServerResponse): Promise<void> => {
    const r = readHook(h, by.cloud), now = Date.now();
    if (!r) return no(res, 400, "Bad request");
    // Which kinds of reports arrive, and nothing that's in them. It's the only way to see from here if a thread gets through.
    const line = `${r.event} (${by.way})`;
    if (!noted.has(r.session + line)) { if (noted.size > 5000) noted.clear(); noted.add(r.session + line); console.log(`Projects: first ${line} from ${boards.knows(r.session) || r.prompt?.includes("<wake ") ? "a thread" : "a session that isn't in a Project, as far as we know"}`); }
    const once = createHash("sha256").update(JSON.stringify([r.session, r.event, h.prompt_id, h.tool_use_id, h.agent_id, h.file_path, h.stop_hook_active, h.last_assistant_message, h.tool_use_id ? 0 : h.tool_input])).digest("base64url");
    res.writeHead(200, { "content-type": "application/json", "cache-control": "no-store" });
    if (r.event !== "PermissionRequest") {
      for (const [k, at] of done) if (at < now - 60_000) done.delete(k);
      // A file changes again and again under the same name.
      const again = (done.get(once) ?? 0) > now - (r.event === "FileChanged" ? 3000 : 60_000);
      done.set(once, now);
      const words = again ? undefined : boards.report(r);
      res.end(JSON.stringify(answerFor(r.event, words)));
      return;
    }
    let ask = asks.get(once);
    if (!ask) {
      const gone = new AbortController(), helper = typeof h.agent_id === "string" && h.agent_id.length <= 200 ? h.agent_id : undefined;
      if (r.place) boards.report({ event: "FileChanged", session: r.session, place: r.place });
      ask = { gone, waiting: 0, answer: boards.permit({ session: r.session, tool: r.tool ?? "", ...(r.input ? { input: r.input } : {}), ...(helper ? { helper } : {}) }, gone.signal, hold) };
      asks.set(once, ask);
      // The other way can be a moment slower, also when the answer is quick.
      void ask.answer.finally(() => setTimeout(() => asks.delete(once), 10_000).unref());
    }
    const mine = ask;
    mine.waiting++;
    res.on("close", () => { if (!--mine.waiting) mine.gone.abort(); });
    // An OK can take minutes. Spaces in front of the answer mean nothing, and keep everything in between from hanging up.
    res.write(" ");
    const alive = setInterval(() => { if (!res.writableEnded) res.write(" "); }, 15_000);
    try { res.end(JSON.stringify(decisionFor(await mine.answer))); } finally { clearInterval(alive); }
  };
}

export function makeReports(boards: Boards, key: string, hold = HOLD): Server {
  boards.behind(key);
  const hook = hooks(boards, hold);
  let minute = 0, calls = 0;
  const server = createServer(async (req, res) => {
    try {
      const [k = "", what, ...more] = (req.url ?? "/").split("?")[0]!.split("/").filter(Boolean);
      // The same answer to every stranger, whatever they try.
      if (key.length < 32 || !same(k, key) || what !== "hook" || more.length) return no(res, 404, "Not found");
      if (req.method !== "POST") { res.setHeader("allow", "POST"); return no(res, 405, "Method not allowed"); }
      const now = Math.floor(Date.now() / 60_000);
      if (now !== minute) { minute = now; calls = 0; }
      if (++calls > MOST_CALLS) return no(res, 429, "Too many reports");
      const body = await read(req), cloud = String(req.headers["x-glasses-cloud"] ?? "");
      if (!body || typeof body !== "object" || Array.isArray(body)) return no(res, 400, "Bad request");
      await hook(body as Record<string, unknown>, { ...(cloud ? { cloud } : {}), way: /^curl\//.test(req.headers["user-agent"] ?? "") ? "script" : "http" }, res);
    } catch (e) {
      console.error("A report failed:", e instanceof Error ? e.message : e);
      if (!res.headersSent) no(res, 500, "That didn't work"); else res.end();
    }
  });
  server.headersTimeout = 10_000;
  server.requestTimeout = 30_000;
  server.maxConnections = 200;
  return server;
}
