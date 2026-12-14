import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    include: ["test/**/*.test.ts"],
    setupFiles: ["test/setup.ts"],
    // The HTTP tests sign up and log in many users from one address; the limits
    // themselves are covered by Newman and were checked against the live API.
    env: { RATE_LIMIT_API_MAX: "10000", RATE_LIMIT_LOGIN_MAX: "1000", RATE_LIMIT_SIGNUP_MAX: "1000" },
    // Integration tests share one database; run files one at a time.
    fileParallelism: false,
    // `npm run test:coverage` (CI uses it). The thresholds are a floor a little under
    // today's numbers, so coverage can rise freely but can't quietly drop.
    coverage: {
      provider: "v8",
      include: ["src/**/*.ts"],
      reporter: ["text-summary", "html"],
      thresholds: { statements: 50, branches: 45, functions: 42, lines: 52 },
    },
  },
});
