// Claims sent to a supplier (SE02 v.3 FR-23, FR-24, FR-25; ERD 8). Anyone in the shop asks for a
// claim starting from the damaged goods: each item names the receipt it came in on (the original
// purchase bill), or none for goods counted in before the system, and a photo of the damage may go
// with it; the manager approves it, giving the price of an item that came in without a receipt; the goods leave stock when somebody
// confirms they were really sent back; and what the supplier gives for them (an amount taken off
// a bill, or money returned) is recorded as it happens, until nothing is left and the claim closes.
//
// Routes:
//   GET  /api/claims
//   GET  /api/claims/source?product=
//   GET  /api/claims/:id
//   POST /api/claims
//   POST /api/claims/:id/approve
//   POST /api/claims/:id/reject
//   POST /api/claims/:id/ship
//   POST /api/claims/:id/settlements
//   POST /api/claims/settlements/:id/cancel
import { randomUUID } from 'node:crypto';
import { z } from 'zod';
import { receiptSQL } from './suppliers.mjs';

const text = max => z.string().trim().min(1).max(max);
const blank = max => z.string().trim().max(max).default('');
const sku = z.string().regex(/^[A-Za-z0-9_-]{1,40}$/);
const place = z.enum(['box', 'shelf']);
const PLACE = { box: 'กล่อง', shelf: 'เชลฟ์' };
const baht = v => (v / 100).toFixed(2);
const claimDoc = n => `CL-${String(n).padStart(5, '0')}`;
const settleDoc = n => `CS-${String(n).padStart(5, '0')}`;

