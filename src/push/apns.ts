import http2 from "node:http2";
import { importPKCS8, SignJWT } from "jose";
import { logger } from "../logger.js";
import type { ApsPayload, Device, PushSender, SendResult } from "./types.js";

// Apple Push Notification service over HTTP/2, with token-based auth:
// a short JWT signed (ES256) with the .p8 key from the Apple Developer account.

const DEFAULT_HOSTS = {
  sandbox: "https://api.sandbox.push.apple.com", // apps built from Xcode
  production: "https://api.push.apple.com", // TestFlight and App Store builds
};
// Apple rejects provider tokens older than an hour and throttles ones refreshed
// more often than every 20 minutes, so reuse each one for 50 minutes.
const PROVIDER_TOKEN_TTL_MS = 50 * 60 * 1000;
const REQUEST_TIMEOUT_MS = 10_000;

export type ApnsOptions = {
  keyId: string;
  teamId: string;
  privateKey: string; // PEM contents of the .p8 file
  bundleId: string;
  /** Overrides for tests (a local fake APNs server). */
  hosts?: { sandbox: string; production: string };
  tls?: http2.SecureClientSessionOptions;
};

export function createApnsSender(options: ApnsOptions): PushSender & { close(): void } {
  const hosts = options.hosts ?? DEFAULT_HOSTS;
  const sessions = new Map<string, http2.ClientHttp2Session>();
  let providerToken: { value: string; createdAt: number } | null = null;
  const log = logger.child({ component: "apns" });

  async function currentProviderToken(): Promise<string> {
    if (providerToken && Date.now() - providerToken.createdAt < PROVIDER_TOKEN_TTL_MS) {
      return providerToken.value;
    }
    const key = await importPKCS8(options.privateKey, "ES256");
    const value = await new SignJWT({})
      .setProtectedHeader({ alg: "ES256", kid: options.keyId })
      .setIssuer(options.teamId)
      .setIssuedAt()
      .sign(key);
    providerToken = { value, createdAt: Date.now() };
    return value;
  }

  // One long-lived HTTP/2 connection per host, as Apple recommends.
  function session(origin: string): http2.ClientHttp2Session {
    const existing = sessions.get(origin);
    if (existing && !existing.closed && !existing.destroyed) return existing;
    const client = http2.connect(origin, options.tls);
    client.on("error", (err) => log.warn({ err }, "APNs connection error"));
    client.on("close", () => sessions.delete(origin));
    client.unref(); // an idle push connection shouldn't keep the process alive
    sessions.set(origin, client);
    return client;
  }

  async function send(device: Device, payload: ApsPayload): Promise<SendResult> {
    if (device.environment === "simulator") return "skipped";
    const token = await currentProviderToken();
    const client = session(hosts[device.environment]);

    const { status, body } = await new Promise<{ status: number; body: string }>((resolve, reject) => {
      const request = client.request({
        ":method": "POST",
        ":path": `/3/device/${device.token}`,
        authorization: `bearer ${token}`,
        "apns-topic": options.bundleId,
        "apns-push-type": "alert",
        "apns-priority": "10", // deliver now
        "content-type": "application/json",
      });
      let status = 0;
      let body = "";
      request.setEncoding("utf8");
      request.on("response", (headers) => {
        status = Number(headers[":status"]);
      });
      request.on("data", (chunk: string) => {
        body += chunk;
      });
      request.on("end", () => resolve({ status, body }));
      request.on("error", reject);
      request.setTimeout(REQUEST_TIMEOUT_MS, () => {
        request.close(http2.constants.NGHTTP2_CANCEL);
        reject(new Error("APNs request timed out"));
      });
      request.end(JSON.stringify(payload));
    });

    if (status === 200) return "sent";
    let reason: string | undefined;
    try {
      reason = (JSON.parse(body) as { reason?: string }).reason;
    } catch {
      // Apple always sends JSON on errors; ignore anything else.
    }
    // The app was deleted or the token belongs to another app/environment: forget it.
    if (status === 410 || (status === 400 && (reason === "BadDeviceToken" || reason === "DeviceTokenNotForTopic"))) {
      return "invalid-token";
    }
    if (status === 403 && reason === "ExpiredProviderToken") providerToken = null; // re-sign next time
    log.warn({ status, reason }, "APNs rejected a notification");
    return "failed";
  }

  return {
    send,
    close() {
      for (const client of sessions.values()) client.close();
      sessions.clear();
    },
  };
}
