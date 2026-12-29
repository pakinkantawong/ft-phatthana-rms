// Sets the low-stock alert point of every product to one number, for the shelf and for the box
// (the owner's rule, 2026-10-10: warn when 3 pieces are left, each place by itself).
//
//   node scripts/set-alert-points.mjs 3                               reads and reports only
//   node --env-file=.env.cloud scripts/set-alert-points.mjs 3 --apply   writes
//
// One transaction, with a line in the activity record. Products that already have the number
// are not touched, so running it again changes nothing. The shop can still set a product's own
// alert points in the app afterwards. Prints numbers only.
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createPool } from '../database.mjs';

export async function setAlertPoints(pool, value, { apply = false } = {}) {
  if (!Number.isInteger(value) || value < 0 || value > 9999)
    throw Error('The alert point is a whole number, 0-9999');
  const c = await pool.connect();
  try {
    await c.query('BEGIN');
    const actor = (
      await c.query("SELECT id FROM users WHERE role='manager' AND active ORDER BY username LIMIT 1")
    ).rows[0];
    if (!actor) throw Error('No active manager account to record the change under');
    const n = (
      await c.query(
        `SELECT count(*)::int AS products,count(*) FILTER (WHERE threshold<>$1 OR box_threshold<>$1)::int AS to_change
        FROM products WHERE deleted_at IS NULL`,
        [value],
      )
    ).rows[0];
    const report = { alert_point: value, ...n, applied: false };
    if (!apply || !n.to_change) {
      await c.query('ROLLBACK');
      return report;
    }
    await c.query(
      `UPDATE products SET threshold=$1,box_threshold=$1,version=version+1
      WHERE deleted_at IS NULL AND (threshold<>$1 OR box_threshold<>$1)`,
      [value],
    );
    await c.query(
      "INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,'products.alert_points','owner script',$2)",
      [actor.id, JSON.stringify({ alert_point: value, products: n.to_change })],
    );
    await c.query('COMMIT');
    return { ...report, applied: true };
  } catch (e) {
    await c.query('ROLLBACK').catch(() => {});
    throw e;
  } finally {
    c.release();
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const [value, ...flags] = process.argv.slice(2);
  const pool = createPool();
  try {
    const r = await setAlertPoints(pool, Number(value), { apply: flags.includes('--apply') });
    console.log(JSON.stringify(r));
    console.log(
      r.applied
        ? `ตั้งจุดเตือนเป็น ${r.alert_point} ชิ้น ให้สินค้า ${r.to_change} รายการแล้ว (เชลฟ์และกล่อง)`
        : r.to_change
          ? `ยังไม่ได้เขียนอะไร: จะตั้งจุดเตือนเป็น ${r.alert_point} ชิ้น ให้สินค้า ${r.to_change} จาก ${r.products} รายการ (ใส่ --apply เพื่อตั้งจริง)`
          : `สินค้าทั้ง ${r.products} รายการมีจุดเตือน ${r.alert_point} ชิ้นอยู่แล้ว`,
    );
  } catch (e) {
    console.error('ไม่สำเร็จ ไม่มีอะไรถูกเขียน:', e.message);
    process.exitCode = 1;
  } finally {
    await pool.end();
  }
}
