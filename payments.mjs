// Money that was taken before a bill existed, and using it for a bill later.
//
// Routes:
//   GET  /api/payments
//   GET  /api/payments/:id
//   POST /api/payments
import { randomUUID } from 'node:crypto';
import { z } from 'zod';

export function mountPayments({ app, pool, mutate, ApiError, bookingDay, manualQr }) {
  // Money the gateway confirmed is everyone's to follow up. Money taken before a bill existed is
  // recorded by the manager only (owner, 2026-10-22), and anyone at the till may then make its
  // bill; what a cashier recorded before that rule stays theirs and the manager's.
  const summary = `SELECT p.id,p.amount,p.method,p.source,p.created_at,p.actor,u.name AS actor_name,a.note,p.evidence_id,
    coalesce((SELECT sum(amount) FROM payment_allocations WHERE payment_id=p.id AND account='unallocated'),0)::integer AS available
    FROM payment_records p JOIN payment_attempts a ON a.id=p.attempt_id JOIN users u ON u.id=p.actor`;
  app.get('/api/payments', async (req, res) => {
    const q = z.object({ before: z.uuid().optional() }).parse(req.query);
    const rows = (
      await pool.query(
        `SELECT * FROM (${summary}) p WHERE ($1 OR actor=$2 OR source='gateway' OR actor IN (SELECT id FROM users WHERE role='manager')) AND available>0
      AND ($3::uuid IS NULL OR (created_at,id)<(SELECT created_at,id FROM payment_records WHERE id=$3)) ORDER BY created_at DESC,id DESC LIMIT 51`,
        [req.user.role === 'manager', req.user.id, q.before ?? null],
      )
    ).rows;
    res.json({ rows: rows.slice(0, 50), next: rows.length > 50 ? rows[49].id : null });
  });
  app.get('/api/payments/:id', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const p = (
      await pool.query(`${summary} WHERE p.id=$1 AND ($2 OR p.actor=$3 OR p.source='gateway' OR p.actor IN (SELECT id FROM users WHERE role='manager'))`, [
        id,
        req.user.role === 'manager',
        req.user.id,
      ])
    ).rows[0];
    if (!p) throw new ApiError(404, 'ไม่พบเงินรับ');
    const entries = (
      await pool.query(
        'SELECT id,account,amount,sale_id,refund_id,created_at FROM payment_allocations WHERE payment_id=$1 ORDER BY id',
        [id],
      )
    ).rows;
    res.json({ ...p, entries });
  });
  app.post('/api/payments', async (req, res) => {
    if (req.user.role !== 'manager')
      throw new ApiError(403, 'ผู้จัดการเท่านั้นที่บันทึกเงินที่รับไว้ก่อนมีบิลได้');
    const b = z
      .object({
        amount: z.number().int().positive().max(1000000000),
        method: z.enum(['เงินสด', 'พร้อมเพย์']),
        note: z.string().trim().min(1).max(300),
        evidence_id: z.uuid().nullable().optional(),
      })
      .strict()
      .parse(req.body);
    // Money paid by QR is recorded by the system itself, when the gateway confirms it.
    if (b.method === 'พร้อมเพย์' && !manualQr)
      throw new ApiError(
        400,
        'เงินที่ลูกค้าจ่ายผ่าน QR ระบบบันทึกให้เองเมื่อ Payment Gateway ยืนยัน บันทึกเองได้เฉพาะเงินสด',
      );
    res.status(201).json(
      await mutate(req, async c => {
        if (b.evidence_id) {
          const e = (await c.query('SELECT uploaded_by FROM evidence_files WHERE id=$1', [b.evidence_id]))
            .rows[0];
          if (!e || (e.uploaded_by !== req.user.id && req.user.role !== 'manager'))
            throw new ApiError(404, 'ไม่พบหลักฐาน');
        }
        const id = randomUUID();
        await c.query(
          'INSERT INTO payment_attempts(id,actor,request_key,method,note) VALUES($1,$2,$3,$4,$5)',
          [id, req.user.id, req.headers['idempotency-key'], b.method, b.note],
        );
        // Money received belongs to the open business day.
        await c.query(
          "INSERT INTO payment_records(id,attempt_id,amount,method,actor,evidence_id,source,business_date) VALUES($1,$1,$2,$3,$4,$5,'received',$6)",
          [id, b.amount, b.method, req.user.id, b.evidence_id ?? null, await bookingDay(c)],
        );
        await c.query(
          "INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,'payment.received',$2,$3)",
          [req.user.id, id, JSON.stringify({ amount: b.amount, method: b.method })],
        );
        return (await c.query(`${summary} WHERE p.id=$1`, [id])).rows[0];
      }),
    );
  });
}
