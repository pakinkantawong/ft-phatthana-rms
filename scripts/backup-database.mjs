// Local backup of the cloud database, with proof that it restores.
//
//   node --env-file=.env.cloud scripts/backup-database.mjs backup [label]
//       Read-only snapshot dump to ../backups/<time>-<label>/ with a per-table fingerprint.
//   node scripts/backup-database.mjs verify <directory> [--migrate]
//       Restores the dump into a throwaway local PostgreSQL and compares every table with the
//       fingerprint. --migrate also rehearses pending migrations there and checks that no
//       existing column, bill number or ledger balance changed.
//   node --env-file=.env.cloud scripts/backup-database.mjs compare <directory>
//       Read-only: compares the live database with the fingerprint (after a migration).
//
// The dump is not encrypted: keep the backups folder private. Nothing here writes to the cloud.
import { readFile, writeFile, mkdir, rm } from 'node:fs/promises';
import { createHash, randomBytes } from 'node:crypto';
import { spawn } from 'node:child_process';
import { rootCertificates } from 'node:tls';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import net from 'node:net';
import path from 'node:path';
import pg from 'pg';
import { databaseConfig } from '../database.mjs';
import { runMigrations, dropViews, applyViews } from '../migration-runner.mjs';

const backups = fileURLToPath(new URL('../../backups/', import.meta.url));
const bin =
  process.env.POSTGRES_BIN ?? fileURLToPath(new URL('../../tools/postgres18/pgsql/bin/', import.meta.url));
// These move on their own and are not part of what a migration must preserve.
const volatile = ['schema_migrations', 'sessions'];
// What a migration removes on purpose. A removed table must be empty and a removed column must
// hold only what the condition allows, before it goes; everything else must stay identical.
const removed = {
  // 019: emergency (paper) bills were taken out of the shop's process.
  // 023: paper receipts before the system; holding goods while counting (open holds may go:
  // nothing creates or reads them since 021).
  // 025: factory barcodes (the shop scans only the labels the app prints).
  tables: [
    'emergency_batches',
    'emergency_bills',
    'emergency_bill_items',
    'legacy_receipts',
    'barcode_refs',
  ],
  // A table removed whatever it holds, when it holds only the past.
  history: { sku_holds: 'released_at IS NOT NULL' },
  columns: {
    sales: { source: "source='app'", emergency_bill_id: 'emergency_bill_id IS NULL', discount: 'discount=0' },
    // 023: what came from a paper receipt.
    holdings: { legacy_id: 'legacy_id IS NULL' },
    // 025: a factory barcode on the product itself.
    products: { barcode: 'barcode IS NULL' },
    // 027: the receipt of a claim went to each of its items (there was no claim when it moved).
    supplier_claims: { receipt_id: 'receipt_id IS NULL' },
    // 023: the one-step exchange of before 016.
    exchanges: {
      holding_id: 'holding_id IS NULL',
      quantity: 'quantity IS NULL',
      from_product: 'from_product IS NULL',
      to_product: 'to_product IS NULL',
      return_location: 'return_location IS NULL',
      pick_location: 'pick_location IS NULL',
      value: 'value IS NULL',
    },
  },
};
const kept = tables =>
  tables
    .filter(t => !removed.tables.includes(t.table_name) && !(t.table_name in removed.history))
    .map(t => ({ ...t, columns: t.columns.filter(c => !(c in (removed.columns[t.table_name] ?? {}))) }));
async function removable(client, tables) {
  for (const t of tables) {
    if (removed.tables.includes(t.table_name) && t.count)
      throw Error(`${t.table_name} still has ${t.count} rows; it cannot be removed`);
    if (
      t.table_name in removed.history &&
      (
        await client.query(
          `SELECT count(*)::int n FROM public."${t.table_name}" WHERE NOT (${removed.history[t.table_name]})`,
        )
      ).rows[0].n
    )
      throw Error(`${t.table_name} has rows still in use; it cannot be removed`);
    for (const [column, allowed] of Object.entries(removed.columns[t.table_name] ?? {}))
      if (
        t.columns.includes(column) &&
        (await client.query(`SELECT count(*)::int n FROM public."${t.table_name}" WHERE NOT (${allowed})`))
          .rows[0].n
      )
        throw Error(`${t.table_name}.${column} holds data; it cannot be removed`);
  }
}

