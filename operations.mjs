// The shop's other jobs: cancelling a bill, refunds, the cash drawer, business days and the day
// close, cancelling a goods receipt, stock counts, the activity record, the sales report and the
// records check. (Exchanging goods is in exchanges.mjs.)
//
// Routes:
//   POST /api/evidence
//   GET  /api/evidence/:id
//   POST /api/sales/:id/cancel
//   POST /api/refunds
//   GET  /api/refunds
//   POST /api/refunds/:id/settle
//   GET  /api/cash
//   POST /api/cash
//   POST /api/cash/:id/reverse
//   GET  /api/days
//   GET  /api/days/:date
//   POST /api/days/:date/count
//   POST /api/days/:date/confirm
//   POST /api/stock/receipts/:id/cancel
//   GET  /api/counts
//   POST /api/counts
//   POST /api/counts/:id/submit
//   POST /api/counts/:id/cancel
//   POST /api/counts/:id/approve
//   POST /api/counts/:id/reject
//   GET  /api/activity
//   GET  /api/reports/sales
//   GET  /api/reconcile
import express from 'express';
import { z } from 'zod';
import { createHash, randomUUID } from 'node:crypto';

const sku = z.string().regex(/^[A-Za-z0-9_-]{1,40}$/);
const location = z.enum(['box', 'shelf']);
const method = z.enum(['เงินสด', 'พร้อมเพย์']);
const amount = z.number().int().min(1).max(1000000000);
const text = max => z.string().trim().min(1).max(max);
const note = z.string().trim().max(300).default('');
const date = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const today = "(now() AT TIME ZONE 'Asia/Bangkok')::date";
const doc = (prefix, n) => `${prefix}-${String(n).padStart(5, '0')}`;

