// Suppliers, and the money the shop has really paid them (SE02 v.3 FR-07, FR-09; ERD 6).
// Goods are received from a supplier at a purchase price (app.mjs, FR-08); paying for them is a
// record of its own, made by the manager, that names the receipt it pays.
//
// Routes:
//   GET  /api/suppliers
//   GET  /api/suppliers/:id
//   POST /api/suppliers
//   POST /api/suppliers/:id/update
//   POST /api/suppliers/payments
//   POST /api/suppliers/payments/:id/cancel
import { randomUUID } from 'node:crypto';
import { z } from 'zod';

const text = max => z.string().trim().min(1).max(max);
const blank = max => z.string().trim().max(max).default('');
// A short code the shop reads and types; it also starts the codes of that supplier's products.
export const supplierCode = /^[A-Z0-9]{2,6}$/;
const fields = z
  .object({
    code: z.string().trim().max(12).optional(),
    name: text(120),
    contact_name: blank(120),
    phone: blank(40),
    address: blank(300),
    active: z.boolean().optional(),
    version: z.number().int().positive().optional(),
  })
  .strict();
// How a supplier was paid: cash taken out of the drawer, a transfer from the shop's account, or
// another way that the note says.
const CHANNELS = { drawer: 'เงินสดจากลิ้นชัก', transfer: 'โอนจากบัญชีร้าน', other: 'ช่องทางอื่น' };
const payDoc = n => `SP-${String(n).padStart(5, '0')}`;
/** Where a receipt stands, from its cost and what has been paid for it (ERD: PaymentStatus). */
export const paymentStatus = (cost, paid) => (paid <= 0 ? 'UNPAID' : paid < cost ? 'PARTIAL' : 'PAID');

// A receipt with what it cost, what has been paid for it, and what the supplier took off its bill
// for a claim (claims.mjs). Cancelled payments and cancelled claim results count for nothing.
export const receiptSQL = `SELECT g.id,'GR-'||lpad(g.number::text,5,'0') AS number,g.supplier_id,g.supplier_invoice_no,g.received_at,
  g.total_cost::integer AS total_cost,g.cancelled_at IS NOT NULL AS cancelled,u.name AS actor,
  (SELECT coalesce(sum(i.quantity),0)::integer FROM goods_receipt_items i WHERE i.receipt_id=g.id) AS pieces,
  (SELECT coalesce(sum(p.amount),0)::integer FROM supplier_payments p WHERE p.receipt_id=g.id AND p.cancelled_at IS NULL) AS paid,
  (SELECT coalesce(sum(x.amount),0)::integer FROM claim_settlements x WHERE x.deduct_receipt_id=g.id AND x.cancelled_at IS NULL) AS deducted
  FROM goods_receipts g JOIN users u ON u.id=g.received_by`;

