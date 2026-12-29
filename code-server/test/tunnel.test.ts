// The iPhone's own way to this computer: it leads to the helper, and nowhere else.
import { test, after } from "node:test";
import assert from "node:assert/strict";
import { connect, createServer, type AddressInfo, type Server, type Socket } from "node:net";
import { homeOf, makeTunnel, type Home } from "../src/tunnel.ts";

const servers: Server[] = [], sockets: Socket[] = [];
after(() => { for (const s of sockets) s.destroy(); for (const s of servers) s.close(); });
const listen = async (s: Server) => {
  servers.push(s);
  s.on("connection", (c: Socket) => { sockets.push(c); c.on("error", () => {}); });
  await new Promise<void>((r) => s.listen(0, "127.0.0.1", r));
  return (s.address() as AddressInfo).port;
};
/** Says something, and gives back everything that comes until `enough`. */
const say = (port: number, text: string, enough: (s: string) => boolean = () => false) => new Promise<{ heard: string; socket: Socket }>((resolve) => {
  const socket = connect(port, "127.0.0.1", () => socket.write(text));
  let heard = "";
  sockets.push(socket);
  socket.on("data", (d) => { heard += d; if (enough(heard)) resolve({ heard, socket }); });
  socket.on("error", () => {});
  socket.on("close", () => resolve({ heard, socket }));
});

test("the tunnel leads to the helper by this computer's name, both ways", async () => {
  let gone = 0;
  const open: number[] = [];
  const helper = await listen(createServer((c) => { c.on("data", (d) => c.write(`you said ${d}`)); c.on("close", () => gone++); }));
  const port = await listen(makeTunnel(async () => ({ name: "mac.example.ts.net", port: helper, at: "127.0.0.1" }), (n) => open.push(n)));
  const { heard, socket } = await say(port, `CONNECT Mac.example.ts.net:${helper} HTTP/1.1\r\nhost: mac.example.ts.net\r\n\r\nhi`, (s) => s.includes("you said"));
  assert.equal(heard, "HTTP/1.1 200 Connection established\r\n\r\nyou said hi");
  const more = new Promise((r) => socket.once("data", (d) => r(String(d))));
  socket.write("again");
  assert.equal(await more, "you said again");
  socket.destroy();
  for (let i = 0; i < 400 && !(gone && open.length > 1); i++) await new Promise((r) => setTimeout(r, 5));
  assert.equal(gone, 1, "hanging up reaches the other end");
  assert.deepEqual(open, [1, 0]);
});

test("a slow iPhone gets everything, also when the other end is done", async () => {
  const all = 8_000_000, helper = await listen(createServer((c) => { c.end(Buffer.alloc(all, "x")); }));
  const port = await listen(makeTunnel(async () => ({ name: "mac.example.ts.net", port: helper, at: "127.0.0.1" })));
  const slow = async () => {
    const s = connect(port, "127.0.0.1", () => s.write(`CONNECT mac.example.ts.net:${helper} HTTP/1.1\r\nhost: x\r\n\r\n`));
    sockets.push(s);
    let got = 0;
    for await (const d of s) { got += (d as Buffer).length; if (Math.random() < 0.1) await new Promise((r) => setTimeout(r, 1)); }
    return got - "HTTP/1.1 200 Connection established\r\n\r\n".length;
  };
  assert.deepEqual([...new Set(await Promise.all(Array.from({ length: 12 }, slow)))], [all]);
});

test("the tunnel leads nowhere else", async () => {
  let home: Home | undefined = { name: "mac.example.ts.net", port: 8443, at: "127.0.0.1" }, used = 0;
  const other = await listen(createServer((c) => { c.end("private"); })), port = await listen(makeTunnel(async () => home, () => used++));
  const status = async (line: string) => (await say(port, `${line}\r\nhost: x\r\n\r\n`)).heard.split("\r\n")[0];
  for (const to of [`mac.example.ts.net:${other}`, `127.0.0.1:${other}`, "mac.example.ts.net:8787", "mac.example.ts.net", "mac.example.ts.net:8443.evil.example:8443", "evil.example:8443"]) assert.equal(await status(`CONNECT ${to} HTTP/1.1`), "HTTP/1.1 403 Forbidden", to);
  assert.equal(await status(`GET http://127.0.0.1:${other}/ HTTP/1.1`), "HTTP/1.1 404 Not Found");
  home = undefined;
  assert.equal(await status("CONNECT mac.example.ts.net:8443 HTTP/1.1"), "HTTP/1.1 503 Service Unavailable", "Tailscale didn't answer yet");
  // Nobody's there.
  const free = await listen(createServer());
  await new Promise((r) => servers.at(-1)!.close(r));
  home = { name: "mac.example.ts.net", port: free, at: "127.0.0.1" };
  assert.equal(await status(`CONNECT mac.example.ts.net:${free} HTTP/1.1`), "HTTP/1.1 502 Bad Gateway");
  assert.equal(used, 0);
});

test("the tunnel only knows the way when Tailscale shares both ends", () => {
  const s = { private: ["https://mac.example.ts.net:8443", "https://mac.example.ts.net"], exposed: [], taken: [] };
  assert.deepEqual(homeOf({ ...s, tunnel: "100.64.0.7:8786" }), { name: "mac.example.ts.net", port: 8443, at: "100.64.0.7" });
  assert.deepEqual(homeOf({ ...s, tunnel: "[fd7a:115c:a1e0::7]:8786" })?.at, "fd7a:115c:a1e0::7");
  assert.equal(homeOf(s), undefined);
  assert.equal(homeOf({ ...s, private: ["https://mac.example.ts.net"], tunnel: "100.64.0.7:8786" }), undefined);
  assert.equal(homeOf(undefined), undefined);
});
