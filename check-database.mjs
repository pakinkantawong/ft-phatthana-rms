// Checks that the configured database answers and stores Thai text correctly.
import { randomUUID } from 'node:crypto';
import { createPool } from './database.mjs';
const pool = createPool();
let client;
try {
  client = await pool.connect();
  await client.query('SELECT 1');
  // pg_stat_ssl describes the pooler-to-server hop, not this client connection.
  const status = {
    tls: client.connection.stream.encrypted === true && client.connection.stream.authorized === true,
  };
  if (process.env.REQUIRE_CLOUD === 'true' && status.tls !== true)
    throw new Error('Cloud connection must use TLS');
  await client.query('BEGIN');
  await client.query(
    'CREATE TEMP TABLE ftrms_connection_probe (id uuid PRIMARY KEY, value text) ON COMMIT DROP',
  );
  const id = randomUUID();
  await client.query('INSERT INTO ftrms_connection_probe VALUES ($1,$2)', [id, 'ทดสอบภาษาไทย']);
  const {
    rows: [result],
  } = await client.query('SELECT value FROM ftrms_connection_probe WHERE id=$1', [id]);
  if (result?.value !== 'ทดสอบภาษาไทย') throw new Error('Read/write verification failed');
  await client.query('ROLLBACK');
  console.log(
    JSON.stringify({
      connected: true,
      tls: status.tls,
      readWrite: true,
      thaiText: true,
      probeRolledBack: true,
    }),
  );
} catch (error) {
  if (client) await client.query('ROLLBACK').catch(() => {});
  console.error('Database verification failed:', error.code ?? 'CONFIG_OR_CONNECTION_ERROR');
  process.exitCode = 1;
} finally {
  client?.release();
  await pool.end();
}