export function mountOperations({
  app,
  pool,
  manager,
  mutate,
  ApiError,
  saleSQL,
  currentDay,
  bookingDay,
  closesAt,
  roundOf,
  broadcast,
}) {
  const audit = (c, req, action, reference, details = {}) =>
    c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      req.user.id,
      action,
      reference,
      JSON.stringify(details),
    ]);
  const evidence = async (c, id, req) => {
    if (!id) return null;
    const row = (await c.query('SELECT uploaded_by FROM evidence_files WHERE id=$1', [id])).rows[0];
    if (!row || (row.uploaded_by !== req.user.id && req.user.role !== 'manager')) {
      const error = new ApiError(404, 'ไม่พบไฟล์หลักฐาน');
      error.accessDenied = Boolean(row);
      throw error;
    }
    return id;
  };
  async function lockStock(c, id, loc) {
    const row = (
      await c.query('SELECT quantity FROM stock WHERE product_id=$1 AND location=$2 FOR UPDATE', [id, loc])
    ).rows[0];
    if (!row) throw new ApiError(404, `ไม่พบสินค้า ${id}`);
    return row.quantity;
  }
  const move = (c, req, id, type, qty, loc, reference) =>
    c.query(
      'INSERT INTO movements(product_id,type,quantity,location,actor,reference) VALUES($1,$2,$3,$4,$5,$6)',
      [id, type, qty, loc, req.user.id, reference],
    );

  // Private evidence: JPEG/PNG only, readable by the uploader and managers.
  app.post(
    '/api/evidence',
    express.raw({ type: ['image/jpeg', 'image/png','application/pdf'], limit: '5mb' }),
    async (req, res) => {
      const bytes = req.body;
      if (!Buffer.isBuffer(bytes) || !bytes.length)
        throw new ApiError(400, 'แนบไฟล์ JPEG PNG หรือ PDF ไม่เกิน 5 MB');
      const mime = bytes.subarray(0, 3).equals(Buffer.from([0xff, 0xd8, 0xff]))
        ? 'image/jpeg'
        : bytes.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))
          ? 'image/png'
          : bytes.subarray(0,5).toString()==='%PDF-' && bytes.subarray(-1024).includes(Buffer.from('%%EOF')) ? 'application/pdf' : null;
      if (!mime || mime !== req.headers['content-type'])
        throw new ApiError(400, 'ไฟล์ต้องเป็น JPEG PNG หรือ PDF');
      const sha = createHash('sha256').update(bytes).digest('hex');
      const row = (
        await pool.query(
          `INSERT INTO evidence_files(id,sha256,mime,bytes,size,uploaded_by) VALUES($1,$2,$3,$4,$5,$6)
      ON CONFLICT(sha256,uploaded_by) DO UPDATE SET sha256=excluded.sha256,
        -- The same file again after it was erased (DR-04): the picture comes back.
        bytes=CASE WHEN evidence_files.erased_at IS NULL THEN evidence_files.bytes ELSE excluded.bytes END,
        size=CASE WHEN evidence_files.erased_at IS NULL THEN evidence_files.size ELSE excluded.size END,
        erased_at=NULL RETURNING id`,
          [randomUUID(), sha, mime, bytes, bytes.length, req.user.id],
        )
      ).rows[0];
      res.status(201).json({ id: row.id });
    },
  );
  app.get('/api/evidence/:id', async (req, res) => {
    const row = (
      await pool.query('SELECT mime,bytes,uploaded_by,erased_at FROM evidence_files WHERE id=$1', [
        z.uuid().parse(req.params.id),
      ])
    ).rows[0];
    if (!row || (row.uploaded_by !== req.user.id && req.user.role !== 'manager'))
      throw new ApiError(404, 'ไม่พบไฟล์หลักฐาน');
    if (row.erased_at) throw new ApiError(410, 'รูปนี้ลบแล้วตามระยะเวลาเก็บข้อมูลของร้าน');
    res.set('Cache-Control', 'private, no-store').set('Content-Disposition', `attachment; filename="${req.params.id}.${row.mime==='application/pdf'?'pdf':row.mime==='image/png'?'png':'jpg'}"`).type(row.mime).send(row.bytes);
  });

  // ---- Whole-bill cancellation, refunds and manager advances ----
  const refundBody = z
    .object({
      payment_record_id: z.uuid().optional(),
      amount,
      method,
      paid_from: z.enum(['drawer', 'manager']),
      evidence_id: z.uuid().nullable().optional(),
    })
    .strict();
  async function insertRefund(
    c,
    req,
    r,
    { saleId = null, cancellationId = null, exchangeId = null, reason },
  ) {
    if (r.method === 'พร้อมเพย์' && !r.evidence_id)
      throw new ApiError(400, 'คืนเงินพร้อมเพย์ต้องแนบหลักฐานการโอน');
    if (r.payment_record_id && !saleId) {
      const p = (
        await c.query('SELECT id FROM payment_records WHERE id=$1 FOR UPDATE', [r.payment_record_id])
      ).rows[0];
      if (!p) throw new ApiError(404, 'ไม่พบเงินรับ');
      const available = Number(
        (
          await c.query(
            "SELECT coalesce(sum(amount),0) AS amount FROM payment_allocations WHERE payment_id=$1 AND account='unallocated'",
            [r.payment_record_id],
          )
        ).rows[0].amount,
      );
      if (available < r.amount) throw new ApiError(409, 'ยอดคืนเกินเงินรับที่ยังไม่ได้ใช้');
    }
    const id = randomUUID();
    const day =
      r.paid_from === 'drawer' && r.method === 'เงินสด' ? await drawerPays(c, r.amount) : await bookingDay(c);
    const n = (
      await c.query(
        `INSERT INTO refunds(id,sale_id,cancellation_id,amount,method,paid_from,evidence_id,reason,actor,business_date,payment_record_id,exchange_id) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$11,$10,$12) RETURNING number`,
        [
          id,
          saleId,
          cancellationId,
          r.amount,
          r.method,
          r.paid_from,
          await evidence(c, r.evidence_id, req),
          reason,
          req.user.id,
          r.payment_record_id ?? null,
          day,
          exchangeId,
        ],
      )
    ).rows[0].number;
    await audit(c, req, 'refund.recorded', doc('RF', n), {
      amount: r.amount,
      method: r.method,
      paid_from: r.paid_from,
      sale: saleId,
      ...(exchangeId ? { exchange: exchangeId } : {}),
    });
    return doc('RF', n);
  }
  app.post('/api/sales/:id/cancel', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({
        reason: text(300),
        returns: z
          .array(z.object({ id: sku, location, qty: z.number().int().min(1).max(9999) }).strict())
          .max(100),
        refund: refundBody.nullable(),
      })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const s = (await c.query('SELECT * FROM sales WHERE id=$1 FOR UPDATE', [id])).rows[0];
        if (!s) throw new ApiError(404, 'ไม่พบบิล');
        if (s.status !== 'active') throw new ApiError(409, 'บิลนี้ยกเลิกแล้ว');
        // Lock every right before checking exchanges. A predicate-only lock misses
        // untouched rights and lets a concurrent request appear after the check.
        await c.query('SELECT id FROM holdings WHERE sale_id=$1 ORDER BY id FOR UPDATE', [id]);
        if (
          (
            await c.query(
              `SELECT 1 FROM holdings h WHERE h.sale_id=$1 AND (h.quantity<>h.original_quantity
                OR EXISTS(SELECT 1 FROM exchanges e WHERE e.original_sale_id=$1 AND e.status NOT IN ('rejected','cancelled'))) FOR UPDATE OF h`,
              [id],
            )
          ).rowCount
        )
          throw new ApiError(409, 'บิลนี้มีการเปลี่ยนสินค้าแล้ว ยกเลิกทั้งบิลไม่ได้');
        const sold = Object.fromEntries(
          (await c.query('SELECT product_id,quantity FROM sale_items WHERE sale_id=$1', [id])).rows.map(r => [
            r.product_id,
            r.quantity,
          ]),
        );
        const back = {};
        for (const r of b.returns) {
          if (!(r.id in sold)) throw new ApiError(400, `${r.id} ไม่อยู่ในบิลนี้`);
          back[r.id] = (back[r.id] ?? 0) + r.qty;
          if (back[r.id] > sold[r.id]) throw new ApiError(400, `${r.id} รับคืนเกินจำนวนที่ขาย`);
        }
        if (b.refund && b.refund.amount > s.total) throw new ApiError(400, 'ยอดคืนเงินเกินยอดบิล');
        const cid = randomUUID(),
          ref = doc('FT', s.number);
        await c.query('INSERT INTO sale_cancellations(id,sale_id,reason,actor) VALUES($1,$2,$3,$4)', [
          cid,
          id,
          b.reason,
          req.user.id,
        ]);
        const merged = {};
        for (const r of b.returns)
          merged[`${r.id}:${r.location}`] = (merged[`${r.id}:${r.location}`] ?? 0) + r.qty;
        for (const key of Object.keys(merged).sort()) {
          const [pid, loc] = key.split(':');
          await lockStock(c, pid, loc);
          await c.query(
            'INSERT INTO sale_cancellation_items(cancellation_id,product_id,location,quantity) VALUES($1,$2,$3,$4)',
            [cid, pid, loc, merged[key]],
          );
          await c.query('UPDATE stock SET quantity=quantity+$3 WHERE product_id=$1 AND location=$2', [
            pid,
            loc,
            merged[key],
          ]);
          await move(c, req, pid, 'ยกเลิกบิล-รับคืน', merged[key], loc, ref);
        }
        await c.query('UPDATE holdings SET quantity=0,net=0 WHERE sale_id=$1', [id]);
        await c.query("UPDATE sales SET status='cancelled' WHERE id=$1", [id]);
        const refund = b.refund
          ? await insertRefund(c, req, b.refund, {
              saleId: id,
              cancellationId: cid,
              reason: `ยกเลิกบิล ${ref}: ${b.reason}`,
            })
          : null;
        await audit(c, req, 'sale.cancelled', ref, { reason: b.reason, returns: b.returns, refund });
        return { ...(await c.query(saleSQL + ' WHERE s.id=$1', [id])).rows[0], refund };
      }),
    );
  });
  // Refund of money received for a sale that was never saved (e.g. transfer received, then checkout failed).
  // Staff give it back in cash from the drawer; the manager also from their own money, which the shop
  // then owes them (SRS T02 appendix C, FR-04.11).
  app.post('/api/refunds', async (req, res) => {
    const b = refundBody
      .extend({ reason: text(300), payment_record_id: z.uuid() })
      .strict()
      .parse(req.body);
    if (req.user.role !== 'manager' && (b.paid_from !== 'drawer' || b.method !== 'เงินสด'))
      throw new ApiError(403, 'พนักงานคืนเงินได้เป็นเงินสดจากลิ้นชักเท่านั้น');
    res
      .status(201)
      .json(await mutate(req, async c => ({ number: await insertRefund(c, req, b, { reason: b.reason }) })));
  });
  const refundSQL = `SELECT r.id,'RF-'||lpad(r.number::text,5,'0') AS number,r.amount,r.method,r.paid_from,r.reason,r.evidence_id,r.business_date,r.created_at,u.name AS actor,
    coalesce((SELECT sum(amount) FROM manager_settlements m WHERE m.refund_id=r.id),0)::integer AS settled FROM refunds r JOIN users u ON u.id=r.actor`;
  app.get('/api/refunds', manager, async (req, res) => {
    const q = z.object({ outstanding: z.enum(['1', '0']).default('0') }).parse(req.query);
    res.json({
      rows: (
        await pool.query(
          `SELECT * FROM (${refundSQL}) r WHERE $1='0' OR (paid_from='manager' AND settled<amount) ORDER BY number DESC LIMIT 100`,
          [q.outstanding],
        )
      ).rows,
    });
  });
  app.post('/api/refunds/:id/settle', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({ amount, paid_from: z.enum(['drawer', 'transfer']), note })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const r = (await c.query('SELECT * FROM refunds WHERE id=$1 FOR UPDATE', [id])).rows[0];
        if (!r || r.paid_from !== 'manager') throw new ApiError(404, 'ไม่พบเงินที่ผู้จัดการสำรองจ่าย');
        const settled = Number(
          (
            await c.query('SELECT coalesce(sum(amount),0) AS v FROM manager_settlements WHERE refund_id=$1', [
              id,
            ])
          ).rows[0].v,
        );
        if (settled + b.amount > r.amount)
          throw new ApiError(409, `จ่ายคืนได้อีกไม่เกิน ${((r.amount - settled) / 100).toFixed(2)} บาท`);
        const day = b.paid_from === 'drawer' ? await drawerPays(c, b.amount) : await bookingDay(c);
        await c.query(
          `INSERT INTO manager_settlements(refund_id,amount,paid_from,note,actor,business_date) VALUES($1,$2,$3,$4,$5,$6)`,
          [id, b.amount, b.paid_from, b.note, req.user.id, day],
        );
        await audit(c, req, 'refund.settled', doc('RF', r.number), {
          amount: b.amount,
          paid_from: b.paid_from,
        });
        return (await c.query(`${refundSQL} WHERE r.id=$1`, [id])).rows[0];
      }),
    );
  });

  // ---- Cash drawer and daily close ----
  const cashSQL = `SELECT c.id::integer AS id,c.business_date,c.type,c.amount,c.reason,c.created_at,u.name AS actor,c.reference,c.adjustment,c.kind,c.owed_to_manager,
    c.reverses::integer AS reverses,EXISTS(SELECT 1 FROM cash_movements x WHERE x.reverses=c.id) AS reversed
    FROM cash_movements c JOIN users u ON u.id=c.actor`;
  app.get('/api/cash', async (req, res) => {
    const day = await currentDay(),
      d = date.optional().parse(req.query.date) ?? day.open;
    // opening_needed: the drawer has never been counted, so the first count is still to be made.
    const open = day.open;
    // What the drawer holds by the records: everyone at the till may see it, except staff while
    // the last closed round waits for its count (they count without the figure, FR-28).
    // The same for any earlier round that nobody has counted yet.
    const uncounted = async () =>
      d < open && !(await pool.query('SELECT 1 FROM daily_closes WHERE business_date=$1', [d])).rowCount ? d : null;
    const blind = req.user.role === 'manager' ? null : ((await countFirst(pool, open)) ?? (await uncounted()));
    res.json({
      rows: (await pool.query(`${cashSQL} WHERE c.business_date=$1 ORDER BY c.id`, [d])).rows,
      opening_needed: d === open && (await dayStart(pool, d)).source === 'none',
      expected_cash: blind ? null : (await daySummary(pool, d)).expected_cash,
      count_first: blind,
    });
  });
  // One drawer entry, booked to the open business day. Used by the drawer page, by a goods
  // receipt paid in cash and by the cancellations that give money back to the drawer.
  // By the records the drawer holds this much; taking out more would leave it below zero.
  async function assertDrawerHolds(c, day, amount, refund = false) {
    const held = (await daySummary(c, day)).expected_cash;
    if (amount > held)
      throw new ApiError(
        409,
        `ในระบบ ลิ้นชักมีเงินสด ${(Math.max(held, 0) / 100).toFixed(2)} บาท ${refund ? 'จ่ายคืน' : 'นำออก'} ${(amount / 100).toFixed(2)} บาทไม่ได้ ` +
          (refund
            ? 'ให้เลือกจ่ายจากแหล่งอื่น หรือให้ผู้จัดการเติมเงินเข้าลิ้นชักก่อน'
            : 'ถ้ายังไม่ได้นับเงินต้นของวันนี้ ให้นับก่อน'),
      );
  }
  // Refunds and settlements paid from the drawer take the same lock as the drawer's own entries.
  async function drawerPays(c, amount) {
    const day = await bookingDay(c);
    await c.query("SELECT pg_advisory_xact_lock(hashtextextended('cash:'||$1,0))", [day]);
    await assertDrawerHolds(c, day, amount, true);
    return day;
  }
  async function recordCash(
    c,
    req,
    { type, amount, reason, adjustment = false, reference = '', reverses = null, kind = null, owed = false },
  ) {
    const day = await bookingDay(c);
    await c.query("SELECT pg_advisory_xact_lock(hashtextextended('cash:'||$1,0))", [day]);
    if (type === 'opening') {
      // Counted once, when the shop starts using the system. From then on the drawer is carried
      // from day to day; a count that replaced the carried figure would be an adjustment made
      // by anyone, and adjusting is the manager's.
      const start = await dayStart(c, day);
      if (start.source === 'counted')
        throw new ApiError(
          409,
          'นับเงินต้นของวันนี้ไปแล้ว ถ้าไม่ตรง ยอดจะปรับตามเงินที่นับได้ตอนนับเงินปิดรอบ',
        );
      if (start.source !== 'none')
        throw new ApiError(
          409,
          'นับเงินต้นได้ครั้งเดียวตอนเริ่มใช้ระบบ เงินต้นของวันนี้ยกมาจากวันก่อนแล้ว ถ้าเงินจริงไม่ตรง ให้ผู้จัดการบันทึก “ปรับยอดให้ตรงเงินจริง”',
        );
    }
    if (type === 'out') await assertDrawerHolds(c, day, amount);
    const id = (
      await c.query(
        'INSERT INTO cash_movements(business_date,type,amount,reason,actor,adjustment,reference,reverses,kind,owed_to_manager) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10) RETURNING id',
        [day, type, amount, reason, req.user.id, adjustment, reference, reverses, kind, owed],
      )
    ).rows[0].id;
    await audit(c, req, `cash.${type}`, `CASH-${id}`, {
      amount,
      reason,
      ...(adjustment ? { adjustment } : {}),
      ...(reference ? { reference } : {}),
      ...(reverses ? { reverses } : {}),
      ...(kind ? { kind } : {}),
    });
    return (await c.query(`${cashSQL} WHERE c.id=$1`, [id])).rows[0];
  }
  app.post('/api/cash', async (req, res) => {
    const b = z
      .object({
        type: z.enum(['opening', 'in', 'out']),
        amount: z.number().int().min(0).max(1000000000),
        reason: note,
        adjustment: z.boolean().optional(),
      })
      .strict()
      .parse(req.body);
    // FR-26 and the owner confirmation (2026-10-26): staff may record ordinary
    // expenses. There is no other income; sales, claims and manager top-ups
    // record their own money once. Counts keep any surplus with the round.
    if (b.type === 'in')
      throw new ApiError(
        400,
        'ไม่มีการบันทึกเงินเข้าลิ้นชักโดยตรง ถ้าผู้จัดการนำเงินมาใส่ ให้ใช้ “ผู้จัดการเติมเงินเข้าลิ้นชัก”',
      );
    if (b.type !== 'opening' && (b.amount < 1 || !b.reason)) throw new ApiError(400, 'ใส่จำนวนเงินและเหตุผล');
    // Making the records match the cash actually in the drawer hides a shortage or a surplus,
    // so it is the manager's entry and is shown apart at the close.
    if (b.adjustment) {
      if (b.type === 'opening') throw new ApiError(400, 'การปรับยอดต้องเป็นเงินออก');
      req.requiresManager = true;
      if (req.user.role !== 'manager') throw new ApiError(403, 'การปรับยอดให้ตรงเงินจริงทำได้เฉพาะผู้จัดการ');
    }
    res.status(201).json(
      await mutate(req, c =>
        recordCash(c, req, {
          type: b.type,
          amount: b.amount,
          reason: b.reason,
          adjustment: b.adjustment === true,
        }),
      ),
    );
  });
  // A wrong entry is not erased: the manager cancels it with an opposite entry tied to it.
  app.post('/api/cash/:id/reverse', manager, async (req, res) => {
    const id = z.coerce.number().int().positive().parse(req.params.id);
    res.status(201).json(
      await mutate(req, async c => {
        const m = (
          await c.query('SELECT *,business_date::text AS day FROM cash_movements WHERE id=$1 FOR UPDATE', [
            id,
          ])
        ).rows[0];
        if (!m) throw new ApiError(404, 'ไม่พบรายการเงินลิ้นชัก');
        if (m.type === 'opening') throw new ApiError(400, 'เงินต้นยกเลิกไม่ได้ ใช้การปรับยอดแทน');
        if (m.reverses) throw new ApiError(400, 'รายการนี้เป็นรายการยกเลิกอยู่แล้ว');
        if (m.reference) throw new ApiError(409, `รายการนี้มาจาก ${m.reference} ให้ยกเลิกที่เอกสารนั้น`);
        if ((await c.query('SELECT 1 FROM cash_movements WHERE reverses=$1', [id])).rowCount)
          throw new ApiError(409, 'รายการนี้ยกเลิกไปแล้ว');
        // A top-up the manager has already taken back (in whole or in part) stands.
        if ((await c.query('SELECT 1 FROM manager_settlements WHERE top_up_id=$1', [id])).rowCount)
          throw new ApiError(409, 'เงินเติมรายการนี้หักคืนผู้จัดการไปแล้ว จึงยกเลิกไม่ได้');
        if (m.day !== (await bookingDay(c)))
          throw new ApiError(409, 'ยกเลิกได้เฉพาะรายการของรอบวันนี้ รอบที่ปิดแล้วให้บันทึกปรับยอดแทน');
        return recordCash(c, req, {
          type: m.type === 'in' ? 'out' : 'in',
          amount: m.amount,
          reason: `ยกเลิกรายการ: ${m.reason}`,
          adjustment: m.adjustment,
          reverses: id,
          kind: m.kind,
        });
      }),
    );
  });
  // ---- The drawer is one running balance. It is counted once, on the first day; from then
  // on every day starts with what the last count left, plus whatever was recorded since.
  const BKK = "AT TIME ZONE 'Asia/Bangkok'";
  const shiftDay = (day, n) => {
    const t = new Date(`${day}T00:00:00Z`);
    t.setUTCDate(t.getUTCDate() + n);
    return t.toISOString().slice(0, 10);
  };
  // Cash that went through the drawer on the days from..to, apart from any opening count.
  async function cashFlow(c, from, to) {
    return Number(
      (
        await c.query(
          `SELECT
      coalesce((SELECT sum(received-change) FROM sales WHERE method='เงินสด' AND coalesce(business_date,(created_at ${BKK})::date) BETWEEN $1 AND $2),0)
      +coalesce((SELECT sum(amount) FROM payment_records WHERE source='received' AND method='เงินสด' AND coalesce(business_date,(created_at ${BKK})::date) BETWEEN $1 AND $2),0)
      -coalesce((SELECT sum(s.total) FROM sales s JOIN payment_records p ON p.id=s.payment_record_id WHERE p.source='received' AND s.method='เงินสด' AND coalesce(s.business_date,(s.created_at ${BKK})::date) BETWEEN $1 AND $2),0)
      -coalesce((SELECT sum(amount) FROM refunds WHERE paid_from='drawer' AND method='เงินสด' AND business_date BETWEEN $1 AND $2),0)
      -coalesce((SELECT sum(amount) FROM manager_settlements WHERE paid_from='drawer' AND business_date BETWEEN $1 AND $2),0)
      +coalesce((SELECT sum(CASE type WHEN 'in' THEN amount WHEN 'out' THEN -amount ELSE 0 END) FROM cash_movements WHERE business_date BETWEEN $1 AND $2),0) AS v`,
          [from, to],
        )
      ).rows[0].v,
    );
  }
  // The same sum taken from a day's summary items (also the ones stored with an earlier close).
  const flowOf = items => {
    const s = (k, m) =>
      items.filter(i => i.category === k && (!m || i.method === m)).reduce((a, i) => a + i.amount, 0);
    // Cash taken for a later-cancelled bill stays in the drawer until its refund is recorded.
    return (
      s('cash_in') -
      s('cash_out') +
      s('sales', 'เงินสด') +
      s('cancelled', 'เงินสด') -
      s('refund_drawer', 'เงินสด') -
      s('settlement_drawer') +
      s('cash_prepaid_adjustment')
    );
  };
  // What the drawer held when the day began: counted that day, carried from the last count, or
  // nothing yet (the shop has never counted).
  async function dayStart(c, d) {
    const own = (
      await c.query("SELECT amount FROM cash_movements WHERE type='opening' AND business_date=$1", [d])
    ).rows[0];
    if (own) return { source: 'counted', amount: own.amount, from: null };
    const close = (
      await c.query(
        'SELECT business_date::text AS day,counted_cash,summary FROM daily_closes WHERE business_date<$1 ORDER BY business_date DESC,revision DESC LIMIT 1',
        [d],
      )
    ).rows[0];
    const opening = (
      await c.query(
        "SELECT business_date::text AS day,amount FROM cash_movements WHERE type='opening' AND business_date<$1 ORDER BY business_date DESC LIMIT 1",
        [d],
      )
    ).rows[0];
    if (!close && !opening) return { source: 'none', amount: 0, from: null };
    if (close && (!opening || opening.day <= close.day)) {
      // The count was true when that day was closed: add what was recorded on that day
      // afterwards and on the days since, so nothing is lost when a day was not closed again.
      const after = (await cashFlow(c, close.day, close.day)) - flowOf(close.summary.items ?? []);
      return {
        source: 'carried',
        from: close.day,
        amount: close.counted_cash + after + (await cashFlow(c, shiftDay(close.day, 1), shiftDay(d, -1))),
      };
    }
    return {
      source: 'carried',
      from: opening.day,
      amount: opening.amount + (await cashFlow(c, opening.day, shiftDay(d, -1))),
    };
  }
  async function daySummary(c, d) {
    const items = [];
    let cashReceived = 0,
      cashChange = 0;
    const add = (category, m, count, value) =>
      items.push({ category, method: m, count: Number(count), amount: Number(value) });
    for (const r of (
      await c.query(
        `SELECT method,status,count(*) AS n,sum(total) AS v,sum(received) AS received,sum(change) AS change FROM sales WHERE coalesce(business_date,(created_at ${BKK})::date)=$1 GROUP BY 1,2 ORDER BY 1,2`,
        [d],
      )
    ).rows) {
      add(r.status === 'active' ? 'sales' : 'cancelled', r.method, r.n, r.v);
      if (r.method === 'เงินสด') {
        cashReceived += Number(r.received);
        cashChange += Number(r.change);
      }
    }
    for (const r of (
      await c.query(
        'SELECT method,paid_from,count(*) AS n,sum(amount) AS v FROM refunds WHERE business_date=$1 GROUP BY 1,2 ORDER BY 1,2',
        [d],
      )
    ).rows)
      add(`refund_${r.paid_from}`, r.method, r.n, r.v);
    for (const r of (
      await c.query(
        'SELECT type,count(*) AS n,sum(amount) AS v FROM cash_movements WHERE business_date=$1 GROUP BY 1 ORDER BY 1',
        [d],
      )
    ).rows)
      add(`cash_${r.type}`, '-', r.n, r.v);
    for (const r of (
      await c.query(
        'SELECT paid_from,count(*) AS n,sum(amount) AS v FROM manager_settlements WHERE business_date=$1 GROUP BY 1 ORDER BY 1',
        [d],
      )
    ).rows)
      add(`settlement_${r.paid_from}`, '-', r.n, r.v);
    // Explicitly recorded money enters the drawer on receipt day. Remove the
    // same amount from sale-day receipts when it funds a later bill.
    const paid = (
      await c.query(
        `SELECT
      coalesce((SELECT sum(amount) FROM payment_records WHERE source='received' AND method='เงินสด' AND coalesce(business_date,(created_at ${BKK})::date)=$1),0)::bigint AS received,
      coalesce(sum(s.total),0)::bigint AS funded,count(s.id)::integer AS bills FROM sales s JOIN payment_records p ON p.id=s.payment_record_id
      WHERE p.source='received' AND s.method='เงินสด' AND coalesce(s.business_date,(s.created_at ${BKK})::date)=$1`,
        [d],
      )
    ).rows[0];
    const received = Number(paid.received),
      funded = Number(paid.funded);
    if (received - funded !== 0) add('cash_prepaid_adjustment', 'เงินสด', 0, received - funded);
    const start = await dayStart(c, d);
    if (start.source === 'carried') add('cash_carried', '-', 1, start.amount);
    const sum = (category, m) =>
      items.filter(i => i.category === category && (!m || i.method === m)).reduce((a, i) => a + i.amount, 0);
    const count = (category, m) =>
      items.filter(i => i.category === category && (!m || i.method === m)).reduce((a, i) => a + i.count, 0);
    // The same figures in the three plain lines the shop reads: money in from selling,
    // other money in, money out. start + sales + other_in - out = expected.
    const cash = {
      start: start.amount,
      start_source: start.source,
      start_from: start.from,
      sales: sum('sales', 'เงินสด') + sum('cancelled', 'เงินสด') - funded,
      // เงินรับและเงินทอนแยกให้ตรวจได้ ยอดขายสุทธิคงไว้สำหรับรายงานเดิม
      sales_received: cashReceived - funded,
      sales_change: cashChange,
      sales_bills: count('sales', 'เงินสด') + count('cancelled', 'เงินสด') - paid.bills,
      other_in: sum('cash_in') + received,
      out: sum('cash_out') + sum('refund_drawer', 'เงินสด') + sum('settlement_drawer'),
    };
    cash.net = cash.sales_received - cash.sales_change + cash.other_in - cash.out;
    const adjusted = (
      await c.query(
        "SELECT coalesce(sum(amount) FILTER (WHERE type='in'),0)::integer AS a,coalesce(sum(amount) FILTER (WHERE type='out'),0)::integer AS b FROM cash_movements WHERE business_date=$1 AND adjustment",
        [d],
      )
    ).rows[0];
    cash.adjust_in = adjusted.a;
    cash.adjust_out = adjusted.b;
    return {
      date: d,
      items,
      net_sales: sum('sales'),
      expected_cash: sum('cash_opening') + sum('cash_carried') + flowOf(items),
      cash,
    };
  }
  // Every entry that put cash into the drawer or took it out on that day, oldest first.
  // Bills are not listed one by one: the summary gives their number and total.
  const dayEntries = async (c, d) =>
    (
      await c.query(
        `SELECT at,kind,amount::integer AS amount,note,actor,reference,id,adjustment,reverses,reversed FROM (
    SELECT m.created_at AS at,'cash_'||m.type AS kind,CASE m.type WHEN 'out' THEN -m.amount ELSE m.amount END AS amount,m.reason AS note,u.name AS actor,m.reference,
      m.id::integer AS id,m.adjustment,m.reverses::integer AS reverses,EXISTS(SELECT 1 FROM cash_movements x WHERE x.reverses=m.id) AS reversed
      FROM cash_movements m JOIN users u ON u.id=m.actor WHERE m.business_date=$1
    UNION ALL SELECT r.created_at,'refund',-r.amount,r.reason,u.name,'RF-'||lpad(r.number::text,5,'0'),NULL,false,NULL,false
      FROM refunds r JOIN users u ON u.id=r.actor WHERE r.business_date=$1 AND r.paid_from='drawer' AND r.method='เงินสด'
    UNION ALL SELECT s.created_at,'settlement',-s.amount,s.note,u.name,coalesce('RF-'||lpad(r.number::text,5,'0'),'TU-'||lpad(s.top_up_id::text,5,'0')),NULL,false,NULL,false
      FROM manager_settlements s LEFT JOIN refunds r ON r.id=s.refund_id JOIN users u ON u.id=s.actor WHERE s.business_date=$1 AND s.paid_from='drawer'
    UNION ALL SELECT p.created_at,'received',p.amount,a.note,u.name,'',NULL,false,NULL,false
      FROM payment_records p JOIN payment_attempts a ON a.id=p.attempt_id JOIN users u ON u.id=p.actor
      WHERE p.source='received' AND p.method='เงินสด' AND coalesce(p.business_date,(p.created_at ${BKK})::date)=$1) e ORDER BY at`,
        [d],
      )
    ).rows;
  // The day's goods receipts: from whom, how many pieces, and what they cost. Paying for them is
  // recorded apart, so nothing here moves the drawer. A cancelled receipt stays listed, marked,
  // with nothing counted.
  async function dayStockIn(c, d) {
    const rows = (
      await c.query(
        `SELECT g.id,'GR-'||lpad(g.number::text,5,'0') AS number,g.supplier_invoice_no,g.total_cost::integer AS total_cost,
      (SELECT name FROM suppliers WHERE id=g.supplier_id) AS supplier,g.cancelled_at IS NOT NULL AS cancelled,g.received_at AS at,u.name AS actor,
      (SELECT coalesce(sum(i.quantity),0)::integer FROM goods_receipt_items i WHERE i.receipt_id=g.id) AS pieces,
      (SELECT json_agg(json_build_object('id',i.product_id,'name',p.name,'color',p.color,'size',p.size,'location',i.location,'quantity',i.quantity) ORDER BY p.name,i.product_id,i.location)
        FROM goods_receipt_items i JOIN products p ON p.id=i.product_id WHERE i.receipt_id=g.id) AS items
      FROM goods_receipts g JOIN users u ON u.id=g.received_by WHERE coalesce(g.business_date,(g.received_at ${BKK})::date)=$1 ORDER BY g.number`,
        [d],
      )
    ).rows;
    const live = rows.filter(r => !r.cancelled);
    return {
      receipts: live.length,
      pieces: live.reduce((a, r) => a + r.pieces, 0),
      cost: live.reduce((a, r) => a + r.total_cost, 0),
      rows,
    };
  }
  // Money in against goods out: for the day's bills, what each bill line says was sold and
  // what the stock ledger says left that place. They are written in one transaction, so a
  // difference would mean the records were tampered with or damaged.
  async function dayStockOut(c, d) {
    const rows = (
      await c.query(
        `WITH bills AS (SELECT id,'FT-'||lpad(number::text,greatest(5,length(number::text)),'0') AS ref FROM sales WHERE coalesce(business_date,(created_at ${BKK})::date)=$1),
      billed AS (SELECT i.product_id,i.location,sum(i.quantity)::integer AS billed,sum(i.net)::integer AS amount,max(i.name) AS name,max(i.color) AS color,max(i.size) AS size
        FROM sale_items i JOIN bills b ON b.id=i.sale_id GROUP BY 1,2),
      moved AS (SELECT m.product_id,m.location,sum(m.quantity)::integer AS deducted FROM movements m JOIN bills b ON b.ref=m.reference WHERE m.type LIKE 'ขาย%' GROUP BY 1,2)
      SELECT b.product_id AS id,b.name,b.color,b.size,b.location,b.billed,coalesce(m.deducted,0) AS deducted,b.amount,
        (SELECT quantity FROM stock WHERE product_id=b.product_id AND location=b.location) AS left
      FROM billed b LEFT JOIN moved m ON m.product_id=b.product_id AND m.location=b.location ORDER BY b.name,b.product_id,b.location`,
        [d],
      )
    ).rows;
    const extra = (
      await c.query(
        `SELECT count(DISTINCT s.id)::integer AS bills,
      coalesce((SELECT sum(m.quantity) FROM movements m JOIN sales x ON m.reference='FT-'||lpad(x.number::text,greatest(5,length(x.number::text)),'0')
        WHERE m.type='ยกเลิกบิล-รับคืน' AND coalesce(x.business_date,(x.created_at ${BKK})::date)=$1),0)::integer AS returned
      FROM sales s WHERE coalesce(s.business_date,(s.created_at ${BKK})::date)=$1`,
        [d],
      )
    ).rows[0];
    const total = k => rows.reduce((a, r) => a + r[k], 0);
    return {
      bills: extra.bills,
      billed: total('billed'),
      deducted: total('deducted'),
      returned: extra.returned,
      amount: total('amount'),
      ok: rows.every(r => r.billed === r.deducted),
      rows,
    };
  }
  // Exchanges finished on the days from..to, and what their differences came to (FR-18, FR-19).
  // Shown apart: the money is already counted where it was received or given back.
  const exchangesOf = async (c, from, to) => {
    const r = (
      await c.query(
        `SELECT count(*)::integer AS count,
      coalesce(sum(difference) FILTER (WHERE difference>0 AND difference_method='เงินสด'),0)::integer AS received_cash,
      coalesce(sum(difference) FILTER (WHERE difference>0 AND difference_method='พร้อมเพย์'),0)::integer AS received_qr,
      coalesce(-sum(difference) FILTER (WHERE difference<0),0)::integer AS refunded,
      coalesce((SELECT sum(f.amount) FROM refunds f JOIN exchanges x ON x.id=f.exchange_id WHERE x.status='completed' AND x.business_date BETWEEN $1 AND $2 AND f.paid_from='manager'),0)::integer AS refunded_by_manager
      FROM exchanges WHERE status='completed' AND business_date BETWEEN $1 AND $2`,
        [from, to],
      )
    ).rows[0];
    return { ...r, received: r.received_cash + r.received_qr };
  };
  // ---- The round of a day: closed by the system at 17:00, then counted, then confirmed by the
  // manager (SE02 v.3 FR-27, FR-28; ERD DailyClose: AUTO_CLOSED / COUNTED / CONFIRMED).
  const closeSQL = `SELECT d.id,d.business_date::text AS date,d.revision,d.counted_cash,d.expected_cash,d.difference,d.summary,d.note,d.created_at,
    u.name AS actor,d.confirmed_at,(SELECT name FROM users WHERE id=d.confirmed_by) AS confirmed_by FROM daily_closes d JOIN users u ON u.id=d.actor`;
  // [last] is the latest count of that day, if any.
  const roundState = (d, open, last) => ({
    date: d,
    status: d >= open ? 'OPEN' : !last ? 'AUTO_CLOSED' : last.confirmed_at ? 'CONFIRMED' : 'COUNTED',
    closes_at: closesAt(d).toISOString(),
    counted_cash: last?.counted_cash ?? null,
    expected_cash: last?.expected_cash ?? null,
    difference: last?.difference ?? null,
    counted_by: last?.actor ?? null,
    counted_at: last?.created_at ?? null,
    revision: last?.revision ?? null,
    confirmed_by: last?.confirmed_by ?? null,
    confirmed_at: last?.confirmed_at ?? null,
  });
  // The rounds that were traded in or had money recorded, newest first, with where each stands.
  // Read by everyone: staff count, the manager confirms. The payment record that the database
  // writes for a bill carries no day of its own: the bill names the round, so a bill made after
  // 17:00 does not bring back the calendar day's round, which had already closed.
  const roundDays = async (c, open, from = null) =>
    (
      await c.query(
        `SELECT d::text AS d FROM (
        SELECT coalesce(business_date,(created_at ${BKK})::date) AS d FROM sales
        UNION SELECT business_date FROM cash_movements UNION SELECT business_date FROM refunds
        UNION SELECT business_date FROM manager_settlements UNION SELECT business_date FROM daily_closes
        UNION SELECT coalesce(business_date,(created_at ${BKK})::date) FROM payment_records
          WHERE source NOT IN ('sale','legacy_sale')
        UNION SELECT business_date FROM goods_receipts WHERE paid_cash>0 AND business_date IS NOT NULL) x
        WHERE d IS NOT NULL AND d<$1 AND ($2::date IS NULL OR d>=$2) ORDER BY d DESC LIMIT 60`,
        [open, from],
      )
    ).rows.map(r => r.d);
  // Of the closed rounds from..to, the ones nobody has counted yet, oldest first.
  const uncountedRounds = async (c, from, to) => {
    const days = (await roundDays(c, (await currentDay()).open, from)).filter(d => d <= to);
    const counted = new Set(
      (
        await c.query(
          'SELECT DISTINCT business_date::text AS d FROM daily_closes WHERE business_date=ANY($1::date[])',
          [days],
        )
      ).rows.map(r => r.d),
    );
    return days.filter(d => !counted.has(d)).reverse();
  };
  // The last closed round, while it waits for its count: what the drawer holds now would tell
  // staff the figure they are about to count against, so it is kept from them until then.
  async function countFirst(c, open) {
    const last = (await roundDays(c, open))[0];
    if (!last) return null;
    return (await c.query('SELECT 1 FROM daily_closes WHERE business_date=$1', [last])).rowCount
      ? null
      : last;
  }
  app.get('/api/days', async (req, res) => {
    const day = await currentDay();
    const dates = await roundDays(pool, day.open);
    const last = Object.fromEntries(
      (
        await pool.query(
          `${closeSQL} WHERE d.business_date=ANY($1::date[]) AND d.revision=(SELECT max(revision) FROM daily_closes x WHERE x.business_date=d.business_date)`,
          [dates],
        )
      ).rows.map(r => [r.date, r]),
    );
    const rows = dates.map(d => roundState(d, day.open, last[d]));
    res.json({
      business: day,
      rows,
      to_count: rows.filter(r => r.status === 'AUTO_CLOSED').length,
      to_confirm: rows.filter(r => r.status === 'COUNTED').length,
    });
  });
  app.get('/api/days/:date', async (req, res) => {
    const d = date.parse(req.params.date);
    const c = await pool.connect();
    try {
      await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
      const summary = await daySummary(c, d);
      const closes = (await c.query(`${closeSQL} WHERE d.business_date=$1 ORDER BY d.revision DESC`, [d]))
        .rows;
      const entries = await dayEntries(c, d),
        stock_out = await dayStockOut(c, d),
        stock_in = await dayStockIn(c, d),
        exchanges = await exchangesOf(c, d, d);
      const day = await currentDay();
      await c.query('COMMIT');
      // Staff count a closed round without the figures of the records: they type what is in the
      // drawer, and the difference is said afterwards (the owner's rule, 2026-10-10).
      if (req.user.role !== 'manager' && d < day.open && !closes[0]?.confirmed_at)
        return res.json({
          date: d,
          blind: true,
          business: { ...day, is_open: false, closed: true },
          round: roundState(d, day.open, closes[0]),
          closes: [],
        });
      // The open round begins with what the uncounted one should hold, so staff get its sales but not
      // its drawer figures until that count is made (as in GET /api/cash).
      if (req.user.role !== 'manager' && (await countFirst(pool, day.open))) {
        summary.expected_cash = null;
        summary.cash = null;
        summary.items = summary.items.filter(i => i.category !== 'cash_carried');
      }
      // Compared value by value: jsonb hands the stored summary back with its keys in another order.
      const shape = items => JSON.stringify(items.map(i => [i.category, i.method, i.count, i.amount]));
      res.json({
        ...summary,
        entries,
        stock_out,
        stock_in,
        exchanges,
        business: { ...day, is_open: d === day.open, closed: d < day.open },
        round: roundState(d, day.open, closes[0]),
        closes,
        changed_since_close: closes.length > 0 && shape(closes[0].summary.items) !== shape(summary.items),
      });
    } catch (e) {
      await c.query('ROLLBACK');
      throw e;
    } finally {
      c.release();
    }
  });
  // Counting a closed round: the cash actually in the drawer is typed, the system says what
  // the records expect and the difference (FR-28). Anyone signed in may count; a count can be
  // made again until the manager has confirmed, and every count is kept.
  app.post('/api/days/:date/count', async (req, res) => {
    const d = date.parse(req.params.date);
    const b = z
      .object({
        counted_cash: z.number().int().min(0).max(1000000000),
        // The expected figure the counter was shown, when the app sends it: a change is caught.
        expected_cash: z.number().int().min(-1000000000).max(1000000000).optional(),
        // The manager counts and confirms in one step.
        confirm: z.boolean().optional(),
        note,
      })
      .strict()
      .parse(req.body);
    if (b.confirm && req.user.role !== 'manager')
      throw new ApiError(403, 'การยืนยันยอดของรอบเป็นของผู้จัดการ');
    if (b.confirm) req.requiresManager = true;
    res.status(201).json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('close:'||$1,0))", [d]);
        const day = await currentDay();
        if (d >= day.open)
          throw new ApiError(
            409,
            d === day.open
              ? 'รอบของวันนี้ยังไม่ปิด ระบบปิดรอบเองเวลา 17:00 น. แล้วจึงนับเงินได้'
              : 'นับเงินของรอบล่วงหน้าไม่ได้',
          );
        const before = (
          await c.query(
            'SELECT revision,difference,confirmed_at FROM daily_closes WHERE business_date=$1 ORDER BY revision DESC LIMIT 1',
            [d],
          )
        ).rows[0];
        if (before?.confirmed_at)
          throw new ApiError(
            409,
            'ผู้จัดการยืนยันยอดของรอบนี้แล้ว นับใหม่ไม่ได้ ถ้าเงินไม่ตรงให้บันทึกปรับยอด',
          );
        const s = await daySummary(c, d);
        // Something was recorded for that round while the counter was looking: they look again.
        if (b.expected_cash !== undefined && b.expected_cash !== s.expected_cash)
          throw new ApiError(409, 'ยอดเปลี่ยนระหว่างที่ตรวจอยู่ กรุณาดูยอดใหม่แล้วนับอีกครั้ง');
        const counted = b.counted_cash;
        const revision = Number(
          (
            await c.query(
              'SELECT coalesce(max(revision),0)+1 AS r FROM daily_closes WHERE business_date=$1',
              [d],
            )
          ).rows[0].r,
        );
        // The close keeps what was checked with the money: goods out against the bills, goods in.
        const out = await dayStockOut(c, d),
          goodsIn = await dayStockIn(c, d);
        const snapshot = {
          ...s,
          stock_out: {
            bills: out.bills,
            billed: out.billed,
            deducted: out.deducted,
            returned: out.returned,
            amount: out.amount,
            ok: out.ok,
          },
          stock_in: { receipts: goodsIn.receipts, pieces: goodsIn.pieces, cost: goodsIn.cost },
        };
        const row = (
          await c.query(
            `INSERT INTO daily_closes(business_date,revision,counted_cash,expected_cash,difference,summary,note,actor,confirmed_by,confirmed_at)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,CASE WHEN $9::uuid IS NULL THEN NULL ELSE now() END)
            RETURNING id,revision,counted_cash,expected_cash,difference,created_at,confirmed_at`,
            [
              d,
              revision,
              counted,
              s.expected_cash,
              counted - s.expected_cash,
              JSON.stringify(snapshot),
              b.note,
              req.user.id,
              b.confirm ? req.user.id : null,
            ],
          )
        ).rows[0];
        for (const i of s.items)
          await c.query(
            'INSERT INTO daily_close_items(close_id,category,method,count,amount) VALUES($1,$2,$3,$4,$5)',
            [row.id, i.category, i.method, i.count, i.amount],
          );
        await audit(c, req, 'day.counted', `${d} r${revision}`, {
          counted,
          expected: s.expected_cash,
          difference: counted - s.expected_cash,
        });
        if (b.confirm) await audit(c, req, 'day.confirmed', `${d} r${revision}`, { counted });
        return { ...row, status: b.confirm ? 'CONFIRMED' : 'COUNTED', summary: snapshot };
      }),
    );
  });
  // The manager's confirmation of a counted round, recorded apart from the count itself.
  app.post('/api/days/:date/confirm', manager, async (req, res) => {
    const d = date.parse(req.params.date);
    // The count the manager looked at: a newer count made meanwhile is not confirmed unseen.
    const b = z.object({ revision: z.number().int().positive() }).strict().parse(req.body);
    res.json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('close:'||$1,0))", [d]);
        const last = (
          await c.query(
            'SELECT id,revision,counted_cash,expected_cash,difference,confirmed_at FROM daily_closes WHERE business_date=$1 ORDER BY revision DESC LIMIT 1',
            [d],
          )
        ).rows[0];
        if (!last) throw new ApiError(409, 'รอบนี้ยังไม่ได้นับเงิน ต้องนับก่อนจึงยืนยันได้');
        if (last.confirmed_at) throw new ApiError(409, 'รอบนี้ยืนยันไปแล้ว');
        if (last.revision !== b.revision)
          throw new ApiError(409, 'มีการนับเงินใหม่ระหว่างที่ตรวจอยู่ กรุณาดูยอดใหม่แล้วยืนยันอีกครั้ง');
        const row = (
          await c.query(
            'UPDATE daily_closes SET confirmed_by=$2,confirmed_at=now() WHERE id=$1 RETURNING id,revision,counted_cash,expected_cash,difference,created_at,confirmed_at',
            [last.id, req.user.id],
          )
        ).rows[0];
        await audit(c, req, 'day.confirmed', `${d} r${row.revision}`, {
          counted: row.counted_cash,
          difference: row.difference,
        });
        return { ...row, status: 'CONFIRMED' };
      }),
    );
  });
  // A goods receipt entered by mistake is cancelled as a whole by the manager: the goods leave
  // the stock again and money paid for it from the drawer comes back, each as its own entry.
  app.post('/api/stock/receipts/:id/cancel', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const g = (
          await c.query(
            "SELECT *,'GR-'||lpad(number::text,5,'0') AS doc FROM goods_receipts WHERE id=$1 FOR UPDATE",
            [id],
          )
        ).rows[0];
        if (!g) throw new ApiError(404, 'ไม่พบใบรับสินค้า');
        if (g.cancelled_at) throw new ApiError(409, 'ใบรับสินค้านี้ยกเลิกแล้ว');
        if (
          (
            await c.query('SELECT 1 FROM supplier_payments WHERE receipt_id=$1 AND cancelled_at IS NULL', [
              id,
            ])
          ).rowCount
        )
          throw new ApiError(409, `ใบรับ ${g.doc} มีการจ่ายเงินผู้ขายแล้ว ยกเลิกรายการจ่ายเงินก่อน`);
        // Goods of this receipt in a claim, or a claim's amount taken off this bill, rest on it.
        if (
          (
            await c.query(
              `SELECT 1 FROM supplier_claim_items i JOIN supplier_claims k ON k.id=i.claim_id WHERE i.receipt_id=$1 AND k.status<>'REJECTED'
              UNION ALL SELECT 1 FROM claim_settlements WHERE deduct_receipt_id=$1 AND cancelled_at IS NULL`,
              [id],
            )
          ).rowCount
        )
          throw new ApiError(409, `ใบรับ ${g.doc} มีรายการเคลมผู้ขายอ้างถึงอยู่ ยกเลิกใบรับไม่ได้`);
        const items = (
          await c.query(
            'SELECT product_id,location,quantity FROM goods_receipt_items WHERE receipt_id=$1 ORDER BY product_id,location',
            [id],
          )
        ).rows;
        for (const i of items) {
          const left = await lockStock(c, i.product_id, i.location);
          if (left < i.quantity)
            throw new ApiError(
              409,
              `${i.product_id} ที่${i.location === 'box' ? 'กล่อง' : 'เชลฟ์'}เหลือ ${left} ชิ้น น้อยกว่าที่รับเข้า ${i.quantity} ชิ้น ยกเลิกใบรับไม่ได้ ให้ตรวจนับแทน`,
            );
        }
        for (const i of items) {
          await c.query('UPDATE stock SET quantity=quantity-$3 WHERE product_id=$1 AND location=$2', [
            i.product_id,
            i.location,
            i.quantity,
          ]);
          await move(c, req, i.product_id, 'ยกเลิกรับเข้า', i.quantity, i.location, g.doc);
        }
        await c.query(
          'UPDATE goods_receipts SET cancelled_at=now(),cancelled_by=$2,cancel_reason=$3 WHERE id=$1',
          [id, req.user.id, b.reason],
        );
        // The latest cost of each item is again that of the last receipt that still stands.
        for (const product of new Set(items.map(i => i.product_id)))
          await c.query(
            `UPDATE products SET unit_cost=(SELECT i.unit_cost FROM goods_receipt_items i JOIN goods_receipts r ON r.id=i.receipt_id
              WHERE i.product_id=$1 AND r.cancelled_at IS NULL AND i.unit_cost IS NOT NULL ORDER BY r.number DESC LIMIT 1) WHERE id=$1`,
            [product],
          );
        await audit(c, req, 'receipt.cancelled', g.doc, {
          reason: b.reason,
          total_cost: Number(g.total_cost),
          items,
        });
        return { ok: true, number: g.doc };
      }),
    );
  });

  // ---- Stock counts, made while the shop is open (owner, 2026-10-22). Nothing is held: each number
  // is compared with what the system held at the moment it was counted, and the manager applies the
  // difference to the stock as it is then. A SKU at a place is in one open count at a time. ----
  const countSQL = `SELECT k.id,'SC-'||lpad(k.number::text,5,'0') AS number,k.location,k.status,k.note,k.created_at,k.submitted_at,k.decided_at,k.decision_reason,k.created_by,
    u.name AS created_name,u.role AS created_role,d.name AS decided_name,k.round_id,k.part_label,k.claimed_by,c.name AS claimed_name,
    (SELECT count(*)::int FROM stock_count_items i WHERE i.count_id=k.id) AS item_count,
    (SELECT json_agg(json_build_object('id',i.product_id,'name',p.name,'color',p.color,'size',p.size,'system',i.system_quantity,'counted',i.counted) ORDER BY i.product_id)
      FROM stock_count_items i JOIN products p ON p.id=i.product_id WHERE i.count_id=k.id) AS items
    FROM stock_counts k JOIN users u ON u.id=k.created_by LEFT JOIN users d ON d.id=k.decided_by LEFT JOIN users c ON c.id=k.claimed_by`;
  const OPEN = "('counting','submitted')";
  // The SKUs of [ids] at [location] that another open count has already.
  const inOpenCount = async (c, ids, location) =>
    (
      await c.query(
        `SELECT DISTINCT i.product_id FROM stock_count_items i JOIN stock_counts k ON k.id=i.count_id
          WHERE k.status IN ${OPEN} AND k.location=$2 AND i.product_id=ANY($1::text[]) ORDER BY 1`,
        [ids, location],
      )
    ).rows.map(r => r.product_id);
  async function startCount(c, req, location, ids, note, round = {}) {
    const id = randomUUID();
    await c.query(
      'INSERT INTO stock_counts(id,location,note,created_by,round_id,part_label) VALUES($1,$2,$3,$4,$5,$6)',
      [id, location, note, req.user.id, round.id ?? null, round.label ?? null],
    );
    for (const pid of ids)
      await c.query('INSERT INTO stock_count_items(count_id,product_id,system_quantity) VALUES($1,$2,$3)', [
        id,
        pid,
        await lockStock(c, pid, location),
      ]);
    return id;
  }
  // What the system held of a SKU at a place at moment [at]: the balance after the last movement
  // made by then. With no movement by then, nothing was there yet if something moved later (every
  // stock change is a movement, from 0), and the stock as it is when nothing has moved at all.
  async function heldAt(c, product, location, at, now) {
    const last = (
      await c.query(
        'SELECT balance FROM movements WHERE product_id=$1 AND location=$2 AND created_at<=$3 ORDER BY id DESC LIMIT 1',
        [product, location, at],
      )
    ).rows[0];
    if (last && last.balance != null) return last.balance;
    const later = (
      await c.query('SELECT 1 FROM movements WHERE product_id=$1 AND location=$2 AND created_at>$3 LIMIT 1', [
        product,
        location,
        at,
      ])
    ).rowCount;
    return later && !last ? 0 : now;
  }
  const oneCount = async (c, id) => (await c.query(`${countSQL} WHERE k.id=$1`, [id])).rows[0];
  // A part of a whole-shop round that nobody sent by the close of its round (17:00 of the day it
  // was started) is cancelled by the system (owner, 2026-10-23), so it does not keep its goods
  // out of the next round. What was sent stays for the manager.
  const STALE = 'ไม่มีใครส่งผลนับภายในวัน ระบบยกเลิกกองนี้เมื่อปิดรอบ 17:00 น.';
  async function expireParts() {
    const open = (await currentDay()).open;
    const c = await pool.connect();
    try {
      await c.query('BEGIN');
      const parts = (
        await c.query(
          "SELECT id,number,created_at,created_by,part_label FROM stock_counts WHERE status='counting' AND round_id IS NOT NULL ORDER BY number FOR UPDATE SKIP LOCKED",
        )
      ).rows.filter(k => roundOf(k.created_at) < open);
      for (const k of parts) {
        await c.query(
          "UPDATE stock_counts SET status='cancelled',decided_at=now(),decision_reason=$2 WHERE id=$1",
          [k.id, STALE],
        );
        // Done by the system: the person named is the manager who started the round.
        await c.query(
          "INSERT INTO audit_logs(actor,action,reference,details,actor_type) VALUES($1,'count.expired',$2,$3,'SYSTEM')",
          [k.created_by, doc('SC', k.number), JSON.stringify({ part: k.part_label })],
        );
      }
      await c.query('COMMIT');
      return parts.length;
    } catch (e) {
      await c.query('ROLLBACK');
      throw e;
    } finally {
      c.release();
    }
  }
  app.use('/api/counts', async (req, res, next) => {
    // Parts the system closed are said to every device, as a change made by a person is.
    if ((await expireParts()) > 0) broadcast?.();
    next();
  });
  app.get('/api/counts', async (req, res) => {
    const q = z
      .object({ status: z.enum(['counting', 'submitted', 'approved', 'rejected', 'cancelled']).optional() })
      .parse(req.query);
    res.json({
      rows: (
        await pool.query(
          `${countSQL} WHERE ($1::text IS NULL OR k.status=$1) ORDER BY k.number DESC LIMIT 100`,
          [q.status ?? null],
        )
      ).rows,
    });
  });
  app.get('/api/counts/:id', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const count = await oneCount(pool, id);
    if (!count) throw new ApiError(404, 'ไม่พบรอบตรวจนับ');
    res.json(count);
  });
  app.post('/api/counts', async (req, res) => {
    const b = z
      .object({ location, items: z.array(sku).min(1).max(100), note })
      .strict()
      .parse(req.body);
    const ids = [...new Set(b.items)].sort();
    res.status(201).json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('counts',0))");
        const busy = await inOpenCount(c, ids, b.location);
        if (busy.length)
          throw new ApiError(
            409,
            `${busy.slice(0, 5).join(', ')}${busy.length > 5 ? ` และอีก ${busy.length - 5} รายการ` : ''} อยู่ในรอบนับอื่นที่ยังไม่ปิด`,
          );
        const id = await startCount(c, req, b.location, ids, b.note);
        const k = await oneCount(c, id);
        await audit(c, req, 'count.started', k.number, { location: b.location, items: ids });
        return k;
      }),
    );
  });
  async function lockCount(c, req, id, status, { sharedRequest = false } = {}) {
    const k = (await c.query('SELECT * FROM stock_counts WHERE id=$1 FOR UPDATE', [id])).rows[0];
    if (!k) throw new ApiError(404, 'ไม่พบรอบตรวจนับ');
    if (k.status !== status)
      throw new ApiError(409, 'รอบตรวจนับนี้ถูกแก้จากเครื่องอื่น กรุณาเปิดหน้านี้ใหม่');
    if (status === 'counting' && k.created_by !== req.user.id && req.user.role !== 'manager') {
      const creator = sharedRequest
        ? (await c.query('SELECT role FROM users WHERE id=$1', [k.created_by])).rows[0]
        : null;
      if (creator?.role !== 'manager')
        throw new ApiError(403, 'ทำได้เฉพาะคนที่เริ่มนับ หรือคำขอของผู้จัดการ');
    }
    // A part of a whole-shop round taken by somebody else is theirs to count, the manager's
    // included (owner, 2026-10-23); the manager may still cancel it.
    if (
      status === 'counting' &&
      sharedRequest &&
      k.round_id &&
      k.claimed_by &&
      k.claimed_by !== req.user.id
    ) {
      const who = (await c.query('SELECT name FROM users WHERE id=$1', [k.claimed_by])).rows[0]?.name;
      throw new ApiError(409, `${who ?? 'คนอื่น'} กำลังนับกองนี้อยู่`);
    }
    return k;
  }
  // The whole shop at a place, split by company (owner, 2026-10-22): one part per company, a large
  // company in parts of at most PART items with the sizes of a product kept together. SKUs another
  // open count has already are left out and said.
  const PART = 150;
  app.post('/api/counts/round', manager, async (req, res) => {
    const b = z.object({ location }).strict().parse(req.body);
    res.status(201).json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('counts',0))");
        const rows = (
          await c.query(
            `SELECT p.id,p.model_id,coalesce(v.name,'ไม่ระบุบริษัท') AS company FROM products p
              LEFT JOIN product_models m ON m.id=p.model_id LEFT JOIN suppliers v ON v.id=m.supplier_id
              WHERE p.deleted_at IS NULL ORDER BY v.name NULLS LAST,p.model_id,p.id`,
          )
        ).rows;
        if (!rows.length) throw new ApiError(400, 'ยังไม่มีสินค้าให้นับ');
        const busy = new Set(
          await inOpenCount(
            c,
            rows.map(r => r.id),
            b.location,
          ),
        );
        const companies = new Map();
        for (const r of rows) {
          if (busy.has(r.id)) continue;
          const models = companies.get(r.company) ?? new Map();
          models.set(r.model_id, [...(models.get(r.model_id) ?? []), r.id]);
          companies.set(r.company, models);
        }
        const round = randomUUID();
        const parts = [];
        for (const [company, models] of companies) {
          const chunks = [[]];
          for (const ids of models.values()) {
            if (chunks.at(-1).length && chunks.at(-1).length + ids.length > PART) chunks.push([]);
            chunks.at(-1).push(...ids);
          }
          for (const [i, ids] of chunks.entries()) {
            const label = chunks.length > 1 ? `${company} ${i + 1}/${chunks.length}` : company;
            await startCount(c, req, b.location, ids, 'นับทั้งร้าน', { id: round, label });
            parts.push({ label, items: ids.length });
          }
        }
        if (!parts.length) throw new ApiError(409, 'สินค้าทุกรายการอยู่ในรอบนับอื่นที่ยังไม่ปิด');
        await audit(c, req, 'count.round_started', round, {
          location: b.location,
          parts: parts.length,
          items: parts.reduce((a, p) => a + p.items, 0),
          skipped: busy.size,
        });
        return { round_id: round, location: b.location, parts, skipped: busy.size };
      }),
    );
  });
  // Taking a part to count: the others see who has it.
  app.post('/api/counts/:id/claim', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    res.json(
      await mutate(req, async c => {
        const k = await lockCount(c, req, id, 'counting', { sharedRequest: true });
        if (!k.claimed_by) {
          await c.query('UPDATE stock_counts SET claimed_by=$2,claimed_at=now() WHERE id=$1', [
            id,
            req.user.id,
          ]);
          await audit(c, req, 'count.claimed', doc('SC', k.number), { part: k.part_label });
        }
        return oneCount(c, id);
      }),
    );
  });
  app.post('/api/counts/:id/submit', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({
        counted: z.record(sku, z.number().int().min(0).max(99999)),
        // How long ago each number was counted, in milliseconds by the counting phone's own clock:
        // the moment is placed on the server's clock, so a phone set wrong does not matter.
        ages: z
          .record(
            sku,
            z
              .number()
              .int()
              .min(0)
              .max(7 * 24 * 3600 * 1000),
          )
          .optional(),
      })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const k = await lockCount(c, req, id, 'counting', { sharedRequest: true });
        // Whoever counts a part has taken it first, so the others see who has it.
        if (k.round_id && k.claimed_by !== req.user.id)
          throw new ApiError(409, 'กด "รับนับกองนี้" ก่อนส่งผลนับ');
        const items = (
          await c.query('SELECT product_id FROM stock_count_items WHERE count_id=$1', [id])
        ).rows.map(r => r.product_id);
        if (items.some(p => !(p in b.counted)) || Object.keys(b.counted).some(p => !items.includes(p)))
          throw new ApiError(400, 'กรอกจำนวนที่นับได้ให้ครบทุกรายการในรอบนี้');
        const now = (await c.query('SELECT now() AS t')).rows[0].t;
        for (const p of items) {
          const at = new Date(now.getTime() - (b.ages?.[p] ?? 0));
          const current = await lockStock(c, p, k.location);
          await c.query(
            'UPDATE stock_count_items SET counted=$3,counted_at=$4,system_quantity=$5 WHERE count_id=$1 AND product_id=$2',
            [id, p, b.counted[p], at, await heldAt(c, p, k.location, at, current)],
          );
        }
        await c.query("UPDATE stock_counts SET status='submitted',submitted_at=now() WHERE id=$1", [id]);
        const out = await oneCount(c, id);
        await audit(c, req, 'count.submitted', out.number, { counted: b.counted, location: k.location });
        return out;
      }),
    );
  });
  app.post('/api/counts/:id/cancel', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    res.json(
      await mutate(req, async c => {
        await lockCount(c, req, id, 'counting');
        await c.query(
          "UPDATE stock_counts SET status='cancelled',decided_by=$2,decided_at=now() WHERE id=$1",
          [id, req.user.id],
        );
        const out = await oneCount(c, id);
        await audit(c, req, 'count.cancelled', out.number);
        return out;
      }),
    );
  });
  app.post('/api/counts/:id/approve', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(await mutate(req, c => approveCount(c, req, id, b.reason)));
  });
  // Every part of a whole-shop round that has been sent, with one reason.
  app.post('/api/counts/round/:round/approve', manager, async (req, res) => {
    const round = z.uuid().parse(req.params.round);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const ids = (
          await c.query(
            "SELECT id FROM stock_counts WHERE round_id=$1 AND status='submitted' ORDER BY number",
            [round],
          )
        ).rows.map(r => r.id);
        if (!ids.length) throw new ApiError(409, 'รอบนี้ยังไม่มีกองที่ส่งผลนับ');
        const approved = [];
        for (const id of ids) approved.push((await approveCount(c, req, id, b.reason)).number);
        return { round_id: round, approved };
      }),
    );
  });
  // Applies a sent count: each difference, against the stock as it is now.
  async function approveCount(c, req, id, reason) {
    const k = await lockCount(c, req, id, 'submitted');
    const ref = doc('SC', k.number);
    for (const i of (
      await c.query('SELECT * FROM stock_count_items WHERE count_id=$1 ORDER BY product_id', [id])
    ).rows) {
      const delta = i.counted - i.system_quantity;
      if (!delta) continue;
      const before = await lockStock(c, i.product_id, k.location);
      if (before + delta < 0)
        throw new ApiError(
          409,
          `${i.product_id} ยอดปัจจุบัน ${before} ปรับลด ${-delta} แล้วติดลบ ต้องนับใหม่`,
        );
      await c.query('UPDATE stock SET quantity=$3 WHERE product_id=$1 AND location=$2', [
        i.product_id,
        k.location,
        before + delta,
      ]);
      await c.query(
        'INSERT INTO stock_adjustments(count_id,product_id,location,before,after,delta,reason,approved_by) VALUES($1,$2,$3,$4,$5,$6,$7,$8)',
        [id, i.product_id, k.location, before, before + delta, delta, reason, req.user.id],
      );
      await move(c, req, i.product_id, delta > 0 ? 'ปรับเพิ่ม' : 'ปรับลด', Math.abs(delta), k.location, ref);
    }
    await c.query(
      "UPDATE stock_counts SET status='approved',decided_by=$2,decided_at=now(),decision_reason=$3 WHERE id=$1",
      [id, req.user.id, reason],
    );
    await audit(c, req, 'count.approved', ref, { reason: reason });
    return oneCount(c, id);
  }
  app.post('/api/counts/:id/reject', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const k = await lockCount(c, req, id, 'submitted');
        await c.query(
          "UPDATE stock_counts SET status='rejected',decided_by=$2,decided_at=now(),decision_reason=$3 WHERE id=$1",
          [id, req.user.id, b.reason],
        );
        await audit(c, req, 'count.rejected', doc('SC', k.number), { reason: b.reason });
        return oneCount(c, id);
      }),
    );
  });

  // ---- Activity: stock movements and audited actions, newest first with a stable cursor ----
  app.get('/api/activity', manager, async (req, res) => {
    const q = z
      .object({
        before: z.string().max(80).optional(),
        limit: z.coerce.number().int().min(1).max(100).default(50),
      })
      .parse(req.query);
    let cursor = [null, null, null];
    if (q.before) {
      const [d, k, i] = q.before.split('|');
      if (
        !/^\d{4}-\d{2}-\d{2} [\d:.]+[+-]\d{2}(:\d{2})?$/.test(d ?? '') ||
        !['audit', 'stock'].includes(k) ||
        !/^\d{1,18}$/.test(i ?? '')
      )
        throw new ApiError(400, 'cursor ไม่ถูกต้อง');
      cursor = [d, k, i];
    }
    const rows = (
      await pool.query(
        `SELECT *,date::text AS at FROM (
      SELECT m.id,m.created_at AS date,'stock' AS kind,m.type AS action,m.reference,jsonb_build_object('sku',m.product_id,'qty',m.quantity,'location',m.location) AS details,u.name AS actor FROM movements m JOIN users u ON u.id=m.actor
      UNION ALL SELECT a.id,a.created_at,'audit',a.action,a.reference,a.details,
        CASE a.actor_type WHEN 'GATEWAY' THEN 'Payment Gateway' WHEN 'SYSTEM' THEN 'ระบบ' ELSE u.name END FROM audit_logs a LEFT JOIN users u ON u.id=a.actor) x
      WHERE $1::timestamptz IS NULL OR (date,kind,id)<($1::timestamptz,$2::text,$3::bigint) ORDER BY date DESC,kind DESC,id DESC LIMIT $4`,
        [...cursor, q.limit + 1],
      )
    ).rows;
    const page = rows.slice(0, q.limit),
      last = page.at(-1);
    res.json({ rows: page, next: rows.length > q.limit ? `${last.at}|${last.kind}|${last.id}` : null });
  });
  // ---- Sales over a period (FR-31): each day's bills and what the goods sold that day had cost,
  // and the best sellers. The pages add the days up into weeks, months and a year, so every
  // figure belongs to the day its bill belongs to: a week across the end of a month is split.
  app.get('/api/reports/sales', manager, async (req, res) => {
    const q = z.object({ from: date, to: date }).strict().parse(req.query);
    const span = (Date.parse(q.to) - Date.parse(q.from)) / 86400000;
    if (!(span >= 0 && span <= 366)) throw new ApiError(400, 'เลือกช่วงวันที่ไม่เกิน 1 ปี');
    const day = `coalesce(s.business_date,(s.created_at ${BKK})::date)`;
    const c = await pool.connect();
    try {
      await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
      const days = (
        await c.query(
          `SELECT d::date::text AS date,coalesce(x.bills,0)::integer AS bills,coalesce(x.total,0)::integer AS total,
        coalesce(x.cash,0)::integer AS cash,coalesce(x.promptpay,0)::integer AS promptpay,
        coalesce(k.cost,0)::integer AS cost,coalesce(k.costed,0)::integer AS costed
        FROM generate_series($1::date,$2::date,interval '1 day') d LEFT JOIN (
          SELECT ${day} AS day,count(*) AS bills,sum(s.total) AS total,sum(s.total) FILTER (WHERE s.method='เงินสด') AS cash,sum(s.total) FILTER (WHERE s.method='พร้อมเพย์') AS promptpay
          FROM sales s WHERE s.status='active' AND ${day} BETWEEN $1 AND $2 GROUP BY 1) x ON x.day=d::date LEFT JOIN (
          SELECT ${day} AS day,sum(i.unit_cost::bigint*i.quantity) AS cost,sum(i.net) AS costed
          FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE s.status='active' AND i.unit_cost IS NOT NULL AND ${day} BETWEEN $1 AND $2 GROUP BY 1) k ON k.day=d::date ORDER BY 1`,
          [q.from, q.to],
        )
      ).rows;
      const top = (
        await c.query(
          `SELECT i.product_id AS id,max(i.name) AS name,max(i.color) AS color,max(i.size) AS size,sum(i.quantity)::integer AS quantity,sum(i.net)::integer AS amount
        FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE s.status='active' AND ${day} BETWEEN $1 AND $2
        GROUP BY i.product_id ORDER BY quantity DESC,amount DESC,i.product_id LIMIT 10`,
          [q.from, q.to],
        )
      ).rows;
      // Cost of the goods sold, from what each piece had cost when it was sold. Lines sold
      // before a purchase price was known for the item are counted apart: no profit is made up for them.
      const cost = (
        await c.query(
          `SELECT coalesce(sum(i.net) FILTER (WHERE i.unit_cost IS NOT NULL),0)::integer AS sales_costed,
        coalesce(sum(i.unit_cost::bigint*i.quantity) FILTER (WHERE i.unit_cost IS NOT NULL),0)::integer AS cost,
        coalesce(sum(i.net) FILTER (WHERE i.unit_cost IS NULL),0)::integer AS sales_uncosted,
        coalesce(sum(i.quantity) FILTER (WHERE i.unit_cost IS NULL),0)::integer AS pieces_uncosted
        FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE s.status='active' AND ${day} BETWEEN $1 AND $2`,
          [q.from, q.to],
        )
      ).rows[0];
      const exchanges = await exchangesOf(c, q.from, q.to);
      const swapped = (
        await c.query(
          `SELECT coalesce((SELECT sum(r.unit_cost::bigint*r.quantity) FROM exchange_return_items r JOIN exchanges e ON e.id=r.exchange_id
            WHERE e.status='completed' AND e.business_date BETWEEN $1 AND $2 AND r.unit_cost IS NOT NULL),0)::integer AS cost_back,
          coalesce((SELECT sum(n.unit_cost::bigint*n.quantity) FROM exchange_new_items n JOIN exchanges e ON e.id=n.exchange_id
            WHERE e.status='completed' AND e.business_date BETWEEN $1 AND $2 AND n.removed_at IS NULL AND n.unit_cost IS NOT NULL),0)::integer AS cost_out`,
          [q.from, q.to],
        )
      ).rows[0];
      // FR-07.02–FR-07.04: money by transfer that a person confirmed, in the round it was confirmed,
      // with its sale and its slip; what still waits for a slip or a check, which is not money; and
      // confirmations that came after their round had closed, apart.
      const transfers = {
        confirmed: (
          await c.query(
            `SELECT t.reference,t.amount,t.confirmed_at,cu.name AS confirmed_by,r.business_date::text AS business_date,
            (SELECT 'FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0') FROM sales s WHERE s.id=t.sale_id) AS sale,
            (SELECT 'EX-'||lpad(e.number::text,5,'0') FROM exchanges e WHERE e.id=t.exchange_id) AS exchange,
            x.transferred_at,x.reference_no,x.evidence_id
            FROM transfer_payments t JOIN payment_records r ON r.id=t.payment_record_id JOIN users cu ON cu.id=t.confirmed_by
            LEFT JOIN transfer_slips x ON x.transfer_id=t.id AND x.result='PASS'
            WHERE r.business_date BETWEEN $1 AND $2 ORDER BY t.confirmed_at DESC LIMIT 200`,
            [q.from, q.to],
          )
        ).rows,
        pending: (
          await c.query(
            `SELECT count(*)::integer AS count,coalesce(sum(amount),0)::integer AS amount FROM transfer_payments
            WHERE status IN ('AWAITING_SLIP','TO_REVIEW','NEEDS_FIX') AND business_date BETWEEN $1 AND $2`,
            [q.from, q.to],
          )
        ).rows[0],
        after_close: (
          await c.query(
            `SELECT 'CA-'||lpad(a.number::text,5,'0') AS number,a.business_date::text AS business_date,a.amount,a.status,
            (SELECT t.reference FROM transfer_payments t WHERE t.id=a.source_id) AS reference
            FROM close_adjustments a WHERE a.business_date BETWEEN $1 AND $2 ORDER BY a.number DESC LIMIT 200`,
            [q.from, q.to],
          )
        ).rows,
      };
      await c.query('COMMIT');
      const sum = k => days.reduce((a, r) => a + r[k], 0);
      res.json({
        from: q.from,
        to: q.to,
        days,
        bills: sum('bills'),
        total: sum('total'),
        cash: sum('cash'),
        promptpay: sum('promptpay'),
        top,
        profit: {
          sales: cost.sales_costed,
          cost: cost.cost,
          gross: cost.sales_costed - cost.cost,
          sales_without_cost: cost.sales_uncosted,
          pieces_without_cost: cost.pieces_uncosted,
        },
        exchanges: { ...exchanges, ...swapped },
        transfers,
      });
    } catch (e) {
      await c.query('ROLLBACK');
      throw e;
    } finally {
      c.release();
    }
  });
  // The manager's own check that bills, money and stock agree. Read-only.
  app.get('/api/reconcile', manager, async (req, res) => res.json(await reconcile(pool)));
  // What the drawer holds now, by the records: the figure the round being traded in works with.
  const drawerCash = async c => (await daySummary(c, await bookingDay(c))).expected_cash;
  return { recordCash, assertDrawerHolds, drawerPays, drawerCash, insertRefund, uncountedRounds, countFirst };
}

