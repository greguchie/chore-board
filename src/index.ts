import { config } from "./config.js";
import { app } from "./app.js";
import { pool } from './db.js';
import { logger } from './logger.js';
import { closePush } from './push/index.js';
import { closeRealtime, attachRealtime } from './realtime/server.js';
import { redis } from './redis.js';
import { closeHttpServer, createShutdown } from './shutdown.js';

const server = app.listen(config.PORT, () => {
  logger.info({ port: config.PORT }, 'API listening');
});
const wss = attachRealtime(server);

// Railway sends SIGTERM on every deploy and waits 10s (drainingSeconds) before SIGKILL;
// `docker stop` also waits 10s. Close in dependency order: stop taking traffic first,
// close the shared connections last, because in-flight requests still need them.
const shutdown = createShutdown({
  timeoutMs: 8000,
  log: logger,
  steps: [
    {
      name: 'http + websockets',
      run: async () => {
        const httpClosed = closeHttpServer(server); // no new connections from here on
        await closeRealtime(wss);
        await httpClosed;
      },
    },
    { name: 'push', run: closePush },
    {
      name: 'redis',
      run: async () => {
        try {
          await redis.quit(); // waits for pending replies (e.g. presence updates)
        } catch {
          redis.disconnect(); // Redis is down: nothing to wait for
        }
      },
    },
    { name: 'postgres', run: () => pool.end() },
  ],
});

process.on('SIGTERM', () => void shutdown('SIGTERM'));
process.on('SIGINT', () => void shutdown('SIGINT'));
