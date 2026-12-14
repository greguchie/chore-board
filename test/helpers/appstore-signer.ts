import { execFileSync } from "node:child_process";
import { createPrivateKey, randomUUID, X509Certificate } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { CompactSign } from "jose";

// A throwaway certificate authority shaped like Apple's App Store PKI:
// root -> intermediate -> leaf, with Apple's marker extensions on the
// intermediate and leaf. It signs payloads the way the App Store does (ES256
// JWS with the chain in x5c), so the real verifier can be tested end to end.
// Keys live in a temp folder only for the duration of the test run.

const APPLE_INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";
const APPLE_LEAF_OID = "1.2.840.113635.100.6.11.1";

export type TestCa = {
  root: X509Certificate;
  /** base64 DER, leaf first, as they go in x5c. */
  chain: string[];
  sign(payload: object, options?: { x5c?: string[] }): Promise<string>;
  cleanup(): void;
};

export function createTestCa(options: { appleExtensions?: boolean; name?: string } = {}): TestCa {
  const appleExtensions = options.appleExtensions ?? true;
  const name = options.name ?? "Test";
  const dir = mkdtempSync(join(tmpdir(), "appstore-ca-"));
  const openssl = (...args: string[]) => execFileSync("openssl", args, { cwd: dir, stdio: "pipe" });
  const key = (file: string) => openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", file);

  key("root.key");
  openssl("req", "-x509", "-new", "-key", "root.key", "-subj", `/CN=${name} Root CA`, "-days", "30", "-out", "root.pem",
          "-addext", "basicConstraints=critical,CA:true", "-addext", "keyUsage=critical,keyCertSign,cRLSign");

  const issue = (subject: string, keyFile: string, caCert: string, caKey: string, out: string, extensions: string[]) => {
    key(keyFile);
    openssl("req", "-new", "-key", keyFile, "-subj", `/CN=${subject}`, "-out", `${out}.csr`);
    writeFileSync(join(dir, `${out}.ext`), extensions.join("\n") + "\n");
    openssl("x509", "-req", "-in", `${out}.csr`, "-CA", caCert, "-CAkey", caKey, "-days", "30",
            "-out", `${out}.pem`, "-extfile", `${out}.ext`);
  };
  issue(`${name} Intermediate`, "int.key", "root.pem", "root.key", "int", [
    "basicConstraints=critical,CA:true", "keyUsage=critical,keyCertSign,cRLSign",
    ...(appleExtensions ? [`${APPLE_INTERMEDIATE_OID}=ASN1:NULL`] : []),
  ]);
  issue(`${name} App Store Signing`, "leaf.key", "int.pem", "int.key", "leaf", [
    "basicConstraints=critical,CA:false", "keyUsage=critical,digitalSignature",
    ...(appleExtensions ? [`${APPLE_LEAF_OID}=ASN1:NULL`] : []),
  ]);

  const cert = (file: string) => new X509Certificate(readFileSync(join(dir, file)));
  const chain = ["leaf.pem", "int.pem", "root.pem"].map((f) => cert(f).raw.toString("base64"));
  const leafKey = createPrivateKey(readFileSync(join(dir, "leaf.key")));

  return {
    root: cert("root.pem"),
    chain,
    sign: (payload, signOptions) =>
      new CompactSign(new TextEncoder().encode(JSON.stringify(payload)))
        .setProtectedHeader({ alg: "ES256", x5c: signOptions?.x5c ?? chain })
        .sign(leafKey),
    cleanup: () => rmSync(dir, { recursive: true, force: true }),
  };
}

export const BUNDLE_ID = "com.greguchie.ChoreBoard";
export const MONTHLY = "com.greguchie.ChoreBoard.premium.monthly";
const DAY = 86_400_000;

/** A decoded StoreKit 2 transaction for a Premium subscription. */
export function transactionPayload(overrides: Record<string, unknown> = {}) {
  const now = Date.now();
  const originalTransactionId = String(overrides.originalTransactionId ?? `2000000${Math.floor(Math.random() * 1e9)}`);
  return {
    transactionId: originalTransactionId,
    originalTransactionId,
    bundleId: BUNDLE_ID,
    productId: MONTHLY,
    type: "Auto-Renewable Subscription",
    environment: "Sandbox",
    purchaseDate: now - DAY,
    expiresDate: now + 30 * DAY,
    signedDate: now,
    ...overrides,
  };
}

/** A decoded App Store Server Notification v2 (before its nested JWSs are signed). */
export function notificationPayload(
  notificationType: string,
  data: { signedTransactionInfo?: string; signedRenewalInfo?: string; environment?: string; bundleId?: string },
  overrides: Record<string, unknown> = {},
) {
  return {
    notificationType,
    notificationUUID: randomUUID(),
    version: "2.0",
    signedDate: Date.now(),
    data: { bundleId: BUNDLE_ID, environment: "Sandbox", appAppleId: 1234567890, ...data },
    ...overrides,
  };
}

export { DAY };
