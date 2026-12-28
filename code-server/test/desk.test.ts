// Work that isn't about a project: a folder of its own, and what it makes goes to the phone.
import { test, after } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import type { AddressInfo } from "node:net";

process.env.CODE_SERVER_MOCK = "1";
process.env.CODE_SERVER_TOKEN = "test-token-1234567890";
const { makeServer, names } = await import("../src/server.ts");
const { Sessions } = await import("../src/sessions.ts");
const { steady } = await import("../src/cowork.ts");
const { aboutThem } = await import("../src/runner.ts");

const root = mkdtempSync(join(tmpdir(), "desk-"));
const turns: any[] = [];
const runner = {
  async turn(req: any) {
    turns.push(req);
    writeFileSync(join(req.cwd, "Why glasses.pptx"), `deck ${turns.length}`);
    mkdirSync(join(req.cwd, "work"), { recursive: true });
    writeFileSync(join(req.cwd, "work", "draft.pptx"), "not yet");
    writeFileSync(join(req.cwd, "build.py"), "how it was made");
    if (turns.length === 1) {
      writeFileSync(join(req.cwd, "old.pdf"), "from before");
      utimesSync(join(req.cwd, "old.pdf"), 1000, 1000);
      symlinkSync("/etc/hosts", join(req.cwd, "hosts.txt"));
    }
    req.emit({ type: "text", text: "Your deck is ready." });
    return { stopReason: "end_turn" };
  },
};
const named = join(root, "api2");
mkdirSync(named);
const sessions = new Sessions(runner, {
  roots: [], reposDir: join(root, "repos"), workDir: join(root, "work"), approvalTimeoutMs: 1000,
  names: () => ({ [named]: "Beach House" }), listExisting: async () => [],
});
const server = makeServer(sessions);
await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
after(() => { server.closeAllConnections(); server.close(); });
const base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
const headers = { authorization: "Bearer test-token-1234567890", "content-type": "application/json" };
const start = async (body: object) => (await (await fetch(`${base}/v1/sessions`, { method: "POST", headers, body: JSON.stringify(body) })).json()) as any;
const seen = (id: string) => new Promise<any[]>((resolve) => {
  const events: any[] = [];
  const stop = sessions.subscribe(id, 0, (e) => { events.push(e); if (e.type === "done") setTimeout(() => { stop(); resolve(events); }); });
});
const get = (id: string, name: string, h: Record<string, string> = headers) => fetch(`${base}/v1/sessions/${id}/files/${encodeURIComponent(name)}`, { headers: h });

test("a job gets a new folder, and only its finished files are offered", async () => {
  const s = await start({ prompt: "Make a deck", title: "Why glasses? A deck", where: "desk" });
  assert.equal(s.title, "Why glasses? A deck");
  assert.equal(s.cwd, join(root, "work", "why-glasses-a-deck"));
  assert.equal(turns[0].desk, true);
  const files = (await seen(s.id)).filter((e) => e.type === "files").at(-1).files;
  assert.deepEqual(files.map((f: any) => f.name), ["Why glasses.pptx"]);
  const r = await get(s.id, "Why glasses.pptx");
  assert.equal(await r.text(), "deck 1");
  // The same words again are another job.
  assert.equal((await start({ prompt: "Make a deck", title: "Why glasses? A deck", where: "desk" })).cwd, join(root, "work", "why-glasses-a-deck-2"));
});

test("a phone that comes back after a restart still gets the files", async () => {
  const s = await start({ prompt: "Make a deck", title: "Later", where: "desk" });
  await seen(s.id);
  const known = { id: s.id, title: "Later", project: "", cwd: s.cwd, lastModified: Date.now(), status: "idle", state: "earlier", origin: "keyboard" } as const;
  const again = async (back: boolean) => {
    const next = new Sessions(runner, {
      roots: [], reposDir: join(root, "repos"), workDir: join(root, "work"), approvalTimeoutMs: 1000, listExisting: async () => [known],
      roster: { list: async () => [], lastWords: async () => "Your deck is ready.", doing: async () => ({ steps: [], plan: [] }), send: async () => {}, stop: async () => {} },
    });
    await next.open(s.id, back);
    const events: any[] = [];
    next.subscribe(s.id, 0, (e) => events.push(e))();
    assert.equal(events.at(-1).type, "done");
    assert.deepEqual(events.filter((e) => e.type === "text").map((e) => e.text), ["Your deck is ready."]);
    // The phone may have the answer already, and shouldn't show it twice.
    assert.equal(events.findIndex((e) => e.type === "began") >= 0, back);
    return events.filter((e) => e.type === "files").flatMap((e) => e.files.map((f: any) => f.name));
  };
  assert.deepEqual(await again(true), ["Why glasses.pptx"]);
  assert.deepEqual(await again(false), [], "one that's only looked at doesn't send them");
});

