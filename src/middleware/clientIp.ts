import { isIP } from "node:net";
import type { Request } from "express";
import { config } from "../config.js";

/**
 * The address of the client that made the request, used for rate limiting and logs.
 *
 * With `header` set (CLIENT_IP_HEADER), the value comes from that single header, which
 * must be one a reverse proxy in front of the API always overwrites: Railway's edge
 * sets `X-Real-IP` to the address it sees. Otherwise it's the socket's peer address,
 * and no client-supplied header is trusted. X-Forwarded-For isn't used: on Railway
 * the caller's own value is passed through and the number of hops varies, so it can't
 * be trusted safely.
 */
export function clientIpFrom(req: Request, header: string | undefined): string {
  if (header) {
    const value = req.get(header)?.trim();
    if (value && isIP(value)) return value;
  }
  return req.socket.remoteAddress ?? "unknown";
}

export const clientIp = (req: Request) => clientIpFrom(req, config.CLIENT_IP_HEADER);
