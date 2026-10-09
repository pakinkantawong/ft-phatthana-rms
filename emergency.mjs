// Paper bills written while the system could not be used: entered in batches afterwards,
// checked against what the system already has, and turned into bills when the manager approves.
//
// Routes:
//   GET  /api/emergency
//   GET  /api/emergency/:id
//   POST /api/emergency
//   POST /api/emergency/:id/bills
//   POST /api/emergency/:id/bills/:bill/update
//   POST /api/emergency/:id/bills/:bill/delete
//   POST /api/emergency/:id/submit
//   POST /api/emergency/:id/return
//   POST /api/emergency/:id/reject
//   POST /api/emergency/:id/approve
import { z } from 'zod';
import { randomUUID } from 'node:crypto';

const sku = z.string().regex(/^[A-Za-z0-9_-]{1,40}$/);
const money = z.number().int().min(0).max(1000000000);
const note = z.string().trim().max(300).default('');
const reason = z.object({ reason: z.string().trim().min(1).max(300) }).strict();
const doc = n => `EM-${String(n).padStart(5, '0')}`;
const billBody = z
  .object({
    payment_record_id: z.uuid().nullable().optional(),
    paper_no: z.string().trim().min(1).max(40),
    sold_at: z.iso.datetime({ offset: true }),
    location: z.enum(['box', 'shelf']),
    method: z.enum(['เงินสด', 'พร้อมเพย์']),
    received: money,
    extra_collected: money.default(0),
    extra_refunded: money.default(0),
    request_key: z.uuid().nullable().optional(),
    evidence_id: z.uuid().nullable().optional(),
    note,
    items: z
      .array(
        z
          .object({
            id: sku,
            qty: z.number().int().min(1).max(999),
            price: z.number().int().min(1).max(10000000),
          })
          .strict(),
      )
      .min(1)
      .max(100),
  })
  .strict();

