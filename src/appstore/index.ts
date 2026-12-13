import { config } from "../config.js";
import { logger } from "../logger.js";
import { createTransactionVerifier, parseCertificate, type TrustAnchor } from "./verify.js";

export { TransactionVerificationError, type SignedTransaction } from "./verify.js";

const log = logger.child({ component: "appstore" });

// Development: Xcode-signed test purchases, only if certificates are configured
// (config refuses them in production).
const anchors: TrustAnchor[] = (config.APPSTORE_XCODE_CERTS ?? "")
  .split(",")
  .map((c) => c.trim())
  .filter(Boolean)
  .map((c) => ({ cert: parseCertificate(c), environments: ["Xcode"] }));

export const verifySignedTransaction = createTransactionVerifier({
  bundleId: config.APPSTORE_BUNDLE_ID,
  anchors,
  onUntrustedRoot: (root) => {
    if (config.NODE_ENV === "production") return;
    // A certificate is public, so logging it is safe. It's never trusted automatically.
    log.warn(
      { subject: root.subject, fingerprint: root.fingerprint256, certificate: root.raw.toString("base64") },
      "Purchase signed by an unknown certificate. If this is your Xcode StoreKit testing certificate, add it to APPSTORE_XCODE_CERTS",
    );
  },
});
