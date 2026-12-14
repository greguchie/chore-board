import { X509Certificate } from "node:crypto";
import { compactVerify, decodeProtectedHeader } from "jose";

// The App Store signs everything it hands out as a JWS (ES256): StoreKit 2
// transactions, subscription renewal info, and App Store Server Notifications.
// The header's x5c holds the signing certificate chain, leaf first and root last.
// We trust a JWS only if that chain ends at a root we pinned, and only for the
// environments we pinned it for:
//
// - Apple Root CA - G3 for Sandbox and Production. Like Apple's own
//   App Store Server Library, we also require the chain to be exactly
//   leaf -> Apple intermediate -> root, with Apple's marker extensions on
//   the leaf and intermediate certificates.
// - Xcode's local "StoreKit Testing in Xcode" certificate (development only).

export class AppStoreVerificationError extends Error {}

export type SignedTransaction = {
  transactionId: string;
  originalTransactionId: string;
  bundleId: string;
  productId: string;
  type: string;
  environment: string;
  appAccountToken?: string;
  purchaseDate: number;
  expiresDate?: number;
  revocationDate?: number;
  signedDate: number;
};

export type SignedRenewalInfo = {
  originalTransactionId: string;
  productId?: string;
  environment: string;
  autoRenewStatus?: number;
  /** Set while Apple retries a failed renewal and access continues (billing grace period). */
  gracePeriodExpiresDate?: number;
  signedDate: number;
};

export type ServerNotification = {
  notificationType: string;
  subtype?: string;
  notificationUUID: string;
  version?: string;
  signedDate: number;
  data?: {
    bundleId: string;
    environment: string;
    signedTransactionInfo?: string;
    signedRenewalInfo?: string;
  };
  /** Bulk notifications (e.g. RENEWAL_EXTENSION summaries) carry this instead of data. */
  summary?: { bundleId: string; environment: string };
};

export type TrustAnchor = {
  cert: X509Certificate;
  environments: readonly string[];
  /** Apple's production PKI: enforce the 3-certificate chain and Apple's marker extensions. */
  appleChain?: boolean;
};

/** Accepts PEM or bare base64 DER. */
export function parseCertificate(text: string): X509Certificate {
  const trimmed = text.trim();
  return new X509Certificate(trimmed.startsWith("-----") ? trimmed : Buffer.from(trimmed, "base64"));
}

// Apple marks the certificates it uses for App Store signing with these
// extension OIDs (DER-encoded below, tag + length + value):
// leaf 1.2.840.113635.100.6.11.1, intermediate 1.2.840.113635.100.6.2.1.
const APPLE_LEAF_OID = Buffer.from("060a2a864886f76364060b01", "hex");
const APPLE_INTERMEDIATE_OID = Buffer.from("060a2a864886f76364060201", "hex");
const hasExtension = (cert: X509Certificate, oid: Buffer) => cert.raw.includes(oid);

/** A JWS can't claim to be signed later than this far ahead of our clock. */
const MAX_CLOCK_SKEW_MS = 5 * 60 * 1000;

const fail = (reason: string): never => {
  throw new AppStoreVerificationError(reason);
};

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

