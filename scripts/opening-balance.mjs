// Gives stock that has no history a starting line in the stock ledger. Run by the owner.
//
//   node --env-file=.env.cloud scripts/opening-balance.mjs            report only, changes nothing
//   node --env-file=.env.cloud scripts/opening-balance.mjs --apply    asks for the word OPEN, then writes
//
// Stock that was kept when the trial data was cleared (before clear-test-data.mjs wrote these
// lines itself) sits in the shop's records with nothing saying where it came from, so the records
// check cannot check it. For every product and place that holds stock but has no ledger entry
// this writes one entry "ยอดยกมา" for the quantity there now. It only adds; nothing is changed or
// removed, and running it again finds nothing to do.
import { createInterface } from 'node:readline/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import pg from 'pg';
import { databaseConfig } from '../database.mjs';

const without = `SELECT k.product_id,k.location,k.quantity,p.name,p.color,p.size FROM stock k JOIN products p ON p.id=k.product_id
  WHERE k.quantity>0 AND NOT EXISTS(SELECT 1 FROM movements m WHERE m.product_id=k.product_id AND m.location=k.location)
  ORDER BY k.product_id,k.location`;

/** The stock rows that have a quantity but no ledger entry. */
export const missingOpening = async client => (await client.query(without)).rows;

/** Writes the opening entries inside the caller's transaction; returns what it wrote. */
export async function writeOpening(c, reference = 'ยอดยกมา') {
  await c.query("SET LOCAL lock_timeout='10s'");
  await c.query('LOCK TABLE public.stock IN SHARE ROW EXCLUSIVE MODE');
  const rows = await missingOpening(c);
  const owner = (
    await c.query("SELECT id FROM users WHERE role='manager' AND active ORDER BY username LIMIT 1")
  ).rows[0];
  if (!owner) throw Error('No active manager account to record the entries under');
  for (const r of rows)
    await c.query(
      'INSERT INTO movements(product_id,type,quantity,location,actor,reference) VALUES($1,$2,$3,$4,$5,$6)',
      [r.product_id, 'ยอดยกมา', r.quantity, r.location, owner.id, reference],
    );
  if (rows.length)
    await c.query(
      "INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,'stock.opening_balance','owner script',$2)",
      [
        owner.id,
        JSON.stringify({
          rows: rows.map(r => ({ id: r.product_id, location: r.location, quantity: r.quantity })),
        }),
      ],
    );
  return rows;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const pool = new pg.Pool(
    databaseConfig({ ...process.env, REQUIRE_CLOUD: process.env.REQUIRE_CLOUD ?? 'true' }),
  );
  const c = await pool.connect();
  try {
    const rows = await missingOpening(c);
    if (!rows.length) console.log('Every stock row already has a ledger entry. Nothing to do.');
    else {
      for (const r of rows)
        console.log(
          `${r.product_id} ${[r.name, r.color, r.size].filter(Boolean).join(' ')} | ${r.location === 'box' ? 'กล่อง' : 'เชลฟ์'} | ${r.quantity} ชิ้น`,
        );
      if (!process.argv.includes('--apply'))
        console.log(
          `Report only. ${rows.length} stock row(s) have no ledger entry. Add --apply to write their opening entries.`,
        );
      else {
        const prompt = createInterface({ input: process.stdin, output: process.stdout });
        const answer = await prompt.question(
          'This adds one ledger entry per line above and changes no quantity. Type OPEN to continue: ',
        );
        prompt.close();
        if (answer.trim() !== 'OPEN') console.log('Cancelled. Nothing was changed.');
        else {
          await c.query('BEGIN');
          try {
            const done = await writeOpening(c);
            await c.query('COMMIT');
            console.log(`Wrote ${done.length} opening entries.`);
          } catch (e) {
            await c.query('ROLLBACK');
            throw e;
          }
        }
      }
    }
  } finally {
    c.release();
    await pool.end();
  }
}
