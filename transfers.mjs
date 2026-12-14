// Money by transfer through the shop's own QR, checked by a person (SRS T02 v1.0 F-08; BR-13,
// BR-14). The scope decision of 5–6 Dec 2026 replaced the payment gateway: no gateway or bank is
// asked, and nothing here says a slip is genuine. What the system does is keep the evidence, keep
// what the person read from it and their result, refuse a file that already confirmed other money,
// and write the money, the bill and its stock once.
//
// A transfer is a record of its own, with its own status (FR-08.06): AWAITING_SLIP when the QR is
// shown, TO_REVIEW once a slip is attached, NEEDS_FIX when the check failed, CONFIRMED when a
// person confirmed it, CANCELLED when given up before that. A QR shown or a slip attached is not
// money (FR-08.07). Once confirmed it stays confirmed: a repeated or late request changes nothing
// (FR-08.08, FR-08.09). If the bill cannot be made the money stays recorded and is followed up
// (FR-04.09). Confirmed in a later round than the one it was started in, it is an adjustment of
// that round for the manager to approve (FR-06.07, FR-08.13).
//
// Routes:
//   GET  /api/store-qr                       (the QR in use, for everyone signed in)
//   GET  /api/store-qr/image                 (its picture)
//   GET  /api/store-qr/history               (manager)
//   POST /api/store-qr                       (manager: put a new QR in use)
//   GET  /api/transfers
//   GET  /api/transfers/:id
//   POST /api/transfers
//   POST /api/transfers/:id/slips
//   POST /api/transfers/:id/review
//   POST /api/transfers/:id/cancel
//   GET  /api/close-adjustments
//   POST /api/close-adjustments/:id/approve  (manager)
import { randomUUID } from 'node:crypto';
import { z } from 'zod';

export const OPEN = ['AWAITING_SLIP', 'TO_REVIEW', 'NEEDS_FIX'];
const lineSchema = z.record(z.string().min(1).max(40), z.number().int().min(1).max(9999));
const reason = z.string().trim().min(1).max(300);
const IMAGES = ['image/jpeg', 'image/png'];
/** A slip's reference number as compared: spaces, dashes and letter case say nothing. */
const plainRef = text => text.replace(/[\s-]/g, '').toUpperCase();
// Another entry held the goods for too long (lock timeout, deadlock, statement timeout). It passes by
// itself, so the confirmation is undone whole and pressed again, not kept as money with no bill.
const BUSY = ['55P03', '40P01', '57014'];

// ---- The shop's PromptPay QR (EMVCo merchant QR): fields of a 2-digit id, a 2-digit length and a
// value, the last one (63) a checksum of everything before it.
const crc = text => {
  let r = 0xffff;
  for (const byte of Buffer.from(text, 'utf8')) {
    r ^= byte << 8;
    for (let i = 0; i < 8; i++) r = (r & 0x8000 ? (r << 1) ^ 0x1021 : r << 1) & 0xffff;
  }
  return r.toString(16).toUpperCase().padStart(4, '0');
};
function fields(text) {
  const out = [];
  for (let i = 0; i < text.length; ) {
    const head = /^(\d\d)(\d\d)$/.exec(text.slice(i, i + 4));
    const value = head && text.slice(i + 4, i + 4 + Number(head[2]));
    if (!head || value.length !== Number(head[2])) return null;
    out.push([head[1], value]);
    i += 4 + value.length;
  }
  return out;
}
const join = list => list.map(([id, v]) => id + String(v.length).padStart(2, '0') + v).join('');
// PromptPay by phone, citizen/tax id or e-wallet (29), and a shop's bill-payment QR (30).
const PROMPTPAY = { 29: '0016A000000677010111', 30: '0016A000000677010112' };
// What is wrong with a QR as the shop's own, or null when an amount can be put in it.
export function storeQrProblem(payload) {
  const list = fields(payload);
  const get = id => list.find(([x]) => x === id)?.[1];
  if (!list || get('00') !== '01' || !Object.entries(PROMPTPAY).some(([id, aid]) => get(id)?.startsWith(aid)))
    return 'รูปนี้ไม่ใช่ QR พร้อมเพย์ ใช้รูป QR รับเงินของร้านจากแอปธนาคาร';
  if (list.at(-1)[0] !== '63' || crc(payload.slice(0, -4)) !== list.at(-1)[1].toUpperCase())
    return 'อ่าน QR ได้ไม่ครบ ลองใช้รูปที่ชัดกว่านี้';
  if (get('53') !== '764') return 'QR นี้ไม่ได้รับเงินเป็นบาท';
  if (get('54') !== undefined) return 'QR นี้กำหนดยอดไว้แล้ว ใช้ QR รับเงินแบบไม่ระบุยอด';
  return null;
}
// The same QR with the amount (satang) in it: the customer's bank app fills the amount in.
export function amountQr(payload, amount) {
  const list = fields(payload).filter(([id]) => !['01', '54', '63'].includes(id));
  list.push(['01', '12'], ['54', (amount / 100).toFixed(2)]);
  list.sort(([a], [b]) => a.localeCompare(b));
  const text = `${join(list)}6304`;
  return text + crc(text);
}