export function mountClaims({ app, pool, manager, mutate, ApiError, bookingDay, drawer }) {
  const audit = (c, req, action, reference, details = {}) =>
    c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      req.user.id,
      action,
      reference,
      JSON.stringify(details),
    ]);
  // A claim with what it is worth (quantity x the purchase price of each item) and what the
  // supplier has given back so far. Cancelled settlements count for nothing. An item that came in
  // without a receipt has no price until the manager gives one when approving.
  const claimSQL = `SELECT k.id,'CL-'||lpad(k.number::text,5,'0') AS number,k.status,k.reason,k.total_cost::integer AS total_cost,
    k.supplier_id,s.code AS supplier_code,s.name AS supplier_name,k.evidence_id,
    k.requested_at,r.name AS requested_by,k.decided_at,d.name AS decided_by,k.decision_reason,k.shipped_at,h.name AS shipped_by,k.closed_at,
    (SELECT coalesce(sum(i.quantity),0)::integer FROM supplier_claim_items i WHERE i.claim_id=k.id) AS pieces,
    (SELECT count(*)::integer FROM supplier_claim_items i WHERE i.claim_id=k.id AND i.unit_cost IS NULL) AS unpriced,
    (SELECT coalesce(sum(x.amount),0)::integer FROM claim_settlements x WHERE x.claim_id=k.id AND x.cancelled_at IS NULL) AS settled
    FROM supplier_claims k JOIN suppliers s ON s.id=k.supplier_id
    JOIN users r ON r.id=k.requested_by LEFT JOIN users d ON d.id=k.decided_by LEFT JOIN users h ON h.id=k.shipped_by`;
  const withLeft = k => ({ ...k, remaining: k.total_cost - k.settled });
  async function one(c, id, req) {
    const claim = (await c.query(`${claimSQL} WHERE k.id=$1`, [id])).rows[0];
    if (!claim) throw new ApiError(404, 'ไม่พบคำขอเคลม');
    // The last purchase price of an item with none is offered to the manager, who prices it.
    const items = (
      await c.query(
        `SELECT i.product_id AS id,p.name,p.color,p.size,i.location,i.quantity,i.unit_cost,i.reason,(i.quantity*i.unit_cost)::integer AS amount,
        i.receipt_id,'GR-'||lpad(g.number::text,5,'0') AS receipt,g.supplier_invoice_no,g.received_at,
        CASE WHEN $2 AND i.unit_cost IS NULL THEN p.unit_cost END AS last_cost
        FROM supplier_claim_items i JOIN products p ON p.id=i.product_id LEFT JOIN goods_receipts g ON g.id=i.receipt_id
        WHERE i.claim_id=$1 ORDER BY p.name,i.product_id,i.location`,
        [id, req?.user.role === 'manager'],
      )
    ).rows;
    const settlements = (
      await c.query(
        `SELECT x.id,'CS-'||lpad(x.number::text,5,'0') AS number,x.type,x.amount,x.settled_on::text AS settled_on,x.ref_doc_no,x.note,x.evidence_id,x.channel,
        (SELECT 'GR-'||lpad(g.number::text,5,'0') FROM goods_receipts g WHERE g.id=x.deduct_receipt_id) AS deduct_receipt,
        x.recorded_at,u.name AS actor,x.cancelled_at IS NOT NULL AS cancelled,x.cancel_reason
        FROM claim_settlements x JOIN users u ON u.id=x.recorded_by WHERE x.claim_id=$1 ORDER BY x.number`,
        [id],
      )
    ).rows;
    return { ...withLeft(claim), items, settlements };
  }
  // The receipts a product came in on, newest first, with how many of it each brought and how many
  // are already in a claim that was not refused. What is left is what can still be claimed on it.
  const receiptsOfSQL = `SELECT g.id,'GR-'||lpad(g.number::text,5,'0') AS number,g.received_at,g.supplier_invoice_no,
    g.supplier_id,s.name AS supplier_name,sum(i.quantity)::integer AS received,max(i.unit_cost) AS unit_cost,
    coalesce((SELECT sum(ci.quantity) FROM supplier_claim_items ci JOIN supplier_claims k ON k.id=ci.claim_id
      WHERE ci.receipt_id=g.id AND ci.product_id=i.product_id AND k.status<>'REJECTED'),0)::integer AS claimed
    FROM goods_receipt_items i JOIN goods_receipts g ON g.id=i.receipt_id JOIN suppliers s ON s.id=g.supplier_id
    WHERE i.product_id=$1 AND g.cancelled_at IS NULL AND ($2::uuid IS NULL OR g.id=$2)
    GROUP BY g.id,s.name,i.product_id ORDER BY g.received_at DESC`;

  app.get('/api/claims', async (req, res) => {
    const q = z
      .object({ open: z.enum(['1', '0']).default('0'), supplier: z.uuid().optional() })
      .strict()
      .parse(req.query);
    res.json({
      rows: (
        await pool.query(
          `${claimSQL} WHERE ($1='0' OR k.status IN ('REQUESTED','APPROVED','SHIPPED')) AND ($2::uuid IS NULL OR k.supplier_id=$2)
          ORDER BY k.number DESC LIMIT 200`,
          [q.open, q.supplier ?? null],
        )
      ).rows.map(withLeft),
    });
  });
  // The damaged piece first: its company and the receipts it came in on. The purchase price is not
  // said here; it is the manager's to see.
  app.get('/api/claims/source', async (req, res) => {
    const q = z.object({ product: sku }).strict().parse(req.query);
    const product = (
      await pool.query(
        `SELECT p.id,p.name,p.color,p.size,m.supplier_id,v.name AS supplier_name,
        (SELECT quantity FROM stock WHERE product_id=p.id AND location='box') AS box,
        (SELECT quantity FROM stock WHERE product_id=p.id AND location='shelf') AS shelf
        FROM products p JOIN product_models m ON m.id=p.model_id LEFT JOIN suppliers v ON v.id=m.supplier_id
        WHERE p.id=$1 AND p.deleted_at IS NULL`,
        [q.product],
      )
    ).rows[0];
    if (!product) throw new ApiError(404, 'ไม่พบสินค้า');
    const receipts = (await pool.query(receiptsOfSQL, [product.id, null])).rows.map(
      ({ unit_cost, ...r }) => ({ ...r, claimable: r.received - r.claimed }),
    );
    res.json({ product, receipts });
  });
  app.get('/api/claims/:id', async (req, res) =>
    res.json(await one(pool, z.uuid().parse(req.params.id), req)),
  );

  // ---- FR-23: the request. Each item names the goods, how many, where they are taken from and the
  // receipt they came in on (the original purchase bill), whose purchase price it carries. Goods
  // that came in without a receipt (the opening stock was counted in) name none: the company comes
  // from the product, and the manager gives the price when approving. One claim is for one company.
  app.post('/api/claims', async (req, res) => {
    const b = z
      .object({
        reason: text(300),
        evidence_id: z.uuid().nullable().optional(),
        items: z
          .array(
            z
              .object({
                id: sku,
                location: place,
                quantity: z.number().int().min(1).max(9999),
                receipt_id: z.uuid().nullable(),
                reason: blank(200),
              })
              .strict(),
          )
          .min(1)
          .max(100),
      })
      .strict()
      .parse(req.body);
    if (new Set(b.items.map(i => `${i.id}:${i.location}`)).size !== b.items.length)
      throw new ApiError(400, 'สินค้าและตำแหน่งซ้ำในคำขอเคลม');
    res.status(201).json(
      await mutate(req, async c => {
        // A photo of the damage: one this person sent (or any, for the manager).
        if (b.evidence_id) {
          const e = (await c.query('SELECT uploaded_by FROM evidence_files WHERE id=$1', [b.evidence_id]))
            .rows[0];
          if (!e || (e.uploaded_by !== req.user.id && req.user.role !== 'manager'))
            throw new ApiError(404, 'ไม่พบรูปหลักฐาน');
        }
        // The receipts named are locked, in one order: two requests for the same goods wait for
        // each other.
        const named = [...new Set(b.items.map(i => i.receipt_id).filter(Boolean))].sort();
        const receipts = new Map();
        for (const rid of named) {
          const g = (
            await c.query(
              "SELECT g.id,'GR-'||lpad(g.number::text,5,'0') AS number,g.supplier_id,g.cancelled_at FROM goods_receipts g WHERE g.id=$1 FOR UPDATE",
              [rid],
            )
          ).rows[0];
          if (!g) throw new ApiError(404, 'ไม่พบใบรับสินค้า');
          if (g.cancelled_at) throw new ApiError(409, `ใบรับ ${g.number} ยกเลิกแล้ว เคลมไม่ได้`);
          if (!g.supplier_id) throw new ApiError(409, `ใบรับ ${g.number} ไม่ได้ระบุผู้ขาย เคลมไม่ได้`);
          receipts.set(rid, g);
        }
        const products = new Map(
          (
            await c.query(
              `SELECT p.id,p.name,p.color,p.size,m.supplier_id FROM products p JOIN product_models m ON m.id=p.model_id
              WHERE p.id=ANY($1::text[]) AND p.deleted_at IS NULL`,
              [[...new Set(b.items.map(i => i.id))]],
            )
          ).rows.map(p => [p.id, p]),
        );
        const label = p => [p.name, p.color, p.size].filter(Boolean).join(' ');
        const asked = new Map();
        for (const i of b.items)
          if (i.receipt_id) {
            const key = `${i.receipt_id}:${i.id}`;
            asked.set(key, (asked.get(key) ?? 0) + i.quantity);
          }
        const lines = [];
        const companies = new Set();
        for (const i of b.items) {
          const p = products.get(i.id);
          if (!p) throw new ApiError(404, `ไม่พบสินค้า ${i.id}`);
          let unitCost = null;
          if (i.receipt_id) {
            const g = receipts.get(i.receipt_id);
            const r = (await c.query(receiptsOfSQL, [p.id, g.id])).rows[0];
            if (!r) throw new ApiError(400, `${label(p)} ไม่อยู่ในใบรับ ${g.number}`);
            const left = r.received - r.claimed;
            if (asked.get(`${g.id}:${p.id}`) > left)
              throw new ApiError(
                409,
                left > 0
                  ? `${label(p)} ในใบรับ ${g.number} เคลมได้อีก ${left} ชิ้น`
                  : `${label(p)} ในใบรับ ${g.number} ส่งเคลมครบจำนวนที่รับมาแล้ว`,
              );
            unitCost = r.unit_cost;
            companies.add(g.supplier_id);
          } else {
            if (!p.supplier_id)
              throw new ApiError(409, `${label(p)} ยังไม่ได้ระบุบริษัท ให้ผู้จัดการใส่บริษัทของสินค้านี้ก่อน`);
            companies.add(p.supplier_id);
          }
          lines.push({ ...i, unit_cost: unitCost });
        }
        if (companies.size > 1)
          throw new ApiError(409, 'ของในคำขอเดียวต้องเป็นของบริษัทเดียวกัน ส่งเคลมแยกตามบริษัท');
        const [supplier] = companies;
        const total = lines.reduce((a, i) => a + i.quantity * (i.unit_cost ?? 0), 0);
        const id = randomUUID();
        const number = claimDoc(
          (
            await c.query(
              'INSERT INTO supplier_claims(id,supplier_id,reason,total_cost,requested_by,evidence_id) VALUES($1,$2,$3,$4,$5,$6) RETURNING number',
              [id, supplier, b.reason, total, req.user.id, b.evidence_id ?? null],
            )
          ).rows[0].number,
        );
        for (const i of lines)
          await c.query(
            'INSERT INTO supplier_claim_items(claim_id,product_id,location,quantity,unit_cost,reason,receipt_id) VALUES($1,$2,$3,$4,$5,$6,$7)',
            [id, i.id, i.location, i.quantity, i.unit_cost, i.reason, i.receipt_id],
          );
        await audit(c, req, 'claim.requested', number, {
          receipts: named.map(r => receipts.get(r).number),
          total_cost: total,
          pieces: lines.reduce((a, i) => a + i.quantity, 0),
          unpriced: lines.filter(i => i.unit_cost === null).length,
          reason: b.reason,
        });
        return one(c, id, req);
      }),
    );
  });
  const locked = async (c, id) => {
    const k = (
      await c.query(
        "SELECT k.*,'CL-'||lpad(k.number::text,5,'0') AS doc FROM supplier_claims k WHERE k.id=$1 FOR UPDATE",
        [id],
      )
    ).rows[0];
    if (!k) throw new ApiError(404, 'ไม่พบคำขอเคลม');
    return k;
  };
  // Approved by the manager, who gives the purchase price of each item that came in without a
  // receipt; the claim is then worth what all its items cost.
  app.post('/api/claims/:id/approve', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({
        prices: z
          .array(
            z
              .object({ id: sku, location: place, unit_cost: z.number().int().min(1).max(10000000) })
              .strict(),
          )
          .max(100)
          .default([]),
      })
      .strict()
      .parse(req.body ?? {});
    res.json(
      await mutate(req, async c => {
        const k = await locked(c, id);
        if (k.status !== 'REQUESTED') throw new ApiError(409, 'คำขอเคลมนี้ตัดสินไปแล้ว');
        for (const p of b.prices) {
          const set = await c.query(
            'UPDATE supplier_claim_items SET unit_cost=$4 WHERE claim_id=$1 AND product_id=$2 AND location=$3 AND unit_cost IS NULL',
            [id, p.id, p.location, p.unit_cost],
          );
          if (!set.rowCount) throw new ApiError(400, `${p.id} ไม่ใช่รายการที่รอใส่ราคาในเคลมนี้`);
        }
        const missing = (
          await c.query(
            `SELECT p.name,p.color,p.size FROM supplier_claim_items i JOIN products p ON p.id=i.product_id
            WHERE i.claim_id=$1 AND i.unit_cost IS NULL ORDER BY p.name,p.id LIMIT 1`,
            [id],
          )
        ).rows[0];
        if (missing)
          throw new ApiError(
            400,
            `ใส่ราคาซื้อต่อชิ้นของ ${[missing.name, missing.color, missing.size].filter(Boolean).join(' ')} ก่อนอนุมัติ`,
          );
        const total = Number(
          (
            await c.query('SELECT coalesce(sum(quantity*unit_cost),0) AS v FROM supplier_claim_items WHERE claim_id=$1', [
              id,
            ])
          ).rows[0].v,
        );
        await c.query(
          "UPDATE supplier_claims SET status='APPROVED',total_cost=$3,decided_by=$2,decided_at=now(),decision_reason=NULL WHERE id=$1",
          [id, req.user.id, total],
        );
        await audit(c, req, 'claim.approved', k.doc, {
          total_cost: total,
          ...(b.prices.length ? { priced: b.prices } : {}),
        });
        return one(c, id, req);
      }),
    );
  });
  // Refused by the manager: at the request, or after approving it while the goods are still here.
  app.post('/api/claims/:id/reject', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const k = await locked(c, id);
        if (!['REQUESTED', 'APPROVED'].includes(k.status))
          throw new ApiError(
            409,
            k.status === 'REJECTED' ? 'คำขอเคลมนี้ไม่อนุมัติไปแล้ว' : 'ส่งของคืนผู้ขายแล้ว ยกเลิกคำขอไม่ได้',
          );
        await c.query(
          "UPDATE supplier_claims SET status='REJECTED',decided_by=$2,decided_at=now(),decision_reason=$3 WHERE id=$1",
          [id, req.user.id, b.reason],
        );
        await audit(c, req, 'claim.rejected', k.doc, { reason: b.reason });
        return one(c, id, req);
      }),
    );
  });
  // ---- FR-24: the goods really left. Only now are they taken off the stock, from the place each
  // line names.
  app.post('/api/claims/:id/ship', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    res.json(
      await mutate(req, async c => {
        const k = await locked(c, id);
        if (k.status !== 'APPROVED')
          throw new ApiError(
            409,
            k.status === 'REQUESTED' ? 'รอผู้จัดการอนุมัติก่อนส่งของคืน' : 'คำขอเคลมนี้ส่งของคืนไม่ได้แล้ว',
          );
        const items = (
          await c.query(
            'SELECT product_id,location,quantity FROM supplier_claim_items WHERE claim_id=$1 ORDER BY product_id,location',
            [id],
          )
        ).rows;
        for (const i of items) {
          const row = (
            await c.query('SELECT quantity FROM stock WHERE product_id=$1 AND location=$2 FOR UPDATE', [
              i.product_id,
              i.location,
            ])
          ).rows[0];
          if (!row || row.quantity < i.quantity)
            throw new ApiError(
              409,
              `${i.product_id} ที่${PLACE[i.location]}มี ${row?.quantity ?? 0} ชิ้น ไม่พอส่งคืน ${i.quantity} ชิ้น`,
            );
        }
        for (const i of items) {
          await c.query('UPDATE stock SET quantity=quantity-$3 WHERE product_id=$1 AND location=$2', [
            i.product_id,
            i.location,
            i.quantity,
          ]);
          await c.query(
            'INSERT INTO movements(product_id,type,quantity,location,actor,reference) VALUES($1,$2,$3,$4,$5,$6)',
            [i.product_id, 'เคลม-ส่งคืน', i.quantity, i.location, req.user.id, k.doc],
          );
        }
        await c.query(
          "UPDATE supplier_claims SET status='SHIPPED',shipped_by=$2,shipped_at=now() WHERE id=$1",
          [id, req.user.id],
        );
        await audit(c, req, 'claim.shipped', k.doc, { items });
        return one(c, id, req);
      }),
    );
  });
  // ---- FR-25: what the supplier gave back. Recorded as it happens; the claim closes by itself
  // when nothing is left.
  app.post('/api/claims/:id/settlements', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({
        type: z.enum(['DEDUCT_BILL', 'CASH_REFUND']),
        amount: z.number().int().min(1).max(1000000000),
        settled_on: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
        ref_doc_no: blank(80),
        note: blank(300),
        evidence_id: z.uuid().nullable().optional(),
        // DEDUCT_BILL: the receipt whose bill the supplier took the amount off.
        deduct_receipt_id: z.uuid().optional(),
        // CASH_REFUND: how the money came back.
        channel: z.enum(['drawer', 'transfer', 'other']).optional(),
      })
      .strict()
      .parse(req.body);
    if (b.type === 'DEDUCT_BILL' ? !b.deduct_receipt_id || b.channel : !b.channel || b.deduct_receipt_id)
      throw new ApiError(
        400,
        b.type === 'DEDUCT_BILL' ? 'เลือกใบรับที่ผู้ขายหักยอดให้' : 'เลือกว่าเงินคืนเข้ามาทางไหน',
      );
    res.status(201).json(
      await mutate(req, async c => {
        const k = await locked(c, id);
        if (k.status !== 'SHIPPED')
          throw new ApiError(
            409,
            k.status === 'CLOSED' ? 'เคลมนี้ปิดแล้ว' : 'บันทึกผลเคลมได้หลังยืนยันส่งของคืนผู้ขายแล้ว',
          );
        const day = await bookingDay();
        if (b.settled_on > day) throw new ApiError(400, 'วันที่ได้รับผลเคลมต้องไม่เกินวันนี้');
        const settled = Number(
          (
            await c.query(
              'SELECT coalesce(sum(amount),0) AS v FROM claim_settlements WHERE claim_id=$1 AND cancelled_at IS NULL',
              [id],
            )
          ).rows[0].v,
        );
        const left = Number(k.total_cost) - settled;
        if (b.amount > left)
          throw new ApiError(409, `เคลม ${k.doc} เหลือยอด ${baht(left)} บาท บันทึกเกินนั้นไม่ได้`);
        if (
          b.evidence_id &&
          !(await c.query('SELECT 1 FROM evidence_files WHERE id=$1', [b.evidence_id])).rowCount
        )
          throw new ApiError(404, 'ไม่พบรูปหลักฐาน');
        let receipt = null;
        if (b.type === 'DEDUCT_BILL') {
          receipt = (await c.query(`${receiptSQL} WHERE g.id=$1 FOR UPDATE OF g`, [b.deduct_receipt_id]))
            .rows[0];
          if (!receipt || receipt.supplier_id !== k.supplier_id)
            throw new ApiError(404, 'ไม่พบใบรับของผู้ขายรายนี้');
          if (receipt.cancelled) throw new ApiError(409, `ใบรับ ${receipt.number} ยกเลิกแล้ว หักยอดไม่ได้`);
          const owed = receipt.total_cost - receipt.paid - receipt.deducted;
          if (b.amount > owed)
            throw new ApiError(
              409,
              `ใบรับ ${receipt.number} ค้างจ่าย ${baht(owed)} บาท หักเกินนั้นไม่ได้ ถ้าผู้ขายคืนเป็นเงิน ให้เลือก “ได้เงินคืน”`,
            );
        }
        const sid = randomUUID();
        const number = settleDoc(
          (
            await c.query(
              `INSERT INTO claim_settlements(id,claim_id,type,amount,settled_on,ref_doc_no,note,evidence_id,deduct_receipt_id,channel,business_date,recorded_by)
              VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12) RETURNING number`,
              [
                sid,
                id,
                b.type,
                b.amount,
                b.settled_on,
                b.ref_doc_no,
                b.note,
                b.evidence_id ?? null,
                b.deduct_receipt_id ?? null,
                b.channel ?? null,
                day,
                req.user.id,
              ],
            )
          ).rows[0].number,
        );
        // Money put in the drawer is a drawer entry like any other, booked to the round of now.
        if (b.channel === 'drawer')
          await drawer.recordCash(c, req, {
            type: 'in',
            amount: b.amount,
            reason: `เงินคืนจากผู้ขาย · เคลม ${k.doc}`,
            reference: number,
          });
        const closed = b.amount === left;
        if (closed)
          await c.query("UPDATE supplier_claims SET status='CLOSED',closed_at=now() WHERE id=$1", [id]);
        await audit(c, req, 'claim.settled', number, {
          claim: k.doc,
          type: b.type,
          amount: b.amount,
          ...(receipt ? { receipt: receipt.number } : { channel: b.channel }),
          ...(b.ref_doc_no ? { ref_doc_no: b.ref_doc_no } : {}),
          remaining: left - b.amount,
        });
        if (closed) await audit(c, req, 'claim.closed', k.doc, { total_cost: Number(k.total_cost) });
        return { ...(await one(c, id, req)), settlement: number };
      }),
    );
  });
  // A result recorded by mistake is cancelled by the manager, not erased; the claim is open again.
  app.post('/api/claims/settlements/:id/cancel', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const head = (await c.query('SELECT claim_id FROM claim_settlements WHERE id=$1', [id])).rows[0];
        if (!head) throw new ApiError(404, 'ไม่พบรายการผลเคลม');
        const k = await locked(c, head.claim_id);
        const x = (
          await c.query(
            "SELECT x.*,'CS-'||lpad(x.number::text,5,'0') AS doc FROM claim_settlements x WHERE x.id=$1 FOR UPDATE",
            [id],
          )
        ).rows[0];
        if (x.cancelled_at) throw new ApiError(409, 'รายการนี้ยกเลิกไปแล้ว');
        await c.query(
          'UPDATE claim_settlements SET cancelled_at=now(),cancelled_by=$2,cancel_reason=$3 WHERE id=$1',
          [id, req.user.id, b.reason],
        );
        if (x.channel === 'drawer')
          await drawer.recordCash(c, req, {
            type: 'out',
            amount: x.amount,
            reason: `ยกเลิกเงินคืนจากผู้ขาย ${x.doc}: ${b.reason}`,
            reference: x.doc,
          });
        if (k.status === 'CLOSED')
          await c.query("UPDATE supplier_claims SET status='SHIPPED',closed_at=NULL WHERE id=$1", [k.id]);
        await audit(c, req, 'claim.settlement_cancelled', x.doc, {
          claim: k.doc,
          reason: b.reason,
          amount: x.amount,
        });
        return one(c, k.id);
      }),
    );
  });
}
