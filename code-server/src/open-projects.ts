// `npm run projects`: lets the threads of your Projects report to this computer, also when they run in the cloud.
//
// It opens one address on the internet that leads to the connector and nothing else, and moves the private address your
// iPhone uses to another port, because the Claude app only calls connectors on 443. `npm run projects off` closes it.
import { execFile } from "node:child_process";
import { existsSync, rmSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { isMain } from "./main.ts";
import { pairingToken } from "./pair.ts";
import { bridgeKey, connectorKey } from "./secrets.ts";
import { CONNECTOR_PORT, connectorLink, HELPER_PORT, PRIVATE_PORT, shares, tailscale, type Shares, type Tailscale } from "./share.ts";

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
  if (s.connector && s.private.some((p) => p.endsWith(`:${PRIVATE_PORT}`))) return s;
  if (s.taken.length) throw new Stopped(`Something else is shared on port 443 of this computer (${s.taken.join(", ")}), and the Claude app only calls connectors there.`);
  if (s.exposed.some((e) => !new URL(e.address).port)) throw new Stopped("Port 443 of this computer is already open to the internet for something else, and the Claude app only calls connectors there.");
  if (!s.private.some((p) => p.endsWith(`:${PRIVATE_PORT}`))) await ts("serve", "--bg", `--https=${PRIVATE_PORT}`, String(HELPER_PORT));
  s = await shares(ts);
  if (!s.private.some((p) => p.endsWith(`:${PRIVATE_PORT}`))) throw new Stopped("Tailscale didn't share the helper on its new port. Nothing else has changed.");
  return s;
}

/** Opens the connector to the internet, and checks that nothing else came along. */
export async function open(ts: Tailscale = tailscale): Promise<string> {
  const before = await shares(ts);
  danger(before);
  if (before.connector) return before.connector;
  if (!before.private.some((p) => p.endsWith(`:${PRIVATE_PORT}`))) throw new Stopped("The iPhone doesn't have its new address yet.");
  // Off first. Otherwise what's private on 443 now would go public along with it.
  const wasPrivate = before.private.some((p) => !new URL(p).port);
  if (wasPrivate) await ts("serve", "--https=443", "off");
  let why: unknown;
  try { await ts("funnel", "--bg", "--https=443", String(CONNECTOR_PORT)); } catch (e) { why = e; }
  const after = await shares(ts);
  if (after.connector && !after.exposed.length) return after.connector;
  // Something else is open now that wasn't before, or nothing is. Either way it goes back to how it was.
  if (after.exposed.length > before.exposed.length) await ts("funnel", "--https=443", "off");
  danger(after);
  if (after.connector) return after.connector;
  if (wasPrivate) await ts("serve", "--bg", String(HELPER_PORT));
  const said = why instanceof Error ? ` It said: ${why.message.split("\n").filter(Boolean).at(-1)?.slice(0, 300)}` : "";
  throw new Stopped(`Tailscale didn't open the address, so nothing has changed for your iPhone.${said}\nIt may need your OK first: run \`tailscale funnel ${CONNECTOR_PORT}\` once and open the link it shows.`);
}

/** Back to how it was: nothing on the internet, and the iPhone's address on both ports. */
export async function close(ts: Tailscale = tailscale) {
  const s = await shares(ts);
  if (s.connector) await ts("funnel", "--https=443", "off");
  const after = await shares(ts);
  if (!after.taken.length && !after.exposed.some((e) => !new URL(e.address).port)) await ts("serve", "--bg", String(HELPER_PORT));
}

/** The plugin as one file, the way claude.ai takes it. */
export async function pack(folder = existsSync(join(homedir(), "Downloads")) ? join(homedir(), "Downloads") : homedir()): Promise<string> {
  const file = join(folder, "glasses-projects.zip");
  // An older one would keep what isn't in the plugin anymore.
  rmSync(file, { force: true });
  await promisify(execFile)("zip", ["-qrX", file, ".", "-x", "*.DS_Store"], { cwd: fileURLToPath(new URL("../projects-plugin", import.meta.url)) });
  return file;
}

/** How the setup stands in the Claude app, as far as the helper can tell. `heard`: when a thread reported last. */
export interface Standing { connected: boolean; heard: number }

