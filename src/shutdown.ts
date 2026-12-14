import type { Server } from 'node:http';
import type { Logger } from 'pino';

/** One thing to close on the way out, e.g. the HTTP server or the Postgres pool. */
export type ShutdownStep = { name: string; run: () => unknown };

type Options = {
  steps: ShutdownStep[];
  /** Give up and exit(1) after this long. Keep it below the platform's grace period
   *  (Railway drainingSeconds, `docker stop` timeout), or they SIGKILL us first. */
  timeoutMs: number;
  log: Logger;
  exit?: (code: number) => void;
};

/**
 * Returns the handler for SIGTERM/SIGINT. It runs the steps in order (a failing step is
 * logged and the rest still run), then exits 0. If the steps take longer than timeoutMs,
 * or a second signal arrives (Ctrl+C twice), it exits 1 straight away.
 *
 * Without a handler, Node running as PID 1 in a container ignores SIGTERM entirely, so
 * Railway and Docker wait out their grace period and SIGKILL the process mid-request.
 */
export function createShutdown({ steps, timeoutMs, log, exit = (code) => process.exit(code) }: Options) {
  let started = false;

  return async function shutdown(signal: string): Promise<void> {
    if (started) {
      log.warn({ signal }, 'Second signal during shutdown; exiting now');
      exit(1);
      return;
    }
    started = true;
    log.info({ signal, timeoutMs }, 'Shutting down');

    const timer = setTimeout(() => {
      log.error({ timeoutMs }, 'Shutdown timed out; exiting anyway');
      exit(1);
    }, timeoutMs);
    timer.unref();

    for (const step of steps) {
      try {
        await step.run();
        log.info({ step: step.name }, 'Closed');
      } catch (err) {
        log.error({ err, step: step.name }, 'Shutdown step failed');
      }
    }

    clearTimeout(timer);
    log.info('Shutdown complete');
    exit(0);
  };
}

/**
 * Stops accepting new connections and resolves once every open one has ended:
 * in-flight requests finish normally, idle keep-alive connections close at once.
 * Upgraded WebSocket connections count too, so close those alongside this.
 */
export function closeHttpServer(server: Server): Promise<void> {
  return new Promise((resolve, reject) => {
    server.close((err) => (err ? reject(err) : resolve()));
  });
}
