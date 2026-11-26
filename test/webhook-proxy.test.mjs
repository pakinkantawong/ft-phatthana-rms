import { test } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createTestWebhookProxy } from '../scripts/test-webhook-proxy.mjs';
test('test webhook proxy forwards only webhook JSON, never POS pages or API access', async () => {
  let calls = 0;
  const app = createTestWebhookProxy({
    fetchImpl: async (url, init) => {
      calls++;
      assert.equal(url.href, 'http://127.0.0.1:3200/gateway/webhook');
      assert.equal(init.headers.Authorization, undefined);
      assert.equal(init.headers.authorization, undefined);
      assert.equal(init.headers.cookie, undefined);
      assert.equal(init.headers['x-forwarded-for'], undefined);
      assert.equal(init.headers['omise-signature'], 'a'.repeat(64));
      assert.equal(init.headers['omise-signature-timestamp'], '1791720000');
      assert.equal(init.body.toString(), '{"id":"evnt_test_example"}');
      return new Response('{"result":"applied"}');
    },
  });
  const server = app.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const base = 'http://127.0.0.1:' + server.address().port;
  try {
    for (const route of ['/', '/api/state', '/api/auth/login', '/gateway/webhook/extra']) {
      assert.equal((await fetch(base + route)).status, 404);
      assert.equal((await fetch(base + route, { method: 'POST', body: '{}' })).status, 404);
    }
    const r = await fetch(base + '/gateway/webhook', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Forwarded-For': '203.0.113.1',
        Authorization: 'Bearer must-not-forward',
        Cookie: 'session=must-not-forward',
        'Omise-Signature': 'a'.repeat(64),
        'Omise-Signature-Timestamp': '1791720000',
      },
      body: '{"id":"evnt_test_example"}',
    });
    assert.equal(r.status, 200);
    assert.equal((await r.json()).result, 'applied');
    assert.equal(calls, 1);
    assert.equal(
      (await fetch(base + '/gateway/webhook', { method: 'POST', body: 'x'.repeat(65537) })).status,
      413,
    );
    assert.equal(calls, 1);
  } finally {
    await new Promise(resolve => server.close(resolve));
  }
});
test('test webhook proxy refuses remote upstream and retries an unreachable local server', async () => {
  assert.throws(() => createTestWebhookProxy({ upstream: 'https://shop.example.com' }));
  const server = createTestWebhookProxy({
    fetchImpl: async () => {
      throw Error('offline');
    },
  }).listen(0, '127.0.0.1');
  await once(server, 'listening');
  try {
    assert.equal(
      (
        await fetch('http://127.0.0.1:' + server.address().port + '/gateway/webhook', {
          method: 'POST',
          body: '{}',
        })
      ).status,
      503,
    );
  } finally {
    await new Promise(resolve => server.close(resolve));
  }
});