export function mountTransfers({
  app,
  pool,
  manager,
  mutate,
  ApiError,
  saleSQL,
  insertSale,
  bookingDay,
  clock,
  broadcast,
  exchange,
}) {
  const now = () => clock.now();
  const SELECT = `SELECT t.id,t.reference,t.amount,t.status,t.intent,t.exchange_id,t.business_date::text AS business_date,
    t.created_at,u.name AS created_by,t.created_by AS created_by_id,t.confirmed_at,cu.name AS confirmed_by,
    t.cancelled_at,t.cancel_reason,t.payment_record_id,t.sale_id,t.sale_error,t.store_qr_id,
    q.receiver_name,q.account_text,q.payload,
    (SELECT 'FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0') FROM sales s WHERE s.id=t.sale_id) AS sale,
    (SELECT 'EX-'||lpad(e.number::text,5,'0') FROM exchanges e WHERE e.id=t.exchange_id) AS exchange,
    (SELECT e.status FROM exchanges e WHERE e.id=t.exchange_id) AS exchange_status,
    coalesce((SELECT sum(a.amount) FROM payment_allocations a WHERE a.payment_id=t.payment_record_id AND a.account='unallocated'),0)::integer AS available
    FROM transfer_payments t JOIN users u ON u.id=t.created_by LEFT JOIN users cu ON cu.id=t.confirmed_by
    JOIN store_qrs q ON q.id=t.store_qr_id`;
  // What somebody still has to do (FR-08.11): attach a slip, check it, attach a better one, or
  // decide on money that came with no bill.
  // `qr` is what the customer scans: the shop's QR with this transfer's amount in it, or null when
  // the shop's QR was set before its text was read (the picture is shown then).
  const shape = ({ payload, ...t }) => ({
    ...t,
    qr: payload && t.status !== 'CANCELLED' ? amountQr(payload, t.amount) : null,
    follow:
      t.status === 'AWAITING_SLIP'
        ? 'slip'
        : t.status === 'TO_REVIEW'
          ? 'review'
          : t.status === 'NEEDS_FIX'
            ? 'fix'
            : t.status === 'CONFIRMED' && t.available > 0
              ? 'money'
              : null,
  });
  const slipsOf = async (c, id) =>
    (
      await c.query(
        `SELECT x.id,x.evidence_id,x.amount,x.transferred_at,x.reference_no,x.uploaded_at,u.name AS uploaded_by,x.uploaded_by AS uploaded_by_id,
        x.result,x.checks,x.checked_at,cu.name AS checked_by,x.reason
        FROM transfer_slips x JOIN users u ON u.id=x.uploaded_by LEFT JOIN users cu ON cu.id=x.checked_by
        WHERE x.transfer_id=$1 ORDER BY x.number`,
        [id],
      )
    ).rows;
  const view = async (c, id) => {
    const t = (await c.query(`${SELECT} WHERE t.id=$1`, [id])).rows[0];
    if (!t) throw new ApiError(404, 'ไม่พบรายการโอน');
    const receipt = t.sale_id ? (await c.query(`${saleSQL} WHERE s.id=$1`, [t.sale_id])).rows[0] : null;
    const adjustment = (
      await c.query(
        "SELECT id,business_date::text AS business_date,status FROM close_adjustments WHERE source_type='transfer' AND source_id=$1",
        [id],
      )
    ).rows[0];
    return { ...shape(t), receipt, slips: await slipsOf(c, id), adjustment: adjustment ?? null };
  };
  const audit = (c, actor, action, reference, details = {}) =>
    c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      actor,
      action,
      reference,
      JSON.stringify(details),
    ]);
  const lock = async (c, id) => {
    const t = (
      await c.query('SELECT *,business_date::text AS started FROM transfer_payments WHERE id=$1 FOR UPDATE', [id])
    ).rows[0];
    if (!t) throw new ApiError(404, 'ไม่พบรายการโอน');
    return t;
  };
  // A picture the person may use: their own upload (or any, for the manager), and an image, not a
  // PDF (NFR-21: slips and the QR are JPEG or PNG only).
  async function picture(c, req, id, what) {
    const e = (await c.query('SELECT id,sha256,mime,uploaded_by FROM evidence_files WHERE id=$1', [id])).rows[0];
    if (!e || (e.uploaded_by !== req.user.id && req.user.role !== 'manager'))
      throw new ApiError(404, 'ไม่พบไฟล์หลักฐาน');
    if (!IMAGES.includes(e.mime)) throw new ApiError(400, `${what}ต้องเป็นรูป JPEG หรือ PNG`);
    return e;
  }

  // ---- FR-08.01, FR-08.17: the shop's QR.
  const activeQr = async c =>
    (
      await c.query(
        `SELECT q.id,q.number,q.image_id,q.receiver_name,q.account_text,q.payload IS NOT NULL AS with_amount,q.created_at,u.name AS created_by
        FROM store_qrs q JOIN users u ON u.id=q.created_by WHERE q.active`,
      )
    ).rows[0] ?? null;
  app.get('/api/store-qr', async (req, res) => res.json({ active: await activeQr(pool) }));
  // Everyone at the till shows this picture to customers, so it is not limited to its uploader.
  // A transfer shows the QR it was started with (?id=), even if the manager has set a new one
  // since: the customer pays the account named on that transfer.
  app.get('/api/store-qr/image', async (req, res) => {
    const q = z.object({ id: z.uuid().optional() }).strict().parse(req.query);
    const row = (
      await pool.query(
        'SELECT f.mime,f.bytes,f.erased_at FROM store_qrs q JOIN evidence_files f ON f.id=q.image_id WHERE ($1::uuid IS NULL AND q.active) OR q.id=$1',
        [q.id ?? null],
      )
    ).rows[0];
    if (!row) throw new ApiError(404, 'ร้านยังไม่ได้ตั้งค่า QR');
    if (row.erased_at) throw new ApiError(410, 'รูปนี้ลบแล้วตามระยะเวลาเก็บข้อมูลของร้าน');
    res.set('Cache-Control', 'private, no-store').type(row.mime).send(row.bytes);
  });
  app.get('/api/store-qr/history', manager, async (req, res) =>
    res.json({
      rows: (
        await pool.query(
          `SELECT q.id,q.number,q.image_id,q.receiver_name,q.account_text,q.payload IS NOT NULL AS with_amount,q.active,q.created_at,u.name AS created_by,
          q.retired_at,r.name AS retired_by FROM store_qrs q JOIN users u ON u.id=q.created_by LEFT JOIN users r ON r.id=q.retired_by
          ORDER BY q.number DESC LIMIT 50`,
        )
      ).rows,
    }),
  );
  app.post('/api/store-qr', manager, async (req, res) => {
    const b = z
      .object({
        image_id: z.uuid(),
        receiver_name: z.string().trim().min(1).max(120),
        account_text: z.string().trim().max(120).default(''),
        payload: z.string().trim().min(20).max(512),
      })
      .strict()
      .parse(req.body);
    const problem = storeQrProblem(b.payload);
    if (problem) throw new ApiError(400, problem);
    res.status(201).json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('store-qr',0))");
        await picture(c, req, b.image_id, 'รูป QR ');
        const old = await activeQr(c);
        if (old)
          await c.query('UPDATE store_qrs SET active=false,retired_by=$2,retired_at=$3 WHERE id=$1', [
            old.id,
            req.user.id,
            now(),
          ]);
        const id = randomUUID();
        await c.query(
          'INSERT INTO store_qrs(id,image_id,receiver_name,account_text,payload,created_by,created_at) VALUES($1,$2,$3,$4,$5,$6,$7)',
          [id, b.image_id, b.receiver_name, b.account_text, b.payload, req.user.id, now()],
        );
        await audit(c, req.user.id, 'store_qr.set', id, {
          receiver_name: b.receiver_name,
          ...(old ? { replaced: old.id } : {}),
        });
        return { active: await activeQr(c) };
      }),
    );
  });

  // ---- The money is confirmed. Called with the transfer locked and not yet confirmed. The bill
  // (or the exchange) is made here; if it cannot be, the money stays recorded and is followed up.
  async function settle(c, t, actor) {
    const record = randomUUID();
    const day = await bookingDay(c);
    await c.query('INSERT INTO payment_attempts(id,actor,method,note,created_at) VALUES($1,$2,$3,$4,$5)', [
      record,
      t.created_by,
      'พร้อมเพย์',
      `โอนผ่าน QR ของร้าน ${t.reference}`,
      now(),
    ]);
    await c.query(
      "INSERT INTO payment_records(id,attempt_id,amount,method,actor,source,business_date,created_at) VALUES($1,$1,$2,'พร้อมเพย์',$3,'transfer',$4,$5)",
      [record, t.amount, t.created_by, day, now()],
    );
    await c.query(
      "UPDATE transfer_payments SET status='CONFIRMED',confirmed_by=$2,confirmed_at=$3,payment_record_id=$4 WHERE id=$1",
      [t.id, actor, now(), record],
    );
    // Confirmed in a later round than the one the transfer was started in: the earlier round is
    // not rewritten; an adjustment refers to it for the manager to approve (FR-06.07).
    if (t.started < day)
      await c.query(
        "INSERT INTO close_adjustments(id,business_date,source_type,source_id,amount,method,created_by,created_at) VALUES($1,$2,'transfer',$3,$4,'พร้อมเพย์',$5,$6)",
        [randomUUID(), t.started, t.id, t.amount, actor, now()],
      );
    if (t.exchange_id) {
      await c.query('SAVEPOINT bill');
      try {
        await exchange.complete(c, { id: t.exchange_id, actor: t.created_by, paymentId: record, amount: t.amount });
        await c.query('RELEASE SAVEPOINT bill');
      } catch (e) {
        if (BUSY.includes(e.code)) throw e;
        await c.query('ROLLBACK TO SAVEPOINT bill');
        await c.query('UPDATE transfer_payments SET sale_error=$2 WHERE id=$1', [
          t.id,
          e instanceof ApiError ? `ยังไม่ได้บันทึกการเปลี่ยนสินค้า: ${e.message}` : 'บันทึกการเปลี่ยนสินค้าไม่สำเร็จ',
        ]);
        await audit(c, actor, 'transfer.confirmed_no_sale', t.reference, { amount: t.amount });
      }
      return;
    }
    // FR-04.07: the bill and the shelf stock, together or not at all.
    await c.query('SAVEPOINT bill');
    try {
      const seller = (await c.query('SELECT name FROM users WHERE id=$1', [t.created_by])).rows[0];
      const lines = [];
      for (const i of t.intent.lines) {
        const p = (await c.query('SELECT * FROM products WHERE id=$1 AND deleted_at IS NULL FOR SHARE', [i.id]))
          .rows[0];
        if (!p) throw new ApiError(404, `ไม่พบสินค้า ${i.id}`);
        if (p.price !== i.price) throw new ApiError(409, `ราคา ${i.id} เปลี่ยนหลังแสดง QR`);
        lines.push({ ...p, qty: i.qty, location: 'shelf' });
      }
      const sale = await insertSale(c, {
        actor: t.created_by,
        actorName: seller.name,
        location: 'shelf',
        method: 'พร้อมเพย์',
        lines,
        received: t.amount,
        paymentId: record,
        paymentManager: true,
        businessDate: day,
      });
      await c.query('RELEASE SAVEPOINT bill');
      await c.query('UPDATE transfer_payments SET sale_id=$2 WHERE id=$1', [t.id, sale.uuid]);
    } catch (e) {
      if (BUSY.includes(e.code)) throw e;
      await c.query('ROLLBACK TO SAVEPOINT bill');
      await c.query('UPDATE transfer_payments SET sale_error=$2 WHERE id=$1', [
        t.id,
        e instanceof ApiError ? e.message : 'บันทึกบิลไม่สำเร็จ',
      ]);
      await audit(c, actor, 'transfer.confirmed_no_sale', t.reference, { amount: t.amount });
    }
  }

  app.get('/api/transfers', async (req, res) => {
    const q = z
      .object({ follow: z.enum(['1', '0']).default('0') })
      .strict()
      .parse(req.query);
    // What is left to do is chosen before the limit, so an old one still waiting is not cut off.
    const rows = (
      await pool.query(
        `${SELECT} WHERE $1='0' OR t.status=ANY($2) OR (t.status='CONFIRMED' AND coalesce((SELECT sum(a.amount)
        FROM payment_allocations a WHERE a.payment_id=t.payment_record_id AND a.account='unallocated'),0)>0)
        ORDER BY t.number DESC LIMIT 200`,
        [q.follow, OPEN],
      )
    ).rows.map(shape);
    res.json({ rows });
  });
  // The slip's picture, for whoever checks it: the person checking is often not the one who
  // attached it, so it is not limited to its uploader like other evidence (FR-08.05).
  app.get('/api/transfers/:id/slips/:slip/image', async (req, res) => {
    const row = (
      await pool.query(
        'SELECT f.mime,f.bytes,f.erased_at FROM transfer_slips x JOIN evidence_files f ON f.id=x.evidence_id WHERE x.id=$1 AND x.transfer_id=$2',
        [z.uuid().parse(req.params.slip), z.uuid().parse(req.params.id)],
      )
    ).rows[0];
    if (!row) throw new ApiError(404, 'ไม่พบรูปสลิป');
    if (row.erased_at) throw new ApiError(410, 'รูปนี้ลบแล้วตามระยะเวลาเก็บข้อมูลของร้าน');
    res.set('Cache-Control', 'private, no-store').type(row.mime).send(row.bytes);
  });
  app.get('/api/transfers/:id', async (req, res) => res.json(await view(pool, z.uuid().parse(req.params.id))));

  // ---- FR-08.02: a transfer asked for exactly what the cart comes to, or exactly the difference a
  // customer pays in an exchange. The QR is the shop's own and does not run out.
  app.post('/api/transfers', async (req, res) => {
    const b = z
      .object({
        cart: lineSchema.optional(),
        expectedPrices: z.record(z.string(), z.number().int().positive()).optional(),
        exchange_id: z.uuid().optional(),
        difference: z.number().int().positive().optional(),
      })
      .strict()
      .parse(req.body);
    if (!b.cart === !b.exchange_id || !b.exchange_id !== (b.difference === undefined))
      throw new ApiError(400, 'ระบุสินค้าในบิล หรือรายการเปลี่ยนสินค้ากับยอดส่วนต่าง อย่างใดอย่างหนึ่ง');
    const entries = Object.entries(b.cart ?? {}).sort(([x], [y]) => x.localeCompare(y));
    if (b.cart && (!entries.length || entries.length > 100)) throw new ApiError(400, 'เลือกสินค้า 1–100 รายการ');
    const made = await mutate(req, async c => {
      // FR-08.12: one open transfer at a time for each cashier. An earlier one is settled first, so
      // that one customer is not asked to pay twice.
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('transfer:'||$1,0))", [req.user.id]);
      const open = (
        await c.query('SELECT reference FROM transfer_payments WHERE created_by=$1 AND status=ANY($2) LIMIT 1', [
          req.user.id,
          OPEN,
        ])
      ).rows[0];
      if (open)
        throw new ApiError(
          409,
          `มีรายการโอน ${open.reference} ที่ยังไม่เสร็จ ตรวจสลิปหรือยกเลิกรายการนั้นก่อนเริ่มรายการใหม่`,
        );
      const lines = [];
      let amount = 0;
      for (const [id, qty] of entries) {
        const p = (
          await c.query(
            "SELECT p.id,p.name,p.color,p.size,p.price,p.price_confirmed,(SELECT quantity FROM stock WHERE product_id=p.id AND location='shelf') AS shelf,(SELECT coalesce(sum(v.quantity),0)::integer FROM stock_reservations v WHERE v.product_id=p.id AND v.location='shelf' AND v.status='HELD') AS held FROM products p WHERE p.id=$1 AND p.deleted_at IS NULL",
            [id],
          )
        ).rows[0];
        if (!p) throw new ApiError(404, 'ไม่พบสินค้า');
        if (p.price == null || !p.price_confirmed) throw new ApiError(409, 'สินค้านี้รอผู้จัดการยืนยันราคา');
        if (b.expectedPrices && b.expectedPrices[id] !== p.price)
          throw new ApiError(409, 'ราคาสินค้าเปลี่ยน กรุณาตรวจยอดใหม่อีกครั้ง');
        if (p.shelf < qty) throw new ApiError(409, `${id} ที่เชลฟ์มีสินค้าไม่พอ`);
        // Pieces kept aside for an exchange cannot be sold: no money is asked for them (FR-17).
        if (p.shelf - p.held < qty)
          throw new ApiError(409, `${id} ที่เชลฟ์มีสินค้าไม่พอ: กันไว้สำหรับการเปลี่ยนสินค้า ${p.held} ชิ้น`);
        lines.push({ id, name: p.name, color: p.color, size: p.size, price: p.price, qty });
        amount += p.price * qty;
      }
      let intent = { lines };
      if (b.exchange_id) {
        const q = await exchange.quote(c, b.exchange_id);
        if (q.difference <= 0) throw new ApiError(409, 'การเปลี่ยนนี้ไม่มีส่วนต่างที่ลูกค้าต้องจ่าย');
        if (q.difference !== b.difference)
          throw new ApiError(409, 'ยอดส่วนต่างเปลี่ยนไปจากที่แสดง กรุณาตรวจยอดใหม่อีกครั้ง');
        const other = (
          await c.query('SELECT reference FROM transfer_payments WHERE exchange_id=$1 AND status=ANY($2) LIMIT 1', [
            b.exchange_id,
            OPEN,
          ])
        ).rows[0];
        if (other)
          throw new ApiError(
            409,
            `มีรายการโอน ${other.reference} ของการเปลี่ยนนี้ที่ยังไม่เสร็จ ตรวจสลิปหรือยกเลิกรายการนั้นก่อน`,
          );
        amount = q.difference;
        intent = { exchange: b.exchange_id, document: q.document, difference: q.difference };
      }
      const qr = await activeQr(c);
      if (!qr)
        throw new ApiError(409, 'ร้านยังไม่ได้ตั้งค่า QR สำหรับรับโอน ให้ผู้จัดการตั้งค่าก่อน หรือรับเป็นเงินสด');
      if (!Number.isSafeInteger(amount) || amount > 1000000000) throw new ApiError(400, 'ยอดขายสูงเกินที่ระบบรับได้');
      const id = randomUUID();
      const at = now();
      const n = (
        await c.query(
          `INSERT INTO transfer_payments(id,reference,amount,store_qr_id,intent,exchange_id,business_date,created_by,created_at)
          VALUES($1,$9,$2,$3,$4,$5,$6,$7,$8) RETURNING number`,
          [id, amount, qr.id, JSON.stringify(intent), b.exchange_id ?? null, await bookingDay(c), req.user.id, at, `TRF-${id}`],
        )
      ).rows[0].number;
      const ref = `TRF${at.toISOString().slice(2, 10).replaceAll('-', '')}-${String(n).padStart(5, '0')}`;
      await c.query('UPDATE transfer_payments SET reference=$2 WHERE id=$1', [id, ref]);
      await audit(
        c,
        req.user.id,
        'transfer.requested',
        ref,
        b.exchange_id ? { amount, exchange: intent.document } : { amount, pieces: lines.reduce((a, l) => a + l.qty, 0) },
      );
      return { id };
    });
    res.status(201).json(await view(pool, made.id));
  });

  // The other transfer whose money this reference number has already confirmed, if any.
  const refUsed = async (c, ref, id) =>
    plainRef(ref) === ''
      ? null
      : ((
          await c.query(
            `SELECT p.reference FROM transfer_slips x JOIN transfer_payments p ON p.id=x.transfer_id
            WHERE upper(regexp_replace(x.reference_no,'[[:space:]-]','','g'))=$1 AND x.result='PASS' AND x.transfer_id<>$2 LIMIT 1`,
            [plainRef(ref), id],
          )
        ).rows[0]?.reference ?? null);
  const refRefused = (ref, other) =>
    new ApiError(409, `เลขอ้างอิง ${ref} ใช้ยืนยันรายการ ${other} ไปแล้ว ตรวจว่าเป็นสลิปของครั้งนี้ หรือแก้เลขให้ตรงกับสลิป`);

  // ---- FR-08.03, FR-08.04: a slip attached to the transfer, with what the person read from it.
  // The earlier slips and their results stay (FR-08.09).
  app.post('/api/transfers/:id/slips', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({
        evidence_id: z.uuid(),
        amount: z.number().int().positive().max(1000000000),
        transferred_at: z.iso.datetime({ offset: true }),
        reference_no: z.string().trim().max(80).default(''),
      })
      .strict()
      .parse(req.body);
    res.status(201).json(
      await mutate(req, async c => {
        const t = await lock(c, id);
        if (!OPEN.includes(t.status))
          throw new ApiError(409, t.status === 'CONFIRMED' ? 'รายการนี้ยืนยันรับเงินแล้ว' : 'รายการนี้ยกเลิกแล้ว');
        const e = await picture(c, req, b.evidence_id, 'สลิป');
        if (new Date(b.transferred_at) > new Date(now().getTime() + 5 * 60000))
          throw new ApiError(400, 'วันเวลาโอนต้องไม่อยู่ในอนาคต');
        const taken = await refUsed(c, b.reference_no, id);
        if (taken) throw refRefused(b.reference_no, taken);
        // A slip not yet checked is set aside by the new one, and kept.
        await c.query("UPDATE transfer_slips SET result='REPLACED' WHERE transfer_id=$1 AND result='PENDING'", [id]);
        await c.query(
          `INSERT INTO transfer_slips(id,transfer_id,evidence_id,sha256,amount,transferred_at,reference_no,uploaded_by,uploaded_at)
          VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)`,
          [randomUUID(), id, e.id, e.sha256, b.amount, b.transferred_at, b.reference_no, req.user.id, now()],
        );
        await c.query("UPDATE transfer_payments SET status='TO_REVIEW' WHERE id=$1", [id]);
        await audit(c, req.user.id, 'transfer.slip_attached', t.reference, {
          amount: b.amount,
          reference_no: b.reference_no || undefined,
        });
        return view(c, id);
      }),
    );
  });

  // ---- FR-08.05, FR-08.08, FR-08.16, NFR-12: the check, by a person. Passing needs every point
  // checked, the slip's amount to be the amount asked, and a file that confirmed no other money.
  app.post('/api/transfers/:id/review', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({
        slip_id: z.uuid(),
        result: z.enum(['PASS', 'FAIL']),
        checks: z
          .object({ receiver: z.boolean(), amount: z.boolean(), time: z.boolean(), account: z.boolean() })
          .strict(),
        reason: z.string().trim().max(300).optional(),
      })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const t = await lock(c, id);
        // Confirmed already: asking again changes nothing and is answered as it stands (FR-08.08).
        if (t.status === 'CONFIRMED') return view(c, id);
        if (t.status === 'CANCELLED') throw new ApiError(409, 'รายการนี้ยกเลิกแล้ว');
        const slip = (
          await c.query('SELECT * FROM transfer_slips WHERE id=$1 AND transfer_id=$2 FOR UPDATE', [b.slip_id, id])
        ).rows[0];
        if (!slip) throw new ApiError(404, 'ไม่พบสลิปของรายการนี้');
        if (slip.result !== 'PENDING') throw new ApiError(409, 'สลิปนี้ตรวจไปแล้ว แนบสลิปใหม่ถ้าต้องตรวจอีกครั้ง');
        if (b.result === 'FAIL') {
          if (!b.reason) throw new ApiError(400, 'ระบุเหตุผลที่สลิปไม่ผ่าน');
          await c.query(
            "UPDATE transfer_slips SET result='FAIL',checks=$2,checked_by=$3,checked_at=$4,reason=$5 WHERE id=$1",
            [slip.id, JSON.stringify(b.checks), req.user.id, now(), b.reason],
          );
          await c.query("UPDATE transfer_payments SET status='NEEDS_FIX' WHERE id=$1", [id]);
          await audit(c, req.user.id, 'transfer.slip_failed', t.reference, { reason: b.reason });
          return view(c, id);
        }
        if (!Object.values(b.checks).every(Boolean))
          throw new ApiError(400, 'ตรวจให้ครบทุกข้อก่อนยืนยัน: ชื่อผู้รับ ยอดเงิน วันเวลา และยอดเข้าบัญชีร้าน');
        // Two confirmations of the same file at once are taken one after the other, so the second
        // finds the first and is refused in words rather than by the database.
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('slip:'||$1,0))", [slip.sha256]);
        if (plainRef(slip.reference_no))
          await c.query("SELECT pg_advisory_xact_lock(hashtextextended('slip-ref:'||$1,0))", [
            plainRef(slip.reference_no),
          ]);
        if (slip.amount !== t.amount)
          throw new ApiError(409, `ยอดในสลิป ${(slip.amount / 100).toFixed(2)} บาท ไม่ตรงยอดที่ต้องโอน ยืนยันไม่ได้`);
        const used = (
          await c.query(
            `SELECT p.reference FROM transfer_slips x JOIN transfer_payments p ON p.id=x.transfer_id
            WHERE x.sha256=$1 AND x.result='PASS' AND x.transfer_id<>$2 LIMIT 1`,
            [slip.sha256, id],
          )
        ).rows[0];
        if (used)
          throw new ApiError(409, `ไฟล์สลิปนี้ใช้ยืนยันรายการ ${used.reference} ไปแล้ว ยืนยันซ้ำไม่ได้`);
        const taken = await refUsed(c, slip.reference_no, id);
        if (taken) throw refRefused(slip.reference_no, taken);
        await c.query(
          "UPDATE transfer_slips SET result='PASS',checks=$2,checked_by=$3,checked_at=$4,reason=$5 WHERE id=$1",
          [slip.id, JSON.stringify(b.checks), req.user.id, now(), b.reason ?? null],
        );
        await settle(c, t, req.user.id);
        await audit(c, req.user.id, 'transfer.confirmed', t.reference, { amount: t.amount });
        return view(c, id);
      }),
    );
  });

  // ---- FR-08.12: giving up before the money is confirmed. A confirmed transfer is never undone
  // here: its money is used for a bill or given back as a refund that refers to it (FR-08.15).
  app.post('/api/transfers/:id/cancel', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z.object({ reason }).strict().parse(req.body);
    res.json(
      await mutate(req, async c => {
        const t = await lock(c, id);
        if (t.status === 'CANCELLED') return view(c, id);
        if (t.status === 'CONFIRMED')
          throw new ApiError(409, 'รายการนี้ยืนยันรับเงินแล้ว ยกเลิกไม่ได้ ให้ใช้เงินออกบิลหรือบันทึกคืนเงิน');
        if (t.created_by !== req.user.id && req.user.role !== 'manager')
          throw new ApiError(403, 'ยกเลิกได้เฉพาะผู้เริ่มรายการหรือผู้จัดการ');
        await c.query("UPDATE transfer_slips SET result='REPLACED' WHERE transfer_id=$1 AND result='PENDING'", [id]);
        await c.query(
          "UPDATE transfer_payments SET status='CANCELLED',cancelled_by=$2,cancelled_at=$3,cancel_reason=$4 WHERE id=$1",
          [id, req.user.id, now(), b.reason],
        );
        await audit(c, req.user.id, 'transfer.cancelled', t.reference, { amount: t.amount, reason: b.reason });
        return view(c, id);
      }),
    );
  });

  // ---- FR-06.07: adjustments of closed rounds, and the manager's approval.
  const adjustmentSQL = `SELECT a.id,'CA-'||lpad(a.number::text,5,'0') AS number,a.business_date::text AS business_date,a.source_type,a.source_id,
    a.amount,a.method,a.status,a.created_at,u.name AS created_by,a.decided_at,d.name AS decided_by,
    (SELECT t.reference FROM transfer_payments t WHERE t.id=a.source_id) AS reference
    FROM close_adjustments a JOIN users u ON u.id=a.created_by LEFT JOIN users d ON d.id=a.decided_by`;
  app.get('/api/close-adjustments', async (req, res) => {
    const q = z
      .object({ date: z.iso.date().optional(), pending: z.enum(['1', '0']).default('0') })
      .strict()
      .parse(req.query);
    res.json({
      rows: (
        await pool.query(
          `${adjustmentSQL} WHERE ($1::date IS NULL OR a.business_date=$1) AND ($2='0' OR a.status='PENDING')
          ORDER BY a.number DESC LIMIT 200`,
          [q.date ?? null, q.pending],
        )
      ).rows,
    });
  });
  app.post('/api/close-adjustments/:id/approve', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    res.json(
      await mutate(req, async c => {
        const a = (await c.query('SELECT * FROM close_adjustments WHERE id=$1 FOR UPDATE', [id])).rows[0];
        if (!a) throw new ApiError(404, 'ไม่พบรายการปรับปรุงรอบ');
        if (a.status === 'PENDING') {
          await c.query("UPDATE close_adjustments SET status='APPROVED',decided_by=$2,decided_at=$3 WHERE id=$1", [
            id,
            req.user.id,
            now(),
          ]);
          await audit(c, req.user.id, 'close_adjustment.approved', `CA-${String(a.number).padStart(5, '0')}`, {
            amount: a.amount,
            round: a.business_date,
          });
        }
        return (await c.query(`${adjustmentSQL} WHERE a.id=$1`, [id])).rows[0];
      }),
    );
  });
  return { activeQr };
}
