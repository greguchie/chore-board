import { config } from "../config.js";
import { logger } from "../logger.js";
import { appleRootCaG3 } from "./apple-root-ca-g3.js";
import { createAppStoreVerifier, parseCertificate, type TrustAnchor } from "./verify.js";

export {
  AppStoreVerificationError,
  type ServerNotification,
  type SignedRenewalInfo,
  type SignedTransaction,
} from "./verify.js";

const log = logger.child({ component: "appstore" });

const anchors: TrustAnchor[] = [
  // Real purchases. Sandbox is trusted in production too: App Review buys
  // with sandbox accounts against the production app. The environment is
  // stored on every subscription, so the two never mix.
  { cert: appleRootCaG3, environments: ["Production", "Sandbox"], appleChain: true },
  // Development: Xcode-signed test purchases, only if certificates are
  // configured (config refuses them in production).
  ...(config.APPSTORE_XCODE_CERTS ?? "")
    .split(",")
    .map((c) => c.trim())
    .filter(Boolean)
    .map((c) => ({ cert: parseCertificate(c), environments: ["Xcode"] })),
];

export const appStore = createAppStoreVerifier({
  bundleId: config.APPSTORE_BUNDLE_ID,
  anchors,
  onUntrustedRoot: (root) => {
    if (config.NODE_ENV === "production") return;
    // A certificate is public, so logging it is safe. It's never trusted automatically.
    log.warn(
      { subject: root.subject, fingerprint: root.fingerprint256, certificate: root.raw.toString("base64") },
      "App Store data signed by an unknown certificate. If this is your Xcode StoreKit testing certificate, add it to APPSTORE_XCODE_CERTS",
    );
  },
});
