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
  // In the cloud, a repository is a folder in the home folder. The project is called after it until we know its name.
  // Only where a turn begins counts, because a thread can go through other folders in between.
  const cwd = event === "UserPromptSubmit" ? /^\/home\/[\w.-]+\/\w[\w.-]*/.exec(s(h.cwd, 1000) ?? "")?.[0] : undefined;
  if (!event || !/^[A-Za-z0-9][\w-]{5,119}$/.test(session)) return undefined;
  const place = (at && readPlace(at)) || (cloud && /^(?:cse|session)_[A-Za-z0-9]{1,80}$/.test(cloud) ? { cloud } : undefined), settled = at ? readSettled(at) : undefined;
  const prompt = s(h.prompt, MOST_BYTES), tool = s(h.tool_name, 200), kind = s(h.notification_type ?? h.error, 60), why = event === "StopFailure" ? s(h.last_assistant_message, 20_000) : undefined;
  return {
    event, session, ...(prompt ? { prompt } : {}), ...(tool ? { tool } : {}), ...(place ? { place } : {}), ...(settled ? { settled } : {}), ...(kind ? { kind } : {}), ...(why ? { message: why } : {}), ...(cwd ? { cwd } : {}),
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

type Way = "script" | "http";
/** Both copies of a hook start out together, and give up after four seconds. Further apart, they're two hooks. */
const TOGETHER = 5000;
/** One hook, however it came in. `ask` is for a yes or no. It's over when nobody waits for it anymore. */
interface Once { at: number; ways: Set<Way>; ask?: { answer: Promise<boolean | undefined>; gone: AbortController; waiting: number; over?: boolean } }

/**
 * Takes in hooks. The plugin sends each one in two ways, because it depends on the thread's network which of them gets
 * through. When both do, the second one is the same hook again: it doesn't count twice, and only a yes or no goes to both.
 */
function hooks(boards: Boards, hold: number) {
  const seen = new Map<string, Once[]>(), early = new Map<string, { h: Record<string, unknown>; r: Report; way: Way }>(), noted = new Set<string>();
  /** The other way's copy of this one, or a new one. The same thing from the same way is something new. */
  const once = (h: Record<string, unknown>, r: Report, way: Way): { it: Once; again: boolean } => {
    const now = Date.now();
    for (const [k, all] of seen) if (all.every((o) => o.at < now - TOGETHER && !(o.ask && !o.ask.over))) seen.delete(k);
    const id = createHash("sha256").update(JSON.stringify([r.session, r.event, h.prompt_id, h.tool_use_id, h.agent_id, h.file_path, h.stop_hook_active, h.notification_type, h.error, r.tool, r.input, r.prompt, h.last_assistant_message])).digest("base64url");
    const all = seen.get(id) ?? [], before = all.find((o) => !o.ways.has(way) && o.at > now - TOGETHER);
    if (before) { before.ways.add(way); return { it: before, again: true }; }
    const it: Once = { at: now, ways: new Set([way]) };
    seen.set(id, [...all, it].slice(-20));
    return { it, again: false };
  };
  return async (h: Record<string, unknown>, by: { cloud?: string; way: Way }, res: ServerResponse): Promise<void> => {
    const r = readHook(h, by.cloud);
    if (!r) return no(res, 400, "Bad request");
    // Which kinds of reports arrive, and nothing that's in them. It's the only way to see from here if a thread gets through.
    const cloud = !!r.place || boards.cloudy(r.session), line = `${r.event} (${by.way}${cloud ? "" : ", doesn't say that it's in the cloud"})`;
    if (!noted.has(r.session + line)) { if (noted.size > 5000) noted.clear(); noted.add(r.session + line); console.log(`Projects: first ${line} from ${boards.knows(r.session) || r.prompt?.includes("<wake ") ? "a thread" : "a session that isn't in a Project, as far as we know"}`); }
    res.writeHead(200, { "content-type": "application/json", "cache-control": "no-store" });
    // Claude Code on this computer can have the plugin too, and reports in another way. One in the cloud says so with its
    // first file at the latest, right after its prompt, so that one waits for it.
    if (!cloud) {
      if (r.event === "UserPromptSubmit") { early.delete(r.session); early.set(r.session, { h, r, way: by.way }); if (early.size > 50) early.delete(early.keys().next().value!); }
      return void res.end("{}");
    }
    const first = early.get(r.session);
    if (first) {
      early.delete(r.session);
      once(first.h, first.r, first.way);
      boards.report({ ...first.r, ...(r.place ? { place: r.place } : {}) });
    }
    const { it, again } = once(h, r, by.way);
    if (r.event !== "PermissionRequest") return void res.end(JSON.stringify(answerFor(r.event, again ? undefined : boards.report(r))));

    // The same request twice at a time: one yes would be for both, and you'd have seen one. So these are for the Claude app.
    const twins = [...seen.values()].find((all) => all.includes(it))!.filter((o) => o !== it && o.ask && !o.ask.over);
    if (!again && twins.length) {
      console.log("Projects: the same request came twice at a time, so it's for the Claude app. If that's every request, a thread has the plugin twice.");
      for (const o of twins) o.ask!.gone.abort();
      it.ask = { answer: Promise.resolve(undefined), gone: new AbortController(), waiting: 0, over: true };
    }
    if (!it.ask) {
      const gone = new AbortController(), helper = typeof h.agent_id === "string" && h.agent_id.length <= 200 ? h.agent_id : undefined;
      if (r.place) boards.report({ event: "FileChanged", session: r.session, place: r.place });
      const ask: Once["ask"] = { gone, waiting: 0, answer: boards.permit({ session: r.session, tool: r.tool ?? "", ...(r.input ? { input: r.input } : {}), ...(helper ? { helper } : {}) }, gone.signal, hold).finally(() => { ask!.over = true; }) };
      it.ask = ask;
    }
    const ask = it.ask;
    // It has been answered, and the thread went on with that. This could be the next one that's the same.
    if (ask.over) return void res.end("{}");
    ask.waiting++;
    res.on("close", () => { if (!--ask.waiting) ask.gone.abort(); });
    // An OK can take minutes. Spaces in front of the answer mean nothing, and keep everything in between from hanging up.
    res.write(" ");
    const alive = setInterval(() => { if (!res.writableEnded) res.write(" "); }, 15_000);
    try { res.end(JSON.stringify(decisionFor(await ask.answer))); } finally { clearInterval(alive); }
  };
}

/** `keyNow` is asked every time, because the key can be replaced while this runs (open-projects.ts). */
export function makeReports(boards: Boards, keyNow: () => string, hold = HOLD): Server {
  boards.behind(keyNow());
  const hook = hooks(boards, hold);
  let minute = 0, calls = 0;
  const server = createServer(async (req, res) => {
    try {
      const [k = "", what, ...more] = (req.url ?? "/").split("?")[0]!.split("/").filter(Boolean);
      // The same answer to every stranger, whatever they try.
      const key = keyNow();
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
