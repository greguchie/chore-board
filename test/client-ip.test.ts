import type { Request } from "express";
import { describe, expect, it } from "vitest";
import { clientIpFrom } from "../src/middleware/clientIp.js";

// Just enough of an Express request: headers (case-insensitive, like req.get) and the socket.
function request(headers: Record<string, string>, remoteAddress = "100.64.0.7"): Request {
  const lower = Object.fromEntries(Object.entries(headers).map(([k, v]) => [k.toLowerCase(), v]));
  return { get: (name: string) => lower[name.toLowerCase()], socket: { remoteAddress } } as unknown as Request;
}

describe("clientIpFrom", () => {
  it("uses the socket address and ignores client-supplied headers when no header is configured", () => {
    const req = request({ "X-Forwarded-For": "203.0.113.9", "X-Real-IP": "203.0.113.10" });
    expect(clientIpFrom(req, undefined)).toBe("100.64.0.7");
  });

  it("uses the configured proxy header", () => {
    expect(clientIpFrom(request({ "X-Real-IP": "198.51.100.4" }), "x-real-ip")).toBe("198.51.100.4");
    expect(clientIpFrom(request({ "X-Real-IP": "2001:db8::1" }), "x-real-ip")).toBe("2001:db8::1");
  });

  it("never reads X-Forwarded-For, even when it is set", () => {
    const req = request({ "X-Forwarded-For": "203.0.113.9", "X-Real-IP": "198.51.100.4" });
    expect(clientIpFrom(req, "x-real-ip")).toBe("198.51.100.4");
  });

  it.each([
    ["missing", {}],
    ["empty", { "X-Real-IP": "" }],
    ["not an address", { "X-Real-IP": "evil; DROP TABLE" }],
    ["a list", { "X-Real-IP": "198.51.100.4, 203.0.113.9" }],
  ])("falls back to the socket address when the header is %s", (_label, headers) => {
    expect(clientIpFrom(request(headers), "x-real-ip")).toBe("100.64.0.7");
  });
});
