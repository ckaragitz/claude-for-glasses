// `npm run projects`: lets the threads of your Projects report to this computer, also when they run in the cloud.
//
// It opens one address on the internet that takes in reports and nothing else (reports.ts), and moves the private address
// your iPhone uses to another port. Then it makes the plugin that sends them. `npm run projects off` closes it, and
// `npm run projects new-key` makes a new key, so nobody gets in with an older plugin.
import { execFile } from "node:child_process";
import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { isMain } from "./main.ts";
import { pairingToken } from "./pair.ts";
import { bridgeKey, newReportsKey, reportsKey } from "./secrets.ts";
import { HELPER_PORT, hookAddress, PRIVATE_PORT, REPORTS_PORT, shares, tailscale, type Shares, type Tailscale } from "./share.ts";

const PLUGINS = "https://claude.ai/customize/plugins";

export class Stopped extends Error {}

const danger = (s: Shares) => {
  const helper = s.exposed.find((e) => e.to.some((t) => t.includes(`:${HELPER_PORT}`)));
  if (helper) throw new Stopped(`Your whole helper is open to the internet at ${helper.address}. Close that first: tailscale funnel --https=${new URL(helper.address).port || 443} off`);
};

/** Gives the iPhone its private address on the other port. Nothing changes for it yet. */
export async function prepare(ts: Tailscale = tailscale): Promise<Shares> {
  let s = await shares(ts);
  danger(s);
  if (s.reports && s.private.some((p) => p.endsWith(`:${PRIVATE_PORT}`))) return s;
  if (s.taken.length) throw new Stopped(`Something else is shared on port 443 of this computer (${s.taken.join(", ")}), and your Projects need that one to report to.`);
  if (s.exposed.some((e) => !new URL(e.address).port)) throw new Stopped("Port 443 of this computer is already open to the internet for something else, and your Projects need that one to report to.");
  if (!s.private.some((p) => p.endsWith(`:${PRIVATE_PORT}`))) await ts("serve", "--bg", `--https=${PRIVATE_PORT}`, String(HELPER_PORT));
  s = await shares(ts);
  if (!s.private.some((p) => p.endsWith(`:${PRIVATE_PORT}`))) throw new Stopped("Tailscale didn't share the helper on its new port. Nothing else has changed.");
  return s;
}

/** Opens the address for reports to the internet, and checks that nothing else came along. */
export async function open(ts: Tailscale = tailscale): Promise<string> {
  const before = await shares(ts);
  danger(before);
  if (before.reports) return before.reports;
  if (!before.private.some((p) => p.endsWith(`:${PRIVATE_PORT}`))) throw new Stopped("The iPhone doesn't have its new address yet.");
  // Off first. Otherwise what's private on 443 now would go public along with it.
  const wasPrivate = before.private.some((p) => !new URL(p).port);
  if (wasPrivate) await ts("serve", "--https=443", "off");
  let why: unknown;
  try { await ts("funnel", "--bg", "--https=443", String(REPORTS_PORT)); } catch (e) { why = e; }
  const after = await shares(ts);
  if (after.reports && !after.exposed.length) return after.reports;
  // Something else is open now that wasn't before, or nothing is. Either way it goes back to how it was.
  if (after.exposed.length > before.exposed.length) await ts("funnel", "--https=443", "off");
  danger(after);
  if (after.reports) return after.reports;
  if (wasPrivate) await ts("serve", "--bg", String(HELPER_PORT));
  const said = why instanceof Error ? ` It said: ${why.message.split("\n").filter(Boolean).at(-1)?.slice(0, 300)}` : "";
  throw new Stopped(`Tailscale didn't open the address, so nothing has changed for your iPhone.${said}\nIt may need your OK first: run \`tailscale funnel ${REPORTS_PORT}\` once and open the link it shows.`);
}

/** Back to how it was: nothing on the internet, and the iPhone's address on both ports. */
export async function close(ts: Tailscale = tailscale) {
  const s = await shares(ts);
  if (s.reports) await ts("funnel", "--https=443", "off");
  const after = await shares(ts);
  if (!after.taken.length && !after.exposed.some((e) => !new URL(e.address).port)) await ts("serve", "--bg", String(HELPER_PORT));
}