interface Guide {
  link: string; plugin?: string | undefined; now: () => Promise<Standing>;
  show: (page: string) => void; say: (s: string) => void;
  /** They pressed Enter since the last time it was asked. */
  onward?: () => boolean;
  wait?: (ms: number) => Promise<void>; patience?: number;
}

/** The two steps in the browser, one at a time, and it says when each one worked. Run again, it only asks for what's missing. */
export async function guide({ link, plugin, now, show, say, onward = () => false, wait = (ms) => new Promise((r) => setTimeout(r, ms)), patience = 30 * 60_000 }: Guide) {
  const until = async (yes: (s: Standing) => boolean, or = () => false) => {
    for (let left = patience; left > 0; left -= 2000) { if (yes(await now()) || or()) return true; await wait(2000); }
    return false;
  };
  const first = await now(), file = plugin ?? "code-server/projects-plugin, as a zip file";
  if (first.heard) {
    return say(`It works: a thread reported to this computer on ${new Date(first.heard).toLocaleString()}.
If newer ones don't, check in the Claude app that the connector Glasses is connected and the plugin glasses-projects is on.
To add them again, here's the connector's link, which you should keep to yourself, and the plugin:
   ${link}
   ${file}\n`);
  }
  const again = "Nothing yet, so this stops waiting. The address stays open. Run this again to go on from here.";
  if (!first.connected) {
    say(`1. The connector. A page opens with everything filled in. Press Add, then Connect if it asks, and keep its name, Glasses.
   If it doesn't open, use this link. Keep it to yourself:
   ${link}
   I'll go on when Claude is connected. If Glasses is connected there already, press Enter.\n`);
    onward();
    show(link);
    if (!await until((s) => s.connected, onward)) return say(again);
    if ((await now()).connected) say("Claude is connected to this computer.\n");
  } else {
    say(`1. The connector. Claude has been connected to this computer. If Glasses isn't in the Claude app anymore, add it with this link.
   Keep the link to yourself:
   ${link}\n`);
  }
  say(`2. The plugin. On ${PLUGINS} choose Add, then Upload plugin, and pick
   ${file}
   It's called glasses-projects there.\n
3. Then write something in a thread of one of your Projects. I'll say so here when it has reported. You can also close this window.\n`);
  show(PLUGINS);
  if (!await until((s) => !!s.heard)) return say(again);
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
      say("Closed. Threads in the cloud can't report to this computer anymore. You can remove the Glasses connector and plugin in the Claude app.");
      if (!ok) say("The helper didn't answer, so it still thinks they're connected. Start it with deploy/mac/install.sh, then run this once more.");
      process.exit(0);
    }
    const up = await fetch(`http://127.0.0.1:${CONNECTOR_PORT}/`, { signal: AbortSignal.timeout(3000) }).then((r) => r.status === 404, () => false);
    if (!up) throw new Stopped("The helper isn't ready for this yet. Update and restart it: deploy/mac/install.sh");
    const s = await prepare();
    if (!s.connector) {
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
    const link = connectorLink(address, connectorKey(token)), plugin = await pack().catch(() => undefined);
    say(`Open: ${address} takes in reports from your Projects, and nothing else.\n`);
    let lost = 0, entered = false;
    const standing = async (): Promise<Standing> => {
      const r = await fetch(`http://127.0.0.1:${HELPER_PORT}/v1/bridge/projects`, { headers: { authorization: `Bearer ${bridgeKey(token)}` } }).catch(() => undefined);
      if (r?.ok) { lost = 0; return await r.json() as Standing; }
      // It may only be restarting.
      if (!r && ++lost < 10) return { connected: false, heard: 0 };
      throw new Stopped(!r ? "The helper doesn't answer anymore, so nothing can report to it. Start it again: deploy/mac/install.sh. Then run this again."
        : r.status === 404 ? "The helper is older than this. Update and restart it: deploy/mac/install.sh. Then run this again."
        : `The helper said no (${r.status}). Restart it with deploy/mac/install.sh, then run this again.`);
    };
    process.stdin.on("data", () => { entered = true; }).on("error", () => {});
    await guide({
      link, plugin, now: standing, say, onward: () => { const e = entered; entered = false; return e; },
      show: (page) => { if (process.platform === "darwin") execFile("open", [page], () => {}); },
    });
    process.exit(0);
  } catch (e) {
    console.error(e instanceof Stopped ? e.message : `Tailscale said no: ${e instanceof Error ? e.message : e}`);
    process.exit(1);
  }
}
