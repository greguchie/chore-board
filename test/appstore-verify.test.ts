import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import { appleRootCaG3 } from "../src/appstore/apple-root-ca-g3.js";
import { AppStoreVerificationError, createAppStoreVerifier } from "../src/appstore/verify.js";
import { BUNDLE_ID, createTestCa, DAY, notificationPayload, type TestCa, transactionPayload } from "./helpers/appstore-signer.js";

let apple: TestCa;      // stands in for Apple's real PKI
let stranger: TestCa;   // same shape, but nobody trusts it
let plain: TestCa;      // no Apple marker extensions

beforeAll(() => {
  apple = createTestCa({ name: "Apple-like" });
  stranger = createTestCa({ name: "Stranger" });
  plain = createTestCa({ name: "Plain", appleExtensions: false });
});
afterAll(() => [apple, stranger, plain].forEach((ca) => ca.cleanup()));

const verifierTrusting = (...cas: TestCa[]) => {
  const onUntrustedRoot = vi.fn();
  const verifier = createAppStoreVerifier({
    bundleId: BUNDLE_ID,
    anchors: cas.map((ca) => ({ cert: ca.root, environments: ["Production", "Sandbox"], appleChain: true })),
    onUntrustedRoot,
  });
  return { verifier, onUntrustedRoot };
};

const rejects = (promise: Promise<unknown>, reason: string) =>
  expect(promise).rejects.toThrow(new AppStoreVerificationError(reason));

describe("Apple Root CA - G3", () => {
  it("is the real Apple root (fingerprint checked when the module loads)", () => {
    expect(appleRootCaG3.subject).toContain("CN=Apple Root CA - G3");
    expect(appleRootCaG3.verify(appleRootCaG3.publicKey)).toBe(true);
  });
});

describe("transactions", () => {
  it("accepts a Sandbox transaction signed through the pinned chain", async () => {
    const { verifier } = verifierTrusting(apple);
    const payload = transactionPayload();
    const tx = await verifier.transaction(await apple.sign(payload));
    expect(tx.originalTransactionId).toBe(payload.originalTransactionId);
    expect(tx.environment).toBe("Sandbox");
  });

  it("refuses a chain that ends at an unknown root, and reports that root", async () => {
    const { verifier, onUntrustedRoot } = verifierTrusting(apple);
    await rejects(verifier.transaction(await stranger.sign(transactionPayload())), "untrusted root certificate");
    expect(onUntrustedRoot).toHaveBeenCalledOnce();
  });

  it("refuses certificates without Apple's marker extensions, even under a trusted root", async () => {
    const { verifier } = verifierTrusting(plain);
    await rejects(verifier.transaction(await plain.sign(transactionPayload())), "leaf is not an App Store signing certificate");
  });

  it("refuses a shortened chain under Apple's root", async () => {
    const { verifier } = verifierTrusting(apple);
    const jws = await apple.sign(transactionPayload(), { x5c: [apple.chain[2]!] });
    await rejects(verifier.transaction(jws), "unexpected certificate chain length");
  });

  it("refuses a chain whose certificates don't belong together", async () => {
    const { verifier } = verifierTrusting(apple);
    const jws = await apple.sign(transactionPayload(), { x5c: [apple.chain[0]!, stranger.chain[1]!, apple.chain[2]!] });
    await rejects(verifier.transaction(jws), "broken certificate chain");
  });

  it("refuses a tampered payload", async () => {
    const { verifier } = verifierTrusting(apple);
    const [header, , signature] = (await apple.sign(transactionPayload())).split(".");
    const forged = Buffer.from(JSON.stringify(transactionPayload({ expiresDate: Date.now() + 3650 * DAY }))).toString("base64url");
    await rejects(verifier.transaction(`${header}.${forged}.${signature}`), "bad signature");
  });

  it("refuses another app's transaction", async () => {
    const { verifier } = verifierTrusting(apple);
    await rejects(verifier.transaction(await apple.sign(transactionPayload({ bundleId: "com.example.Other" }))), "wrong app");
  });

  it("refuses an environment the root isn't trusted for", async () => {
    const { verifier } = verifierTrusting(apple);
    await rejects(verifier.transaction(await apple.sign(transactionPayload({ environment: "Xcode" }))),
                  "environment not trusted by this certificate");
  });

  it("refuses a signedDate outside the certificates' validity", async () => {
    const { verifier } = verifierTrusting(apple);
    const before = transactionPayload({ signedDate: Date.now() - 2 * DAY });   // certificates were made just now
    await rejects(verifier.transaction(await apple.sign(before)), "certificate expired or not yet valid");
  });

  it("refuses a signedDate in the future", async () => {
    const { verifier } = verifierTrusting(apple);
    const future = transactionPayload({ signedDate: Date.now() + DAY });
    await rejects(verifier.transaction(await apple.sign(future)), "signed in the future");
  });

  it("refuses something that isn't a JWS", async () => {
    const { verifier } = verifierTrusting(apple);
    await rejects(verifier.transaction("hello"), "not a JWS");
  });
});

describe("notifications and renewal info", () => {
  it("accepts a notification for this app", async () => {
    const { verifier } = verifierTrusting(apple);
    const payload = notificationPayload("DID_RENEW", {});
    const notification = await verifier.notification(await apple.sign(payload));
    expect(notification.notificationType).toBe("DID_RENEW");
    expect(notification.notificationUUID).toBe(payload.notificationUUID);
  });

  it("refuses a notification for another app", async () => {
    const { verifier } = verifierTrusting(apple);
    await rejects(verifier.notification(await apple.sign(notificationPayload("DID_RENEW", { bundleId: "com.example.Other" }))),
                  "wrong app");
  });

  it("refuses a notification without data or summary", async () => {
    const { verifier } = verifierTrusting(apple);
    await rejects(verifier.notification(await apple.sign(notificationPayload("DID_RENEW", {}, { data: undefined }))),
                  "missing data");
  });

  it("accepts renewal info and its grace period", async () => {
    const { verifier } = verifierTrusting(apple);
    const grace = Date.now() + 16 * DAY;
    const renewal = await verifier.renewalInfo(await apple.sign({
      originalTransactionId: "1", environment: "Sandbox", gracePeriodExpiresDate: grace, signedDate: Date.now(),
    }));
    expect(renewal.gracePeriodExpiresDate).toBe(grace);
  });
});
