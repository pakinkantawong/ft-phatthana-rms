// Temporary HTTPS webhook forwarding uses this loopback-only proxy, never the POS web/API.
import express from 'express';
import { rateLimit } from 'express-rate-limit';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
export function createTestWebhookProxy({ upstream = 'http://127.0.0.1:3200', fetchImpl = fetch } = {}) {
  const url = new URL(upstream);
  if (url.protocol !== 'http:' || url.hostname !== '127.0.0.1')
    throw Error('Only a loopback test server is allowed');
  const app = express();
  app.disable('x-powered-by');
  app.get('/health', (req, res) => res.json({ status: 'ok', purpose: 'Omise test webhook only' }));
  app.post(
    '/gateway/webhook',
    rateLimit({
      windowMs: 60000,
      limit: 120,
      keyGenerator: () => 'omise-test-webhooks',
      standardHeaders: true,
      legacyHeaders: false,
    }),
    express.raw({ type: () => true, limit: '64kb' }),
    async (req, res) => {
      try {
        const response = await fetchImpl(new URL('/gateway/webhook', url), {
          method: 'POST',
          redirect: 'error',
          headers: {
            'Content-Type': 'application/json',
            ...Object.fromEntries(
              ['omise-signature', 'omise-signature-timestamp']
                .filter(name => typeof req.headers[name] === 'string')
                .map(name => [name, req.headers[name]]),
            ),
          },
          body: req.body,
          signal: AbortSignal.timeout(20000),
        });
        res
          .status(response.status)
          .type('application/json')
          .send(await response.text());
      } catch {
        res.status(503).json({ result: 'retry' });
      }
    },
  );
  app.use((req, res) => res.status(404).json({ error: 'Only the test webhook is available' }));
  app.use((error, req, res, next) =>
    res.status(error.type === 'entity.too.large' ? 413 : 400).json({ error: 'Invalid webhook body' }),
  );
  return app;
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const server = createTestWebhookProxy().listen(3202, '127.0.0.1', () =>
    console.log('Test webhook proxy: http://127.0.0.1:3202/gateway/webhook'),
  );
  const stop = () => server.close(() => process.exit(0));
  process.on('SIGINT', stop);
  process.on('SIGTERM', stop);
}
