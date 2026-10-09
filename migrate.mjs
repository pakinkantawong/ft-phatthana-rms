// Brings a database up to date: numbered migrations, then the readable views. Can add demo data to an empty test database.
import { runMigrations, dropViews, applyViews } from './migration-runner.mjs';
import { randomUUID } from 'node:crypto';
import argon2 from 'argon2';
import { createPool } from './database.mjs';
import 'dotenv/config';

export async function migrate(pool, password, { seedDemo = false } = {}) {
  await dropViews(pool);
  await runMigrations(pool);
  await applyViews(pool);
  if (password) {
    const hash = await argon2.hash(password, { type: argon2.argon2id });
    // The first two accounts, by employee number: 01 the manager, 02 a member of staff.
    for (const [username, name, role] of [
      ['01', 'ผู้จัดการ', 'manager'],
      ['02', 'พนักงาน', 'staff'],
    ]) {
      await pool.query(
        'INSERT INTO users(id,username,name,password_hash,role) VALUES($1,$2,$3,$4,$5) ON CONFLICT(username) DO NOTHING',
        [randomUUID(), username, name, hash, role],
      );
    }
  }
  if (!seedDemo) return; // Demo inventory is opt-in and never resets on restart.
  const c = await pool.connect();
  try {
    await c.query('BEGIN');
    let i = 0;
    for (const name of ['เสื้อนักเรียน', 'กางเกงนักเรียน', 'กระโปรงนักเรียน']) {
      for (const color of name === 'เสื้อนักเรียน' ? ['ขาว', 'ฟ้า'] : ['กรมท่า', 'ดำ']) {
        for (const size of ['S', 'M', 'L', 'XL']) {
          i++;
          const id = `WW${String(i).padStart(3, '0')}`;
          await c.query('INSERT INTO product_models(id,name) VALUES($1,$2) ON CONFLICT DO NOTHING', [
            id,
            name,
          ]);
          const result = await c.query(
            'INSERT INTO products(id,name,color,size,barcode,price,threshold,model_id) VALUES($1,$2,$3,$4,$5,$6,12,$1) ON CONFLICT DO NOTHING RETURNING id',
            [id, name, color, size, id, name === 'เสื้อนักเรียน' ? 18000 : 25000],
          );
          if (result.rowCount) {
            await c.query('INSERT INTO barcode_refs(product_id,code) VALUES($1,$1)', [id]);
            await c.query("INSERT INTO price_history(product_id,price,reason) VALUES($1,$2,'demo seed')", [
              id,
              name === 'เสื้อนักเรียน' ? 18000 : 25000,
            ]);
            await c.query(
              "INSERT INTO stock(product_id,location,quantity) VALUES($1,'box',10),($1,'shelf',$2)",
              [id, ((i - 1) % 7) + 1],
            );
          }
        }
      }
    }
    await c.query('COMMIT');
  } catch (e) {
    await c.query('ROLLBACK');
    throw e;
  } finally {
    c.release();
  }
}
if (process.argv[1]?.endsWith('migrate.mjs')) {
  const pool = createPool();
  try {
    if (process.argv.includes('--dry-run')) console.log(await runMigrations(pool, { dryRun: true }));
    else {
      // The first accounts (01 manager, 02 staff) get a password that the account rule accepts.
      const seed = process.env.SEED_PASSWORD;
      if (seed) {
        const { passwordProblem } = await import('./catalog.mjs');
        const problem = passwordProblem(seed);
        if (problem) throw new Error(`SEED_PASSWORD: ${problem}`);
      }
      await migrate(pool, seed, { seedDemo: process.env.SEED_DEMO === 'true' });
      console.log('Migration complete');
    }
  } finally {
    await pool.end();
  }
}
