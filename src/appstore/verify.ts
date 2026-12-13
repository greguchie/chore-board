import { X509Certificate } from "node:crypto";
import { compactVerify, decodeProtectedHeader } from "jose";

// StoreKit 2 signs every transaction as a JWS (ES256). The header's x5c holds
// the signing certificate chain: leaf first, root last. We trust a transaction
// only if that chain ends at a certificate we pinned for its environment.
//
// Today the only anchor is Xcode's local "StoreKit Testing in Xcode" certificate
// (development). Apple Root CA - G3 for Sandbox/Production arrives with the paid
// developer account, together with Apple's extra intermediate/leaf checks.

export class TransactionVerificationError extends Error {}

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

export type TrustAnchor = { cert: X509Certificate; environments: readonly string[] };

/** Accepts PEM or bare base64 DER. */
export function parseCertificate(text: string): X509Certificate {
  const trimmed = text.trim();
  return new X509Certificate(trimmed.startsWith("-----") ? trimmed : Buffer.from(trimmed, "base64"));
}

const fail = (reason: string): never => {
  throw new TransactionVerificationError(reason);
};

export function createTransactionVerifier(options: {
  bundleId: string;
  anchors: TrustAnchor[];
  now?: () => Date;
  onUntrustedRoot?: (root: X509Certificate) => void;
}) {
  const now = options.now ?? (() => new Date());

  return async function verifySignedTransaction(jws: string): Promise<SignedTransaction> {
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

    const time = now();
    for (const cert of chain) {
      if (time < new Date(cert.validFrom) || time > new Date(cert.validTo)) fail("certificate expired or not yet valid");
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
      fail("untrusted root certificate");
    }

    let payload: Uint8Array;
    try {
      ({ payload } = await compactVerify(jws, chain[0]!.publicKey, { algorithms: ["ES256"] }));
    } catch {
      return fail("bad signature");
    }

    let tx: SignedTransaction;
    try {
      tx = JSON.parse(new TextDecoder().decode(payload));
    } catch {
      return fail("unreadable payload");
    }
    if (typeof tx.transactionId !== "string" || typeof tx.originalTransactionId !== "string" ||
        typeof tx.productId !== "string" || typeof tx.environment !== "string") fail("missing fields");
    if (tx.bundleId !== options.bundleId) fail("wrong app");
    if (!anchor!.environments.includes(tx.environment)) fail("environment not trusted by this certificate");
    return tx;
  };
}
