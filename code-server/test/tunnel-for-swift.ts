// What the iPhone app's own tests need at the other end. They run on a Mac. Apple's networking only takes a tunnel to a name, never to
// this computer's own addresses, so they go by the computer's name in its network.
//   node --import tsx test/tunnel-for-swift.ts <name> <port>   the tunnel, to a port here that's called by that name
//   node --import tsx test/tunnel-for-swift.ts door <port>     the same port by this computer's name
//   node --import tsx test/tunnel-for-swift.ts wrong <port>    someone else at this computer's name and that port, like at its public address
// Prints where it is, and stops when nobody holds its stdin anymore.
import { createServer as web } from "node:http";
import { connect, createServer, type AddressInfo } from "node:net";
import { hostname, networkInterfaces } from "node:os";
import { makeTunnel } from "../src/tunnel.ts";

const [what = "", port = ""] = process.argv.slice(2), mine = what === "door" || what === "wrong";
const here = mine ? Object.values(networkInterfaces()).flat().find((a) => a?.family === "IPv4" && !a.internal)?.address : "127.0.0.1";
const server = what === "wrong"
  ? web((_q, r) => r.writeHead(404).end())
  : what === "door"
    ? createServer((a) => { const b = connect(Number(port), "127.0.0.1"); a.pipe(b).pipe(a); a.on("error", () => b.destroy()); b.on("error", () => a.destroy()); })
    : makeTunnel(async () => ({ name: what, port: Number(port), at: "127.0.0.1" }));
server.listen(what === "wrong" ? Number(port) : 0, here, () => console.log(`${mine ? hostname() : here}:${(server.address() as AddressInfo).port}`));
process.stdin.on("end", () => process.exit(0)).resume();