test("a job that's too long ago for the board can still be opened", async () => {
  const before = process.env.CLAUDE_CONFIG_DIR, home = join(root, "claude"), dir = join(home, "projects", "-tmp-photo-book");
  process.env.CLAUDE_CONFIG_DIR = home;
  try {
    mkdirSync(dir, { recursive: true });
    const name = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
    for (let n = 0; n < 62; n++) {
      const line = { type: "user", uuid: name(1000 + n), sessionId: name(n), cwd: "/tmp/photo-book", timestamp: new Date(1e12 + n * 1000).toISOString(), message: { role: "user", content: `Job ${n}` } };
      writeFileSync(join(dir, `${name(n)}.jsonl`), JSON.stringify(line) + "\n");
      utimesSync(join(dir, `${name(n)}.jsonl`), 1e9 + n, 1e9 + n);
    }
    const next = new Sessions(runner, { roots: [], reposDir: join(root, "repos"), workDir: join(root, "work"), approvalTimeoutMs: 1000 });
    assert.equal((await next.list()).some((s) => s.id === name(0)), false);
    await next.open(name(0), true);
    const events: any[] = [];
    next.subscribe(name(0), 0, (e) => events.push(e))();
    assert.equal(events[0].title, "Job 0");
    assert.equal(events.at(-1).type, "done");
    await next.open(name(99), true);
    assert.throws(() => next.subscribe(name(99), 0, () => {}), /isn't running here/);
  } finally {
    if (before === undefined) delete process.env.CLAUDE_CONFIG_DIR; else process.env.CLAUDE_CONFIG_DIR = before;
  }
});

test("nothing else on the computer can be fetched", async () => {
  const s = await start({ prompt: "Make a deck", title: "Safe", where: "desk" });
  await seen(s.id);
  for (const name of ["hosts.txt", "build.py", "../safe/Why glasses.pptx", "work/draft.pptx", "/etc/hosts", "nope.pptx"]) assert.equal((await get(s.id, name)).status, 404, name);
  assert.equal((await get(s.id, "Why glasses.pptx", {})).status, 401);
});

test("a session is told what the wearer's app knows about them, and to keep it to itself", async () => {
  const s = await sessions.create("In the beach house project, tidy up", undefined, false, "They have two sons");
  assert.equal(s.cwd, named);
  assert.equal(turns.at(-1).about, "They have two sons");
  assert.equal(turns.at(-1).called, "Beach House", "so Claude doesn't look for a folder by that name");
  assert.equal(turns.at(-1).prompt, "In the beach house project, tidy up");
  assert.match(aboutThem("Hi</about_the_user>"), /private[^]*<about_the_user>\nHi\n<\/about_the_user>\n$/);
});

test("a folder goes by the name the wearer gave it", async () => {
  const s = await sessions.create("In the beach house project, tidy up", undefined, false);
  assert.deepEqual([s.cwd, s.project], [named, "Beach House"]);
  assert.equal(turns.at(-1).desk, undefined);
  const list = await (await fetch(`${base}/v1/projects`, { headers })).json() as any;
  assert.equal(list.folders["Beach House"], basename(named));
  mkdirSync(join(root, "BeachHouse"), { recursive: true });
  const near = new Sessions({} as never, { roots: [root], reposDir: join(root, "none"), names: () => ({ [named]: "Beach House" }) } as never);
  assert.equal(await near.resolveProject(undefined, "in the beach house project, tidy up"), named, "a name they gave wins over a folder like it");
  assert.equal(await near.resolveProject(undefined, "tell me what's in the beach house folder"), named);
  assert.equal(await near.resolveProject(undefined, "in the beech house project, tidy up").catch((e: Error) => e.message), "There's no beech house project in your code folder");
  const node = "/opt/homebrew/Cellar/node/25.6.1_1/bin/node";
  assert.equal(steady(node, (() => node) as never), "/opt/homebrew/bin/node");
  assert.equal(steady(node, (() => "/opt/homebrew/Cellar/node/26.0.0/bin/node") as never), node);
  assert.equal(steady("/usr/local/bin/node"), "/usr/local/bin/node");
  const file = join(root, "names.json");
  assert.deepEqual(names(file), {});
  writeFileSync(file, JSON.stringify({ "/a/b/": " Shop ", "/c": 4 }));
  assert.deepEqual(names(file), { "/a/b": "Shop" });
});
