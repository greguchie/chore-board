import { spawn } from "node:child_process";
import type { ApsPayload, Device, PushSender, SendResult } from "./types.js";

// Development only (refused in production by config): delivers a notification
// to the booted iOS Simulator with `xcrun simctl push`, the workaround for not
// having APNs access without a paid Apple Developer account.

export type RunCommand = (command: string, args: string[], input: string) => Promise<void>;

// `device` is a simulator name or UDID; "booted" means the booted one (ambiguous
// when several are booted, so set PUSH_SIMULATOR_DEVICE to pick one).
export function createSimulatorSender(
  bundleId: string,
  device = "booted",
  run: RunCommand = runWithStdin,
): PushSender {
  return {
    async send(target: Device, payload: ApsPayload): Promise<SendResult> {
      if (target.environment !== "simulator") return "skipped";
      try {
        // "-" reads the payload from stdin, so nothing is written to disk.
        await run("xcrun", ["simctl", "push", device, bundleId, "-"], JSON.stringify(payload));
        return "sent";
      } catch {
        return "failed"; // e.g. no simulator is booted
      }
    },
  };
}

function runWithStdin(command: string, args: string[], input: string): Promise<void> {
  return new Promise((resolve, reject) => {
    // Arguments are passed as an array (no shell), so nothing in them is interpreted.
    const child = spawn(command, args, { stdio: ["pipe", "ignore", "pipe"] });
    let stderr = "";
    child.stderr.on("data", (chunk) => (stderr += chunk));
    child.on("error", reject);
    child.on("close", (code) => (code === 0 ? resolve() : reject(new Error(stderr.trim() || `exit ${code}`))));
    child.stdin.end(input);
  });
}