/** The plugin as one file, the way claude.ai takes it, with the address that its reports go to. That holds the key, so the file is private. */
export async function pack(address: string, folder = existsSync(join(homedir(), "Downloads")) ? join(homedir(), "Downloads") : homedir()): Promise<string> {
  // Only you can look into a folder that's made this way.
  const file = join(folder, "glasses-projects.zip"), all = mkdtempSync(join(tmpdir(), "glasses-projects-")), copy = join(all, "plugin"), zip = join(all, "plugin.zip");
  try {
    cpSync(fileURLToPath(new URL("../projects-plugin", import.meta.url)), copy, { recursive: true, filter: (f) => !f.endsWith(".DS_Store") });
    const hooks = join(copy, "hooks/hooks.json");
    writeFileSync(hooks, readFileSync(hooks, "utf8").replaceAll("https://glasses.invalid/hook", address));
    writeFileSync(join(copy, "scripts/address"), `url = "${address}"\n`);
    await promisify(execFile)("zip", ["-qrX", zip, "."], { cwd: copy });
    rmSync(file, { force: true });
    writeFileSync(file, readFileSync(zip), { mode: 0o600, flag: "wx" });
  } catch (e) {
    const { code, path, message } = e as NodeJS.ErrnoException;
    throw new Stopped(code === "ENOENT" && path === "zip" ? "The plugin couldn't be made, because the zip command is missing here. Install zip and run this again."
      : `The plugin couldn't be made, so run this again when that's fixed. It said: ${message}`);
  } finally { rmSync(all, { recursive: true, force: true }); }
  return file;
}

/** How the setup stands, as far as the helper can tell. `heard`: when a thread reported last. */
export interface Standing { heard: number; direct?: boolean }

interface Guide {
  /** Where the internet reaches this computer. */
  address: string; plugin: string; now: () => Promise<Standing>;
  show: (page: string) => void; say: (s: string) => void;
  wait?: (ms: number) => Promise<void>; patience?: number;
}

/** What's left to do in the browser, and it says when it worked. */
export async function guide({ address, plugin, now, show, say, wait = (ms) => new Promise((r) => setTimeout(r, ms)), patience = 30 * 60_000 }: Guide) {
  const until = async (ms: number) => {
    for (let left = ms; left > 0; left -= 2000) { if ((await now()).heard) return true; await wait(2000); }
    return false;
  };
  const { heard } = await now();
  const upload = `On ${PLUGINS} choose Add, then Upload plugin, and pick
   ${plugin}
   If there's a glasses-projects already, remove that one first. Keep the file to yourself: it holds the key to this address.`;
  const network = `The network that your threads run in may not let them reach this computer. In the Claude app, open the
   project's settings, then Cloud environment. Pick or add one, and add this under Allowed domains:
   ${new URL(address).host}
   New threads use it from then on.`;
  if (heard) return say(`It works: a thread reported to this computer on ${new Date(heard).toLocaleString()}.\n\nTo add the plugin again: ${upload}\n\nIf newer threads don't report: ${network}\n`);
  say(`1. The plugin. ${upload}\n\n2. Then start a new thread in one of your Projects. I'll say so here when it has reported. You can also close this window.\n`);
  show(PLUGINS);
  if (!await until(Math.min(patience, 5 * 60_000))) {
    say(`Nothing yet. If you've started a new thread since you added the plugin: ${network}\n`);
    if (!await until(patience - 5 * 60_000)) return say("Nothing yet, so this stops waiting. The address stays open. Run this again to go on from here.");
  }
  say(`It works: a thread has reported. It's on your iPhone and glasses now.\n
Claude Code on this computer gets the plugin too, and has no use for it. To turn it off here:
   claude plugin disable glasses-projects@synced\n`);
}

