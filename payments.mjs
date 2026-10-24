// Money received with no bill yet, and using it for a bill later: a QR the gateway confirmed after
// its sale could not be made (SE02 v.3 FR-39, NFR-15). Nobody records such money by hand (owner,
// 2026-10-24): the shop takes cash at the till and QR through the gateway only.
//
// Routes:
//   GET  /api/payments
import { z } from 'zod';

export function mountPayments({ app, pool }) {
  // Money the gateway confirmed is everyone's to follow up. Money recorded by hand before 2.16.5
  // stays its recorder's and the manager's.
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
}