export function mountSuppliers({ app, pool, manager, mutate, ApiError, bookingDay, drawer }) {
  const audit = (c, req, action, reference, details = {}) =>
    c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      req.user.id,
      action,
      reference,
      JSON.stringify(details),
    ]);
  // An amount taken off the bill for a claim settles the receipt like money paid.
  const withStatus = r => ({
    ...r,
    status: paymentStatus(r.total_cost, r.paid + r.deducted),
    unpaid: r.total_cost - r.paid - r.deducted,
  });
  // What the shop still owes each supplier: receipts that stand, less the payments that stand
  // and less what claims took off the bills.
  const listSQL = `SELECT s.id,s.code,s.name,s.contact_name,s.phone,s.address,s.active,s.version,
    (SELECT count(*)::integer FROM goods_receipts g WHERE g.supplier_id=s.id AND g.cancelled_at IS NULL) AS receipts,
    (SELECT coalesce(sum(g.total_cost),0)::integer FROM goods_receipts g WHERE g.supplier_id=s.id AND g.cancelled_at IS NULL) AS received,
    (SELECT coalesce(sum(p.amount),0)::integer FROM supplier_payments p WHERE p.supplier_id=s.id AND p.cancelled_at IS NULL) AS paid,
    (SELECT coalesce(sum(x.amount),0)::integer FROM claim_settlements x JOIN goods_receipts g ON g.id=x.deduct_receipt_id
      WHERE g.supplier_id=s.id AND x.cancelled_at IS NULL) AS deducted,
    (SELECT count(*)::integer FROM supplier_claims k WHERE k.supplier_id=s.id AND k.status IN ('REQUESTED','APPROVED','SHIPPED')) AS open_claims
    FROM suppliers s`;
  const owed = s => ({ ...s, unpaid: s.received - s.paid - s.deducted });
  app.get('/api/suppliers', async (req, res) =>
    res.json({ rows: (await pool.query(`${listSQL} ORDER BY s.active DESC,s.code`)).rows.map(owed) }),
  );
  app.get('/api/suppliers/:id', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const supplier = (await pool.query(`${listSQL} WHERE s.id=$1`, [id])).rows[0];
    if (!supplier) throw new ApiError(404, 'ไม่พบผู้ขาย');
    const receipts = (
      await pool.query(`${receiptSQL} WHERE g.supplier_id=$1 ORDER BY g.number DESC LIMIT 200`, [id])
    ).rows.map(withStatus);
    const payments = (
      await pool.query(
        `SELECT p.id,'SP-'||lpad(p.number::text,5,'0') AS number,p.amount,p.channel,p.reference_no,p.note,p.paid_at,p.evidence_id,
        p.cancelled_at IS NOT NULL AS cancelled,p.cancel_reason,u.name AS actor,'GR-'||lpad(g.number::text,5,'0') AS receipt
        FROM supplier_payments p JOIN users u ON u.id=p.recorded_by JOIN goods_receipts g ON g.id=p.receipt_id
        WHERE p.supplier_id=$1 ORDER BY p.number DESC LIMIT 200`,
        [id],
      )
    ).rows;
    res.json({ supplier: owed(supplier), receipts, payments });
  });
  // Anyone signed in may add a supplier and correct how to reach one; taking a supplier out of
  // use (or back in) is the manager's.
  async function save(req, update) {
    const b = fields.parse(req.body);
    return mutate(req, async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('suppliers',0))");
      if (!update) {
        const code = (b.code ?? '').toUpperCase();
        if (!supplierCode.test(code))
          throw new ApiError(400, 'รหัสผู้ขายต้องเป็นตัวอักษรอังกฤษหรือตัวเลข 2–6 ตัว เช่น BC');
        if ((await c.query('SELECT 1 FROM suppliers WHERE code=$1', [code])).rowCount)
          throw new ApiError(409, 'รหัสผู้ขายนี้มีแล้ว');
        if (b.active === false && req.user.role !== 'manager')
          throw new ApiError(403, 'การปิดผู้ขายเป็นของผู้จัดการ');
        const row = (
          await c.query(
            `INSERT INTO suppliers(id,code,name,contact_name,phone,address,active,created_by) VALUES($1,$2,$3,$4,$5,$6,$7,$8)
            RETURNING id,code,name,contact_name,phone,address,active,version`,
            [randomUUID(), code, b.name, b.contact_name, b.phone, b.address, b.active ?? true, req.user.id],
          )
        ).rows[0];
        await audit(c, req, 'supplier.created', row.code, row);
        return row;
      }
      const id = z.uuid().parse(req.params.id);
      const old = (await c.query('SELECT * FROM suppliers WHERE id=$1 FOR UPDATE', [id])).rows[0];
      if (!old) throw new ApiError(404, 'ไม่พบผู้ขาย');
      if (b.version !== old.version)
        throw new ApiError(409, 'ผู้ขายนี้ถูกแก้จากเครื่องอื่น กรุณาเปิดหน้านี้ใหม่');
      // The code starts the codes of that supplier's products: it stays as it was given.
      if (b.code !== undefined && b.code.toUpperCase() !== old.code)
        throw new ApiError(400, 'รหัสผู้ขายเปลี่ยนไม่ได้');
      const active = b.active ?? old.active;
      if (active !== old.active && req.user.role !== 'manager')
        throw new ApiError(403, 'การปิดหรือเปิดผู้ขายเป็นของผู้จัดการ');
      const row = (
        await c.query(
          `UPDATE suppliers SET name=$2,contact_name=$3,phone=$4,address=$5,active=$6,version=version+1 WHERE id=$1
          RETURNING id,code,name,contact_name,phone,address,active,version`,
          [id, b.name, b.contact_name, b.phone, b.address, active],
        )
      ).rows[0];
      await audit(c, req, 'supplier.updated', row.code, row);
      return row;
    });
  }
  app.post('/api/suppliers', async (req, res) => res.status(201).json(await save(req, false)));
  // ---- Paying a supplier: the manager's record of money that really left, for one receipt.
  app.post('/api/suppliers/payments', manager, async (req, res) => {
    const b = z
      .object({
        receipt_id: z.uuid(),
        amount: z.number().int().min(1).max(1000000000),
        channel: z.enum(['drawer', 'transfer', 'other']),
        reference_no: blank(80),
        note: blank(300),
        evidence_id: z.uuid().nullable().optional(),
      })
      .strict()
      .parse(req.body);
    res.status(201).json(
      await mutate(req, async c => {
        // Locked first, read after: in one statement the sums would be those from before the wait.
        await c.query('SELECT 1 FROM goods_receipts WHERE id=$1 FOR UPDATE', [b.receipt_id]);
        const g = (await c.query(`${receiptSQL} WHERE g.id=$1`, [b.receipt_id])).rows[0];
        if (!g) throw new ApiError(404, 'ไม่พบใบรับสินค้า');
        if (g.cancelled) throw new ApiError(409, `ใบรับ ${g.number} ยกเลิกแล้ว จ่ายเงินไม่ได้`);
        if (!g.supplier_id) throw new ApiError(409, `ใบรับ ${g.number} ไม่ได้ระบุผู้ขาย`);
        const owing = g.total_cost - g.paid - g.deducted;
        if (b.amount > owing)
          throw new ApiError(
            409,
            `ใบรับ ${g.number} ค้างจ่าย ${(owing / 100).toFixed(2)} บาท จ่ายเกินนั้นไม่ได้`,
          );
        if (
          b.evidence_id &&
          !(await c.query('SELECT 1 FROM evidence_files WHERE id=$1', [b.evidence_id])).rowCount
        )
          throw new ApiError(404, 'ไม่พบรูปหลักฐาน');
        // Cash from the drawer is booked to the round of this moment, like any money that leaves it.
        const day = b.channel === 'drawer' ? await drawer.drawerPays(c, b.amount) : await bookingDay();
        const id = randomUUID();
        const number = payDoc(
          (
            await c.query(
              `INSERT INTO supplier_payments(id,supplier_id,receipt_id,amount,channel,reference_no,note,evidence_id,business_date,recorded_by)
              VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10) RETURNING number`,
              [
                id,
                g.supplier_id,
                g.id,
                b.amount,
                b.channel,
                b.reference_no,
                b.note,
                b.evidence_id ?? null,
                day,
                req.user.id,
              ],
            )
          ).rows[0].number,
        );
        const supplier = (await c.query('SELECT code,name FROM suppliers WHERE id=$1', [g.supplier_id]))
          .rows[0];
        if (b.channel === 'drawer')
          await drawer.recordCash(c, req, {
            type: 'out',
            amount: b.amount,
            reason: `จ่ายผู้ขาย ${supplier.name} · ${g.number}`,
            reference: number,
          });
        const paid = g.paid + b.amount;
        await audit(c, req, 'supplier.paid', number, {
          supplier: supplier.code,
          receipt: g.number,
          amount: b.amount,
          channel: b.channel,
          ...(b.reference_no ? { reference_no: b.reference_no } : {}),
        });
        return {
          id,
          number,
          receipt: g.number,
          amount: b.amount,
          channel: b.channel,
          paid,
          unpaid: g.total_cost - paid - g.deducted,
          status: paymentStatus(g.total_cost, paid + g.deducted),
        };
      }),
    );
  });
  // A payment recorded by mistake is cancelled, not erased; cash it took from the drawer comes back.
  app.post('/api/suppliers/payments/:id/cancel', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const p = (
          await c.query(
            "SELECT p.*,'SP-'||lpad(p.number::text,5,'0') AS doc FROM supplier_payments p WHERE p.id=$1 FOR UPDATE",
            [id],
          )
        ).rows[0];
        if (!p) throw new ApiError(404, 'ไม่พบรายการจ่ายเงินผู้ขาย');
        if (p.cancelled_at) throw new ApiError(409, 'รายการนี้ยกเลิกไปแล้ว');
        await c.query(
          'UPDATE supplier_payments SET cancelled_at=now(),cancelled_by=$2,cancel_reason=$3 WHERE id=$1',
          [id, req.user.id, b.reason],
        );
        if (p.channel === 'drawer')
          await drawer.recordCash(c, req, {
            type: 'in',
            amount: p.amount,
            reason: `ยกเลิกการจ่ายผู้ขาย ${p.doc}: ${b.reason}`,
            reference: p.doc,
          });
        await audit(c, req, 'supplier.payment_cancelled', p.doc, { reason: b.reason, amount: p.amount });
        return { ok: true, number: p.doc, amount: p.amount };
      }),
    );
  });
  app.post('/api/suppliers/:id/update', async (req, res) => res.json(await save(req, true)));
  return { CHANNELS };
}
