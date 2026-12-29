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

if (isMain(import.meta.url)) {
  const token = pairingToken();
  const say = (s: string) => console.log(s);
  const helper = (path: string) => fetch(`http://127.0.0.1:${HELPER_PORT}/v1/bridge/${path}`, { method: "POST", headers: { authorization: `Bearer ${bridgeKey(token ?? "")}` } })
    .then((r) => r.json() as Promise<{ moved?: boolean; blind?: boolean }>).catch(() => ({ moved: false, blind: false }));
  try {
    if (!token) throw new Stopped("No pairing token yet. Set up the server first (deploy/mac/install.sh).");
    if (process.argv[2] === "off") {
      await close();
      await helper("opened");
      say("Closed. Threads in the cloud can't report to this computer anymore. You can remove the Glasses connector and plugin in the Claude app.");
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
      }
    }
    const address = await open();
    await helper("opened");
    const link = connectorLink(address, connectorKey(token)), plugin = await pack().catch(() => undefined);
    say(`Open: ${address} takes in reports from your Projects, and nothing else.\n
Two more steps, in the browser:
1. The connector. A form opens with everything filled in. Press Add, and keep its name, Glasses.
   If it doesn't open, use this link. Keep it to yourself:
   ${link}
2. The plugin. On ${PLUGINS} choose Add, then Upload plugin, and pick
   ${plugin ?? "code-server/projects-plugin, as a zip file"}\n
Claude Code on this computer gets the plugin too, and has no use for it. Turn it off here once it's added:
   claude plugin disable glasses-projects@synced\n`);
    if (process.platform === "darwin") for (const page of [PLUGINS, link]) execFile("open", [page], () => {});
  } catch (e) {
    console.error(e instanceof Stopped ? e.message : `Tailscale said no: ${e instanceof Error ? e.message : e}`);
    process.exit(1);
  }
}
