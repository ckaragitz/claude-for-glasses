// Temporary: which way does Apple's networking really take? Removed before the merge.
import { connect, createServer as tcp, type AddressInfo } from "node:net";
import { createServer } from "node:http";
import { hostname, networkInterfaces } from "node:os";
const ip = Object.values(networkInterfaces()).flat().find((a) => a?.family === "IPv4" && !a.internal)!.address;
const at = (s: { address(): unknown }) => (s.address() as AddressInfo).port;
const real = createServer((_q, r) => r.end("REAL"));
await new Promise<void>((ok) => real.listen(0, "127.0.0.1", ok));
const port = at(real);
const decoy = createServer((_q, r) => r.end("DECOY"));
await new Promise<void>((ok) => decoy.listen(port, ip, ok));
let used = 0;
const proxy = (how: "good" | "hang" | "deny") => tcp((s) => {
  s.on("error", () => {});
  s.once("data", () => {
    if (how === "hang") return;
    if (how === "deny") return void s.end("HTTP/1.1 403 Forbidden\r\ncontent-length: 0\r\n\r\n");
    used++;
    const b = connect(port, "127.0.0.1", () => { s.write("HTTP/1.1 200 OK\r\n\r\n"); s.pipe(b).pipe(s); });
    b.on("error", () => s.destroy());
  });
});
const ways: Record<string, number> = {};
for (const how of ["good", "hang", "deny"] as const) { const p = proxy(how); await new Promise<void>((ok) => p.listen(0, "0.0.0.0", ok)); ways[how] = at(p); }
const tries = await Promise.all(["192.0.2.1", "100.64.0.7", "10.255.255.1", "203.0.113.5"].map((h) => new Promise<string>((ok) => {
  const t = Date.now(), s = connect(8786, h, () => { ok(`${h} CONNECTED ${Date.now() - t} ms`); s.destroy(); });
  s.on("error", (e: NodeJS.ErrnoException) => ok(`${h} ${e.code} ${Date.now() - t} ms`));
  setTimeout(() => { ok(`${h} silent`); s.destroy(); }, 4000);
})));
console.log(JSON.stringify({ ip, host: hostname(), port, ...ways, tries }));
process.stdin.on("end", () => process.exit(0)).resume();
