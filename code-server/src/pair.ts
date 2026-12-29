// `npm run pair`: shows a QR code. Point the iPhone's camera at it and the app
// connects to this computer: no address or token to type.
import { existsSync, readFileSync } from "node:fs";
import { homedir, hostname } from "node:os";
import { join } from "node:path";
import { isMain } from "./main.ts";
import { HELPER_PORT, PRIVATE_PORT, shares, tailscale, type Tailscale } from "./share.ts";

export function pairingLink(url: string, token: string, name: string): string {
  return `claudeglasses://pair?${new URLSearchParams({ url, token, name })}`.replaceAll("+", "%20");
}

/** The token the server runs with, wherever it was set up. */
export function pairingToken(env = process.env): string | undefined {
  if (env.CODE_SERVER_TOKEN) return env.CODE_SERVER_TOKEN;
  for (const file of [join(homedir(), ".claude-code-server.env"), "/etc/claude-code-server.env"]) {
    try {
      const t = existsSync(file) ? /^CODE_SERVER_TOKEN=(.+)$/m.exec(readFileSync(file, "utf8"))?.[1]?.trim() : undefined;
      if (t) return t;
    } catch { /* not ours to read */ }
  }
  return undefined;
}

/** This computer's private Tailscale address, if it has one. Port 443 may belong to your Projects (open-projects.ts). */
export async function tailscaleURL(ts: Tailscale = tailscale): Promise<string | undefined> {
  const s = await shares(ts).catch(() => undefined);
  if (s?.private[0]) return s.private[0];
  try {
    const dns = (JSON.parse(await ts("status", "--json")) as { Self?: { DNSName?: string } }).Self?.DNSName?.replace(/\.$/, "");
    return dns ? `https://${dns}${s?.connector ? `:${PRIVATE_PORT}` : ""}` : undefined;
  } catch { return undefined; }
}

if (isMain(import.meta.url)) {
  const token = pairingToken();
  if (!token) {
    console.error("No pairing token yet. Set up the server first (deploy/mac/install.sh or deploy/gcp).");
    process.exit(1);
  }
  const url = process.argv[2] ?? await tailscaleURL();
  if (!url?.startsWith("https://")) {
    console.error("Install Tailscale on this computer and your iPhone, sign in on both, then run this again.\nOr pass the server's https address: npm run pair -- https://my-server.example.com");
    process.exit(1);
  }
  const up = await fetch(new URL("/v1/health", url), { signal: AbortSignal.timeout(8000) }).then((r) => r.ok, () => false);
  if (!up) {
    // Taking 443 back would close the address your Projects report to.
    const share = `serve --bg ${new URL(url).port === String(PRIVATE_PORT) ? `--https=${PRIVATE_PORT} ` : ""}${HELPER_PORT}`;
    console.error(`Nothing answered at ${url}, so your iPhone couldn't connect either.\n1. Is the server running? See ~/Library/Logs/claude-code-server.log\n2. Share it with your phone: tailscale ${share}\n   (With the Mac app: /Applications/Tailscale.app/Contents/MacOS/Tailscale ${share})`);
    process.exit(1);
  }
  const { default: qr } = await import("qrcode-terminal");
  qr.generate(pairingLink(url, token, hostname().replace(/\.local$/, "").replaceAll("-", " ")), { small: true });
  console.log(`Point your iPhone's camera at the code to connect the glasses to this computer (${url}).`);
  console.log("Treat it like a password: anyone who scans it can use Claude Code here.");
}
