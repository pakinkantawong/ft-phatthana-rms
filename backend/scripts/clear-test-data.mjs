// Start the shop's data afresh after the trial period. Run by the owner, never by the API.
//
//   node --env-file=.env.cloud scripts/clear-test-data.mjs                      report only, changes nothing
//   node --env-file=.env.cloud scripts/clear-test-data.mjs --apply --backup <directory> [options]
//
// Always removes every bill and everything recorded around bills and stock: payments, refunds,
// exchanges, counts, cash drawer, day closes, receipts, transfers, movements,
// evidence photos, activity history and saved request keys. Bill numbers start again at FT-00001.
// Stock that stays gets one ledger entry "ยอดยกมา" each, so the new ledger starts from it.
// User accounts and their passwords are never touched.
//   --products          also remove products (with their prices and stock)
//   --keep id,id        with --products: product codes to keep
//   --remove id,id      remove only these products (trial ones among the shop's real list);
//                       not together with --products
//   --zero-stock        set the stock of the products that remain to 0
// --apply needs --backup pointing at a backup made in the last 24 hours with
// scripts/backup-database.mjs, and asks for the word CLEAR before it changes anything.
import { readFile } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { createInterface } from 'node:readline/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import pg from 'pg';
import { databaseConfig } from '../database.mjs';

// Everything that exists only because something was sold, moved, counted or logged.
// Listed in full and truncated without CASCADE, so a table added later that depends on one
// of these makes the command fail instead of being emptied by surprise.
const records = [
  'omise_charge_fees',
  'omise_finance_transfers',
  'omise_finance_sync',
  'omise_transfers',
  'requests',
  'movements',
  'sale_items',
  'sales',
  'holdings',
  'exchanges',
  'exchange_return_items',
  'exchange_new_items',
  'stock_reservations',
  'sale_cancellations',
  'sale_cancellation_items',
  'refunds',
  'manager_settlements',
  'bank_deposits',
  'weekly_summaries',
  'cash_movements',
  'daily_closes',
  'daily_close_items',
  'stock_counts',
  'stock_count_items',
  'stock_adjustments',
  'payment_events',
  'gateway_payments',
  'gateway_simulator_orders',
  'transfer_slips',
  'transfer_payments',
  'close_adjustments',
  'payment_attempts',
  'payment_records',
  'payment_allocations',
  'audit_logs',
  'claim_settlements',
  'supplier_claim_items',
  'supplier_claims',
  'supplier_payments',
  'goods_receipts',
  'goods_receipt_items',
  'stock_transfers',
  'stock_transfer_items',
];

export async function summary(client, { products = false, keep = [], remove = [] } = {}) {
  const counts = {};
  for (const table of [...records, 'products', 'users'])
    counts[table] = (await client.query(`SELECT count(*)::int n FROM public."${table}"`)).rows[0].n;
  // Products the owner already removed in the app are gone for good here too.
  const all = (
    await client.query('SELECT id,name,color,size FROM products WHERE deleted_at IS NULL ORDER BY id')
  ).rows;
  // What goes: everything but the kept ones (--products), or only the named ones (--remove).
  const goes = p => (products ? !keep.includes(p.id) : remove.includes(p.id));
  return {
    recordsRemoved: Object.fromEntries(records.filter(t => counts[t]).map(t => [t, counts[t]])),
    productsRemoved: all.filter(goes).map(p => `${p.id} ${p.name} ${p.color} ${p.size}`),
    productsKept: all.filter(p => !goes(p)).map(p => p.id),
    unknownKeep: keep.filter(id => !all.some(p => p.id === id)),
    unknownRemove: remove.filter(id => !all.some(p => p.id === id)),
    usersKept: counts.users,
  };
}