if (isMain(import.meta.url)) {
  const token = pairingToken();
  const say = (s: string) => console.log(s);
  const helper = (path: string) => fetch(`http://127.0.0.1:${HELPER_PORT}/v1/bridge/${path}`, { method: "POST", headers: { authorization: `Bearer ${bridgeKey(token ?? "")}` } })
    .then(async (r) => (r.ok ? await r.json() : {}) as { ok?: boolean; moved?: boolean; blind?: boolean }).catch(() => ({} as { ok?: boolean; moved?: boolean; blind?: boolean }));
  try {
    if (!token) throw new Stopped("No pairing token yet. Set up the server first (deploy/mac/install.sh).");
    if (process.argv[2] === "off") {
      await close();
      const { ok } = await helper("closed");
      say("Closed. Threads in the cloud can't report to this computer anymore. You can remove the glasses-projects plugin in the Claude app.");
      if (!ok) say("The helper didn't answer, so your iPhone still says that they're connected. Start it with deploy/mac/install.sh, then run this once more.");
      process.exit(0);
    }
    const up = await fetch(`http://127.0.0.1:${REPORTS_PORT}/`, { signal: AbortSignal.timeout(3000) }).then((r) => r.status === 404, () => false);
    if (!up) throw new Stopped("The helper isn't ready for this yet. Update and restart it: deploy/mac/install.sh");
    let lost = 0;
    const standing = async (): Promise<Standing> => {
      const r = await fetch(`http://127.0.0.1:${HELPER_PORT}/v1/bridge/projects`, { headers: { authorization: `Bearer ${bridgeKey(token)}` } }).catch(() => undefined);
      const now = r?.ok ? await r.json() as Standing : undefined;
      if (now?.direct) { lost = 0; return now; }
      // It may only be restarting.
      if (!r && ++lost < 10) return { heard: 0 };
      throw new Stopped(!r ? "The helper doesn't answer anymore, so nothing can report to it. Start it again: deploy/mac/install.sh. Then run this again."
        : now || r.status === 404 ? "The helper is older than this. Update and restart it: deploy/mac/install.sh. Then run this again."
        : `The helper said no (${r.status}). Restart it with deploy/mac/install.sh, then run this again.`);
    };
    // Before anything changes.
    await standing();
    const key = (process.argv[2] === "new-key" ? "" : reportsKey()) || newReportsKey();
    // It reads the key from its own user's home folder.
    const takes = await fetch(`http://127.0.0.1:${REPORTS_PORT}/${key}/hook`, { signal: AbortSignal.timeout(3000) }).then((r) => r.status === 405, () => false);
    if (!takes) throw new Stopped("The helper doesn't take the key for this. It may run as another user, and this has to run as the same one.");
    const s = await prepare();
    if (!s.reports) {
      // The iPhone moves by itself, the next time its app talks to this computer.
      if (process.argv[2] !== "now") {
        say("Open the Claude app for the glasses on your iPhone, so it can pick up this computer's new private address…");
        const until = Date.now() + 5 * 60_000;
        for (let now = await helper("moved"); !now.moved; now = await helper("moved")) {
          if (now.blind) throw new Stopped("The helper gets no answer from Tailscale, so it can't give your iPhone the new address. Nothing was opened. Its log says why: ~/Library/Logs/claude-code-server.log");
          if (Date.now() > until) throw new Stopped("Your iPhone hasn't picked it up yet, so nothing was opened. Run this again with the app open, or `npm run projects now` and then pair again with `npm run pair`.");
          await new Promise((r) => setTimeout(r, 2000));
        }
        say("Your iPhone has it.");
        // What it asked for at the old address a moment ago still gets its answer.
        await new Promise((r) => setTimeout(r, 5000));
      }
    }
    const address = await open();
    await helper("opened");
    const plugin = await pack(hookAddress(address, key));
    say(`Open: ${address} takes in reports from your Projects, and nothing else.\n`);
    await guide({
      address, plugin, now: standing, say,
      show: (page) => { if (process.platform === "darwin") execFile("open", [page], () => {}); },
    });
    process.exit(0);
  } catch (e) {
    console.error(e instanceof Stopped ? e.message : `Tailscale said no: ${e instanceof Error ? e.message : e}`);
    process.exit(1);
  }
}