// ---- Read-only check that the records agree with each other: bills with their lines, bill
// lines with the stock ledger, stock on hand with the ledger, goods receipts and transfers with
// the ledger, cash paid for goods with the drawer. Used by GET /api/reconcile and by
// scripts/reconcile.mjs. It changes nothing.
const BILL = "'FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0')";
const GR = "'GR-'||lpad(g.number::text,5,'0')";
const TR = "'TR-'||lpad(t.number::text,5,'0')";
const EX = "'EX-'||lpad(e.number::text,5,'0')";
// The last ledger entry of each stock row. A transfer made before API 1.10.1 wrote one entry,
// at the place the goods left, so the place they went to cannot be checked until its next entry.
const STOCK = `SELECT k.product_id,k.location,k.quantity,l.balance,
    l.id IS NULL OR l.balance IS NULL OR EXISTS(SELECT 1 FROM movements o WHERE o.product_id=k.product_id AND o.location<>k.location AND o.type='ย้าย' AND o.id>l.id) AS unverifiable
  FROM stock k LEFT JOIN LATERAL (SELECT id,balance FROM movements m WHERE m.product_id=k.product_id AND m.location=k.location ORDER BY m.id DESC LIMIT 1) l ON true`;

const checks = [
  [
    'bills_lines',
    'ยอดบิลเท่ากับผลรวมรายการในบิล',
    `SELECT count(*)::int n FROM sales s
    WHERE s.total<>(SELECT coalesce(sum(i.net),0) FROM sale_items i WHERE i.sale_id=s.id)
      OR s.subtotal<>(SELECT coalesce(sum(i.price*i.quantity),0) FROM sale_items i WHERE i.sale_id=s.id) OR s.total<>s.subtotal`,
  ],
  [
    'bills_stock_out',
    'ของในบิลเท่ากับของที่ตัดออกจากสต็อก',
    `SELECT count(*)::int n
    FROM (SELECT i.sale_id,i.product_id,i.location,sum(i.quantity) q FROM sale_items i GROUP BY 1,2,3) l JOIN sales s ON s.id=l.sale_id
    WHERE l.q<>coalesce((SELECT sum(m.quantity) FROM movements m WHERE m.reference=${BILL} AND m.product_id=l.product_id AND m.location=l.location AND m.type LIKE 'ขาย%'),0)`,
  ],
  [
    'stock_out_bill',
    'ของที่ออกเพราะขายมีบิลครบทุกรายการ',
    `SELECT count(*)::int n FROM movements m
    WHERE m.type LIKE 'ขาย%' AND NOT EXISTS(SELECT 1 FROM sales s WHERE ${BILL}=m.reference)`,
  ],
  // A bill's money is what the payment ledger allocates to it: the whole of a payment taken at
  // the till, or part of money received earlier. A cancelled bill keeps what was not refunded.
  [
    'bills_payment',
    'ทุกบิลมีเงินรับเท่ากับยอดบิล',
    `SELECT count(*)::int n FROM sales s LEFT JOIN payment_records p ON p.id=s.payment_record_id
    CROSS JOIN LATERAL (SELECT coalesce(sum(a.amount),0) AS paid FROM payment_allocations a WHERE a.account='sale' AND a.sale_id=s.id AND a.payment_id=s.payment_record_id) x
    WHERE p.id IS NULL OR p.method<>s.method OR p.amount<s.total
      OR (s.status='active' AND x.paid<>s.total) OR (s.status<>'active' AND x.paid NOT BETWEEN 0 AND s.total)`,
  ],
  [
    'payments_allocated',
    'เงินที่รับทุกก้อนถูกใช้กับบิลครบ ไม่ขาดไม่เกิน',
    `SELECT (
    (SELECT count(*) FROM payment_records p WHERE p.amount<>(SELECT coalesce(sum(amount),0) FROM payment_allocations a WHERE a.payment_id=p.id))
    +(SELECT count(*) FROM (SELECT 1 FROM payment_allocations GROUP BY payment_id,account,sale_id HAVING sum(amount)<0) b))::int n`,
  ],
  [
    'stock_ledger',
    'ยอดสต็อกตรงกับประวัติเข้า–ออกของสินค้า',
    `SELECT count(*)::int n FROM (${STOCK}) x WHERE NOT x.unverifiable AND x.balance<>x.quantity`,
  ],
  ['stock_negative', 'ไม่มีสต็อกติดลบ', 'SELECT count(*)::int n FROM stock WHERE quantity<0'],
  [
    'receipts_stock_in',
    'ใบรับสินค้าเท่ากับของที่เข้าสต็อก',
    `SELECT count(*)::int n FROM goods_receipt_items i JOIN goods_receipts g ON g.id=i.receipt_id
    WHERE i.quantity<>coalesce((SELECT sum(m.quantity) FROM movements m WHERE m.reference=${GR} AND m.product_id=i.product_id AND m.location=i.location AND m.type='รับเข้า'),0)
      OR (g.cancelled_at IS NOT NULL AND i.quantity<>coalesce((SELECT sum(m.quantity) FROM movements m WHERE m.reference=${GR} AND m.product_id=i.product_id AND m.location=i.location AND m.type='ยกเลิกรับเข้า'),0))`,
  ],
  [
    'receipts_cash',
    'เงินสดที่จ่ายค่าสินค้าเท่ากับเงินออกจากลิ้นชัก',
    `SELECT count(*)::int n FROM goods_receipts g WHERE g.paid_cash>0 AND (
    g.paid_cash<>coalesce((SELECT sum(m.amount) FROM cash_movements m WHERE m.reference=${GR} AND m.type='out'),0)
    OR (g.cancelled_at IS NOT NULL AND g.paid_cash<>coalesce((SELECT sum(m.amount) FROM cash_movements m WHERE m.reference=${GR} AND m.type='in'),0)))`,
  ],
  [
    'transfers_ledger',
    'ของที่ย้ายออกจากที่หนึ่งเท่ากับของที่เข้าอีกที่หนึ่ง',
    `SELECT count(*)::int n FROM stock_transfer_items i JOIN stock_transfers t ON t.id=i.transfer_id
    CROSS JOIN LATERAL (SELECT coalesce(sum(m.quantity) FILTER (WHERE m.type IN ('ย้าย','ย้ายออก') AND m.location=i.from_location),0) AS left_from,
      coalesce(sum(m.quantity) FILTER (WHERE m.type='ย้ายเข้า' AND m.location=i.to_location),0) AS came_to,count(*) FILTER (WHERE m.type='ย้าย') AS old_style
      FROM movements m WHERE m.reference=${TR} AND m.product_id=i.product_id) x
    WHERE x.left_from<>i.quantity OR (x.old_style=0 AND x.came_to<>i.quantity)`,
  ],
  [
    'exchange_goods',
    'การเปลี่ยนสินค้าที่เสร็จแล้วมีของเข้า–ออกครบตามรายการ',
    `SELECT count(*)::int n FROM exchanges e WHERE e.status='completed' AND (
    EXISTS(SELECT 1 FROM (SELECT product_id,sum(quantity) q FROM exchange_return_items WHERE exchange_id=e.id GROUP BY 1) r
      WHERE r.q<>coalesce((SELECT sum(m.quantity) FROM movements m WHERE m.reference=${EX} AND m.product_id=r.product_id AND m.type='เปลี่ยน-รับคืน'),0))
    OR EXISTS(SELECT 1 FROM (SELECT product_id,sum(quantity) q FROM exchange_new_items WHERE exchange_id=e.id AND removed_at IS NULL GROUP BY 1) g
      WHERE g.q<>coalesce((SELECT sum(m.quantity) FROM movements m WHERE m.reference=${EX} AND m.product_id=g.product_id AND m.type='เปลี่ยน-จ่ายออก'),0)))`,
  ],
  [
    'exchange_money',
    'ส่วนต่างของการเปลี่ยนสินค้ามีเงินรับหรือเงินคืนตรงยอด',
    `SELECT count(*)::int n FROM exchanges e WHERE e.status='completed' AND (
    e.difference<>e.new_value_total-e.return_value_total
    OR (e.difference>0 AND e.difference<>coalesce((SELECT sum(a.amount) FROM payment_allocations a WHERE a.account='exchange' AND a.exchange_id=e.id),0))
    OR (e.difference<0 AND -e.difference<>coalesce((SELECT sum(f.amount) FROM refunds f WHERE f.exchange_id=e.id),0)))`,
  ],
  [
    'reservations',
    'ของที่กันไว้สำหรับเปลี่ยนสินค้ามีอยู่บนเชลฟ์ และเป็นของรายการที่ยังไม่เสร็จ',
    `SELECT ((SELECT count(*) FROM (SELECT v.product_id,v.location,sum(v.quantity) q FROM stock_reservations v WHERE v.status='HELD' GROUP BY 1,2) h
      JOIN stock k ON k.product_id=h.product_id AND k.location=h.location WHERE h.q>k.quantity)
    +(SELECT count(*) FROM stock_reservations v JOIN exchange_new_items n ON n.id=v.new_item_id JOIN exchanges e ON e.id=n.exchange_id
      WHERE v.status='HELD' AND (e.status<>'approved' OR n.removed_at IS NOT NULL)))::int n`,
  ],
  [
    'drawer_reversals',
    'รายการเงินที่ยกเลิกถูกหักกลับเท่าจำนวนเดิม',
    `SELECT count(*)::int n FROM cash_movements r JOIN cash_movements o ON o.id=r.reverses
    WHERE r.amount<>o.amount OR r.type=o.type`,
  ],
  [
    'closes',
    'ยอดปิดวันที่ยืนยันตรงกับยอดในระบบ',
    'SELECT count(*)::int n FROM daily_closes WHERE counted_cash-expected_cash<>difference',
  ],
];

