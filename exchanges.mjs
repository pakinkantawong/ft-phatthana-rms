// Exchanging goods (SE02 v.3 FR-15 to FR-20, UC-11, ERD 4).
//
// The steps, each its own request so that each is recorded with who did it and when:
//   1. ask       the cashier finds the bill, checks the goods and asks (FR-15): the bill is one of
//                this system's, bought not more than a week ago (counted from the first purchase,
//                however often the piece was exchanged), the pieces are still the customer's to
//                exchange, and none has a defect
//   2. decide    the manager approves or refuses (FR-16)
//   3. choose    any goods of the shop, at today's price, kept aside on the shelf (FR-17)
//   4. finish    the difference between what was first paid and today's price is paid (cash, or QR
//                by a confirmed transfer) or given back (from the drawer, or by the manager) (FR-18,
//                FR-19); the old goods return to the shelf and the new ones leave it together (FR-20)
//   or cancel    before it is finished: what was kept aside is free again (FR-17)
//
// Routes:
//   GET  /api/holdings
//   GET  /api/exchanges/source
//   GET  /api/exchanges
//   GET  /api/exchanges/:id
//   POST /api/exchanges
//   POST /api/exchanges/:id/approve
//   POST /api/exchanges/:id/reject
//   POST /api/exchanges/:id/items
//   POST /api/exchanges/:id/cancel
//   POST /api/exchanges/:id/complete
import { z } from 'zod';
import { randomUUID } from 'node:crypto';

/** How long after the first purchase goods may be exchanged: bought on the 1st, until the 8th. */
export const EXCHANGE_DAYS = 7;
const sku = z.string().regex(/^[A-Za-z0-9_-]{1,40}$/);
const note = z.string().trim().max(300).default('');
const text = max => z.string().trim().min(1).max(max);
const doc = (prefix, n) => `${prefix}-${String(n).padStart(5, '0')}`;
const BKK = "AT TIME ZONE 'Asia/Bangkok'";
const BILL = "'FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0')";
const OPEN = ['pending', 'approved'];
const baht = v => (v / 100).toFixed(2);
const label = p => [p.name, p.color, p.size].filter(Boolean).join(' ');
const shiftDay = (day, n) => {
  const t = new Date(`${day}T00:00:00Z`);
  t.setUTCDate(t.getUTCDate() + n);
  return t.toISOString().slice(0, 10);
};
// A date as the shop writes it: 8/10/2569.
const thaiDay = day => {
  const [y, m, d] = day.split('-').map(Number);
  return `${d}/${m}/${y + 543}`;
};

