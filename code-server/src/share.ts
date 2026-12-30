// How this computer is shared through Tailscale: privately with your own iPhone, and one address on the internet that
// only takes in reports from your Projects (reports.ts).
//
// Not every network lets a cloud thread out on another port than 443. So that one is for the reports, and the iPhone gets
// port 8443.
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { isMain } from "./main.ts";

export const HELPER_PORT = 8787, REPORTS_PORT = 8788;
/** Where the iPhone finds this computer once Projects are on. Only your own devices can reach it. */
export const PRIVATE_PORT = 8443;
/** Where it comes in without needing this computer's name (tunnel.ts). Funnel only takes 443, 8443 and 10000. */
export const TUNNEL_PORT = 8786;

export type Tailscale = (...args: string[]) => Promise<string>;

const run = promisify(execFile);
export const tailscale: Tailscale = async (...args) => {
  let why: unknown;
  // The Mac app only acts as a command when it's told to, or sees a terminal. The helper has none: it starts with the login.
  const env = { ...process.env, TAILSCALE_BE_CLI: "1" };
  for (const bin of ["tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale"]) {
    try { return (await run(bin, args, { timeout: 20_000, maxBuffer: 20_000_000, env })).stdout; } catch (e) {
      if ((e as NodeJS.ErrnoException).code !== "ENOENT") throw e;
      why ??= e;
    }
  }
  throw why;
};

export interface Shares {
  /** Where your own devices reach the helper. The one on port 8443 first. */
  private: string[];
  /** Where the internet can send reports. */
  reports?: string;
  /** This computer's own Tailscale address and the port of the tunnel, when that's shared: "100.64.0.7:8786". */
  tunnel?: string;
  /** Addresses open to the internet that lead somewhere else. The helper must never be one of them. */
  exposed: { address: string; to: string[]; /** How to close it. */ off: string }[];
  /** What else is shared on port 443, privately. */
  taken: string[];
}

interface ServeConfig { /** The ones that only last as long as their window is open. */ Foreground?: Record<string, ServeConfig | null>; Web?: Record<string, { Handlers?: Record<string, { Proxy?: string; Path?: string; Text?: string }> }>; AllowFunnel?: Record<string, boolean>; TCP?: Record<string, { TCPForward?: string; TerminateTLS?: string } | undefined> }

/** Reads `tailscale serve status --json`. */
export function readShares(json: string): Shares {
  const c = (JSON.parse(json || "{}") ?? {}) as ServeConfig, windows = Object.values(c.Foreground ?? {}).filter((w) => !!w);
  const out: Shares = { private: [], exposed: [], taken: [] };
  // Tailscale can keep an entry here for one that's closed. It counts for whatever comes to that port next, also from a window.
  const open = (at: string) => [c, ...windows].some((w) => w.AllowFunnel?.[at]);
  for (const w of [c, ...windows]) {
    // One that ends with its window is nothing to build on. It only matters if it's open to the internet, or in the way.
    const stays = w === c, close = (how: string) => (stays ? `tailscale funnel ${how} off` : "press Ctrl+C in the Terminal window where Tailscale runs");
    for (const [at, web] of Object.entries(w.Web ?? {})) {
      const port = at.split(":").at(-1)!, address = `https://${port === "443" ? at.replace(/:443$/, "") : at}`;
      const handlers = Object.entries(web?.Handlers ?? {});
      const to = handlers.map(([path, h]) => `${path === "/" ? "" : `${path} to `}${h.Proxy ?? h.Path ?? "text"}`);
      const leads = (p: number) => handlers.length > 0 && handlers.every(([path, h]) => path === "/" && new RegExp(`^(https?://)?(127\\.0\\.0\\.1|localhost):${p}/?$`).test(h.Proxy ?? ""));
      if (open(at)) {
        if (stays && port === "443" && leads(REPORTS_PORT)) out.reports = address; else out.exposed.push({ address, to, off: close(`--https=${port}`) });
      } else if (stays && leads(HELPER_PORT)) out.private.push(address);
      else if (port === "443") out.taken.push(...to);
    }
    // Not a web page, but plain traffic that's passed on.
    for (const [port, tcp] of Object.entries(w.TCP ?? {})) {
      const at = [c, ...windows].flatMap((v) => Object.keys(v.AllowFunnel ?? {})).find((a) => a.endsWith(`:${port}`));
      if (at && open(at) && tcp?.TCPForward) out.exposed.push({ address: `https://${at.replace(/:443$/, "")}`, to: [tcp.TCPForward], off: close(`--${tcp.TerminateTLS ? "tls-terminated-tcp" : "tcp"}=${port}`) });
    }
  }
  out.private.sort((a, b) => Number(b.endsWith(`:${PRIVATE_PORT}`)) - Number(a.endsWith(`:${PRIVATE_PORT}`)));
  return out;
}

/** What to type to share the helper with your own devices. On port 443 it would close the address your Projects report to. */
export const shareCommand = (projects: boolean) => `tailscale serve --bg ${projects ? `--https=${PRIVATE_PORT} ` : ""}${HELPER_PORT}`;

export async function shares(ts: Tailscale = tailscale): Promise<Shares> {
  const json = await ts("serve", "status", "--json"), s = readShares(json);
  const leads = (JSON.parse(json || "{}") as ServeConfig | null)?.TCP?.[TUNNEL_PORT]?.TCPForward;
  if (!new RegExp(`^(tcp://)?(127\\.0\\.0\\.1|localhost):${TUNNEL_PORT}$`).test(leads ?? "")) return s;
  const ips = (JSON.parse(await ts("status", "--json")) as { Self?: { TailscaleIPs?: string[] } | null }).Self?.TailscaleIPs ?? [], ip = ips.find((i) => i.includes(".")) ?? ips[0];
  return ip ? { ...s, tunnel: `${ip.includes(":") ? `[${ip}]` : ip}:${TUNNEL_PORT}` } : s;
}

/** Where the plugin sends what the hooks were told. */
export const hookAddress = (address: string, key: string) => `${address}/${key}/hook`;

// For install.sh: how to share it, or nothing when that's done.
if (isMain(import.meta.url)) {
  const s = await shares().catch(() => undefined);
  if (!s?.private.length) console.log(shareCommand(!!s?.reports));
  // Set up before the iPhone had its own way in.
  else if (s.reports && !s.tunnel) console.log(`tailscale serve --bg --tcp=${TUNNEL_PORT} ${TUNNEL_PORT}`);
}
