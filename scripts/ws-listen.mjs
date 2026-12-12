// Manual test helper: connect to /ws, subscribe to one board, print everything received.
//
//   TOKEN=<access token> BOARD_ID=<board uuid> node scripts/ws-listen.mjs
//
// Optional: WS_URL (default ws://localhost:3000/ws). Ctrl+C to stop.
import WebSocket from 'ws';

const { TOKEN, BOARD_ID, WS_URL = 'ws://localhost:3000/ws' } = process.env;
if (!TOKEN || !BOARD_ID) {
  console.error('Set TOKEN and BOARD_ID, e.g. TOKEN=... BOARD_ID=... node scripts/ws-listen.mjs');
  process.exit(1);
}

// The token goes in a header, never the URL, so it can't end up in logs.
const ws = new WebSocket(WS_URL, { headers: { Authorization: `Bearer ${TOKEN}` } });

ws.on('open', () => {
  console.log(`connected to ${WS_URL}`);
  ws.send(JSON.stringify({ type: 'subscribe', boardId: BOARD_ID }));
});
ws.on('message', (data) => console.log(new Date().toISOString(), data.toString()));
ws.on('unexpected-response', (_req, res) => {
  console.error(`upgrade rejected: HTTP ${res.statusCode}`);
  process.exit(1);
});
ws.on('close', (code, reason) => {
  console.log(`closed: ${code} ${reason.toString()}`);
  process.exit(0);
});
ws.on('error', (err) => console.error('error:', err.message));