/** Runs every check on one connection, inside a read-only transaction. */
export async function reconcile(pool) {
  const c = await pool.connect();
  try {
    await c.query('BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY');
    const one = async sql => (await c.query(sql)).rows[0];
    const counts =
      await one(`SELECT (SELECT count(*)::int FROM sales) AS bills,(SELECT count(*)::int FROM sales WHERE status='active') AS active_bills,
      (SELECT coalesce(sum(total),0)::bigint FROM sales WHERE status='active') AS active_total,(SELECT count(*)::int FROM products WHERE deleted_at IS NULL) AS products,
      (SELECT count(*)::int FROM movements) AS movements,(SELECT count(*)::int FROM goods_receipts) AS receipts,(SELECT count(*)::int FROM stock_transfers) AS transfers,
      (SELECT count(*)::int FROM cash_movements) AS drawer_entries,(SELECT count(*)::int FROM daily_closes) AS closes,
      NULL::text AS open_day`);
    const results = [];
    for (const [key, label, sql] of checks) results.push({ key, label, bad: (await one(sql)).n });
    const stock = await one(
      `SELECT count(*) FILTER (WHERE NOT unverifiable)::int AS checked,count(*) FILTER (WHERE unverifiable AND quantity<>0)::int AS unverifiable FROM (${STOCK}) x`,
    );
    await c.query('ROLLBACK');
    return {
      checkedAt: new Date().toISOString(),
      counts: { ...counts, active_total: Number(counts.active_total) },
      checks: results,
      stockRowsChecked: stock.checked,
      stockRowsNotCheckable: stock.unverifiable,
      ok: results.every(r => r.bad === 0),
    };
  } catch (error) {
    await c.query('ROLLBACK').catch(() => {});
    throw error;
  } finally {
    c.release();
  }
}
