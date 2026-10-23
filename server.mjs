// Starts the service: checks the settings, connects to PostgreSQL, hands out the web pages (WEB_DIR)
// and listens for the API and its live updates.
import { createPool } from './database.mjs';
import { createApp } from './app.mjs';
import { configuredGateway } from './omise.mjs';
const pool = createPool();
await pool.query('SELECT 1');
const { app, attachWebSocket } = createApp(pool, process.env.JWT_SECRET, {
  gateway: configuredGateway(pool),
  webDir: process.env.WEB_DIR || null,
  https: process.env.PLAIN_HTTP !== 'true',
  lineAgent:{apiKey:process.env.GEMINI_API_KEY,channelSecret:process.env.LINE_CHANNEL_SECRET,ownerId:process.env.LINE_OWNER_ID},
});
const server = app.listen(Number(process.env.PORT ?? 3200), process.env.HOST ?? '127.0.0.1', () =>
  console.log('F.T. Phatthana Cloud RMS ready; PostgreSQL connection verified'),
);
const wss = attachWebSocket(server);
let stopping = false;
function stop() {
  if (stopping) return;
  stopping = true;
  const timeout = setTimeout(() => process.exit(1), 10000);
  timeout.unref();
  wss.clients.forEach(socket => socket.terminate());
  wss.close();
  server.close(async () => {
    await pool.end();
    clearTimeout(timeout);
    process.exit(0);
  });
}
process.on('SIGINT', stop);
process.on('SIGTERM', stop);
