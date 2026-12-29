// What the iPhone app's own tests need at the other end. They run on a Mac, and Apple's networking never takes a tunnel to 127.0.0.1.
//   node --import tsx test/tunnel-for-swift.ts <name> <port>   the tunnel, to a port here that's called by that name
//   node --import tsx test/tunnel-for-swift.ts door <port>     the same port at this computer's address in its network
// Prints where it is, and stops when nobody holds its stdin anymore.
import { connect, createServer, type AddressInfo } from "node:net";
import { networkInterfaces } from "node:os";
import { makeTunnel } from "../src/tunnel.ts";

const [name = "", port = ""] = process.argv.slice(2), door = name === "door";
const here = door ? Object.values(networkInterfaces()).flat().find((a) => a?.family === "IPv4" && !a.internal)?.address : "127.0.0.1";
const server = door
  ? createServer((a) => { const b = connect(Number(port), "127.0.0.1"); a.pipe(b).pipe(a); a.on("error", () => b.destroy()); b.on("error", () => a.destroy()); })
  : makeTunnel(async () => ({ name, port: Number(port), at: "127.0.0.1" }));
server.listen(0, here, () => console.log(`${here}:${(server.address() as AddressInfo).port}`));
process.stdin.on("end", () => process.exit(0)).resume();
