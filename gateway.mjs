// QR payments through a payment gateway (SE02 v.3 FR-34 .. FR-40; ERD 3).
//
// A payment asked of the gateway is a record of its own, with its own status: showing a QR is not
// money received. Money is recorded only from an answer that was verified: signed by the gateway,
// for a reference this shop made, and for the amount that was asked. The bill and its stock are
// then written together, once. Answers that come twice, late or in the wrong order change nothing
// that was already settled, and a payment known to be paid is never made unpaid again.
//
// The gateway itself is behind a small interface (create, inquire, verify, parse). Until the shop
// has chosen a provider the simulator below stands in for it: it keeps the "bank side" in two
// tables of its own and can be told to pay, fail, stay silent, repeat itself, forge or go offline.
//
// Routes:
//   POST /gateway/webhook                      (the gateway's notification; no sign-in, signed)
//   GET  /api/gateway/payments
//   GET  /api/gateway/payments/:id
//   POST /api/gateway/payments
//   POST /api/gateway/payments/:id/check
//   POST /api/gateway/payments/:id/cancel
//   GET  /api/gateway/simulator                (simulator only)
//   POST /api/gateway/simulator                (simulator only)
import { createHmac, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import { z } from 'zod';

/** How long a QR can be paid. */
export const QR_MINUTES = 10;
const sign = (secret, raw) => createHmac('sha256', secret).update(raw).digest('hex');
/** The gateway did not answer: nothing is known, nothing may be assumed. */
export class GatewayUnreachable extends Error {}
export class GatewaySignatureInvalid extends Error {}

// ---- The simulator ----
// Its notification is JSON signed with HMAC-SHA256 of the raw body, hex, in X-Gateway-Signature.
const simEvent = z
  .object({
    event_id: z.string().min(1).max(80),
    type: z.enum(['payment.succeeded', 'payment.failed', 'payment.expired']),
    provider_ref: z.string().min(1).max(80),
    internal_ref: z.string().min(1).max(80),
    amount: z.number().int().positive(),
    currency: z.string().max(8),
    occurred_at: z.string().max(40),
  })
  .strict();
export function createSimulator(pool, { now = () => new Date(), secret } = {}) {
  // The shared secret stays in this process: it is never sent to a browser or written to a log.
  const key = secret ?? randomBytes(32).toString('hex');
  let deliver = async () => ({ status: 503, body: { result: 'no listener' } });
  const offline = async () =>
    (await pool.query('SELECT offline FROM gateway_simulator_state')).rows[0]?.offline === true;
  const stateOf = o => (o.status === 'PENDING' && o.expires_at <= now() ? 'EXPIRED' : o.status);
  const find = async ref =>
    (
      await pool.query('SELECT * FROM gateway_simulator_orders WHERE provider_ref=$1 OR internal_ref=$1', [
        ref,
      ])
    ).rows[0];
  const send = async (event, { forged = false } = {}) => {
    const raw = Buffer.from(JSON.stringify(event));
    return deliver(raw, sign(forged ? `not-${key}` : key, raw));
  };
  const eventOf = (o, type, extra = {}) => ({
    event_id: `evt_${randomBytes(8).toString('hex')}`,
    type,
    provider_ref: o.provider_ref,
    internal_ref: o.internal_ref,
    amount: o.amount,
    currency: 'THB',
    occurred_at: now().toISOString(),
    ...extra,
  });
  return {
    provider: 'SIMULATOR',
    simulated: true,
    onNotify(listener) {
      deliver = listener;
    },
    // The same internal reference always gives the same order: asking twice makes one.
    async create({ internalRef, amount, expiresAt }) {
      if (await offline()) throw new GatewayUnreachable('gateway offline');
      const o = (
        await pool.query(
          `INSERT INTO gateway_simulator_orders(provider_ref,internal_ref,amount,expires_at) VALUES($1,$2,$3,$4)
          ON CONFLICT(internal_ref) DO UPDATE SET internal_ref=excluded.internal_ref RETURNING *`,
          [`SIM${randomBytes(6).toString('hex').toUpperCase()}`, internalRef, amount, expiresAt],
        )
      ).rows[0];
      return {
        providerRef: o.provider_ref,
        // Not a bank's QR: a banking app that scans it finds nothing to pay.
        qrPayload: `FT-SIMULATOR|${o.provider_ref}|${(o.amount / 100).toFixed(2)}|THB`,
        expiresAt: o.expires_at,
      };
    },
    async inquire({ providerRef, internalRef }) {
      if (await offline()) throw new GatewayUnreachable('gateway offline');
      const o = await find(providerRef ?? internalRef);
      if (!o) return { status: 'NOT_FOUND' };
      return { status: stateOf(o), providerRef: o.provider_ref, amount: o.amount, paidAt: o.paid_at };
    },
    verify(raw, signature) {
      const want = Buffer.from(sign(key, raw)),
        got = Buffer.from(String(signature ?? ''));
      return want.length === got.length && timingSafeEqual(want, got);
    },
    parse(raw) {
      const e = simEvent.parse(JSON.parse(raw.toString('utf8')));
      return {
        eventId: e.event_id,
        type: { 'payment.succeeded': 'PAID', 'payment.failed': 'FAILED', 'payment.expired': 'EXPIRED' }[
          e.type
        ],
        providerRef: e.provider_ref,
        internalRef: e.internal_ref,
        amount: e.amount,
        currency: e.currency,
        occurredAt: e.occurred_at,
      };
    },
    // ---- What a tester can make the "bank" do.
    async orders() {
      const rows = (
        await pool.query(
          'SELECT provider_ref,internal_ref,amount,status,expires_at,paid_at,created_at FROM gateway_simulator_orders ORDER BY created_at DESC LIMIT 50',
        )
      ).rows;
      return { offline: await offline(), rows: rows.map(o => ({ ...o, status: stateOf(o) })) };
    },
    async act(action, ref) {
      if (action === 'offline' || action === 'online') {
        await pool.query('UPDATE gateway_simulator_state SET offline=$1', [action === 'offline']);
        return { result: action };
      }
      const o = await find(ref);
      if (!o) return { result: 'not found' };
      const remember = event =>
        pool.query('UPDATE gateway_simulator_orders SET last_event=$2 WHERE provider_ref=$1', [
          o.provider_ref,
          JSON.stringify(event),
        ]);
      switch (action) {
        // The customer pays: the bank takes the money and tells the shop (or, silently, does not).
        case 'pay':
        case 'pay_silently': {
          if (stateOf(o) !== 'PENDING') return { result: `order is ${stateOf(o)}` };
          await pool.query(
            "UPDATE gateway_simulator_orders SET status='PAID',paid_at=$2 WHERE provider_ref=$1",
            [o.provider_ref, now()],
          );
          const event = eventOf(o, 'payment.succeeded');
          await remember(event);
          return action === 'pay'
            ? { result: 'paid', shop: await send(event) }
            : { result: 'paid, not told' };
        }
        case 'fail': {
          if (stateOf(o) !== 'PENDING') return { result: `order is ${stateOf(o)}` };
          await pool.query("UPDATE gateway_simulator_orders SET status='FAILED' WHERE provider_ref=$1", [
            o.provider_ref,
          ]);
          const event = eventOf(o, 'payment.failed');
          await remember(event);
          return { result: 'failed', shop: await send(event) };
        }
        // The last notification again, word for word.
        case 'resend':
          if (!o.last_event) return { result: 'nothing was sent yet' };
          return { result: 'sent again', shop: await send(o.last_event) };
        // The same news as a new notification (another event id).
        case 'renotify':
          if (stateOf(o) === 'PENDING') return { result: 'nothing to tell yet' };
          return {
            result: 'told again',
            shop: await send(
              eventOf(
                o,
                { PAID: 'payment.succeeded', FAILED: 'payment.failed', EXPIRED: 'payment.expired' }[
                  stateOf(o)
                ],
              ),
            ),
          };
        // Somebody else pretending to be the gateway: a success signed with the wrong key.
        case 'forge':
          return { result: 'forged', shop: await send(eventOf(o, 'payment.succeeded'), { forged: true }) };
        // A properly signed success for another amount.
        case 'wrong_amount':
          return {
            result: 'wrong amount',
            shop: await send(eventOf(o, 'payment.succeeded', { amount: o.amount + 100 })),
          };
        // Old news arriving late: a failure dated before anything else.
        case 'stale_fail':
          return {
            result: 'stale failure',
            shop: await send(eventOf(o, 'payment.failed', { occurred_at: o.created_at.toISOString() })),
          };
        case 'expire':
          await pool.query('UPDATE gateway_simulator_orders SET expires_at=$2 WHERE provider_ref=$1', [
            o.provider_ref,
            new Date(now().getTime() - 1000),
          ]);
          return { result: 'expired' };
        default:
          return { result: 'unknown action' };
      }
    },
  };
}

// What each status means to the shop (FR-36).
const OPEN = ['PENDING', 'UNKNOWN'];
const lineSchema = z.record(z.string().min(1).max(40), z.number().int().min(1).max(9999));

export function mountGateway({
  app,
  pool,
  manager,
  mutate,
  ApiError,
  saleSQL,
  insertSale,
  bookingDay,
  clock,
  gateway,
  hook,
  broadcast,
  exchange,
}) {
  const now = () => clock.now();
  const SELECT = `SELECT g.id,g.internal_ref,g.provider,g.amount,g.status,g.qr_payload,g.expires_at,g.paid_at,g.last_checked_at,g.created_at,g.closed_at,
    g.problem,g.sale_error,g.intent,g.payment_record_id,g.sale_id,u.name AS created_by,g.created_by AS created_by_id,
    (SELECT 'FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0') FROM sales s WHERE s.id=g.sale_id) AS sale,
    g.exchange_id,(SELECT 'EX-'||lpad(e.number::text,5,'0') FROM exchanges e WHERE e.id=g.exchange_id) AS exchange,
    (SELECT e.status FROM exchanges e WHERE e.id=g.exchange_id) AS exchange_status,
    coalesce((SELECT sum(a.amount) FROM payment_allocations a WHERE a.payment_id=g.payment_record_id AND a.account='unallocated'),0)::integer AS available
    FROM gateway_payments g JOIN users u ON u.id=g.created_by`;
  // A QR whose time ran out without word from the gateway is not known to be unpaid: until the
  // gateway is asked, its result is unknown. `follow` says what somebody still has to do:
  // 'wait' (the customer is paying), 'check' (ask the gateway), 'money' (paid, but not yet a
  // bill or a refund).
  const shape = g => {
    const status = g.status === 'PENDING' && g.expires_at <= now() ? 'UNKNOWN' : g.status;
    return {
      ...g,
      status,
      follow:
        status === 'PENDING'
          ? 'wait'
          : status === 'UNKNOWN'
            ? 'check'
            : status === 'SUCCEEDED' && g.available > 0
              ? 'money'
              : null,
    };
  };
  const view = async (c, id) => {
    const g = (await c.query(`${SELECT} WHERE g.id=$1`, [id])).rows[0];
    if (!g) throw new ApiError(404, 'ไม่พบรายการชำระเงิน');
    // The bill that was written from this payment, as the receipt page reads a bill.
    const receipt = g.sale_id ? (await c.query(`${saleSQL} WHERE s.id=$1`, [g.sale_id])).rows[0] : null;
    return { ...shape(g), receipt };
  };
  const audit = (c, g, action, details = {}, { byGateway = false, event = null } = {}) =>
    c.query(
      'INSERT INTO audit_logs(actor,action,reference,details,actor_type,source_event) VALUES($1,$2,$3,$4,$5,$6)',
      [g.created_by, action, g.internal_ref, JSON.stringify(details), byGateway ? 'GATEWAY' : 'USER', event],
    );
  const note = (c, g, e) =>
    c.query(
      `INSERT INTO payment_events(gateway_payment_id,provider,provider_event_id,source,event_type,received_at,verification,processing,detail)
      VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)`,
      [
        g?.id ?? null,
        gateway.provider,
        e.eventId ?? null,
        e.source,
        e.type,
        now(),
        e.verification,
        e.processing,
        JSON.stringify(e.detail ?? {}),
      ],
    );
  async function tx(action) {
    const c = await pool.connect();
    try {
      await c.query('BEGIN');
      await c.query("SET LOCAL lock_timeout='5s'");
      const result = await action(c);
      await c.query('COMMIT');
      return result;
    } catch (e) {
      await c.query('ROLLBACK');
      throw e;
    } finally {
      c.release();
    }
  }
  const lock = async (c, where, value) =>
    (await c.query(`SELECT * FROM gateway_payments WHERE ${where}=$1 FOR UPDATE`, [value])).rows[0];

  // ---- The money is confirmed. Called with the payment row locked; does nothing the second time.
  // The bill is made here only when the shop was still waiting for this payment: money for a QR
  // that was cancelled or had run out is kept as money received, for somebody to decide on.
  async function settle(c, g, paidAt, event) {
    if (g.payment_record_id) return 'ALREADY_PAID';
    const awaited = OPEN.includes(g.status);
    const record = randomUUID();
    await c.query('INSERT INTO payment_attempts(id,actor,method,note,created_at) VALUES($1,$2,$3,$4,$5)', [
      record,
      g.created_by,
      'พร้อมเพย์',
      `QR ผ่าน Payment Gateway ${g.internal_ref}`,
      now(),
    ]);
    await c.query(
      "INSERT INTO payment_records(id,attempt_id,amount,method,actor,source,business_date,created_at) VALUES($1,$1,$2,'พร้อมเพย์',$3,'gateway',$4,$5)",
      [record, g.amount, g.created_by, await bookingDay(), now()],
    );
    await c.query(
      "UPDATE gateway_payments SET status='SUCCEEDED',paid_at=$2,closed_at=coalesce(closed_at,$3),payment_record_id=$4,problem=NULL WHERE id=$1",
      [g.id, paidAt ?? now(), now(), record],
    );
    await audit(c, g, 'gateway.paid', { amount: g.amount, was: g.status }, { byGateway: true, event });
    if (!awaited) {
      await c.query('UPDATE gateway_payments SET sale_error=$2 WHERE id=$1', [
        g.id,
        g.exchange_id
          ? 'เงินเข้าหลังจากรายการชำระนี้ปิดไปแล้ว ระบบจึงยังไม่บันทึกการเปลี่ยนสินค้าให้'
          : 'เงินเข้าหลังจากรายการชำระนี้ปิดไปแล้ว ระบบจึงยังไม่ออกบิลให้',
      ]);
      return 'APPLIED';
    }
    // The difference of an exchange (FR-19): the exchange is finished with this money. If it
    // cannot be (it was changed or given up meanwhile) the money stays recorded and is followed up.
    if (g.exchange_id) {
      await c.query('SAVEPOINT bill');
      try {
        await exchange.complete(c, {
          id: g.exchange_id,
          actor: g.created_by,
          paymentId: record,
          amount: g.amount,
        });
        await c.query('RELEASE SAVEPOINT bill');
        await c.query('UPDATE gateway_payments SET sale_error=NULL WHERE id=$1', [g.id]);
      } catch (e) {
        await c.query('ROLLBACK TO SAVEPOINT bill');
        await c.query('UPDATE gateway_payments SET sale_error=$2 WHERE id=$1', [
          g.id,
          e instanceof ApiError
            ? `ยังไม่ได้บันทึกการเปลี่ยนสินค้า: ${e.message}`
            : 'บันทึกการเปลี่ยนสินค้าไม่สำเร็จ',
        ]);
        await audit(c, g, 'gateway.paid_no_sale', { amount: g.amount }, { byGateway: true, event });
      }
      return 'APPLIED';
    }
    // FR-13: the bill and the shelf stock, together or not at all. If the bill cannot be made
    // (the goods are gone, a price changed) the money stays recorded and is followed up (FR-14).
    await c.query('SAVEPOINT bill');
    try {
      const actor = (await c.query('SELECT name FROM users WHERE id=$1', [g.created_by])).rows[0];
      const lines = [];
      for (const i of g.intent.lines) {
        const p = (
          await c.query('SELECT * FROM products WHERE id=$1 AND deleted_at IS NULL FOR SHARE', [i.id])
        ).rows[0];
        if (!p) throw new ApiError(404, `ไม่พบสินค้า ${i.id}`);
        if (p.price !== i.price) throw new ApiError(409, `ราคา ${i.id} เปลี่ยนหลังสร้าง QR`);
        lines.push({ ...p, qty: i.qty, location: 'shelf' });
      }
      const sale = await insertSale(c, {
        actor: g.created_by,
        actorName: actor.name,
        location: 'shelf',
        method: 'พร้อมเพย์',
        lines,
        received: g.amount,
        paymentId: record,
        paymentManager: true,
        businessDate: await bookingDay(),
      });
      await c.query('RELEASE SAVEPOINT bill');
      await c.query('UPDATE gateway_payments SET sale_id=$2,sale_error=NULL WHERE id=$1', [g.id, sale.uuid]);
    } catch (e) {
      await c.query('ROLLBACK TO SAVEPOINT bill');
      await c.query('UPDATE gateway_payments SET sale_error=$2 WHERE id=$1', [
        g.id,
        e instanceof ApiError ? e.message : 'บันทึกบิลไม่สำเร็จ',
      ]);
      await audit(c, g, 'gateway.paid_no_sale', { amount: g.amount }, { byGateway: true, event });
    }
    return 'APPLIED';
  }
  // An answer that says the payment did not happen. Never undoes a success.
  async function close(c, g, status, at) {
    if (g.status === 'SUCCEEDED') return 'STALE';
    if (!OPEN.includes(g.status)) return 'IGNORED';
    await c.query('UPDATE gateway_payments SET status=$2,closed_at=$3 WHERE id=$1', [
      g.id,
      status,
      at ?? now(),
    ]);
    return 'APPLIED';
  }

  // ---- FR-35, FR-37: the gateway's notification. Believed only when its signature is right, the
  // reference is one of ours and the amount is the amount asked.
  async function receive(raw, signature, headers = {}) {
    if (!Buffer.isBuffer(raw) || !raw.length || (!gateway.authenticate && !gateway.verify(raw, signature))) {
      await note(pool, null, {
        source: 'webhook',
        type: 'unverified',
        verification: 'BAD_SIGNATURE',
        processing: 'REJECTED',
        detail: { bytes: Buffer.isBuffer(raw) ? raw.length : 0 },
      });
      return { status: 401, body: { result: 'rejected', reason: 'signature' } };
    }
    let e;
    try {
      e = gateway.authenticate ? await gateway.authenticate(raw, headers) : gateway.parse(raw);
      if (!e) return { status: 200, body: { result: 'ignored' } };
    } catch (error) {
      if (error instanceof GatewaySignatureInvalid) {
        await note(pool, null, {
          source: 'webhook',
          type: 'unverified',
          verification: 'BAD_SIGNATURE',
          processing: 'REJECTED',
        });
        return { status: 401, body: { result: 'rejected', reason: 'signature' } };
      }
      if (error instanceof GatewayUnreachable) return { status: 503, body: { result: 'retry' } };
      await note(pool, null, {
        source: 'webhook',
        type: 'unreadable',
        verification: 'BAD_FORMAT',
        processing: 'REJECTED',
      });
      return { status: 400, body: { result: 'rejected', reason: 'format' } };
    }
    const answer = await tx(async c => {
      const g = await lock(c, 'internal_ref', e.internalRef);
      const seen = {
        eventId: e.eventId,
        source: 'webhook',
        type: e.type,
        detail: { occurred_at: e.occurredAt },
      };
      if (!g || g.provider !== gateway.provider || (g.provider_ref && g.provider_ref !== e.providerRef)) {
        await note(c, null, {
          ...seen,
          verification: 'UNKNOWN_REFERENCE',
          processing: 'REJECTED',
          detail: { internal_ref: e.internalRef },
        });
        return { status: 202, body: { result: 'rejected', reason: 'reference' } };
      }
      // The same notification again: nothing is done twice.
      if (
        (
          await c.query(
            "SELECT 1 FROM payment_events WHERE provider=$1 AND provider_event_id=$2 AND verification='VERIFIED' AND processing<>'DUPLICATE'",
            [gateway.provider, e.eventId],
          )
        ).rowCount
      ) {
        await note(c, g, { ...seen, verification: 'VERIFIED', processing: 'DUPLICATE' });
        return { status: 200, body: { result: 'duplicate' } };
      }
      if (e.currency !== g.currency || (e.type === 'PAID' && e.amount !== g.amount)) {
        await note(c, g, {
          ...seen,
          verification: 'AMOUNT_MISMATCH',
          processing: 'REJECTED',
          detail: { asked: g.amount, told: e.amount, currency: e.currency },
        });
        if (g.status !== 'SUCCEEDED')
          await c.query('UPDATE gateway_payments SET problem=$2 WHERE id=$1', [
            g.id,
            'ผลแจ้งจาก Payment Gateway มียอดไม่ตรงกับรายการนี้ ระบบจึงยังไม่ยืนยันรับเงิน ให้ตรวจสถานะล่าสุด',
          ]);
        return { status: 202, body: { result: 'rejected', reason: 'amount' } };
      }
      const processing =
        e.type === 'PAID'
          ? await settle(c, g, e.occurredAt, e.eventId)
          : await close(c, g, e.type, e.occurredAt);
      await note(c, g, { ...seen, verification: 'VERIFIED', processing });
      return {
        status: 200,
        body: {
          result:
            { APPLIED: 'applied', ALREADY_PAID: 'already paid', STALE: 'stale' }[processing] ?? 'ignored',
        },
      };
    });
    broadcast();
    return answer;
  }
  hook.receive = receive;
  if (gateway.onNotify) gateway.onNotify(receive);

  // ---- FR-38: the latest status, asked of the gateway by the same reference.
  async function check(id) {
    const before = (await pool.query('SELECT * FROM gateway_payments WHERE id=$1', [id])).rows[0];
    if (!before) throw new ApiError(404, 'ไม่พบรายการชำระเงิน');
    if (before.provider !== gateway.provider)
      throw new ApiError(409, 'รายการนี้เป็นของผู้ให้บริการเดิม ต้องตรวจผลกับผู้ให้บริการเดิมก่อน');
    if (before.status === 'SUCCEEDED') return { answered: true };
    let answer = null;
    try {
      answer = await gateway.inquire({ providerRef: before.provider_ref, internalRef: before.internal_ref });
    } catch (e) {
      if (!(e instanceof GatewayUnreachable)) throw e;
    }
    await tx(async c => {
      const g = await lock(c, 'id', id);
      await c.query('UPDATE gateway_payments SET last_checked_at=$2 WHERE id=$1', [id, now()]);
      const seen = { source: 'inquiry', type: answer?.status ?? 'NO_ANSWER' };
      // No answer: whatever was open is now simply not known (NFR-11, NFR-15).
      if (!answer) {
        if (g.status === 'PENDING')
          await c.query("UPDATE gateway_payments SET status='UNKNOWN' WHERE id=$1", [id]);
        return note(c, g, { ...seen, verification: 'NO_ANSWER', processing: 'IGNORED' });
      }
      if (answer.providerRef && !g.provider_ref)
        await c.query('UPDATE gateway_payments SET provider_ref=$2 WHERE id=$1', [id, answer.providerRef]);
      if (
        answer.qrPayload &&
        answer.providerRef &&
        (!g.provider_ref || g.provider_ref === answer.providerRef)
      )
        await c.query('UPDATE gateway_payments SET qr_payload=coalesce(qr_payload,$2) WHERE id=$1', [
          id,
          answer.qrPayload,
        ]);
      let processing = 'IGNORED';
      if (answer.status === 'PAID') {
        if (
          answer.amount !== g.amount ||
          (answer.currency && answer.currency !== g.currency) ||
          (g.provider_ref && answer.providerRef !== g.provider_ref)
        ) {
          await c.query('UPDATE gateway_payments SET problem=$2 WHERE id=$1', [
            id,
            'Payment Gateway แจ้งยอดชำระไม่ตรงกับรายการนี้ ระบบจึงยังไม่ยืนยันรับเงิน',
          ]);
          return note(c, g, {
            ...seen,
            verification: 'AMOUNT_MISMATCH',
            processing: 'REJECTED',
            detail: { asked: g.amount, told: answer.amount },
          });
        }
        processing = await settle(c, g, answer.paidAt, null);
      } else if (answer.status === 'FAILED' || answer.status === 'EXPIRED') {
        processing = await close(c, g, answer.status, null);
      } else if (answer.status === 'NOT_FOUND') {
        // The gateway never took this request: there is nothing that could be paid.
        processing = await close(c, g, 'FAILED', null);
      } else if (g.status === 'UNKNOWN') {
        // Still open at the gateway: it is being waited for again.
        await c.query("UPDATE gateway_payments SET status='PENDING' WHERE id=$1", [id]);
        processing = 'APPLIED';
      }
      return note(c, g, { ...seen, verification: 'VERIFIED', processing });
    });
    broadcast();
    return { answered: answer !== null };
  }

  app.get('/api/gateway/payments', async (req, res) => {
    const q = z
      .object({ follow: z.enum(['1', '0']).default('0') })
      .strict()
      .parse(req.query);
    const rows = (await pool.query(`${SELECT} ORDER BY g.number DESC LIMIT 200`)).rows.map(shape);
    res.json({ rows: q.follow === '1' ? rows.filter(g => g.follow) : rows });
  });
  app.get('/api/gateway/payments/:id', async (req, res) =>
    res.json(await view(pool, z.uuid().parse(req.params.id))),
  );

  // ---- FR-34: a payment asked of the gateway for exactly what the cart comes to, or for
  // exactly the difference a customer pays in an exchange.
  app.post('/api/gateway/payments', async (req, res) => {
    const b = z
      .object({
        cart: lineSchema.optional(),
        expectedPrices: z.record(z.string(), z.number().int().positive()).optional(),
        replaces: z.uuid().optional(),
        exchange_id: z.uuid().optional(),
        difference: z.number().int().positive().optional(),
      })
      .strict()
      .parse(req.body);
    if (!b.cart === !b.exchange_id || !b.exchange_id !== (b.difference === undefined))
      throw new ApiError(400, 'ระบุสินค้าในบิล หรือรายการเปลี่ยนสินค้ากับยอดส่วนต่าง อย่างใดอย่างหนึ่ง');
    const entries = Object.entries(b.cart ?? {}).sort(([x], [y]) => x.localeCompare(y));
    if (b.cart && (!entries.length || entries.length > 100))
      throw new ApiError(400, 'เลือกสินค้า 1–100 รายการ');
    const made = await mutate(req, async c => {
      // FR-39: one payment at a time for each cashier. An earlier one whose result is not known
      // is settled first: asking for a second QR could take the customer's money twice.
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('gateway:'||$1,0))", [req.user.id]);
      const open = (
        await c.query(
          "SELECT id,internal_ref FROM gateway_payments WHERE created_by=$1 AND status IN ('PENDING','UNKNOWN') LIMIT 1",
          [req.user.id],
        )
      ).rows[0];
      if (open)
        throw new ApiError(
          409,
          `มีรายการชำระ ${open.internal_ref} ที่ยังไม่ทราบผล ตรวจผลหรือยกเลิกรายการนั้นก่อนสร้าง QR ใหม่`,
        );
      if (b.replaces && !(await c.query('SELECT 1 FROM gateway_payments WHERE id=$1', [b.replaces])).rowCount)
        throw new ApiError(404, 'ไม่พบรายการชำระเดิม');
      const lines = [];
      let amount = 0;
      for (const [id, qty] of entries) {
        const p = (
          await c.query(
            "SELECT p.id,p.name,p.color,p.size,p.price,p.price_confirmed,(SELECT quantity FROM stock WHERE product_id=p.id AND location='shelf') AS shelf FROM products p WHERE p.id=$1 AND p.deleted_at IS NULL",
            [id],
          )
        ).rows[0];
        if (!p) throw new ApiError(404, 'ไม่พบสินค้า');
        if (p.price == null || !p.price_confirmed) throw new ApiError(409, 'สินค้านี้รอผู้จัดการยืนยันราคา');
        if (b.expectedPrices && b.expectedPrices[id] !== p.price)
          throw new ApiError(409, 'ราคาสินค้าเปลี่ยน กรุณาตรวจยอดใหม่อีกครั้ง');
        if (p.shelf < qty) throw new ApiError(409, `${id} ที่เชลฟ์มีสินค้าไม่พอ`);
        lines.push({ id, name: p.name, color: p.color, size: p.size, price: p.price, qty });
        amount += p.price * qty;
      }
      let intent = { lines };
      if (b.exchange_id) {
        const q = await exchange.quote(c, b.exchange_id);
        if (q.difference <= 0) throw new ApiError(409, 'การเปลี่ยนนี้ไม่มีส่วนต่างที่ลูกค้าต้องจ่าย');
        if (q.difference !== b.difference)
          throw new ApiError(409, 'ยอดส่วนต่างเปลี่ยนไปจากที่แสดง กรุณาตรวจยอดใหม่อีกครั้ง');
        // One QR at a time for an exchange, whoever asks: two could take the money twice.
        const other = (
          await c.query(
            "SELECT internal_ref FROM gateway_payments WHERE exchange_id=$1 AND status IN ('PENDING','UNKNOWN') LIMIT 1",
            [b.exchange_id],
          )
        ).rows[0];
        if (other)
          throw new ApiError(
            409,
            `มีรายการชำระ ${other.internal_ref} ของการเปลี่ยนนี้ที่ยังไม่ทราบผล ตรวจผลหรือยกเลิกรายการนั้นก่อนสร้าง QR ใหม่`,
          );
        amount = q.difference;
        intent = { exchange: b.exchange_id, document: q.document, difference: q.difference };
      }
      if (!Number.isSafeInteger(amount) || amount > 1000000000)
        throw new ApiError(400, 'ยอดขายสูงเกินที่ระบบรับได้');
      const id = randomUUID();
      const at = now();
      // The reference is this shop's own: it is kept whatever the gateway answers (NFR-15).
      const n = (
        await c.query(
          `INSERT INTO gateway_payments(id,provider,internal_ref,amount,expires_at,created_by,intent,replaces,exchange_id)
          VALUES($1,$2,$8,$3,$4,$5,$6,$7,$9) RETURNING number`,
          [
            id,
            gateway.provider,
            amount,
            new Date(at.getTime() + QR_MINUTES * 60000),
            req.user.id,
            JSON.stringify(intent),
            b.replaces ?? null,
            // Until the row has its number, the reference is the row's own id.
            id,
            b.exchange_id ?? null,
          ],
        )
      ).rows[0].number;
      const ref = `FTQ${at.toISOString().slice(2, 10).replaceAll('-', '')}-${String(n).padStart(5, '0')}`;
      await c.query('UPDATE gateway_payments SET internal_ref=$2 WHERE id=$1', [id, ref]);
      await c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
        req.user.id,
        'gateway.requested',
        ref,
        JSON.stringify(
          b.exchange_id
            ? { amount, exchange: intent.document }
            : { amount, pieces: lines.reduce((a, l) => a + l.qty, 0) },
        ),
      ]);
      return { id };
    });
    // The gateway is asked after the request is safely written. If it does not answer, the
    // payment stays with its reference and an unknown result, and can be checked later.
    const g = (await pool.query('SELECT * FROM gateway_payments WHERE id=$1', [made.id])).rows[0];
    if (!g.provider_ref && OPEN.includes(g.status)) {
      try {
        const o = await gateway.create({
          internalRef: g.internal_ref,
          amount: g.amount,
          expiresAt: g.expires_at,
        });
        await pool.query(
          "UPDATE gateway_payments SET provider_ref=$2,qr_payload=$3,expires_at=$4,status='PENDING' WHERE id=$1 AND (provider_ref IS NULL OR provider_ref=$2) AND status IN ('PENDING','UNKNOWN')",
          [g.id, o.providerRef, o.qrPayload, o.expiresAt],
        );
      } catch (e) {
        if (!(e instanceof GatewayUnreachable)) throw e;
        await pool.query("UPDATE gateway_payments SET status='UNKNOWN' WHERE id=$1 AND status='PENDING'", [
          g.id,
        ]);
      }
    }
    res.status(201).json(await view(pool, made.id));
  });
  app.post('/api/gateway/payments/:id/check', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const { answered } = await check(id);
    res.json({ ...(await view(pool, id)), answered });
  });
  // ---- FR-39: giving up on a QR. The gateway is asked first: if the customer has paid, the
  // payment is settled instead; if the gateway does not answer, the QR is not given up.
  app.post('/api/gateway/payments/:id/cancel', async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const { answered } = await check(id);
    if (!answered)
      throw new ApiError(
        409,
        'ยังติดต่อ Payment Gateway ไม่ได้ จึงยังยกเลิกรายการนี้ไม่ได้ ลองตรวจสถานะอีกครั้ง',
      );
    await tx(async c => {
      const g = await lock(c, 'id', id);
      if (!OPEN.includes(g.status)) return;
      await c.query("UPDATE gateway_payments SET status='CANCELLED',closed_at=$2 WHERE id=$1", [id, now()]);
      await c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
        req.user.id,
        'gateway.cancelled',
        g.internal_ref,
        JSON.stringify({ amount: g.amount }),
      ]);
    });
    broadcast();
    res.json({ ...(await view(pool, id)), answered });
  });

  // ---- The simulator's controls: what a tester makes the "bank" do. Not there with a real gateway.
  // Saying that money came in makes a bill without money, so the controls are the manager's
  // (the owner's rule, 2026-10-10).
  if (gateway.simulated) {
    app.get('/api/gateway/simulator', manager, async (req, res) => res.json(await gateway.orders()));
    app.post('/api/gateway/simulator', manager, async (req, res) => {
      const b = z
        .object({
          action: z.enum([
            'pay',
            'pay_silently',
            'fail',
            'resend',
            'renotify',
            'forge',
            'wrong_amount',
            'stale_fail',
            'expire',
            'offline',
            'online',
          ]),
          ref: z.string().min(1).max(80).optional(),
        })
        .strict()
        .parse(req.body);
      res.json(await gateway.act(b.action, b.ref ?? ''));
    });
  }
  return { receive, check };
}