// Emergency paper bills: staff import after an outage, the manager returns, approves or rejects the batch.
export function mountEmergency({ app, pool, manager, mutate, ApiError, insertSale, sellFromBox, shelfOnly }) {
  const audit = (c, req, action, reference, details = {}) =>
    c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      req.user.id,
      action,
      reference,
      JSON.stringify(details),
    ]);
  const total = b => b.items.reduce((a, i) => a + i.price * i.qty, 0);
  const paid = b => b.received + b.extra_collected - b.extra_refunded;
  // What the server already knows about the uncertain request that the paper bill replaced.
  async function requestStatus(c, key) {
    if (!key) return { state: 'none' };
    const row = (await c.query('SELECT response FROM requests WHERE key=$1', [key])).rows[0];
    if (!row) return { state: 'missing' };
    return row.response?.uuid && Array.isArray(row.response.lines)
      ? { state: 'saved', sale: row.response }
      : { state: 'other' };
  }
  const batchSQL = `SELECT b.id,b.number,'EM-'||lpad(b.number::text,5,'0') AS document,b.status,b.note,b.created_by,b.created_at,b.submitted_at,b.decided_at,b.decision_reason,
    u.name AS created_name,d.name AS decided_name,(SELECT count(*) FROM emergency_bills e WHERE e.batch_id=b.id)::integer AS bills
    FROM emergency_batches b JOIN users u ON u.id=b.created_by LEFT JOIN users d ON d.id=b.decided_by`;
  async function detail(c, id) {
    const batch = (await c.query(`${batchSQL} WHERE b.id=$1`, [id])).rows[0];
    if (!batch) throw new ApiError(404, 'ไม่พบชุดบิลฉุกเฉิน');
    const bills = (
      await c.query(
        `SELECT e.*,u.name AS created_name,
      (SELECT 'FT-'||lpad(number::text,5,'0') FROM sales WHERE id=e.sale_id) AS sale_document,
      (SELECT json_agg(json_build_object('id',i.product_id,'qty',i.quantity,'price',i.price,'name',p.name,'color',p.color,'size',p.size) ORDER BY i.product_id)
        FROM emergency_bill_items i JOIN products p ON p.id=i.product_id WHERE i.bill_id=e.id) AS items
      FROM emergency_bills e JOIN users u ON u.id=e.created_by WHERE e.batch_id=$1 ORDER BY e.sold_at,e.paper_no`,
        [id],
      )
    ).rows;
    for (const b of bills) {
      b.total = total(b);
      b.paid = paid(b);
      const r = await requestStatus(c, b.request_key);
      b.request_state = r.state;
      b.request_sale = r.sale?.id ?? null;
    }
    return { ...batch, bills };
  }
  async function lockBatch(c, req, id, statuses) {
    const b = (await c.query('SELECT * FROM emergency_batches WHERE id=$1 FOR UPDATE', [id])).rows[0];
    if (!b) throw new ApiError(404, 'ไม่พบชุดบิลฉุกเฉิน');
    if (!statuses.includes(b.status))
      throw new ApiError(409, 'ชุดบิลนี้ถูกแก้จากเครื่องอื่น กรุณาเปิดหน้านี้ใหม่');
    if (b.status === 'draft' && b.created_by !== req.user.id && req.user.role !== 'manager')
      throw new ApiError(403, 'ทำได้เฉพาะคนที่สร้างชุดบิล หรือผู้จัดการ');
    return b;
  }
  // Holds mirror the SKU/locations still listed in an open batch.
  async function syncHolds(c, id, open) {
    await c.query('UPDATE sku_holds SET released_at=now() WHERE source_id=$1 AND released_at IS NULL', [id]);
    if (open)
      await c.query(
        `INSERT INTO sku_holds(product_id,location,source,source_id)
      SELECT DISTINCT i.product_id,e.location,'emergency',$1::uuid FROM emergency_bills e JOIN emergency_bill_items i ON i.bill_id=e.id WHERE e.batch_id=$1`,
        [id],
      );
  }
  const uuid = v => z.uuid().parse(v);

  app.get('/api/emergency', async (req, res) =>
    res.json({ rows: (await pool.query(`${batchSQL} ORDER BY b.number DESC LIMIT 100`)).rows }),
  );
  app.get('/api/emergency/:id', async (req, res) => {
    const c = await pool.connect();
    try {
      res.json(await detail(c, uuid(req.params.id)));
    } finally {
      c.release();
    }
  });
  app.post('/api/emergency', async (req, res) => {
    const b = z.object({ note }).strict().parse(req.body);
    res.status(201).json(
      await mutate(req, async c => {
        const id = randomUUID();
        const n = (
          await c.query(
            'INSERT INTO emergency_batches(id,note,created_by) VALUES($1,$2,$3) RETURNING number',
            [id, b.note, req.user.id],
          )
        ).rows[0].number;
        await audit(c, req, 'emergency.created', doc(n));
        return detail(c, id);
      }),
    );
  });
  app.post('/api/emergency/:id/bills', async (req, res) => {
    const id = uuid(req.params.id);
    const b = billBody.parse(req.body);
    // A paper bill is a sale too: it comes off the shelf.
    if (!sellFromBox && b.location !== 'shelf') throw new ApiError(400, shelfOnly);
    if (new Set(b.items.map(i => i.id)).size !== b.items.length)
      throw new ApiError(400, 'สินค้าซ้ำในบิลเดียวกัน');
    if (Date.parse(b.sold_at) > Date.now() + 5 * 60000)
      throw new ApiError(400, 'เวลาขายต้องไม่เกินเวลาปัจจุบัน');
    res.status(201).json(
      await mutate(req, async c => {
        const batch = await lockBatch(c, req, id, ['draft']);
        // Serialize duplicate checks across batches.
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('emergency-bills',0))");
        if (
          (
            await c.query(
              `SELECT 1 FROM emergency_bills e JOIN emergency_batches t ON t.id=e.batch_id WHERE t.status<>'rejected' AND e.paper_no=$1`,
              [b.paper_no],
            )
          ).rowCount
        )
          throw new ApiError(409, `บิลกระดาษเลข ${b.paper_no} นำเข้าแล้ว`);
        if (
          b.request_key &&
          (
            await c.query(
              `SELECT 1 FROM emergency_bills e JOIN emergency_batches t ON t.id=e.batch_id WHERE t.status<>'rejected' AND e.request_key=$1`,
              [b.request_key],
            )
          ).rowCount
        )
          throw new ApiError(409, 'คำขอค้างนี้ผูกกับบิลฉุกเฉินอื่นแล้ว');
        if (b.request_key && (await requestStatus(c, b.request_key)).state === 'other')
          throw new ApiError(409, 'รหัสคำขอนี้เป็นรายการอื่น ไม่ใช่การขาย');
        for (const i of b.items)
          if (!(await c.query('SELECT 1 FROM products WHERE id=$1', [i.id])).rowCount)
            throw new ApiError(404, `ไม่พบสินค้า ${i.id}`);
        if (b.evidence_id) {
          const f = (await c.query('SELECT uploaded_by FROM evidence_files WHERE id=$1', [b.evidence_id]))
            .rows[0];
          if (!f || (f.uploaded_by !== req.user.id && req.user.role !== 'manager'))
            throw new ApiError(404, 'ไม่พบไฟล์หลักฐาน');
        }
        const bid = randomUUID();
        if (b.payment_record_id) {
          const p = (await c.query('SELECT actor FROM payment_records WHERE id=$1', [b.payment_record_id]))
            .rows[0];
          if (!p || (p.actor !== req.user.id && req.user.role !== 'manager'))
            throw new ApiError(404, 'ไม่พบเงินรับ');
        }
        await c.query(
          `INSERT INTO emergency_bills(id,batch_id,paper_no,sold_at,location,method,discount,received,extra_collected,extra_refunded,request_key,evidence_id,note,created_by)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)`,
          [
            bid,
            id,
            b.paper_no,
            b.sold_at,
            b.location,
            b.method,
            0,
            b.received,
            b.extra_collected,
            b.extra_refunded,
            b.request_key ?? null,
            b.evidence_id ?? null,
            b.note,
            req.user.id,
          ],
        );
        for (const i of b.items)
          await c.query(
            'INSERT INTO emergency_bill_items(bill_id,product_id,quantity,price) VALUES($1,$2,$3,$4)',
            [bid, i.id, i.qty, i.price],
          );
        if (b.payment_record_id)
          await c.query('UPDATE emergency_bills SET payment_record_id=$2 WHERE id=$1', [
            bid,
            b.payment_record_id,
          ]);
        await syncHolds(c, id, true);
        await audit(c, req, 'emergency.bill_added', doc(batch.number), {
          paper_no: b.paper_no,
          request_key: b.request_key ?? null,
        });
        return detail(c, id);
      }),
    );
  });
  app.post('/api/emergency/:id/bills/:bill/update', async (req, res) => {
    const id = uuid(req.params.id),
      bill = uuid(req.params.bill);
    const b = z.object({ extra_collected: money, extra_refunded: money, note }).strict().parse(req.body);
    res.json(
      await mutate(req, async c => {
        const batch = await lockBatch(c, req, id, ['draft']);
        const r = await c.query(
          'UPDATE emergency_bills SET extra_collected=$3,extra_refunded=$4,note=$5 WHERE id=$1 AND batch_id=$2 RETURNING paper_no',
          [bill, id, b.extra_collected, b.extra_refunded, b.note],
        );
        if (!r.rowCount) throw new ApiError(404, 'ไม่พบบิลในชุดนี้');
        await audit(c, req, 'emergency.bill_updated', doc(batch.number), {
          paper_no: r.rows[0].paper_no,
          ...b,
        });
        return detail(c, id);
      }),
    );
  });
  app.post('/api/emergency/:id/bills/:bill/delete', async (req, res) => {
    const id = uuid(req.params.id),
      bill = uuid(req.params.bill);
    res.json(
      await mutate(req, async c => {
        const batch = await lockBatch(c, req, id, ['draft']);
        const r = await c.query(
          'DELETE FROM emergency_bills WHERE id=$1 AND batch_id=$2 RETURNING paper_no',
          [bill, id],
        );
        if (!r.rowCount) throw new ApiError(404, 'ไม่พบบิลในชุดนี้');
        await syncHolds(c, id, true);
        await audit(c, req, 'emergency.bill_deleted', doc(batch.number), { paper_no: r.rows[0].paper_no });
        return detail(c, id);
      }),
    );
  });
  app.post('/api/emergency/:id/submit', async (req, res) => {
    const id = uuid(req.params.id);
    res.json(
      await mutate(req, async c => {
        const batch = await lockBatch(c, req, id, ['draft']);
        const d = await detail(c, id);
        if (!d.bills.length) throw new ApiError(400, 'เพิ่มบิลอย่างน้อยหนึ่งใบก่อนส่ง');
        const wrong = d.bills.find(b => b.paid !== b.total);
        if (wrong)
          throw new ApiError(
            409,
            `บิล ${wrong.paper_no} รับเงินไว้ ${(wrong.paid / 100).toFixed(2)} ไม่ตรงยอด ${(wrong.total / 100).toFixed(2)} ให้บันทึกรับเพิ่มหรือคืนส่วนเกิน`,
          );
        await c.query(
          "UPDATE emergency_batches SET status='submitted',submitted_at=now(),decision_reason=NULL WHERE id=$1",
          [id],
        );
        await audit(c, req, 'emergency.submitted', doc(batch.number));
        return detail(c, id);
      }),
    );
  });
  app.post('/api/emergency/:id/return', manager, async (req, res) => {
    const id = uuid(req.params.id);
    const b = reason.parse(req.body);
    res.json(
      await mutate(req, async c => {
        const batch = await lockBatch(c, req, id, ['submitted']);
        await c.query("UPDATE emergency_batches SET status='draft',decision_reason=$2 WHERE id=$1", [
          id,
          b.reason,
        ]);
        await audit(c, req, 'emergency.returned', doc(batch.number), b);
        return detail(c, id);
      }),
    );
  });
  app.post('/api/emergency/:id/reject', manager, async (req, res) => {
    const id = uuid(req.params.id);
    const b = reason.parse(req.body);
    res.json(
      await mutate(req, async c => {
        const batch = await lockBatch(c, req, id, ['draft', 'submitted']);
        await c.query(
          "UPDATE emergency_batches SET status='rejected',decided_by=$2,decided_at=now(),decision_reason=$3 WHERE id=$1",
          [id, req.user.id, b.reason],
        );
        await syncHolds(c, id, false);
        await audit(c, req, 'emergency.rejected', doc(batch.number), b);
        return detail(c, id);
      }),
    );
  });
  app.post('/api/emergency/:id/approve', manager, async (req, res) => {
    const id = uuid(req.params.id);
    res.json(
      await mutate(req, async c => {
        const batch = await lockBatch(c, req, id, ['submitted']);
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('emergency-bills',0))");
        const d = await detail(c, id),
          results = [];
        for (const b of d.bills) {
          if (b.paid !== b.total) throw new ApiError(409, `บิล ${b.paper_no} เงินรับยังไม่ตรงยอด`);
          // Same lock as mutate(): an in-flight retry of this key finishes before we decide.
          if (b.request_key)
            await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [b.request_key]);
          const r = await requestStatus(c, b.request_key);
          if (r.state === 'other')
            throw new ApiError(409, `บิล ${b.paper_no} ใช้รหัสคำขอของรายการอื่น ให้ส่งกลับแก้`);
          if (r.state === 'saved') {
            // The original request committed: link it and do not deduct stock or take money again.
            const s = (
              await c.query(
                'SELECT id,total,location,status,method,discount,payment_record_id FROM sales WHERE id=$1 FOR UPDATE',
                [r.sale.uuid],
              )
            ).rows[0];
            if (!s) throw new ApiError(409, `ไม่พบบิลเดิมของ ${b.paper_no} ให้ตรวจสอบก่อนอนุมัติ`);
            const lines = Object.fromEntries(
              (
                await c.query('SELECT product_id,quantity,price FROM sale_items WHERE sale_id=$1', [s.id])
              ).rows.map(l => [l.product_id, l]),
            );
            const same =
              b.items.length === Object.keys(lines).length &&
              b.items.every(i => lines[i.id]?.quantity === i.qty && lines[i.id]?.price === i.price) &&
              s.location === b.location &&
              s.method === b.method &&
              (!b.payment_record_id || s.payment_record_id === b.payment_record_id);
            if (!same)
              throw new ApiError(
                409,
                `บิล ${b.paper_no} ไม่ตรงกับ ${r.sale.id} ที่บันทึกสำเร็จแล้ว ให้ส่งกลับแก้`,
              );
            if (s.total !== b.total) throw new ApiError(409, `บิล ${b.paper_no} ยอดไม่ตรงกับ ${r.sale.id}`);
            await c.query("UPDATE emergency_bills SET sale_id=$2,resolution='linked' WHERE id=$1", [
              b.id,
              s.id,
            ]);
            results.push({ paper_no: b.paper_no, sale: r.sale.id, resolution: 'linked' });
            continue;
          }
          const lines = [];
          for (const i of b.items) {
            const p = (await c.query('SELECT * FROM products WHERE id=$1 FOR SHARE', [i.id])).rows[0];
            lines.push({ ...p, price: i.price, qty: i.qty });
          }
          const sale = await insertSale(c, {
            actor: b.created_by,
            actorName: b.created_name,
            location: b.location,
            method: b.method,
            lines,
            received: b.total,
            createdAt: b.sold_at,
            source: 'emergency',
            emergencyBillId: b.id,
            holdSource: id,
            movementType: 'ขาย (บิลฉุกเฉิน)',
            paymentId: b.payment_record_id ?? null,
            paymentManager: true,
          });
          // Claim the uncertain request key, so retrying it from the phone can never create a second bill.
          if (b.request_key)
            await c.query(
              "INSERT INTO requests(key,user_id,fingerprint,response) VALUES($1,$2,'emergency-import',$3)",
              [b.request_key, b.created_by, JSON.stringify(sale)],
            );
          await c.query("UPDATE emergency_bills SET sale_id=$2,resolution='created' WHERE id=$1", [
            b.id,
            sale.uuid,
          ]);
          results.push({ paper_no: b.paper_no, sale: sale.id, resolution: 'created' });
        }
        await c.query(
          "UPDATE emergency_batches SET status='approved',decided_by=$2,decided_at=now() WHERE id=$1",
          [id, req.user.id],
        );
        await syncHolds(c, id, false);
        await audit(c, req, 'emergency.approved', doc(batch.number), { results });
        return detail(c, id);
      }),
    );
  });
}