async function run(executable, args, extra = {}, secret = '') {
  const p = spawn(executable, args, {
    env: { ...process.env, ...extra },
    windowsHide: true,
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let errors = '';
  p.stderr.on('data', b => (errors += b));
  p.stdout.resume();
  const [code] = await once(p, 'exit');
  if (code !== 0)
    throw Error(
      `${path.basename(executable)} failed (${code}): ${secret ? errors.replaceAll(secret, '[redacted]') : errors}`,
    );
}
export async function fingerprint(client, definitions) {
  await client.query("SET TIME ZONE 'UTC'");
  const defs =
    definitions ??
    (
      await client.query(`SELECT table_name,array_agg(column_name::text ORDER BY ordinal_position) columns
    FROM information_schema.columns WHERE table_schema='public' GROUP BY table_name ORDER BY table_name`)
    ).rows;
  const result = [];
  for (const { table_name, columns } of defs) {
    if (!/^[a-z_]+$/.test(table_name) || columns.some(c => !/^\w+$/.test(c)))
      throw Error('Unexpected identifier');
    const sql = `SELECT count(*)::int count,md5(coalesce(string_agg(rowtext,E'\\n' ORDER BY rowtext),'')) hash FROM (SELECT row_to_json(t)::text rowtext FROM (SELECT ${columns.map(c => '"' + c + '"').join(',')} FROM public."${table_name}") t) s`;
    result.push({ table_name, columns, ...(await client.query(sql)).rows[0] });
  }
  return result;
}
const differences = (before, after) =>
  after
    .filter((r, i) => JSON.stringify(r) !== JSON.stringify(before[i]))
    .map((r, i) => ({
      table: r.table_name,
      before: before.find(b => b.table_name === r.table_name)?.count,
      after: r.count,
    }));
async function ledger(client) {
  return (
    await client.query(`SELECT
    (SELECT count(*)::int FROM sales s LEFT JOIN payment_records p ON p.id=s.payment_record_id
      CROSS JOIN LATERAL (SELECT coalesce(sum(a.amount),0) AS paid FROM payment_allocations a WHERE a.account='sale' AND a.sale_id=s.id AND a.payment_id=s.payment_record_id) x
      WHERE p.id IS NULL OR p.method<>s.method OR p.amount<s.total OR (s.status='active' AND x.paid<>s.total) OR (s.status<>'active' AND x.paid NOT BETWEEN 0 AND s.total)) bad_sales,
    (SELECT count(*)::int FROM refunds r JOIN sales s ON s.id=r.sale_id WHERE r.payment_record_id IS DISTINCT FROM s.payment_record_id) bad_refunds,
    (SELECT count(*)::int FROM payment_records p WHERE p.amount<>(SELECT coalesce(sum(amount),0) FROM payment_allocations a WHERE a.payment_id=p.id)) bad_totals,
    (SELECT count(*)::int FROM (SELECT payment_id,account,sale_id,sum(amount) amount FROM payment_allocations GROUP BY payment_id,account,sale_id HAVING sum(amount)<0) b) negative_balances`)
  ).rows[0];
}
async function sequences(client) {
  const result = {};
  for (const name of ['sales_number_seq', 'movements_id_seq'])
    result[name] = (await client.query(`SELECT last_value::text,is_called FROM public.${name}`)).rows[0];
  return result;
}
async function manifestOf(directory) {
  const manifest = JSON.parse(await readFile(path.join(directory, 'manifest.json'), 'utf8'));
  if (
    createHash('sha256')
      .update(await readFile(path.join(directory, 'database.dump')))
      .digest('hex') !== manifest.dumpSha256
  )
    throw Error('Backup checksum mismatch');
  return manifest;
}

async function backup(label) {
  if (!/^[a-z0-9-]{1,40}$/.test(label)) throw Error('Label: a-z, 0-9 and - only');
  // The exported snapshot is only visible on a direct connection, not the pooled endpoint.
  const url = new URL(process.env.DATABASE_URL);
  url.hostname = url.hostname.replace('-pooler.', '.');
  const config = databaseConfig({ ...process.env, DATABASE_URL: url.toString(), REQUIRE_CLOUD: 'true' });
  const directory = path.join(
    backups,
    `${new Date().toISOString().replace(/[-:]/g, '').slice(0, 13)}-${label}`,
  );
  await mkdir(directory, { recursive: true });
  await writeFile(path.join(directory, 'ca.pem'), rootCertificates.join('\n'));
  const pool = new pg.Pool(config);
  const client = await pool.connect();
  try {
    await client.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
    const snapshot = (await client.query('SELECT pg_export_snapshot() snapshot')).rows[0].snapshot;
    const tables = await fingerprint(client);
    const password = decodeURIComponent(url.password);
    await run(
      path.join(bin, 'pg_dump.exe'),
      [
        '--format=custom',
        '--no-owner',
        '--no-acl',
        '--snapshot=' + snapshot,
        '--file=' + path.join(directory, 'database.dump'),
      ],
      {
        PGHOST: url.hostname,
        PGPORT: url.port || '5432',
        PGDATABASE: decodeURIComponent(url.pathname.slice(1)),
        PGUSER: decodeURIComponent(url.username),
        PGPASSWORD: password,
        PGSSLMODE: 'verify-full',
        PGSSLROOTCERT: path.join(directory, 'ca.pem'),
        PGCONNECT_TIMEOUT: '30',
      },
      password,
    );
    const seq = await sequences(client);
    await client.query('COMMIT');
    const dump = await readFile(path.join(directory, 'database.dump'));
    const manifest = {
      createdAt: new Date().toISOString(),
      dumpSha256: createHash('sha256').update(dump).digest('hex'),
      tables,
      sequences: seq,
    };
    await writeFile(path.join(directory, 'manifest.json'), JSON.stringify(manifest, null, 2));
    console.log(
      JSON.stringify({
        backup: directory,
        bytes: dump.length,
        sha256: manifest.dumpSha256,
        rows: Object.fromEntries(tables.filter(t => t.count).map(t => [t.table_name, t.count])),
      }),
    );
  } finally {
    client.release();
    await pool.end();
  }
}

async function verify(directory, migrate) {
  const manifest = await manifestOf(directory);
  const EmbeddedPostgres = (await import('embedded-postgres')).default;
  const probe = net.createServer();
  probe.listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const port = probe.address().port;
  await new Promise(r => probe.close(r));
  const password = randomBytes(32).toString('hex');
  const database = new EmbeddedPostgres({
    databaseDir: path.join(directory, 'restore-' + Date.now()),
    user: 'restore',
    password,
    port,
    persistent: true,
    authMethod: 'scram-sha-256',
    initdbFlags: ['--encoding=UTF8', '--locale=C'],
    postgresFlags: ['-h', '127.0.0.1'],
    onLog: () => {},
    onError: () => {},
  });
  let pool;
  try {
    await database.initialise();
    await database.start();
    // Neon marks the columns of tables made on it with a setting of its own (pg_attver), which
    // plain PostgreSQL refuses. The dump is turned into SQL, those settings alone are left out,
    // and the rest is run as it is; the dump itself is not changed.
    const script = path.join(directory, `restore-${port}.sql`);
    await run(path.join(bin, 'pg_restore.exe'), [
      '--no-owner',
      '--no-acl',
      '--file=' + script,
      path.join(directory, 'database.dump'),
    ]);
    const sql = await readFile(script, 'utf8');
    const neonOnly = /^ALTER TABLE ONLY [^\n]+ ALTER COLUMN [^\n]+ SET \(pg_attver=\d+\);\r?\n/gm;
    await writeFile(script, sql.replace(neonOnly, ''));
    try {
      await run(
        path.join(bin, 'psql.exe'),
        ['--no-psqlrc', '--quiet', '--set=ON_ERROR_STOP=1', '--single-transaction', '--dbname=postgres', '--file=' + script],
        {
          PGHOST: '127.0.0.1',
          PGPORT: String(port),
          PGUSER: 'restore',
          PGPASSWORD: password,
          PGSSLMODE: 'disable',
        },
      );
    } finally {
      await rm(script, { force: true });
    }
    pool = new pg.Pool({ host: '127.0.0.1', port, user: 'restore', password, database: 'postgres' });
    const restored = differences(manifest.tables, await fingerprint(pool, manifest.tables));
    if (restored.length)
      throw Error('Restored data differs from the backup fingerprint: ' + JSON.stringify(restored));
    const report = {
      restored: true,
      identicalTables: manifest.tables.length,
      verifiedAt: new Date().toISOString(),
    };
    if (migrate) {
      await removable(pool, manifest.tables);
      const legacy = kept(manifest.tables.filter(t => t.table_name !== 'schema_migrations'));
      // Fingerprinted without what a migration removes on purpose, before it runs.
      const before = await fingerprint(pool, legacy);
      // As migrate.mjs does: the readable views are dropped first and rebuilt afterwards.
      await dropViews(pool);
      report.dryRun = await runMigrations(pool, { dryRun: true });
      if (differences(manifest.tables, await fingerprint(pool, manifest.tables)).length)
        throw Error('Dry run changed data');
      const versions = (await pool.query('SELECT version,checksum FROM schema_migrations ORDER BY version'))
        .rows;
      report.applied = await runMigrations(pool);
      const changed = differences(before, await fingerprint(pool, legacy));
      if (changed.length) throw Error('Migration changed existing columns: ' + JSON.stringify(changed));
      const after = (await pool.query('SELECT version,checksum FROM schema_migrations ORDER BY version'))
        .rows;
      if (
        JSON.stringify(after.filter(v => versions.some(o => o.version === v.version))) !==
        JSON.stringify(versions)
      )
        throw Error('Previous migration history changed');
      if (JSON.stringify(manifest.sequences) !== JSON.stringify(await sequences(pool)))
        throw Error('Bill or movement numbering changed');
      report.ledger = await ledger(pool);
      if (Object.values(report.ledger).some(v => v !== 0))
        throw Error('Ledger reconciliation failed: ' + JSON.stringify(report.ledger));
      if ((await runMigrations(pool)).applied.length) throw Error('Migration is not repeatable');
      await applyViews(pool);
      const views = (
        await pool.query(
          "SELECT table_schema s,table_name n FROM information_schema.views WHERE table_schema IN ('report','se02')",
        )
      ).rows;
      for (const v of views) await pool.query(`SELECT * FROM ${v.s}."${v.n}"`);
      report.readableViews = views.length;
      if (differences(before, await fingerprint(pool, legacy)).length)
        throw Error('Building the readable views changed data');
      // What compare checks the migrated cloud database against.
      report.keptTables = before;
      // New in 004: every old bill line must have taken the location of its bill.
      if ((await pool.query("SELECT to_regclass('public.goods_receipts') t")).rows[0].t)
        report.linesWithoutBillLocation = (
          await pool.query(
            'SELECT count(*)::int n FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE i.location IS DISTINCT FROM s.location',
          )
        ).rows[0].n;
      report.legacyDataIdentical = true;
    }
    await writeFile(
      path.join(directory, migrate ? 'rehearsal-result.json' : 'restore-result.json'),
      JSON.stringify(report, null, 2),
    );
    console.log(JSON.stringify(report));
  } finally {
    if (pool) await pool.end();
    await database.stop();
  }
}

async function compare(directory) {
  const manifest = await manifestOf(directory);
  const pool = new pg.Pool(databaseConfig({ ...process.env, REQUIRE_CLOUD: 'true' }));
  const client = await pool.connect();
  try {
    await client.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
    // After a migration that removes something, the rehearsal's fingerprint of what was kept is
    // the one to match; it is made by `verify --migrate` on this same backup.
    let baseline = manifest.tables;
    if (JSON.stringify(kept(manifest.tables)) !== JSON.stringify(manifest.tables)) {
      const rehearsal = JSON.parse(await readFile(path.join(directory, 'rehearsal-result.json'), 'utf8'));
      if (!rehearsal.keptTables) throw Error('Run verify --migrate on this backup first');
      baseline = rehearsal.keptTables;
    }
    const stable = baseline.filter(t => !volatile.includes(t.table_name));
    const changed = differences(stable, await fingerprint(client, stable));
    const report = {
      comparedAt: new Date().toISOString(),
      backup: manifest.createdAt,
      changedTables: changed,
      migrations: (await client.query('SELECT version FROM schema_migrations ORDER BY version')).rows.map(
        r => r.version,
      ),
      ledger: await ledger(client),
    };
    await client.query('COMMIT');
    console.log(JSON.stringify(report, null, 1));
    if (changed.length || Object.values(report.ledger).some(v => v !== 0)) process.exitCode = 2;
  } finally {
    client.release();
    await pool.end();
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const [mode, argument] = process.argv.slice(2);
  if (mode === 'backup') await backup(argument ?? 'manual');
  else if (mode === 'verify' && argument)
    await verify(path.resolve(argument), process.argv.includes('--migrate'));
  else if (mode === 'compare' && argument) await compare(path.resolve(argument));
  else {
    console.error('Usage: backup [label] | verify <directory> [--migrate] | compare <directory>');
    process.exitCode = 1;
  }
}
