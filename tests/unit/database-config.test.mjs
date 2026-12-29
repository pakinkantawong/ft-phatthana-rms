import { test } from 'node:test';
import assert from 'node:assert/strict';
import { databaseConfig } from '../../backend/database.mjs';
test('missing database config cannot silently connect to default local postgres', () => {
  assert.throws(() => databaseConfig({}), /required/);
});
test('cloud enforces verified TLS even if URL requests disable', () => {
  const config = databaseConfig({
    DATABASE_URL: 'postgresql://user:secret@db.example.com/app?sslmode=disable&ssl=false',
    REQUIRE_CLOUD: 'true',
  });
  assert.equal(config.ssl.rejectUnauthorized, true);
  assert.equal(new URL(config.connectionString).searchParams.has('sslmode'), false);
  assert.equal(new URL(config.connectionString).searchParams.has('ssl'), false);
  assert.equal(config.enableChannelBinding, true);
});
test('cloud mode rejects loopback', () => {
  for (const host of ['localhost', '127.0.0.1', '[::1]'])
    assert.throws(
      () => databaseConfig({ DATABASE_URL: `postgresql://user:secret@${host}/app`, REQUIRE_CLOUD: 'true' }),
      /local/,
    );
});
test('local development still permits non-TLS loopback', () => {
  assert.equal(databaseConfig({ DATABASE_URL: 'postgresql://user:secret@127.0.0.1/app' }).ssl, undefined);
});
test('malformed connection config reports no credentials', () => {
  assert.throws(
    () => databaseConfig({ DATABASE_URL: 'secret-value' }),
    error => !error.message.includes('secret-value'),
  );
  assert.throws(() => databaseConfig({ DATABASE_URL: 'https://user:secret@db.example/app' }), /PostgreSQL/);
});