/** Clears inside the caller's transaction; `c` must be a single client with BEGIN issued. */
export async function clearData(c, { products = false, keep = [], remove = [], zeroStock = false } = {}) {
  if (products && remove.length) throw Error('Use --products with --keep, or --remove, not both');
  await c.query("SET LOCAL lock_timeout='10s'");
  // Stop every writer first: the API takes row locks under these tables.
  await c.query(
    `LOCK TABLE ${['products', 'stock', 'evidence_files', ...records].map(t => `public."${t}"`).join(',')} IN ACCESS EXCLUSIVE MODE`,
  );
  const report = await summary(c, { products, keep, remove });
  if (report.unknownKeep.length)
    throw Error('Unknown product codes in --keep: ' + report.unknownKeep.join(', '));
  if (report.unknownRemove.length)
    throw Error('Unknown product codes in --remove: ' + report.unknownRemove.join(', '));
  await c.query(`TRUNCATE ${records.map(t => `public."${t}"`).join(',')} RESTART IDENTITY`);
  // Evidence photos go with the records that named them; the picture of the shop's QR in use, and
  // of the ones before it, stay with the shop's settings (FR-08.01).
  await c.query('DELETE FROM evidence_files WHERE id NOT IN (SELECT image_id FROM store_qrs)');
  // Nothing refers to products the owner removed in the app any more: drop their rows.
  for (const table of ['price_history', 'stock'])
    await c.query(
      `DELETE FROM ${table} WHERE product_id IN (SELECT id FROM products WHERE deleted_at IS NOT NULL)`,
    );
  await c.query('DELETE FROM products WHERE deleted_at IS NOT NULL');
  if (products) {
    for (const table of ['price_history', 'stock'])
      await c.query(`DELETE FROM ${table} WHERE NOT (product_id = ANY($1::text[]))`, [keep]);
    await c.query('DELETE FROM products WHERE NOT (id = ANY($1::text[]))', [keep]);
  }
  if (remove.length) {
    for (const table of ['price_history', 'stock'])
      await c.query(`DELETE FROM ${table} WHERE product_id = ANY($1::text[])`, [remove]);
    await c.query('DELETE FROM products WHERE id = ANY($1::text[])', [remove]);
  }
  await c.query(
    'DELETE FROM product_images i WHERE NOT EXISTS(SELECT 1 FROM products p WHERE p.model_id=i.model_id)',
  );
  await c.query(
    'DELETE FROM product_models m WHERE NOT EXISTS(SELECT 1 FROM products p WHERE p.model_id=m.id)',
  );
  await c.query(
    'DELETE FROM product_categories k WHERE NOT EXISTS(SELECT 1 FROM product_models m WHERE m.category_id=k.id)',
  );
  if (zeroStock) await c.query('UPDATE stock SET quantity=0');
  const owner = (
    await c.query("SELECT id FROM users WHERE role='manager' AND active ORDER BY username LIMIT 1")
  ).rows[0];
  // The stock that stays starts the new ledger: without this line nothing would say where it
  // came from, and the records check could not check it.
  if (owner)
    await c.query(
      `INSERT INTO movements(product_id,type,quantity,location,actor,reference)
    SELECT product_id,'ยอดยกมา',quantity,location,$1,'ล้างข้อมูล' FROM stock WHERE quantity>0 ORDER BY product_id,location`,
      [owner.id],
    );
  // The one entry left in the activity history says what happened and under whose authority.
  if (owner)
    await c.query(
      "INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,'data.cleared','owner script',$2)",
      [
        owner.id,
        JSON.stringify({
          products,
          // Thousands of codes say nothing here: then the number kept, and the ones removed by name.
          kept: report.productsKept.length > 50 ? report.productsKept.length : report.productsKept,
          ...(remove.length ? { removedProducts: remove } : {}),
          zeroStock,
          removed: report.recordsRemoved,
        }),
      ],
    );
  return report;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const args = process.argv.slice(2);
  const value = name => {
    const i = args.indexOf(name);
    return i < 0 ? null : args[i + 1];
  };
  const codes = name =>
    (value(name) ?? '')
      .split(',')
      .map(s => s.trim())
      .filter(Boolean);
  const options = {
    products: args.includes('--products'),
    keep: codes('--keep'),
    remove: codes('--remove'),
    zeroStock: args.includes('--zero-stock'),
  };
  if (options.products && options.remove.length) {
    console.error('Use --products with --keep, or --remove, not both.');
    process.exit(1);
  }
  const pool = new pg.Pool(
    databaseConfig({ ...process.env, REQUIRE_CLOUD: process.env.REQUIRE_CLOUD ?? 'true' }),
  );
  const c = await pool.connect();
  try {
    const report = await summary(c, options);
    // With thousands of products the codes that stay are counted, not listed.
    console.log(
      JSON.stringify(
        {
          ...report,
          productsKept: report.productsKept.length > 50 ? report.productsKept.length : report.productsKept,
        },
        null,
        1,
      ),
    );
    if (report.unknownKeep.length)
      throw Error('Unknown product codes in --keep: ' + report.unknownKeep.join(', '));
    if (report.unknownRemove.length)
      throw Error('Unknown product codes in --remove: ' + report.unknownRemove.join(', '));
    if (!args.includes('--apply')) {
      console.log('Report only. Nothing was changed. Add --apply --backup <directory> to clear.');
    } else {
      const directory = value('--backup');
      if (!directory)
        throw Error('--apply needs --backup <directory> (make one with scripts/backup-database.mjs)');
      const manifest = JSON.parse(await readFile(path.join(directory, 'manifest.json'), 'utf8'));
      if (
        createHash('sha256')
          .update(await readFile(path.join(directory, 'database.dump')))
          .digest('hex') !== manifest.dumpSha256
      )
        throw Error('Backup checksum mismatch');
      if (Date.now() - Date.parse(manifest.createdAt) > 24 * 3600 * 1000)
        throw Error('That backup is older than 24 hours. Make a new one first.');
      const prompt = createInterface({ input: process.stdin, output: process.stdout });
      const answer = await prompt.question(
        'This cannot be undone except by restoring the backup. Type CLEAR to continue: ',
      );
      prompt.close();
      if (answer.trim() !== 'CLEAR') {
        console.log('Cancelled. Nothing was changed.');
      } else {
        await c.query('BEGIN');
        try {
          await clearData(c, options);
          await c.query('COMMIT');
        } catch (e) {
          await c.query('ROLLBACK');
          throw e;
        }
        console.log('Cleared. Sign out and in again on every phone before selling.');
      }
    }
  } finally {
    c.release();
    await pool.end();
  }
}
