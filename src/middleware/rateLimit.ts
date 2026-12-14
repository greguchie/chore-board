import { ipKeyGenerator, rateLimit } from "express-rate-limit";
import { config } from "../config.js";
import type { Request } from "express";
import { clientIp } from "./clientIp.js";

// Shared settings: send the modern RateLimit-* headers so clients can see
// how many requests they have left, and drop the old X-RateLimit-* ones.
// Counted per client address (see clientIp.ts); IPv6 addresses are grouped by /56 so one
// client can't dodge the limit by rotating through its own block.
const common = {
  standardHeaders: "draft-7" as const,
  legacyHeaders: false,
  keyGenerator: (req: Request) => ipKeyGenerator(clientIp(req)),
  // X-Forwarded-For is deliberately ignored (clientIp.ts), so don't warn about it.
  validate: { xForwardedForHeader: false },
};

const FIFTEEN_MINUTES = 15 * 60 * 1000;
const ONE_HOUR = 60 * 60 * 1000;

// Safety net for the whole API.
export const apiLimiter = rateLimit({
  ...common,
  windowMs: FIFTEEN_MINUTES,
  limit: config.RATE_LIMIT_API_MAX,
  message: { error: "Too many requests, please slow down" },
});

// Brute-force protection: only FAILED logins count toward the limit.
// Each blocked attempt is logged so a brute-force attack is visible.
export const loginLimiter = rateLimit({
  ...common,
  windowMs: FIFTEEN_MINUTES,
  limit: config.RATE_LIMIT_LOGIN_MAX,
  skipSuccessfulRequests: true,
  message: { error: "Too many failed login attempts, try again in 15 minutes" },
  handler: (req, res, _next, options) => {
    req.log.warn({ ip: clientIp(req) }, 'Login rate limit reached');
    res.status(options.statusCode).json(options.message);
  },
});

// Stops bots from mass-creating accounts.
export const signupLimiter = rateLimit({
  ...common,
  windowMs: ONE_HOUR,
  limit: config.RATE_LIMIT_SIGNUP_MAX,
  message: { error: "Too many accounts created, try again later" },
});