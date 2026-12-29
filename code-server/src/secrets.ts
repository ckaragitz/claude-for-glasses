import { createHmac } from "node:crypto";

/**
 * Terminal sessions report in with this derived key, never the pairing token.
 * It can post progress, raise a question, and read what the wearer shares of their
 * memory, but it can't approve anything, so Claude couldn't use it to say yes to itself.
 */
export function bridgeKey(pairingToken: string) {
  return createHmac("sha256", pairingToken).update("glasses-bridge-v1").digest("hex");
}

/**
 * The secret part of the one address that's open to the internet (connector.ts). It only takes in reports from the
 * threads of your Projects. Nothing about this computer or the pairing token can be worked out from it.
 */
export function connectorKey(pairingToken: string) {
  return createHmac("sha256", pairingToken).update("glasses-connector-v1").digest("hex");
}
