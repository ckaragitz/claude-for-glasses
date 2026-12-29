// The iPhone's own way to this computer, which needs no name.
//
// While the address for your Projects is open, this computer's Tailscale name also stands for a server on the internet. An
// iPhone that has seen that answer keeps going there, where the helper isn't. So the app comes to this computer's private
// Tailscale address instead, and asks here to be led to the helper (HTTP's CONNECT). From there on everything is as before:
// what goes through is encrypted for this computer's name, so nothing here can read it, and nobody else can pose as it.
//
// It only leads to the one place that your own devices can reach anyway. It listens on this computer only, and Tailscale
// shares it with your own devices (open-projects.ts). Funnel can't open this port to the internet.
import { createServer, type Server } from "node:http";
import { connect, type Socket } from "node:net";
import { PRIVATE_PORT, type Shares } from "./share.ts";

/** Where it leads: this computer's name and port, as your iPhone knows it, and the address that belongs to. */
export interface Home { name: string; port: number; at: string }

export function homeOf(s: Shares | undefined): Home | undefined {
  const mine = s?.private.find((p) => p.endsWith(`:${PRIVATE_PORT}`)), at = s?.tunnel?.replace(/:\d+$/, "").replace(/^\[|\]$/g, "");
  return mine && at ? { name: new URL(mine).hostname, port: PRIVATE_PORT, at } : undefined;
}

/** `count` hears how many connections go through right now. */
export function makeTunnel(home: () => Promise<Home | undefined>, count: (open: number) => void = () => {}): Server {
  let open = 0;
  // The setup asks for this, to be sure that it's not something else that Tailscale would share.
  const server = createServer((_req, res) => { res.writeHead(404, { connection: "close", "x-glasses": "tunnel" }).end(); });
  server.on("connect", async (req, socket: Socket, head: Buffer) => {
    socket.on("error", () => socket.destroy());
    const no = (status: string) => { socket.end(`HTTP/1.1 ${status}\r\ncontent-length: 0\r\nconnection: close\r\n\r\n`); };
    const h = await home().catch(() => undefined);
    if (!h) return no("503 Service Unavailable");
    if ((req.url ?? "").toLowerCase() !== `${h.name.toLowerCase()}:${h.port}`) return no("403 Forbidden");
    if (socket.destroyed) return;
    const there = connect({ host: h.at, port: h.port, timeout: 10_000 });
    let through = false;
    there.on("connect", () => {
      through = true;
      there.setTimeout(0);
      // An iPhone that walks off doesn't say so.
      for (const s of [there, socket]) { s.setKeepAlive(true, 30_000); s.setNoDelay(true); }
      socket.write("HTTP/1.1 200 Connection established\r\n\r\n");
      if (head.length) there.write(head);
      socket.pipe(there).pipe(socket);
      count(++open);
      socket.on("close", () => count(--open));
    });
    there.on("timeout", () => there.destroy());
    there.on("error", () => { if (!through) no("502 Bad Gateway"); });
    // What's still on its way to a slow iPhone gets there first.
    there.on("close", (broke) => { if (through && broke) socket.destroy(); else if (through) socket.end(); else if (!socket.writableEnded) no("502 Bad Gateway"); });
    socket.on("close", () => there.destroy());
  });
  server.headersTimeout = 10_000;
  server.maxConnections = 200;
  return server;
}
