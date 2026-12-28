import { createHmac } from "node:crypto";

/**
 * Terminal sessions report in with this derived key, never the pairing token.
 * It can post progress, raise a question, and read what the wearer shares of their
 * memory, but it can't approve anything, so Claude couldn't use it to say yes to itself.
 */
export function bridgeKey(pairingToken: string) {
  return createHmac("sha256", pairingToken).update("glasses-bridge-v1").digest("hex");
}
