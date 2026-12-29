// The tunnel for the iPhone app's own tests, which run on a Mac: node --import tsx test/tunnel-for-swift.ts <name> <port>
// Leads to this computer, prints its port, and stops when nobody holds its stdin anymore.
import type { AddressInfo } from "node:net";
import { makeTunnel } from "../src/tunnel.ts";

const [name = "", port = ""] = process.argv.slice(2);
const tunnel = makeTunnel(async () => ({ name, port: Number(port), at: "127.0.0.1" }));
tunnel.listen(0, "127.0.0.1", () => console.log((tunnel.address() as AddressInfo).port));
process.stdin.on("end", () => process.exit(0)).resume();
