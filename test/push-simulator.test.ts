import { describe, expect, it } from "vitest";
import { createSimulatorSender, type RunCommand } from "../src/push/simulator.js";
import type { ApsPayload, Device } from "../src/push/types.js";

const payload = { aps: { alert: { title: "t", body: "b" }, sound: "default" } } as ApsPayload;
const device = (environment: Device["environment"]) => ({ token: "simulator-x", environment }) as Device;

function recorder() {
  const calls: { command: string; args: string[]; input: string }[] = [];
  const run: RunCommand = async (command, args, input) => {
    calls.push({ command, args, input });
  };
  return { calls, run };
}

describe("simulator push sender", () => {
  it("pushes to the booted simulator by default", async () => {
    const { calls, run } = recorder();
    const result = await createSimulatorSender("com.example.App", undefined, run).send(device("simulator"), payload);
    expect(result).toBe("sent");
    expect(calls[0]!.args).toEqual(["simctl", "push", "booted", "com.example.App", "-"]);
    expect(JSON.parse(calls[0]!.input)).toEqual(payload);
  });

  it("pushes to a named simulator when one is configured", async () => {
    const { calls, run } = recorder();
    await createSimulatorSender("com.example.App", "iPhone 17", run).send(device("simulator"), payload);
    expect(calls[0]!.args[2]).toBe("iPhone 17");
  });

  it("skips real device tokens and reports simctl failures", async () => {
    const { calls, run } = recorder();
    expect(await createSimulatorSender("b", "booted", run).send(device("sandbox"), payload)).toBe("skipped");
    expect(calls).toHaveLength(0);
    const failing: RunCommand = async () => {
      throw new Error("No devices are booted.");
    };
    expect(await createSimulatorSender("b", "booted", failing).send(device("simulator"), payload)).toBe("failed");
  });
});
