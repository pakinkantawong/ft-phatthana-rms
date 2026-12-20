// DR-04 (SRS T02 v1.0): erase or mask personal data that has passed the shop's retention
// proposed policy (TBD-03 remains open; docs/ops/privacy-retention.md).
// Without --apply it only counts what would go; with --apply it erases and writes a SYSTEM
// audit record (time/counts, not the identity of the operator running this command).
//
//   npm run privacy:retention:cloud               (count only)
//   npm run privacy:retention:cloud -- --apply    (erase)
//
// Policy, counted from the end of the calendar year (Asia/Bangkok) of the record:
//   - slip and evidence pictures of bills, refunds and payments: proposed 5 years;
//   - slips that failed their check or whose transfer was cancelled: 1 year from upload;
//   - sign-in data (sessions, failed tries): 30 days (also cleared at each sign-in);
//   - staff who left: their name is masked 5 years after the year they were deactivated;
//   - supplier contacts: masked 5 years after the year of the supplier's last record;
//   - names of people who took the weekly money: masked with the week, after 5 years.
// The bills themselves stay: amounts and stock are not personal data and the ledger must agree.
// The active shop QR is never erased.
import { fileURLToPath } from 'node:url';

export const MASK = 'ปกปิดตามระยะเวลาเก็บข้อมูล';

// End of the year 5 years back: a record of 2026 is kept to the end of 2031.
const YEARS = `(date_trunc('year', ($1::timestamptz) AT TIME ZONE 'Asia/Bangkok') - interval '5 years') AT TIME ZONE 'Asia/Bangkok'`;
// The same day as a calendar date, for records kept by date (a week's last day).
const YEAR_DATE = `(date_trunc('year', ($1::timestamptz) AT TIME ZONE 'Asia/Bangkok') - interval '5 years')::date`;

// Age alone does not close a business item. Apply the same exclusions to the preview and
// to both erasure categories, including a file reused by more than one transaction.
const noOpenWork = `
  AND NOT EXISTS (
    SELECT 1 FROM transfer_slips s JOIN transfer_payments t ON t.id=s.transfer_id
    WHERE s.evidence_id=f.id AND (
      t.status IN ('AWAITING_SLIP','TO_REVIEW','NEEDS_FIX')
      OR EXISTS (SELECT 1 FROM payment_allocations a WHERE a.payment_id=t.payment_record_id
        AND a.account='unallocated' GROUP BY a.payment_id HAVING sum(a.amount)>0)
      OR EXISTS (SELECT 1 FROM exchanges e WHERE e.id=t.exchange_id AND e.status IN ('pending','approved'))
      OR EXISTS (SELECT 1 FROM close_adjustments a WHERE a.source_type='transfer'
        AND a.source_id=t.id AND a.status='PENDING')))
  AND NOT EXISTS (
    SELECT 1 FROM payment_records p WHERE p.evidence_id=f.id AND EXISTS (
      SELECT 1 FROM payment_allocations a WHERE a.payment_id=p.id AND a.account='unallocated'
      GROUP BY a.payment_id HAVING sum(a.amount)>0))
  AND NOT EXISTS (
    SELECT 1 FROM supplier_claims k WHERE k.status IN ('REQUESTED','APPROVED','SHIPPED') AND (
      k.evidence_id=f.id
      OR EXISTS (SELECT 1 FROM claim_settlements s WHERE s.claim_id=k.id AND s.evidence_id=f.id)
      OR EXISTS (SELECT 1 FROM supplier_claim_items i JOIN supplier_payments p ON p.receipt_id=i.receipt_id
        WHERE i.claim_id=k.id AND p.evidence_id=f.id)))
  AND NOT EXISTS (
    SELECT 1 FROM refunds r WHERE r.evidence_id=f.id AND (
      (r.paid_from='manager' AND r.amount>coalesce((SELECT sum(s.amount) FROM manager_settlements s WHERE s.refund_id=r.id),0))
      OR EXISTS (SELECT 1 FROM exchanges e WHERE e.id=r.exchange_id AND e.status IN ('pending','approved'))))`;

const steps = [
  {
    key: 'failed_slips',
    label: 'รูปสลิปที่ตรวจไม่ผ่านหรือรายการโอนยกเลิก (เกิน 1 ปี)',
    where: `f.erased_at IS NULL AND f.id IN (
      SELECT x.evidence_id FROM transfer_slips x JOIN transfer_payments t ON t.id=x.transfer_id
      WHERE x.uploaded_at < $1::timestamptz - interval '1 year'
        AND x.result IS DISTINCT FROM 'PASS' AND t.status IN ('CONFIRMED','CANCELLED'))
      AND NOT EXISTS (SELECT 1 FROM transfer_slips p WHERE p.evidence_id=f.id AND p.result='PASS')
      AND NOT EXISTS (SELECT 1 FROM store_qrs q WHERE q.image_id=f.id AND q.active)
      ${noOpenWork}`,
  },
  {
    key: 'old_pictures',
    label: 'รูปและไฟล์หลักฐานที่เก็บครบ 5 ปี',
    where: `f.erased_at IS NULL AND f.created_at < ${YEARS}
      AND NOT EXISTS (SELECT 1 FROM store_qrs q WHERE q.image_id=f.id AND q.active)
      ${noOpenWork}`,
  },
];

