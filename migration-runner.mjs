// Applies schema.sql and migrations/ in order, once each, with a checksum; drops and rebuilds the readable views.
import { readFile, readdir } from 'node:fs/promises';
import { createHash } from 'node:crypto';

// One transaction and one session lock: failed upgrades never leave a partial schema.
export async function runMigrations(pool, { dryRun = false } = {}) {
  const applied = [];
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    await client.query("SELECT pg_advisory_xact_lock(hashtextextended('ft-rms-schema',0))");
    await client.query(`CREATE TABLE IF NOT EXISTS schema_migrations (
      version text PRIMARY KEY, checksum text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())`);
    const files = [
      '000_baseline.sql',
      ...(await readdir(new URL('./migrations/', import.meta.url)))
        .filter(n => /^\d+.*\.sql$/.test(n))
        .sort(),
    ];
    for (const version of files) {
      const sql = await readFile(
        new URL(version === '000_baseline.sql' ? './schema.sql' : `./migrations/${version}`, import.meta.url),
        'utf8',
      );
      const checksum = createHash('sha256').update(sql).digest('hex');
      const old = (await client.query('SELECT checksum FROM schema_migrations WHERE version=$1', [version]))
        .rows[0];
      if (old) {
        if (old.checksum !== checksum) throw new Error(`Applied migration changed: ${version}`);
        continue;
      }
      await client.query(sql);
      applied.push(version);
      await client.query('INSERT INTO schema_migrations(version,checksum) VALUES($1,$2)', [
        version,
        checksum,
      ]);
    }
    await client.query(dryRun ? 'ROLLBACK' : 'COMMIT');
    return { dryRun, applied };
  } catch (error) {
    await client.query('ROLLBACK');
    throw error;
  } finally {
    client.release();
  }
}

// The readable views (schemas "report" and "se02") hold no data, so they are dropped before
// migrating - a migration may change a column they show - and rebuilt from views/ afterwards.
// The two schemas are dropped and rebuilt, so they must hold nothing but the views made here.
async function assertOnlyViews(db) {
  const other = (
    await db.query(`SELECT n.nspname||'.'||c.relname AS name FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname IN ('report','se02') AND c.relkind<>'v'`)
  ).rows;
  if (other.length)
    throw Error('Schemas report/se02 hold objects that are not views: ' + other.map(r => r.name).join(', '));
}
export async function dropViews(pool) {
  await assertOnlyViews(pool);
  await pool.query('DROP SCHEMA IF EXISTS report CASCADE; DROP SCHEMA IF EXISTS se02 CASCADE');
}
export async function applyViews(pool) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    await assertOnlyViews(client);
    await client.query(await readFile(new URL('./views/readable_views.sql', import.meta.url), 'utf8'));
    await client.query('COMMIT');
  } catch (error) {
    await client.query('ROLLBACK');
    throw error;
  } finally {
    client.release();
  }
}
