import { config } from "../config.js";
import { pool } from "../db.js";
import { logger } from "../logger.js";
import { createApnsSender } from "./apns.js";
import { createSimulatorSender } from "./simulator.js";
import { buildPayload, type Device, type PushMessage, type PushSender, type SendResult } from "./types.js";

const log = logger.child({ component: "push" });

// Default driver: write the notification to the log instead of sending it.
const logSender: PushSender = {
  async send(device, payload) {
    log.info({ environment: device.environment, alert: payload.aps.alert, url: payload.url }, "Push (log driver)");
    return "skipped";
  },
};

// Open HTTP/2 sessions to Apple (apns driver only), closed on shutdown.
let closeSender: () => void = () => {};

function makeSender(): (device: Device) => PushSender {
  switch (config.PUSH_DRIVER) {
    case "simulator": {
      const simulator = createSimulatorSender(config.APNS_BUNDLE_ID, config.PUSH_SIMULATOR_DEVICE);
      return (device) => (device.environment === "simulator" ? simulator : logSender);
    }
    case "apns": {
      // config guarantees these are set when PUSH_DRIVER=apns.
      const apns = createApnsSender({
        keyId: config.APNS_KEY_ID!,
        teamId: config.APNS_TEAM_ID!,
        privateKey: config.APNS_PRIVATE_KEY!.replaceAll("\\n", "\n"),
        bundleId: config.APNS_BUNDLE_ID,
      });
      closeSender = () => apns.close();
      return (device) => (device.environment === "simulator" ? logSender : apns);
    }
    case "log":
      return () => logSender;
  }
}

const senderFor = makeSender();

/** Shutdown: close any open connection to Apple. */
export function closePush(): void {
  closeSender();
}

/** Sends to every device the user has registered, and forgets devices Apple says are gone. */
export async function sendToUser(userId: string, message: PushMessage): Promise<Record<SendResult, number>> {
  const { rows: devices } = await pool.query<Device>(
    "SELECT token, environment FROM device_tokens WHERE user_id = $1",
    [userId],
  );
  const payload = buildPayload(message);
  const results = await Promise.all(
    devices.map((device) =>
      senderFor(device)
        .send(device, payload)
        .catch((err: unknown): SendResult => {
          log.warn({ err, environment: device.environment }, "Push failed");
          return "failed";
        }),
    ),
  );

  const invalid = devices.filter((_, i) => results[i] === "invalid-token").map((d) => d.token);
  if (invalid.length > 0) {
    await pool.query("DELETE FROM device_tokens WHERE token = ANY($1)", [invalid]);
  }

  const counts: Record<SendResult, number> = { sent: 0, "invalid-token": 0, skipped: 0, failed: 0 };
  for (const result of results) counts[result] += 1;
  // Counts only: tokens and message text stay out of the logs.
  log.info({ userId, devices: devices.length, ...counts }, "Push delivered");
  return counts;
}