async function counts(c, at) {
  const out = {};
  for (const s of steps)
    out[s.key] = (await c.query(`SELECT count(*)::int n FROM evidence_files f WHERE ${s.where}`, [at])).rows[0].n;
  out.sign_in = (
    await c.query(
      `SELECT (SELECT count(*) FROM sessions WHERE expires_at < $1::timestamptz - interval '30 days')
        + (SELECT count(*) FROM login_failures WHERE window_started_at < $1::timestamptz - interval '30 days') AS n`,
      [at],
    )
  ).rows[0].n * 1;
  out.former_staff = (await c.query(`SELECT count(*)::int n FROM (${leavers}) l`, [at])).rows[0].n;
  out.supplier_contacts = (await c.query(`SELECT count(*)::int n FROM (${quietSuppliers}) q`, [at])).rows[0].n;
  out.weekly_receivers = (
    await c.query(
      `SELECT count(*)::int n FROM weekly_summaries WHERE coalesce(receiver_name,'') NOT IN ('${MASK}','') AND week_end < ${YEAR_DATE}`,
      [at],
    )
  ).rows[0].n;
  return out;
}

// Deactivated accounts whose last change to inactive is in a year that is 5 years past.
const leavers = `SELECT u.id FROM users u
  WHERE NOT u.active AND u.name<>'${MASK}'
    AND (SELECT max(a.created_at) FROM audit_logs a
         WHERE a.reference=u.id::text AND a.action='user.updated' AND a.details->>'active'='false') < ${YEARS}`;

// Inactive suppliers with a contact on file and nothing recorded with them for 5 years.
const quietSuppliers = `SELECT s.id FROM suppliers s
  WHERE NOT s.active AND (coalesce(s.contact_name,'')<>'' OR coalesce(s.phone,'')<>'' OR coalesce(s.address,'')<>'')
    AND greatest(s.created_at,
      (SELECT max(g.received_at) FROM goods_receipts g WHERE g.supplier_id=s.id),
      (SELECT max(p.paid_at) FROM supplier_payments p WHERE p.supplier_id=s.id),
      (SELECT max(k.requested_at) FROM supplier_claims k WHERE k.supplier_id=s.id)) < ${YEARS}`;

/// Counts (and with apply, erases) what the policy says is due at `at`.
export async function retention(pool, { apply = false, at = new Date() } = {}) {
  const c = await pool.connect();
  try {
    await c.query('BEGIN');
    // One run at a time; a second waits and then finds nothing left to do.
    await c.query("SELECT pg_advisory_xact_lock(hashtextextended('privacy-retention',0))");
    const due = await counts(c, at);
    if (apply) {
      for (const s of steps)
        await c.query(
          `UPDATE evidence_files f SET bytes='\\x'::bytea, size=0, erased_at=$1::timestamptz WHERE ${s.where}`,
          [at],
        );
      await c.query(`DELETE FROM sessions WHERE expires_at < $1::timestamptz - interval '30 days'`, [at]);
      await c.query(`DELETE FROM login_failures WHERE window_started_at < $1::timestamptz - interval '30 days'`, [at]);
      const gone = (await c.query(`UPDATE users SET name='${MASK}' WHERE id IN (${leavers}) RETURNING id`, [at])).rows.map(r => r.id);
      if (gone.length) {
        await c.query(`UPDATE sales SET actor_name='${MASK}' WHERE actor = ANY($1::uuid[])`, [gone]);
        // The account's own history held its name too.
        await c.query(
          `UPDATE audit_logs SET details = details || jsonb_build_object('name','${MASK}')
           WHERE reference = ANY($1::text[]) AND action LIKE 'user.%' AND details ? 'name'`,
          [gone.map(String)],
        );
      }
      await c.query(
        `UPDATE suppliers SET contact_name='', phone='', address='', version=version+1 WHERE id IN (${quietSuppliers})`,
        [at],
      );
      await c.query(
        `UPDATE weekly_summaries SET receiver_name='${MASK}' WHERE coalesce(receiver_name,'') NOT IN ('${MASK}','') AND week_end < ${YEAR_DATE}`,
        [at],
      );
      await c.query(
        `INSERT INTO audit_logs(actor,actor_type,source_event,action,reference,details,created_at)
         VALUES(NULL,'SYSTEM','retention','privacy.retention',$1,$2,$3)`,
        [at.toISOString().slice(0, 10), JSON.stringify(due), at],
      );
    }
    await c.query('COMMIT');
    return { applied: apply, at: at.toISOString(), due };
  } catch (e) {
    await c.query('ROLLBACK').catch(() => {});
    throw e;
  } finally {
    c.release();
  }
}

export const labels = {
  failed_slips: steps[0].label,
  old_pictures: steps[1].label,
  sign_in: 'ข้อมูลการเข้าระบบที่เก่ากว่า 30 วัน',
  former_staff: 'ชื่อพนักงานที่ลาออกครบ 5 ปี (ปกปิดในบัญชี บิล และประวัติบัญชี)',
  supplier_contacts: 'ชื่อผู้ติดต่อ เบอร์ และที่อยู่ของผู้ขายที่เลิกใช้ครบ 5 ปี',
  weekly_receivers: 'ชื่อผู้รับเงินรายสัปดาห์ที่ครบ 5 ปี',
};

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const { createPool } = await import('../database.mjs');
  const pool = createPool();
  const apply = process.argv.includes('--apply');
  try {
    const r = await retention(pool, { apply });
    console.log(apply ? `ลบหรือปกปิดแล้ว เมื่อ ${r.at}` : `นับอย่างเดียว ยังไม่ลบ (${r.at})`);
    for (const [k, n] of Object.entries(r.due)) console.log(`${String(n).padStart(6)}  ${labels[k]}`);
    if (!apply) console.log('ถ้าถูกต้อง สั่งลบด้วย: npm run privacy:retention:cloud -- --apply');
  } catch (error) {
    console.error('Retention failed:', error.code ?? error.message);
    process.exitCode = 1;
  } finally {
    await pool.end();
  }
}
