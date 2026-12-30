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
import { pairingToken, showCode } from "./pair.ts";
import { bridgeKey, newReportsKey, reportsKey } from "./secrets.ts";
import { HELPER_PORT, hookAddress, PRIVATE_PORT, REPORTS_PORT, shares, tailscale, TUNNEL_PORT, type Shares, type Tailscale } from "./share.ts";

const PLUGINS = "https://claude.ai/customize/plugins";

export class Stopped extends Error {}

const danger = (s: Shares) => {
  const helper = s.exposed.find((e) => e.to.some((t) => [HELPER_PORT, TUNNEL_PORT].some((p) => t.includes(`:${p}`))));
  if (helper) throw new Stopped(`Your whole helper is open to the internet at ${helper.address}. Close that first: ${helper.off}`);
};

/** Gives the iPhone its private address on the other port, and a way there that needs no name (tunnel.ts). Nothing changes for it yet. */
export async function prepare(ts: Tailscale = tailscale): Promise<Shares> {
  let s = await shares(ts);
  danger(s);
  const ready = () => s.private.some((p) => p.endsWith(`:${PRIVATE_PORT}`));
  if (s.reports && ready() && s.tunnel) return s;
  if (s.taken.length) throw new Stopped(`Something else is shared on port 443 of this computer (${s.taken.join(", ")}), and your Projects need that one to report to.`);
  if (s.exposed.some((e) => !new URL(e.address).port)) throw new Stopped("Port 443 of this computer is already open to the internet for something else, and your Projects need that one to report to.");
  if (!ready()) await ts("serve", "--bg", `--https=${PRIVATE_PORT}`, String(HELPER_PORT));
  if (!s.tunnel) await ts("serve", "--bg", `--tcp=${TUNNEL_PORT}`, String(TUNNEL_PORT));
  s = await shares(ts);
  if (!ready() || !s.tunnel) throw new Stopped("Tailscale didn't share the helper on its new ports. Nothing else has changed.");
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
  const network = `A Project's threads can't reach this computer until you allow it. In the Claude app, open the
   project's settings, then Environment. Under Cloud environment, pick or add one. Leave its network access at
   Limited, with package managers allowed, and put this under Allowed domains:
   ${new URL(address).host}
   One environment does for all your Projects, but each of them has to use it.`;
  if (heard) return say(`It works: a thread reported to this computer on ${new Date(heard).toLocaleString()}.\n\nTo add the plugin again: ${upload}\n\nFor a project that doesn't show up: ${network}\n`);
  say(`1. The plugin. ${upload}\n\n2. The network. ${network}\n\n3. Then start a new thread there. I'll say so here when it has reported. You can also close this window.\n`);
  show(PLUGINS);
  if (!await until(Math.min(patience, 5 * 60_000))) {
    say("Nothing yet. Only a thread that started after both steps can report, and only in a project that uses that environment.\n");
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
  let renewed = false;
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
    // Whoever has the old key is out from here on, whatever comes next.
    renewed = process.argv[2] === "new-key" && !!reportsKey();
    const key = (process.argv[2] === "new-key" ? "" : reportsKey()) || newReportsKey();
    if (renewed) await helper("opened");
    const led = await fetch(`http://127.0.0.1:${TUNNEL_PORT}/`, { signal: AbortSignal.timeout(3000) }).then((r) => r.headers.get("x-glasses") === "tunnel", () => false);
    if (!led) throw new Stopped(`The helper can't use port ${TUNNEL_PORT}, which your iPhone needs to find this computer. Something else may have it: lsof -i :${TUNNEL_PORT}. Close that, restart the helper with deploy/mac/install.sh, then run this again.`);
    const s = await prepare();
    // The iPhone finds its new way by itself, the next time its app talks to this computer. It has to know it before the address opens,
    // because from then on the name can lead it to the internet.
    if (process.argv[2] !== "now") {
      const found = async (ms: number) => {
        for (const until = Date.now() + ms; ;) {
          const now = await helper("moved");
          if (now.moved) return true;
          if (now.blind) throw new Stopped(`The helper gets no answer from Tailscale, so it can't tell your iPhone where to go. ${s.reports ? "Your iPhone may not find this computer." : "Nothing was opened."} Its log says why: ~/Library/Logs/claude-code-server.log`);
          if (Date.now() > until) return false;
          await new Promise((r) => setTimeout(r, 2000));
        }
      };
      say("Open the Claude app for the glasses on your iPhone, so it can pick up its own way to this computer…");
      let has = await found(20_000);
      if (!has) {
        await showCode(s.private.find((p) => p.endsWith(`:${PRIVATE_PORT}`))!, token, s.tunnel);
        say("Your iPhone hasn't found it yet. Point its camera at this code, and tap Connect in the app. Tailscale has to be on there.\nThe code is like a password, so don't show it to anyone.");
        // When it's open already, waiting longer changes nothing for the iPhone.
        has = await found(s.reports ? 2 * 60_000 : 5 * 60_000);
        if (!has && !s.reports) throw new Stopped("Your iPhone hasn't connected yet, so nothing was opened. Check that Tailscale is on there and that the app is up to date, then run this again. To go on without it: npm run projects now");
      }
      say(has ? "Your iPhone has it." : "Your iPhone hasn't connected yet. This goes on without it. Connect it later with npm run pair.");
      // What it asked for at the old address a moment ago still gets its answer.
      if (!s.reports) await new Promise((r) => setTimeout(r, 5000));
    }
    // It reads the key from its own user's home folder.
    const takes = await fetch(`http://127.0.0.1:${REPORTS_PORT}/${key}/hook`, { signal: AbortSignal.timeout(3000) }).then((r) => r.status === 405, () => false);
    if (!takes) throw new Stopped("The helper doesn't take the key for this. It may run as another user, and this has to run as the same one.");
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
    if (renewed) console.error("The old key is gone, so the plugin you have doesn't report anymore. Once that's fixed, `npm run projects` makes the new one.");
    process.exit(1);
  }
}