export function createAppStoreVerifier(options: {
  bundleId: string;
  anchors: TrustAnchor[];
  now?: () => Date;
  onUntrustedRoot?: (root: X509Certificate) => void;
}) {
  const now = options.now ?? (() => new Date());

  /** Checks the chain and signature, and returns the payload with the anchor that vouched for it. */
  async function verifyJws(jws: string): Promise<{ payload: Record<string, unknown>; anchor: TrustAnchor }> {
    let header: ReturnType<typeof decodeProtectedHeader>;
    try {
      header = decodeProtectedHeader(jws);
    } catch {
      return fail("not a JWS");
    }
    if (header.alg !== "ES256") fail("unexpected algorithm");
    const x5c = header.x5c;
    if (!Array.isArray(x5c) || x5c.length < 1 || x5c.length > 3) fail("missing certificate chain");

    let chain: X509Certificate[] = [];
    try {
      chain = x5c!.map((c) => new X509Certificate(Buffer.from(c, "base64")));
    } catch {
      fail("unreadable certificate");
    }

    // Each certificate must be issued and signed by the next one.
    for (let i = 0; i < chain.length - 1; i++) {
      if (!chain[i]!.checkIssued(chain[i + 1]!) || !chain[i]!.verify(chain[i + 1]!.publicKey)) fail("broken certificate chain");
    }
    const root = chain.at(-1)!;
    if (!root.verify(root.publicKey)) fail("root is not self-signed");
    const anchor = options.anchors.find((a) => a.cert.fingerprint256 === root.fingerprint256);
    if (!anchor) {
      options.onUntrustedRoot?.(root);
      return fail("untrusted root certificate");
    }
    if (anchor.appleChain) {
      if (chain.length !== 3) fail("unexpected certificate chain length");
      if (!hasExtension(chain[0]!, APPLE_LEAF_OID)) fail("leaf is not an App Store signing certificate");
      if (!hasExtension(chain[1]!, APPLE_INTERMEDIATE_OID)) fail("intermediate is not an Apple WWDR certificate");
    }

    let raw: Uint8Array;
    try {
      ({ payload: raw } = await compactVerify(jws, chain[0]!.publicKey, { algorithms: ["ES256"] }));
    } catch {
      return fail("bad signature");
    }
    let payload: unknown;
    try {
      payload = JSON.parse(new TextDecoder().decode(raw));
    } catch {
      return fail("unreadable payload");
    }
    if (!isRecord(payload)) return fail("unreadable payload");

    // The certificates must have been valid when Apple signed this. Like Apple's
    // library (without online revocation checks), we judge that at signedDate, so
    // an old but genuine transaction (e.g. a restore) still verifies after the
    // leaf certificate is renewed. The signature above makes signedDate trustworthy.
    const signedDate = payload.signedDate;
    if (typeof signedDate !== "number") fail("missing signedDate");
    const signedAt = new Date(signedDate as number);
    if (signedAt.getTime() > now().getTime() + MAX_CLOCK_SKEW_MS) fail("signed in the future");
    for (const cert of chain) {
      if (signedAt < new Date(cert.validFrom) || signedAt > new Date(cert.validTo)) fail("certificate expired or not yet valid");
    }
    return { payload, anchor };
  }

  const checkEnvironment = (anchor: TrustAnchor, environment: unknown) => {
    if (typeof environment !== "string" || !anchor.environments.includes(environment)) {
      fail("environment not trusted by this certificate");
    }
  };

  return {
    async transaction(jws: string): Promise<SignedTransaction> {
      const { payload, anchor } = await verifyJws(jws);
      if (typeof payload.transactionId !== "string" || typeof payload.originalTransactionId !== "string" ||
          typeof payload.productId !== "string") fail("missing fields");
      if (payload.bundleId !== options.bundleId) fail("wrong app");
      checkEnvironment(anchor, payload.environment);
      return payload as SignedTransaction;
    },

    async renewalInfo(jws: string): Promise<SignedRenewalInfo> {
      const { payload, anchor } = await verifyJws(jws);
      if (typeof payload.originalTransactionId !== "string") fail("missing fields");
      checkEnvironment(anchor, payload.environment);
      return payload as SignedRenewalInfo;
    },

    async notification(signedPayload: string): Promise<ServerNotification> {
      const { payload, anchor } = await verifyJws(signedPayload);
      if (typeof payload.notificationType !== "string" || typeof payload.notificationUUID !== "string") {
        fail("missing fields");
      }
      const scope = isRecord(payload.data) ? payload.data : isRecord(payload.summary) ? payload.summary : null;
      if (!scope) return fail("missing data");
      if (scope.bundleId !== options.bundleId) fail("wrong app");
      checkEnvironment(anchor, scope.environment);
      return payload as ServerNotification;
    },
  };
}

export type AppStoreVerifier = ReturnType<typeof createAppStoreVerifier>;
