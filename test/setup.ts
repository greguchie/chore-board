import { existsSync } from "node:fs";

// Locally, tests use the same settings as `npm run dev` (.env). In CI the
// variables come from the environment instead.
if (existsSync(".env")) process.loadEnvFile(".env");