export function mountExchanges({
  app,
  pool,
  manager,
  mutate,
  ApiError,
  currentDay,
  bookingDay,
  drawer,
  exchange,
}) {
  const audit = (c, actor, action, reference, details = {}, byGateway = false) =>
    c.query('INSERT INTO audit_logs(actor,action,reference,details,actor_type) VALUES($1,$2,$3,$4,$5)', [
      actor,
      action,
      reference,
      JSON.stringify(details),
      byGateway ? 'GATEWAY' : 'USER',
    ]);
  const move = (c, actor, id, type, qty, reference) =>
    c.query(
      "INSERT INTO movements(product_id,type,quantity,location,actor,reference) VALUES($1,$2,$3,'shelf',$4,$5)",
      [id, type, qty, actor, reference],
    );
  // The shelf row of an item, locked, and how much of it is kept aside for exchanges.
  async function lockShelf(c, id) {
    const row = (
      await c.query("SELECT quantity FROM stock WHERE product_id=$1 AND location='shelf' FOR UPDATE", [id])
    ).rows[0];
    if (!row) throw new ApiError(404, `ไม่พบสินค้า ${id}`);
    const held = (
      await c.query(
        "SELECT coalesce(sum(quantity),0)::integer AS n FROM stock_reservations WHERE product_id=$1 AND location='shelf' AND status='HELD'",
        [id],
      )
    ).rows[0].n;
    return { quantity: row.quantity, held };
  }

  // ---- What the customer still holds from a bill: its own lines and what earlier exchanges of
  // the same bill gave. `busy` pieces are in an exchange that is not finished yet.
  const rightSQL = `SELECT h.id::integer AS id,h.product_id,h.unit_price,h.original_quantity,h.quantity,h.net,p.name,p.color,p.size,p.model_id,p.price AS current_price,
    coalesce((SELECT sum(r.quantity) FROM exchange_return_items r JOIN exchanges e ON e.id=r.exchange_id WHERE r.holding_id=h.id AND e.status IN ('pending','approved')),0)::integer AS pending,
    (SELECT 'EX-'||lpad(e.number::text,5,'0') FROM exchanges e WHERE e.id=h.exchange_id) AS from_exchange,
    coalesce((SELECT i.unit_cost FROM sale_items i WHERE i.sale_id=h.sale_id AND i.product_id=h.product_id ORDER BY i.unit_cost NULLS LAST LIMIT 1),
      (SELECT n.unit_cost FROM exchange_new_items n WHERE n.exchange_id=h.exchange_id AND n.product_id=h.product_id AND n.removed_at IS NULL LIMIT 1)) AS unit_cost
    FROM holdings h JOIN products p ON p.id=h.product_id`;
  const chain =
    "(h.sale_id=$1 OR h.exchange_id IN (SELECT id FROM exchanges WHERE original_sale_id=$1 AND status='completed'))";
  const parseDoc = raw => {
    const m = /^(FT|EX)?-?(\d{1,18})$/i.exec(
      z
        .string()
        .trim()
        .max(40)
        .parse(raw ?? '')
        .replace(/\s/g, ''),
    );
    if (!m) throw new ApiError(400, 'กรอกเลขบิล เช่น FT-00012 หรือเลขใบเปลี่ยน เช่น EX-00003');
    return [(m[1] ?? 'FT').toUpperCase(), m[2]];
  };
  // The rights of one document, as they stand (also read by the tests of selling).
  app.get('/api/holdings', async (req, res) => {
    const [kind, n] = parseDoc(req.query.doc);
    const head = (
      await pool.query(
        kind === 'FT'
          ? 'SELECT id,created_at AS date,status FROM sales WHERE number=$1'
          : "SELECT id,completed_at AS date,status FROM exchanges WHERE number=$1 AND status='completed'",
        [n],
      )
    ).rows[0];
    if (!head) throw new ApiError(404, 'ไม่พบเอกสารนี้');
    const rows = (
      await pool.query(`${rightSQL} WHERE h.${kind === 'FT' ? 'sale_id' : 'exchange_id'}=$1 ORDER BY h.id`, [
        head.id,
      ])
    ).rows;
    res.json({ document: { kind, number: doc(kind, n), date: head.date, status: head.status }, rows });
  });
  const saleOf = async (c, id) =>
    (
      await c.query(
        `SELECT s.id,${BILL} AS document,s.created_at AS date,s.status,(s.created_at ${BKK})::date::text AS bought_on FROM sales s WHERE s.id=$1`,
        [id],
      )
    ).rows[0];
  // FR-15: the days a bill's goods may be exchanged, counted from the first purchase.
  const windowOf = async sale => {
    const last = shiftDay(sale.bought_on, EXCHANGE_DAYS);
    const today = (await currentDay()).today;
    return { last_day: last, today, within: today <= last };
  };
  // The right to exchange ends a week after the first purchase. A request still open after its
  // last day is closed by the system, and what was kept aside can be sold again (the owner's
  // rule, 2026-10-10). One whose QR has no answer yet waits: its money may still arrive.
  const EXPIRED = 'พ้นกำหนดเปลี่ยนสินค้า 7 วันนับจากวันซื้อ ระบบยกเลิกรายการและปล่อยสินค้าที่กันไว้';
  async function expire() {
    const today = (await currentDay()).today;
    const c = await pool.connect();
    try {
      await c.query('BEGIN');
      const rows = (
        await c.query(
          `SELECT e.id,e.number,e.status,e.requested_by FROM exchanges e JOIN sales s ON s.id=e.original_sale_id
          WHERE e.status=ANY($1) AND (s.created_at ${BKK})::date+$2::integer<$3::date
          AND NOT EXISTS(SELECT 1 FROM transfer_payments t WHERE t.exchange_id=e.id AND t.status IN ('AWAITING_SLIP','TO_REVIEW','NEEDS_FIX'))
          ORDER BY e.number FOR UPDATE OF e SKIP LOCKED`,
          [OPEN, EXCHANGE_DAYS, today],
        )
      ).rows;
      for (const x of rows) {
        await release(c, x.id);
        await c.query(
          "UPDATE exchanges SET status='cancelled',cancelled_at=now(),cancel_reason=$2 WHERE id=$1",
          [x.id, EXPIRED],
        );
        // Done by the system: the person named is the one who asked for the exchange.
        await c.query(
          "INSERT INTO audit_logs(actor,action,reference,details,actor_type) VALUES($1,'exchange.expired',$2,$3,'SYSTEM')",
          [x.requested_by, doc('EX', x.number), JSON.stringify({ was: x.status, today })],
        );
      }
      await c.query('COMMIT');
      return rows.length;
    } catch (e) {
      await c.query('ROLLBACK');
      throw e;
    } finally {
      c.release();
    }
  }
  exchange.expire = expire;
  // Before anything is read or done with an exchange, the ones past their last day are closed.
  app.use(['/api/exchanges', '/api/holdings'], async (req, res, next) => {
    await expire();
    next();
  });
  // The bill a customer brings, with what can still be exchanged from it.
  app.get('/api/exchanges/source', async (req, res) => {
    const [kind, n] = parseDoc(req.query.doc);
    const id = (
      await pool.query(
        kind === 'FT'
          ? 'SELECT id FROM sales WHERE number=$1'
          : 'SELECT original_sale_id AS id FROM exchanges WHERE number=$1',
        [n],
      )
    ).rows[0]?.id;
    if (!id) throw new ApiError(404, kind === 'FT' ? 'ไม่พบบิลนี้' : 'ไม่พบใบเปลี่ยนสินค้านี้');
    const sale = await saleOf(pool, id);
    const rows = (await pool.query(`${rightSQL} WHERE ${chain} AND h.quantity>0 ORDER BY h.id`, [id])).rows;
    const open = (
      await pool.query(
        "SELECT id,'EX-'||lpad(number::text,5,'0') AS document,status FROM exchanges WHERE original_sale_id=$1 AND status IN ('pending','approved') ORDER BY number",
        [id],
      )
    ).rows;
    res.json({
      sale: { ...sale, ...(await windowOf(sale)), days: EXCHANGE_DAYS },
      rows: rows.map(r => ({ ...r, free: Math.max(0, r.quantity - r.pending) })),
      open,
    });
  });

  // ---- One exchange, as every page reads it.
  const SELECT = `SELECT e.id,'EX-'||lpad(e.number::text,5,'0') AS document,e.status,e.note,e.original_sale_id AS sale_id,
    (SELECT ${BILL} FROM sales s WHERE s.id=e.original_sale_id) AS sale,
    (SELECT (s.created_at ${BKK})::date::text FROM sales s WHERE s.id=e.original_sale_id) AS bought_on,
    (SELECT 'EX-'||lpad(p.number::text,5,'0') FROM exchanges p WHERE p.id=e.previous_exchange_id) AS previous,
    e.requested_at,r.name AS requested_by,e.decided_at,d.name AS decided_by,e.decision_reason,
    e.completed_at,k.name AS completed_by,e.cancelled_at,x.name AS cancelled_by,e.cancel_reason,
    e.return_value_total,e.new_value_total,e.difference,e.difference_method,e.received,e.business_date::text AS business_date,
    (SELECT 'RF-'||lpad(f.number::text,5,'0') FROM refunds f WHERE f.id=e.refund_id) AS refund,
    (SELECT f.paid_from FROM refunds f WHERE f.id=e.refund_id) AS refund_from,
    (SELECT f.method FROM refunds f WHERE f.id=e.refund_id) AS refund_method,
    (SELECT coalesce(json_agg(json_build_object('holding_id',i.holding_id,'id',i.product_id,'name',p.name,'color',p.color,'size',p.size,'quantity',i.quantity,
        'value',i.return_value,'condition',i.condition_result,'condition_note',i.condition_note) ORDER BY i.id),'[]'::json)
      FROM exchange_return_items i JOIN products p ON p.id=i.product_id WHERE i.exchange_id=e.id) AS returns,
    (SELECT coalesce(json_agg(json_build_object('id',n.product_id,'name',p.name,'color',p.color,'size',p.size,'quantity',n.quantity,'price',n.unit_price,'amount',n.line_amount,
        'kept',(SELECT v.status FROM stock_reservations v WHERE v.new_item_id=n.id ORDER BY v.id DESC LIMIT 1)) ORDER BY n.id),'[]'::json)
      FROM exchange_new_items n JOIN products p ON p.id=n.product_id WHERE n.exchange_id=e.id AND n.removed_at IS NULL) AS goods
    FROM exchanges e JOIN users r ON r.id=e.requested_by LEFT JOIN users d ON d.id=e.decided_by
    LEFT JOIN users k ON k.id=e.completed_by LEFT JOIN users x ON x.id=e.cancelled_by`;
  async function view(c, id) {
    const e = (await c.query(`${SELECT} WHERE e.id=$1`, [id])).rows[0];
    if (!e) throw new ApiError(404, 'ไม่พบรายการเปลี่ยนสินค้า');
    // A transfer asked for this exchange's difference: one still open, or confirmed money that has
    // not been used (the exchange could not be finished when it was confirmed).
    const qr = (
      await c.query(
        `SELECT t.id,t.reference AS internal_ref,t.status,t.amount,t.payment_record_id,
        coalesce((SELECT sum(a.amount) FROM payment_allocations a WHERE a.payment_id=t.payment_record_id AND a.account='unallocated'),0)::integer AS available
        FROM transfer_payments t WHERE t.exchange_id=$1 ORDER BY t.number DESC`,
        [id],
      )
    ).rows;
    const sale = e.sale_id ? await saleOf(c, e.sale_id) : null;
    return {
      ...e,
      last_day: sale ? shiftDay(sale.bought_on, EXCHANGE_DAYS) : null,
      qr_open: qr.find(g => ['AWAITING_SLIP', 'TO_REVIEW', 'NEEDS_FIX'].includes(g.status)) ?? null,
      qr_money: qr.find(g => g.status === 'CONFIRMED' && g.available > 0) ?? null,
    };
  }
  app.get('/api/exchanges', async (req, res) => {
    const q = z
      .object({
        status: z.enum(['pending', 'approved', 'rejected', 'completed', 'cancelled']).optional(),
        open: z.enum(['1', '0']).default('0'),
      })
      .strict()
      .parse(req.query);
    res.json({
      rows: (
        await pool.query(
          `${SELECT} WHERE ($1::text IS NULL OR e.status=$1) AND ($2='0' OR e.status IN ('pending','approved')) ORDER BY e.number DESC LIMIT 100`,
          [q.status ?? null, q.open],
        )
      ).rows,
    });
  });
  app.get('/api/exchanges/:id', async (req, res) =>
    res.json(await view(pool, z.uuid().parse(req.params.id))),
  );

  // ---- 1. Ask (FR-15). Nothing moves: the pieces are only marked as being exchanged.
  app.post('/api/exchanges', async (req, res) => {
    const b = z
      .object({
        sale_id: z.uuid(),
        items: z
          .array(
            z
              .object({
                holding_id: z.coerce.number().int().positive(),
                quantity: z.number().int().min(1).max(999),
                condition: z.enum(['pass', 'defect']),
                condition_note: z.string().trim().max(200).default(''),
              })
              .strict(),
          )
          .min(1)
          .max(50),
        note,
      })
      .strict()
      .parse(req.body);
    if (new Set(b.items.map(i => i.holding_id)).size !== b.items.length)
      throw new ApiError(400, 'สินค้าซ้ำในคำขอเดียวกัน');
    res.status(201).json(
      await mutate(req, async c => {
        // The bill first, then its rights: the order a cancellation of the bill locks them in.
        if (!(await c.query('SELECT 1 FROM sales WHERE id=$1 FOR UPDATE', [b.sale_id])).rowCount)
          throw new ApiError(404, 'ไม่พบบิลนี้');
        const sale = await saleOf(c, b.sale_id);
        if (sale.status !== 'active')
          throw new ApiError(409, `บิล ${sale.document} ยกเลิกแล้ว เปลี่ยนสินค้าไม่ได้`);
        const w = await windowOf(sale);
        if (!w.within)
          throw new ApiError(
            409,
            `เกินกำหนดเปลี่ยนสินค้า: บิล ${sale.document} ซื้อวันที่ ${thaiDay(sale.bought_on)} เปลี่ยนได้ถึงวันที่ ${thaiDay(w.last_day)}`,
          );
        const bad = b.items.find(i => i.condition !== 'pass');
        if (bad)
          throw new ApiError(409, 'สินค้าที่มีตำหนิเปลี่ยนไม่ได้ ส่งคำขอได้เฉพาะสินค้าที่ตรวจแล้วไม่มีตำหนิ');
        await c.query(`SELECT h.id FROM holdings h WHERE ${chain} ORDER BY h.id FOR UPDATE`, [b.sale_id]);
        const rights = Object.fromEntries(
          (await c.query(`${rightSQL} WHERE ${chain}`, [b.sale_id])).rows.map(r => [r.id, r]),
        );
        const lines = [];
        let previous = null;
        for (const i of [...b.items].sort((x, y) => x.holding_id - y.holding_id)) {
          const h = rights[i.holding_id];
          if (!h) throw new ApiError(404, 'ไม่พบรายการสินค้านี้ในบิล');
          const free = h.quantity - h.pending;
          if (i.quantity > free)
            throw new ApiError(409, `${label(h)} เปลี่ยนได้อีก ${Math.max(0, free)} ชิ้น`);
          lines.push({ ...i, h, value: valueOf(h, i.quantity) });
          if (h.from_exchange) previous = h.id;
        }
        const id = randomUUID();
        const n = (
          await c.query(
            `INSERT INTO exchanges(id,original_sale_id,previous_exchange_id,note,requested_by,return_value_total)
            VALUES($1,$2,(SELECT exchange_id FROM holdings WHERE id=$3),$4,$5,$6) RETURNING number`,
            [id, b.sale_id, previous, b.note, req.user.id, lines.reduce((a, l) => a + l.value, 0)],
          )
        ).rows[0].number;
        for (const l of lines)
          await c.query(
            `INSERT INTO exchange_return_items(exchange_id,holding_id,product_id,quantity,return_value,unit_cost,condition_result,condition_note,inspected_by)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)`,
            [
              id,
              l.h.id,
              l.h.product_id,
              l.quantity,
              l.value,
              l.h.unit_cost,
              l.condition,
              l.condition_note,
              req.user.id,
            ],
          );
        await audit(c, req.user.id, 'exchange.requested', doc('EX', n), {
          sale: sale.document,
          items: lines.map(l => ({ id: l.h.product_id, quantity: l.quantity, value: l.value })),
        });
        return view(c, id);
      }),
    );
  });
  // What pieces of a right were first paid for. Part of a line takes its share, rounded down to
  // a satang; the last pieces take what is left, so nothing is lost or made.
  const valueOf = (h, quantity) =>
    quantity >= h.quantity ? h.net : Math.floor((h.net * quantity) / h.quantity);

  const locked = async (c, id) => {
    const x = (await c.query('SELECT * FROM exchanges WHERE id=$1 FOR UPDATE', [id])).rows[0];
    if (!x) throw new ApiError(404, 'ไม่พบรายการเปลี่ยนสินค้า');
    return x;
  };
  // ---- 2. Decide (FR-16).
  app.post('/api/exchanges/:id/approve', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    res.json(
      await mutate(req, async c => {
        const x = await locked(c, id);
        if (x.status !== 'pending') throw new ApiError(409, 'คำขอนี้มีคนอนุมัติ ไม่อนุมัติ หรือยกเลิกไปแล้ว');
        await c.query("UPDATE exchanges SET status='approved',decided_by=$2,decided_at=now() WHERE id=$1", [
          id,
          req.user.id,
        ]);
        await audit(c, req.user.id, 'exchange.approved', doc('EX', x.number), {});
        return view(c, id);
      }),
    );
  });
  app.post('/api/exchanges/:id/reject', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const x = await locked(c, id);
        if (x.status !== 'pending') throw new ApiError(409, 'คำขอนี้มีคนอนุมัติ ไม่อนุมัติ หรือยกเลิกไปแล้ว');
        await c.query(
          "UPDATE exchanges SET status='rejected',decided_by=$2,decided_at=now(),decision_reason=$3 WHERE id=$1",
          [id, req.user.id, b.reason],
        );
        await audit(c, req.user.id, 'exchange.rejected', doc('EX', x.number), { reason: b.reason });
        return view(c, id);
      }),
    );
  });

  // While a transfer for the difference is open, nothing about the exchange may change: the
  // customer may be paying the amount shown.
  async function noOpenQr(c, id) {
    const g = (
      await c.query(
        "SELECT reference FROM transfer_payments WHERE exchange_id=$1 AND status IN ('AWAITING_SLIP','TO_REVIEW','NEEDS_FIX') LIMIT 1",
        [id],
      )
    ).rows[0];
    if (g)
      throw new ApiError(
        409,
        `มีรายการโอน ${g.reference} ของการเปลี่ยนนี้ที่ยังไม่เสร็จ ตรวจสลิปหรือยกเลิกรายการโอนนั้นก่อน`,
      );
  }
  const release = (c, id) =>
    c.query(
      `UPDATE stock_reservations SET status='RELEASED',released_at=now() WHERE status='HELD'
      AND new_item_id IN (SELECT id FROM exchange_new_items WHERE exchange_id=$1)`,
      [id],
    );
  // What the pieces brought back are worth now, against the rights as they stand (locked).
  async function revalue(c, x) {
    const items = (
      await c.query('SELECT * FROM exchange_return_items WHERE exchange_id=$1 ORDER BY holding_id', [x.id])
    ).rows;
    let total = 0;
    for (const i of items) {
      const h = (await c.query('SELECT id,quantity,net FROM holdings WHERE id=$1 FOR UPDATE', [i.holding_id]))
        .rows[0];
      if (i.quantity > h.quantity)
        throw new ApiError(409, 'สิทธิ์เปลี่ยนของสินค้าในคำขอนี้ไม่พอแล้ว ให้ยกเลิกแล้วขอใหม่');
      const value = valueOf(h, i.quantity);
      if (value !== i.return_value)
        await c.query('UPDATE exchange_return_items SET return_value=$2 WHERE id=$1', [i.id, value]);
      i.return_value = value;
      total += value;
    }
    return { items, total };
  }
  const goodsOf = async (c, id) =>
    (
      await c.query(
        'SELECT * FROM exchange_new_items WHERE exchange_id=$1 AND removed_at IS NULL ORDER BY product_id',
        [id],
      )
    ).rows;

  // ---- 3. Choose the new goods (FR-17): kept aside on the shelf from this moment. Choosing
  // again frees what was kept before.
  app.post('/api/exchanges/:id/items', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({
        items: z
          .array(z.object({ id: sku, quantity: z.number().int().min(1).max(999) }).strict())
          .min(1)
          .max(50),
      })
      .strict()
      .parse(req.body);
    if (new Set(b.items.map(i => i.id)).size !== b.items.length)
      throw new ApiError(400, 'สินค้าซ้ำในรายการสินค้าใหม่');
    res.json(
      await mutate(req, async c => {
        const x = await locked(c, id);
        if (x.status !== 'approved')
          throw new ApiError(
            409,
            x.status === 'pending'
              ? 'ผู้จัดการยังไม่ได้อนุมัติคำขอนี้ จึงยังเลือกสินค้าใหม่ไม่ได้'
              : 'รายการเปลี่ยนนี้ปิดไปแล้ว',
          );
        await noOpenQr(c, id);
        await release(c, id);
        await c.query(
          'UPDATE exchange_new_items SET removed_at=now() WHERE exchange_id=$1 AND removed_at IS NULL',
          [id],
        );
        let total = 0;
        for (const i of [...b.items].sort((p, q) => p.id.localeCompare(q.id))) {
          const p = (
            await c.query('SELECT * FROM products WHERE id=$1 AND deleted_at IS NULL FOR SHARE', [i.id])
          ).rows[0];
          if (!p) throw new ApiError(404, `ไม่พบสินค้า ${i.id}`);
          if (p.price == null || !p.price_confirmed)
            throw new ApiError(409, 'สินค้านี้รอผู้จัดการยืนยันราคา');
          const shelf = await lockShelf(c, i.id);
          const free = shelf.quantity - shelf.held;
          if (free < i.quantity)
            throw new ApiError(
              409,
              `${label(p)} บนเชลฟ์มีไม่พอ: ต้องการ ${i.quantity} ชิ้น กันได้ ${Math.max(0, free)} ชิ้น` +
                (shelf.held ? ` (กันไว้ให้รายการเปลี่ยนอื่น ${shelf.held} ชิ้น)` : ''),
            );
          const amount = p.price * i.quantity;
          const item = (
            await c.query(
              'INSERT INTO exchange_new_items(exchange_id,product_id,quantity,unit_price,unit_cost,line_amount) VALUES($1,$2,$3,$4,$5,$6) RETURNING id',
              [id, i.id, i.quantity, p.price, p.unit_cost ?? null, amount],
            )
          ).rows[0].id;
          await c.query('INSERT INTO stock_reservations(new_item_id,product_id,quantity) VALUES($1,$2,$3)', [
            item,
            i.id,
            i.quantity,
          ]);
          total += amount;
        }
        if (!Number.isSafeInteger(total) || total > 1000000000)
          throw new ApiError(400, 'ยอดสินค้าใหม่สูงเกินที่ระบบรับได้');
        const back = await revalue(c, x);
        await c.query(
          'UPDATE exchanges SET return_value_total=$2,new_value_total=$3,difference=$4 WHERE id=$1',
          [id, back.total, total, total - back.total],
        );
        await audit(c, req.user.id, 'exchange.goods_chosen', doc('EX', x.number), {
          items: b.items,
          new_value: total,
          difference: total - back.total,
        });
        return view(c, id);
      }),
    );
  });

  // ---- Cancel, before it is finished (FR-17): what was kept aside is free again.
  app.post('/api/exchanges/:id/cancel', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z.object({ reason: note }).strict().parse(req.body);
    res.json(
      await mutate(req, async c => {
        const x = await locked(c, id);
        if (!OPEN.includes(x.status)) throw new ApiError(409, 'รายการเปลี่ยนนี้ปิดไปแล้ว ยกเลิกไม่ได้');
        await noOpenQr(c, id);
        await release(c, id);
        await c.query(
          "UPDATE exchanges SET status='cancelled',cancelled_by=$2,cancelled_at=now(),cancel_reason=$3 WHERE id=$1",
          [id, req.user.id, b.reason],
        );
        await audit(c, req.user.id, 'exchange.cancelled', doc('EX', x.number), {
          reason: b.reason,
          was: x.status,
        });
        return view(c, id);
      }),
    );
  });

  // ---- 4. Finish (FR-18, FR-19, FR-20). `expected` is the difference the cashier (or the
  // customer's QR) was shown: when the figures have moved since, nothing is done.
  // Money: `cash` {received} or `paymentId` (a confirmed transfer) when the customer pays;
  // `refund` {method, paid_from, evidence_id} when the shop gives back; neither when they are level.
  async function finish(
    c,
    id,
    { actor, expected, cash = null, paymentId = null, refund = null, req = null },
  ) {
    const x = await locked(c, id);
    if (x.status !== 'approved')
      throw new ApiError(
        409,
        x.status === 'completed'
          ? 'รายการเปลี่ยนนี้บันทึกเสร็จไปแล้ว'
          : 'รายการเปลี่ยนนี้ยังไม่ได้อนุมัติ หรือปิดไปแล้ว',
      );
    const ref = doc('EX', x.number);
    const goods = await goodsOf(c, id);
    if (!goods.length) throw new ApiError(409, 'ยังไม่ได้เลือกสินค้าใหม่');
    const back = await revalue(c, x);
    const fresh = goods.reduce((a, g) => a + g.line_amount, 0);
    const difference = fresh - back.total;
    if (difference !== expected)
      throw new ApiError(409, 'ยอดส่วนต่างเปลี่ยนไปจากที่แสดง กรุณาตรวจยอดใหม่อีกครั้ง');
    const day = await bookingDay(c);
    let method = null,
      received = null,
      payment = null,
      refundId = null;
    if (difference > 0) {
      if (refund || (cash === null) === (paymentId === null))
        throw new ApiError(
          400,
          'ลูกค้าต้องจ่ายส่วนต่าง: ระบุว่ารับเงินสด หรือใช้เงินโอนที่ตรวจยืนยันแล้ว',
        );
      if (cash) {
        if (cash.received < difference) throw new ApiError(400, 'เงินที่รับน้อยกว่าส่วนต่าง');
        // Cash for an exchange is money received at the till: it is in the drawer from now.
        payment = randomUUID();
        await c.query('INSERT INTO payment_attempts(id,actor,method,note) VALUES($1,$2,$3,$4)', [
          payment,
          actor,
          'เงินสด',
          `ส่วนต่างเปลี่ยนสินค้า ${ref}`,
        ]);
        await c.query(
          "INSERT INTO payment_records(id,attempt_id,amount,method,actor,source,business_date) VALUES($1,$1,$2,'เงินสด',$3,'received',$4)",
          [payment, difference, actor, day],
        );
        method = 'เงินสด';
        received = cash.received;
      } else {
        const p = (await c.query('SELECT * FROM payment_records WHERE id=$1 FOR UPDATE', [paymentId]))
          .rows[0];
        if (!p || !['gateway', 'transfer'].includes(p.source))
          throw new ApiError(404, 'ไม่พบเงินโอนที่ตรวจยืนยันแล้ว');
        const available = Number(
          (
            await c.query(
              "SELECT coalesce(sum(amount),0) AS v FROM payment_allocations WHERE payment_id=$1 AND account='unallocated'",
              [paymentId],
            )
          ).rows[0].v,
        );
        if (available < difference)
          throw new ApiError(
            409,
            `เงินรับก้อนนี้เหลือ ${baht(available)} บาท ไม่พอกับส่วนต่าง ${baht(difference)} บาท`,
          );
        payment = paymentId;
        method = 'พร้อมเพย์';
        received = difference;
      }
      await c.query(
        "INSERT INTO payment_allocations(payment_id,account,amount) VALUES($1,'unallocated',$2)",
        [payment, -difference],
      );
      await c.query(
        "INSERT INTO payment_allocations(payment_id,account,amount,exchange_id) VALUES($1,'exchange',$2,$3)",
        [payment, difference, id],
      );
    } else if (difference < 0) {
      if (cash || paymentId || !refund || !req)
        throw new ApiError(400, 'ร้านต้องคืนส่วนต่าง: ระบุว่าคืนจากลิ้นชัก หรือผู้จัดการจ่ายแทน');
      // FR-19: from the drawer the drawer's cash goes down; paid by the manager it does not.
      await drawer.insertRefund(
        c,
        req,
        {
          amount: -difference,
          method: refund.method,
          paid_from: refund.paid_from,
          evidence_id: refund.evidence_id,
        },
        { reason: `คืนส่วนต่างเปลี่ยนสินค้า ${ref}`, exchangeId: id },
      );
      refundId = (
        await c.query('SELECT id FROM refunds WHERE exchange_id=$1 ORDER BY number DESC LIMIT 1', [id])
      ).rows[0].id;
      method = refund.method;
    } else if (cash || paymentId || refund) {
      throw new ApiError(400, 'ยอดเท่ากัน ไม่มีส่วนต่างให้รับหรือคืน');
    }
    // FR-20: the goods, together. Every shelf row is locked in one order before any changes.
    const ids = [...new Set([...back.items.map(i => i.product_id), ...goods.map(g => g.product_id)])].sort();
    for (const p of ids) await lockShelf(c, p);
    await c.query(
      `UPDATE stock_reservations SET status='CONSUMED',released_at=now() WHERE status='HELD'
      AND new_item_id IN (SELECT id FROM exchange_new_items WHERE exchange_id=$1 AND removed_at IS NULL)`,
      [id],
    );
    for (const i of back.items) {
      await c.query("UPDATE stock SET quantity=quantity+$2 WHERE product_id=$1 AND location='shelf'", [
        i.product_id,
        i.quantity,
      ]);
      await move(c, actor, i.product_id, 'เปลี่ยน-รับคืน', i.quantity, ref);
      await c.query('UPDATE holdings SET quantity=quantity-$2,net=net-$3 WHERE id=$1', [
        i.holding_id,
        i.quantity,
        i.return_value,
      ]);
    }
    for (const g of goods) {
      const left = (
        await c.query("SELECT quantity FROM stock WHERE product_id=$1 AND location='shelf'", [g.product_id])
      ).rows[0].quantity;
      if (left < g.quantity) throw new ApiError(409, `${g.product_id} บนเชลฟ์มีไม่พอ`);
      await c.query("UPDATE stock SET quantity=quantity-$2 WHERE product_id=$1 AND location='shelf'", [
        g.product_id,
        g.quantity,
      ]);
      await move(c, actor, g.product_id, 'เปลี่ยน-จ่ายออก', g.quantity, ref);
      // What the customer holds now, at what it was exchanged for: the right of a later exchange.
      await c.query(
        'INSERT INTO holdings(exchange_id,product_id,unit_price,original_quantity,quantity,net) VALUES($1,$2,$3,$4,$4,$5)',
        [id, g.product_id, g.unit_price, g.quantity, g.line_amount],
      );
    }
    await c.query(
      `UPDATE exchanges SET status='completed',completed_by=$2,completed_at=now(),business_date=$3,return_value_total=$4,new_value_total=$5,
      difference=$6,difference_method=$7,received=$8,payment_record_id=$9,refund_id=$10 WHERE id=$1`,
      [id, actor, day, back.total, fresh, difference, method, received, payment, refundId],
    );
    await audit(
      c,
      actor,
      'exchange.completed',
      ref,
      {
        back: back.items.map(i => ({ id: i.product_id, quantity: i.quantity, value: i.return_value })),
        goods: goods.map(g => ({ id: g.product_id, quantity: g.quantity, amount: g.line_amount })),
        difference,
        method,
        paid_from: refund?.paid_from ?? null,
      },
      !req,
    );
    return view(c, id);
  }
  app.post('/api/exchanges/:id/complete', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({
        difference: z.number().int().min(-1000000000).max(1000000000),
        cash: z
          .object({ received: z.number().int().min(1).max(1000000000) })
          .strict()
          .optional(),
        payment_record_id: z.uuid().optional(),
        refund: z
          .object({
            method: z.enum(['เงินสด', 'พร้อมเพย์']),
            paid_from: z.enum(['drawer', 'manager']),
            evidence_id: z.uuid().nullable().optional(),
          })
          .strict()
          .optional(),
      })
      .strict()
      .parse(req.body);
    // A refund the manager pays from their own pocket is owed back by the shop: only the manager
    // says so.
    if (b.refund?.paid_from === 'manager') {
      req.requiresManager = true;
      if (req.user.role !== 'manager')
        throw new ApiError(403, 'การคืนเงินแบบผู้จัดการจ่ายแทน ให้ผู้จัดการเป็นผู้บันทึก');
    }
    res.json(
      await mutate(req, async c => {
        // Locked first: a transfer being started for this exchange is then seen, not missed.
        await locked(c, id);
        await noOpenQr(c, id);
        return finish(c, id, {
          actor: req.user.id,
          expected: b.difference,
          cash: b.cash ?? null,
          paymentId: b.payment_record_id ?? null,
          refund: b.refund ?? null,
          req,
        });
      }),
    );
  });

  // ---- For transfers (transfers.mjs): what a transfer for an exchange is asked for, and finishing
  // the exchange the moment its money is confirmed.
  exchange.quote = async (c, id) => {
    const x = await locked(c, id);
    if (x.status !== 'approved') throw new ApiError(409, 'รายการเปลี่ยนนี้ยังไม่ได้อนุมัติ หรือปิดไปแล้ว');
    const goods = await goodsOf(c, id);
    if (!goods.length) throw new ApiError(409, 'ยังไม่ได้เลือกสินค้าใหม่');
    const back = await revalue(c, x);
    return {
      document: doc('EX', x.number),
      difference: goods.reduce((a, g) => a + g.line_amount, 0) - back.total,
    };
  };
  exchange.complete = (c, { id, actor, paymentId, amount }) =>
    finish(c, id, { actor, expected: amount, paymentId });
}
