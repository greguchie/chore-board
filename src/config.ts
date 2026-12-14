import { z } from "zod";

// Every setting the app needs, validated once at startup.
// If anything is missing or invalid, the app refuses to start.
const envSchema = z.object({
  NODE_ENV: z
    .enum(["development", "test", "production"])
    .default("development"),
  PORT: z.coerce.number().int().positive().default(3000),
  DATABASE_URL: z
    .string()
    .regex(/^postgres(ql)?:\/\//, "must be a postgres:// connection string"),
  // Signs access tokens (JWTs). Must be long and random.
  JWT_ACCESS_SECRET: z
    .string()
    .min(32, "must be at least 32 characters (use: openssl rand -base64 48)"),
  ACCESS_TOKEN_TTL: z.string().default("15m"),
  REFRESH_TOKEN_TTL_DAYS: z.coerce.number().int().positive().default(30),
  // Rate limits (per IP address).
  RATE_LIMIT_API_MAX: z.coerce.number().int().positive().default(300), // per 15 min
  RATE_LIMIT_LOGIN_MAX: z.coerce.number().int().positive().default(5), // failed, per 15 min
  RATE_LIMIT_SIGNUP_MAX: z.coerce.number().int().positive().default(10), // per hour
  // Header holding the real client address, set (and overwritten) by a reverse proxy in
  // front of the API: "x-real-ip" on Railway. Unset: the socket address is used and no
  // client-supplied header is trusted, which is right when clients connect directly.
  // An empty value (e.g. docker compose passing an unset variable through) means unset.
  CLIENT_IP_HEADER: z.preprocess(
    (v) => (v === "" ? undefined : v),
    z.string().regex(/^[a-z0-9-]+$/i, "must be a header name").optional(),
  ),
  LOG_LEVEL: z.enum(['fatal', 'error', 'warn', 'info', 'debug', 'trace']).default('info'),
  REDIS_URL: z.string().url(),
  // Push notifications. log: print them (default). simulator: deliver to the booted
  // iOS Simulator with `xcrun simctl push` (development). apns: send through Apple.
  PUSH_DRIVER: z.enum(["log", "simulator", "apns"]).default("log"),
  // PUSH_DRIVER=simulator only: which simulator gets the push (name or UDID).
  PUSH_SIMULATOR_DEVICE: z.string().min(1).default("booted"),
  APNS_BUNDLE_ID: z.string().default("com.greguchie.ChoreBoard"),
  APNS_KEY_ID: z.string().optional(),
  APNS_TEAM_ID: z.string().optional(),
  // The .p8 key's contents (PEM). In a .env file, write the line breaks as \n.
  APNS_PRIVATE_KEY: z.string().optional(),
  // In-app purchases. The bundle id every signed transaction must carry.
  APPSTORE_BUNDLE_ID: z.string().default("com.greguchie.ChoreBoard"),
  // Development only: base64 DER certificates that Xcode's StoreKit testing signs
  // transactions with (comma-separated; each Mac/simulator may have its own).
  APPSTORE_XCODE_CERTS: z.string().optional(),
}).superRefine((env, ctx) => {
  if (env.PUSH_DRIVER === "apns") {
    for (const key of ["APNS_KEY_ID", "APNS_TEAM_ID", "APNS_PRIVATE_KEY"] as const) {
      if (!env[key]) ctx.addIssue({ code: "custom", path: [key], message: "required when PUSH_DRIVER=apns" });
    }
  }
  if (env.PUSH_DRIVER === "simulator" && env.NODE_ENV === "production") {
    ctx.addIssue({ code: "custom", path: ["PUSH_DRIVER"], message: "simulator is for development only" });
  }
  if (env.APPSTORE_XCODE_CERTS && env.NODE_ENV === "production") {
    // Anyone can make Xcode sign a "purchase"; trusting that in production would give Premium away.
    ctx.addIssue({ code: "custom", path: ["APPSTORE_XCODE_CERTS"], message: "Xcode test purchases are for development only" });
  }
});

const parsed = envSchema.safeParse(process.env);

if (!parsed.success) {
  // Intentionally console: the logger depends on this config, so it can't exist yet.
  console.error("Invalid environment configuration:");
  for (const issue of parsed.error.issues) {
    // Prints the variable name and the problem, never the secret value.
    console.error(`  ${issue.path.join(".")}: ${issue.message}`);
  }
  process.exit(1);
}

export const config = parsed.data;