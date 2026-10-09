// Read-only check that the records agree with each other: bills with their lines, bill lines
// with the stock ledger, stock on hand with the ledger, goods receipts and transfers with the
// ledger, cash paid for goods with the drawer. It changes nothing.
//
//   node --env-file=.env.cloud scripts/reconcile.mjs      (npm run db:reconcile:cloud)
//
// Exit code 0 when everything agrees, 2 when something does not.
import { fileURLToPath } from 'node:url';
import { reconcile } from '../operations.mjs';

export { reconcile };

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const { createPool } = await import('../database.mjs');
  const pool = createPool();
  try {
    const r = await reconcile(pool);
    const n = r.counts;
    console.log(`ตรวจเมื่อ ${r.checkedAt}`);
    console.log(
      `บิล ${n.bills} ใบ (ใช้อยู่ ${n.active_bills} ใบ ยอด ${(n.active_total / 100).toFixed(2)} บาท) · สินค้า ${n.products} · สมุดสต็อก ${n.movements} รายการ · ใบรับ ${n.receipts} · ใบย้าย ${n.transfers} · เงินลิ้นชัก ${n.drawer_entries} รายการ · ปิดวัน ${n.closes} รอบ · วันขายที่เปิดอยู่ ${n.open_day ?? '-'}`,
    );
    for (const k of r.checks)
      console.log(`${k.bad === 0 ? 'ตรง   ' : 'ไม่ตรง'}  ${k.label}${k.bad ? ` — ${k.bad} รายการ` : ''}`);
    console.log(
      `ยอดสต็อกที่ตรวจกับสมุดได้ ${r.stockRowsChecked} แถว${r.stockRowsNotCheckable ? ` · ตรวจไม่ได้ ${r.stockRowsNotCheckable} แถว (รายการก่อน API 1.9.0 หรือใบย้ายก่อน API 1.10.1 ยังไม่มีรายการใหม่ในตำแหน่งนั้น)` : ''}`,
    );
    console.log(r.ok ? 'สรุป: ตรงกันทุกข้อ' : 'สรุป: พบข้อที่ไม่ตรง ดูรายการด้านบน');
    if (!r.ok) process.exitCode = 2;
  } catch (error) {
    console.error('Reconciliation failed:', error.code ?? error.message);
    process.exitCode = 1;
  } finally {
    await pool.end();
  }
}
