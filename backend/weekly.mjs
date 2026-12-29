// The week's summary, the handover of money and the change fund (SE02 v.3 FR-29, FR-30).
//
// The shop's week runs from Sunday to Saturday. When the Saturday round has been closed and
// counted, the drawer keeps its change fund (10,000 baht) and what is above it is handed to the
// manager: one drawer entry, made once. The manager confirms having received it. Out of that
// money the manager takes back what they paid for the shop from their own pocket (the amount
// still owed goes down; the drawer is not touched and no refund is recorded twice) and deposits
// the rest in the bank (a record only: the drawer was reduced already, at the handover).
// When the drawer holds less than the change fund, or runs out in the middle of a week, the
// manager puts money in from their own account: the shop owes it back, and it too comes out of
// the handed money (the owner's rule, 2026-10-10).
//
// Routes:
//   GET  /api/weeks
//   GET  /api/weeks/:start
//   POST /api/weeks/:start/handover
//   POST /api/weeks/:start/handover/cancel
//   POST /api/weeks/:start/confirm
//   POST /api/weeks/:start/deposits
//   POST /api/weeks/deposits/:id/cancel
//   POST /api/weeks/:start/compensations
//   GET  /api/change-fund
//   POST /api/change-fund/top-up
import { randomUUID } from 'node:crypto';
import { z } from 'zod';

/** The change the drawer is meant to hold, in satang: 10,000 baht. */
export const CHANGE_FUND = 1000000;
export const MAX_TOP_UP = 200000;
const date = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const text = max => z.string().trim().min(1).max(max);
const blank = max => z.string().trim().max(max).default('');
const BKK = "AT TIME ZONE 'Asia/Bangkok'";
const baht = v => (v / 100).toFixed(2);
const shift = (day, n) => {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};
/** The Sunday that begins the week of [day]. */
export const weekOf = day => shift(day, -new Date(`${day}T00:00:00Z`).getUTCDay());
const doc = n => `WK-${String(n).padStart(5, '0')}`;
const thaiDay = day =>
  new Date(`${day}T00:00:00Z`).toLocaleDateString('th-TH', {
    timeZone: 'UTC',
    weekday: 'short',
    day: 'numeric',
    month: 'short',
  });

export function mountWeekly({ app, pool, manager, mutate, ApiError, bookingDay, drawer }) {
  const audit = (c, req, action, reference, details = {}) =>
    c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      req.user.id,
      action,
      reference,
      JSON.stringify(details),
    ]);
  const DAY = `coalesce(s.business_date,(s.created_at ${BKK})::date)`;
  // The week's sales day by day, and what the goods sold had cost.
  async function figures(c, start) {
    const end = shift(start, 6);
    const days = (
      await c.query(
        `SELECT d::date::text AS date,coalesce(x.bills,0)::integer AS bills,coalesce(x.total,0)::integer AS total,
        coalesce(x.cash,0)::integer AS cash,coalesce(x.qr,0)::integer AS qr,coalesce(k.cost,0)::integer AS cost,coalesce(k.costed,0)::integer AS costed
        FROM generate_series($1::date,$2::date,interval '1 day') d LEFT JOIN (
          SELECT ${DAY} AS day,count(*) AS bills,sum(s.total) AS total,sum(s.total) FILTER (WHERE s.method='เงินสด') AS cash,
            sum(s.total) FILTER (WHERE s.method<>'เงินสด') AS qr FROM sales s WHERE s.status='active' AND ${DAY} BETWEEN $1 AND $2 GROUP BY 1) x ON x.day=d::date
        LEFT JOIN (SELECT ${DAY} AS day,sum(i.unit_cost::bigint*i.quantity) AS cost,sum(i.net) AS costed FROM sale_items i JOIN sales s ON s.id=i.sale_id
          WHERE s.status='active' AND i.unit_cost IS NOT NULL AND ${DAY} BETWEEN $1 AND $2 GROUP BY 1) k ON k.day=d::date ORDER BY 1`,
        [start, end],
      )
    ).rows;
    const sum = k => days.reduce((a, r) => a + r[k], 0);
    return {
      days,
      bills: sum('bills'),
      total: sum('total'),
      cash: sum('cash'),
      qr: sum('qr'),
      cost: sum('cost'),
      // Gross profit is said only for what was sold with a known cost.
      gross: sum('costed') - sum('cost'),
      sales_without_cost: sum('total') - sum('costed'),
    };
  }
  const handoverSQL = `SELECT w.id,'WK-'||lpad(w.number::text,5,'0') AS number,w.week_start::text AS week_start,w.week_end::text AS week_end,
    w.total_sales::integer AS total_sales,w.total_cost::integer AS total_cost,w.gross_profit::integer AS gross_profit,
    w.drawer_cash,w.change_fund,w.expected_handover,w.handed_amount,w.receiver_name,w.note,h.name AS handed_by,w.handed_at,
    k.name AS confirmed_by,w.confirmed_at,w.cancelled_at IS NOT NULL AS cancelled,w.cancel_reason,
    (SELECT coalesce(sum(d.amount),0)::integer FROM bank_deposits d WHERE d.weekly_summary_id=w.id AND d.cancelled_at IS NULL) AS deposited,
    (SELECT coalesce(sum(m.amount),0)::integer FROM manager_settlements m WHERE m.weekly_summary_id=w.id) AS compensated
    FROM weekly_summaries w JOIN users h ON h.id=w.handed_by LEFT JOIN users k ON k.id=w.confirmed_by`;
  // What of the handed money is still in the manager's hands: not kept as compensation, not deposited.
  const left = w => ({ ...w, to_deposit: w.handed_amount - w.compensated - w.deposited });
  const standing = async (c, start, lock = false) => {
    // Locked first, read after: what another entry just deposited or took is then in the sums.
    if (lock)
      await c.query('SELECT 1 FROM weekly_summaries WHERE week_start=$1 AND cancelled_at IS NULL FOR UPDATE', [start]);
    return (
      (await c.query(`${handoverSQL} WHERE w.week_start=$1 AND w.cancelled_at IS NULL`, [start])).rows.map(left)[0] ??
      null
    );
  };
  // OPEN while a round of the week is still being traded in; then the money waits to be handed
  // over (WAITING), is handed (HANDED) and is confirmed by the manager (CONFIRMED).
  const statusOf = (start, today, w) =>
    today <= shift(start, 6) ? 'OPEN' : !w ? 'WAITING' : w.confirmed_at ? 'CONFIRMED' : 'HANDED';
  const sunday = value => {
    const start = date.parse(value);
    if (new Date(`${start}T00:00:00Z`).getUTCDay() !== 0)
      throw new ApiError(400, 'สัปดาห์ของร้านเริ่มวันอาทิตย์และสิ้นสุดวันเสาร์');
    return start;
  };
  // What the drawer holds by the records, and what of it is above the change fund.
  const drawerNow = async (c, req = null) => {
    // Kept from staff while the last closed round waits for its count (see GET /api/cash).
    const blind = req && req.user.role !== 'manager' ? await drawer.countFirst(c, await bookingDay()) : null;
    if (blind)
      return {
        drawer_cash: null,
        change_fund: CHANGE_FUND,
        expected_handover: null,
        top_up_needed: null,
        count_first: blind,
      };
    const cash = await drawer.drawerCash(c);
    return {
      drawer_cash: cash,
      change_fund: CHANGE_FUND,
      expected_handover: Math.max(0, cash - CHANGE_FUND),
      top_up_needed: Math.max(0, CHANGE_FUND - cash),
    };
  };
  // Money the manager paid for the shop that has not been given back yet: a refund paid to a
  // customer from their own pocket, or money of their own put into the drawer. A top-up that
  // was cancelled is not owed.
  const advancesSQL = `SELECT 'refund' AS kind,r.id::text AS id,'RF-'||lpad(r.number::text,5,'0') AS number,r.amount,r.method,r.reason,r.created_at,u.name AS actor,
    coalesce((SELECT sum(m.amount) FROM manager_settlements m WHERE m.refund_id=r.id),0)::integer AS settled
    FROM refunds r JOIN users u ON u.id=r.actor WHERE r.paid_from='manager'
    UNION ALL SELECT 'top_up',k.id::text,'TU-'||lpad(k.id::text,5,'0'),k.amount,'เงินสด',k.reason,k.created_at,u.name,
    coalesce((SELECT sum(m.amount) FROM manager_settlements m WHERE m.top_up_id=k.id),0)::integer
    FROM cash_movements k JOIN users u ON u.id=k.actor
    WHERE k.owed_to_manager AND k.reverses IS NULL AND NOT EXISTS(SELECT 1 FROM cash_movements x WHERE x.reverses=k.id)`;
  const outstanding = async c =>
    (await c.query(`SELECT * FROM (${advancesSQL}) a WHERE settled<amount ORDER BY created_at`)).rows.map(
      a => ({
        ...a,
        owed: a.amount - a.settled,
      }),
    );

  app.get('/api/weeks', async (req, res) => {
    const today = await bookingDay();
    const current = weekOf(today);
    const first = shift(current, -7 * 11);
    const sales = new Map(
      (
        await pool.query(
          `SELECT (d-extract(dow FROM d)::integer)::text AS week,count(*)::integer AS bills,sum(total)::integer AS total FROM (
            SELECT ${DAY} AS d,s.total FROM sales s WHERE s.status='active') x WHERE d BETWEEN $1 AND $2 GROUP BY 1`,
          [first, shift(current, 6)],
        )
      ).rows.map(r => [r.week, r]),
    );
    const handed = new Map(
      (
        await pool.query(`${handoverSQL} WHERE w.week_start>=$1 AND w.cancelled_at IS NULL`, [first])
      ).rows.map(w => [w.week_start, left(w)]),
    );
    const rows = [];
    for (let start = current; start >= first; start = shift(start, -7)) {
      const s = sales.get(start),
        w = handed.get(start) ?? null;
      // A past week in which nothing was sold and nothing was handed over is not listed.
      if (start !== current && !s && !w) continue;
      rows.push({
        week_start: start,
        week_end: shift(start, 6),
        status: statusOf(start, today, w),
        bills: s?.bills ?? 0,
        total: s?.total ?? 0,
        handover: w,
      });
    }
    const waits = await drawer.uncountedRounds(pool, first, shift(current, 6));
    for (const r of rows) r.uncounted = waits.filter(d => d >= r.week_start && d <= r.week_end);
    res.json({ today, rows, ...(await drawerNow(pool, req)) });
  });
  app.get('/api/weeks/:start', async (req, res) => {
    const start = sunday(req.params.start);
    const today = await bookingDay();
    const w = await standing(pool, start);
    const deposits = w
      ? (
          await pool.query(
            `SELECT d.id,'BD-'||lpad(d.number::text,5,'0') AS number,d.amount,d.deposited_on::text AS deposited_on,d.reference_no,d.note,d.evidence_id,
            d.recorded_at,u.name AS actor,d.cancelled_at IS NOT NULL AS cancelled,d.cancel_reason
            FROM bank_deposits d JOIN users u ON u.id=d.recorded_by WHERE d.weekly_summary_id=$1 ORDER BY d.number`,
            [w.id],
          )
        ).rows
      : [];
    const compensations = w
      ? (
          await pool.query(
            `SELECT m.id::integer AS id,m.amount,m.note,m.created_at,u.name AS actor,
            coalesce('RF-'||lpad(r.number::text,5,'0'),'TU-'||lpad(k.id::text,5,'0')) AS refund,coalesce(r.reason,k.reason) AS reason,
            CASE WHEN m.top_up_id IS NULL THEN 'refund' ELSE 'top_up' END AS kind
            FROM manager_settlements m LEFT JOIN refunds r ON r.id=m.refund_id LEFT JOIN cash_movements k ON k.id=m.top_up_id
            JOIN users u ON u.id=m.actor WHERE m.weekly_summary_id=$1 ORDER BY m.id`,
            [w.id],
          )
        ).rows
      : [];
    res.json({
      week_start: start,
      week_end: shift(start, 6),
      today,
      status: statusOf(start, today, w),
      ...(await figures(pool, start)),
      handover: w,
      deposits,
      compensations,
      // What the manager is still owed, for taking it out of this handover.
      advances: req.user.role === 'manager' ? await outstanding(pool) : [],
      // Rounds of this week still to be counted: the handover waits for them.
      uncounted: await drawer.uncountedRounds(pool, start, shift(start, 6)),
      ...(await drawerNow(pool, req)),
    });
  });

  // ---- FR-29: the handover. Anyone at the till records it, once for a week.
  app.post('/api/weeks/:start/handover', async (req, res) => {
    const start = sunday(req.params.start);
    const b = z
      .object({
        amount: z.number().int().min(0).max(1000000000),
        receiver_name: text(120),
        note: blank(300),
        // What the page showed the drawer to hold: the amount was chosen against it.
        drawer_cash: z.number().int().optional(),
      })
      .strict()
      .parse(req.body);
    res.status(201).json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('week:'||$1,0))", [start]);
        const today = await bookingDay();
        const end = shift(start, 6);
        if (today <= end)
          throw new ApiError(409, 'สัปดาห์นี้ยังไม่สิ้นสุด ส่งมอบเงินได้หลังปิดรอบวันเสาร์ 17:00 น.');
        if (await standing(c, start)) throw new ApiError(409, 'สัปดาห์นี้บันทึกส่งมอบเงินไปแล้ว');
        // Every round of the week is counted first (the owner's rule, 2026-10-10): the Saturday
        // count is of the drawer before the money leaves, and no day of the week is left open.
        const waiting = await drawer.uncountedRounds(c, start, end);
        if (waiting.length)
          throw new ApiError(
            409,
            `นับเงินปิดรอบให้ครบทุกวันของสัปดาห์ก่อน แล้วจึงบันทึกส่งมอบเงิน ยังไม่ได้นับ: ${waiting.map(thaiDay).join(', ')}`,
          );
        const now = await drawerNow(c);
        if (b.drawer_cash !== undefined && b.drawer_cash !== now.drawer_cash)
          throw new ApiError(
            409,
            `เงินในลิ้นชักตามระบบเปลี่ยนเป็น ${baht(now.drawer_cash)} บาทแล้ว กรุณาตรวจยอดส่งมอบใหม่`,
          );
        if (b.amount > Math.max(0, now.drawer_cash))
          throw new ApiError(
            409,
            `ในระบบ ลิ้นชักมีเงินสด ${baht(Math.max(0, now.drawer_cash))} บาท ส่งมอบเกินนั้นไม่ได้`,
          );
        const f = await figures(c, start);
        const id = randomUUID();
        const number = doc(
          (
            await c.query(
              `INSERT INTO weekly_summaries(id,week_start,week_end,total_sales,total_cost,gross_profit,drawer_cash,change_fund,expected_handover,
              handed_amount,receiver_name,note,handed_by,business_date) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14) RETURNING number`,
              [
                id,
                start,
                end,
                f.total,
                f.cost,
                f.gross,
                now.drawer_cash,
                CHANGE_FUND,
                now.expected_handover,
                b.amount,
                b.receiver_name,
                b.note,
                req.user.id,
                today,
              ],
            )
          ).rows[0].number,
        );
        // The money leaves the drawer here, and only here.
        if (b.amount > 0)
          await drawer.recordCash(c, req, {
            type: 'out',
            amount: b.amount,
            reason: `ส่งมอบเงินประจำสัปดาห์ให้ ${b.receiver_name}`,
            reference: number,
            kind: 'HANDOVER',
          });
        await audit(c, req, 'week.handed', number, {
          week_start: start,
          week_end: end,
          amount: b.amount,
          expected: now.expected_handover,
          receiver: b.receiver_name,
        });
        return standing(c, start);
      }),
    );
  });
  const handed = async (c, start) => {
    const w = await standing(c, start, true);
    if (!w) throw new ApiError(404, 'สัปดาห์นี้ยังไม่ได้บันทึกส่งมอบเงิน');
    return w;
  };
  // Recorded wrongly: the manager cancels it, the money is back in the drawer by the records,
  // and the handover is recorded again. The cancelled one stays on file.
  app.post('/api/weeks/:start/handover/cancel', manager, async (req, res) => {
    const start = sunday(req.params.start);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const w = await handed(c, start);
        if (w.deposited || w.compensated)
          throw new ApiError(409, 'รายการส่งมอบนี้มีการนำฝากหรือหักชดเชยแล้ว ยกเลิกไม่ได้');
        await c.query(
          'UPDATE weekly_summaries SET cancelled_at=now(),cancelled_by=$2,cancel_reason=$3 WHERE id=$1',
          [w.id, req.user.id, b.reason],
        );
        if (w.handed_amount > 0)
          await drawer.recordCash(c, req, {
            type: 'in',
            amount: w.handed_amount,
            reason: `ยกเลิกการส่งมอบเงิน ${w.number}: ${b.reason}`,
            reference: w.number,
            kind: 'HANDOVER',
          });
        await audit(c, req, 'week.handover_cancelled', w.number, {
          reason: b.reason,
          amount: w.handed_amount,
        });
        return { ok: true, number: w.number };
      }),
    );
  });
  // The manager says the money was received: a record apart from the handover itself.
  app.post('/api/weeks/:start/confirm', manager, async (req, res) => {
    const start = sunday(req.params.start);
    res.json(
      await mutate(req, async c => {
        const w = await handed(c, start);
        if (w.confirmed_at) throw new ApiError(409, 'ยืนยันรับเงินของสัปดาห์นี้ไปแล้ว');
        await c.query('UPDATE weekly_summaries SET confirmed_by=$2,confirmed_at=now() WHERE id=$1', [
          w.id,
          req.user.id,
        ]);
        await audit(c, req, 'week.confirmed', w.number, { amount: w.handed_amount });
        return standing(c, start);
      }),
    );
  });
  const confirmed = async (c, start) => {
    const w = await handed(c, start);
    if (!w.confirmed_at) throw new ApiError(409, 'ยืนยันว่ารับเงินส่งมอบแล้วก่อน');
    return w;
  };
  // ---- The bank deposit: a record of where the handed money went. The drawer is not touched.
  app.post('/api/weeks/:start/deposits', manager, async (req, res) => {
    const start = sunday(req.params.start);
    const b = z
      .object({
        amount: z.number().int().min(1).max(1000000000),
        deposited_on: date,
        reference_no: blank(80),
        note: blank(300),
        evidence_id: z.uuid().nullable().optional(),
      })
      .strict()
      .parse(req.body);
    res.status(201).json(
      await mutate(req, async c => {
        const w = await confirmed(c, start);
        if (b.deposited_on > (await bookingDay())) throw new ApiError(400, 'วันที่นำฝากต้องไม่เกินวันนี้');
        if (b.amount > w.to_deposit)
          throw new ApiError(
            409,
            `เงินส่งมอบ ${w.number} เหลือ ${baht(w.to_deposit)} บาท นำฝากเกินนั้นไม่ได้`,
          );
        if (
          b.evidence_id &&
          !(await c.query('SELECT 1 FROM evidence_files WHERE id=$1', [b.evidence_id])).rowCount
        )
          throw new ApiError(404, 'ไม่พบรูปหลักฐาน');
        const n = (
          await c.query(
            `INSERT INTO bank_deposits(id,weekly_summary_id,amount,deposited_on,reference_no,note,evidence_id,recorded_by)
            VALUES($1,$2,$3,$4,$5,$6,$7,$8) RETURNING number`,
            [
              randomUUID(),
              w.id,
              b.amount,
              b.deposited_on,
              b.reference_no,
              b.note,
              b.evidence_id ?? null,
              req.user.id,
            ],
          )
        ).rows[0].number;
        const number = `BD-${String(n).padStart(5, '0')}`;
        await audit(c, req, 'week.deposited', number, {
          week: w.number,
          amount: b.amount,
          deposited_on: b.deposited_on,
          ...(b.reference_no ? { reference_no: b.reference_no } : {}),
        });
        return { ...(await standing(c, start)), deposit: number };
      }),
    );
  });
  app.post('/api/weeks/deposits/:id/cancel', manager, async (req, res) => {
    const id = z.uuid().parse(req.params.id);
    const b = z
      .object({ reason: text(300) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const d = (
          await c.query(
            "SELECT d.*,'BD-'||lpad(d.number::text,5,'0') AS doc FROM bank_deposits d WHERE d.id=$1 FOR UPDATE",
            [id],
          )
        ).rows[0];
        if (!d) throw new ApiError(404, 'ไม่พบรายการนำฝาก');
        if (d.cancelled_at) throw new ApiError(409, 'รายการนี้ยกเลิกไปแล้ว');
        await c.query(
          'UPDATE bank_deposits SET cancelled_at=now(),cancelled_by=$2,cancel_reason=$3 WHERE id=$1',
          [id, req.user.id, b.reason],
        );
        await audit(c, req, 'week.deposit_cancelled', d.doc, { reason: b.reason, amount: d.amount });
        return { ok: true, number: d.doc };
      }),
    );
  });
  // ---- FR-30: the manager takes back, out of the handed money, what they paid for the shop.
  // The amount owed goes down. No drawer entry, and no second refund to the customer.
  app.post('/api/weeks/:start/compensations', manager, async (req, res) => {
    const start = sunday(req.params.start);
    const b = z
      .object({
        refund_id: z.uuid().optional(),
        top_up_id: z.number().int().positive().optional(),
        amount: z.number().int().min(1).max(1000000000),
        note: blank(300),
      })
      .strict()
      .parse(req.body);
    if ((b.refund_id === undefined) === (b.top_up_id === undefined))
      throw new ApiError(
        400,
        'ระบุรายการที่หักคืน: เงินที่จ่ายแทนลูกค้า หรือเงินที่เติมเข้าลิ้นชัก อย่างใดอย่างหนึ่ง',
      );
    res.status(201).json(
      await mutate(req, async c => {
        const w = await confirmed(c, start);
        // What is owed: a refund the manager paid, or money of their own put into the drawer.
        let owed, number;
        if (b.refund_id) {
          const r = (await c.query('SELECT * FROM refunds WHERE id=$1 FOR UPDATE', [b.refund_id])).rows[0];
          if (!r || r.paid_from !== 'manager') throw new ApiError(404, 'ไม่พบเงินที่ผู้จัดการจ่ายแทนร้าน');
          owed = r.amount;
          number = `RF-${String(r.number).padStart(5, '0')}`;
        } else {
          const k = (await c.query('SELECT * FROM cash_movements WHERE id=$1 FOR UPDATE', [b.top_up_id]))
            .rows[0];
          if (
            !k ||
            !k.owed_to_manager ||
            (await c.query('SELECT 1 FROM cash_movements WHERE reverses=$1', [b.top_up_id])).rowCount
          )
            throw new ApiError(404, 'ไม่พบเงินที่ผู้จัดการเติมเข้าลิ้นชัก');
          owed = k.amount;
          number = `TU-${String(k.id).padStart(5, '0')}`;
        }
        const settled = Number(
          (
            await c.query(
              `SELECT coalesce(sum(amount),0) AS v FROM manager_settlements WHERE ${b.refund_id ? 'refund_id' : 'top_up_id'}=$1`,
              [b.refund_id ?? b.top_up_id],
            )
          ).rows[0].v,
        );
        if (b.amount > owed - settled)
          throw new ApiError(409, `รายการนี้ค้างชดเชย ${baht(owed - settled)} บาท หักเกินนั้นไม่ได้`);
        if (b.amount > w.to_deposit)
          throw new ApiError(409, `เงินส่งมอบ ${w.number} เหลือ ${baht(w.to_deposit)} บาท หักเกินนั้นไม่ได้`);
        await c.query(
          `INSERT INTO manager_settlements(refund_id,top_up_id,amount,paid_from,note,actor,business_date,weekly_summary_id) VALUES($1,$2,$3,'handover',$4,$5,$6,$7)`,
          [b.refund_id ?? null, b.top_up_id ?? null, b.amount, b.note, req.user.id, await bookingDay(), w.id],
        );
        await audit(c, req, 'week.compensated', w.number, {
          refund: number,
          amount: b.amount,
          still_owed: owed - settled - b.amount,
        });
        return standing(c, start);
      }),
    );
  });

  // ---- FR-30: the change fund against 10,000 baht, and what the manager is still owed.
  const fund = async c => {
    const advances = await outstanding(c);
    return {
      ...(await drawerNow(c)),
      advances,
      owed: advances.reduce((a, r) => a + r.owed, 0),
      top_ups: (
        await c.query(
          `SELECT m.id::integer AS id,m.amount,m.reason,m.created_at,m.business_date::text AS date,u.name AS actor,m.owed_to_manager,
          coalesce((SELECT sum(s.amount) FROM manager_settlements s WHERE s.top_up_id=m.id),0)::integer AS settled,
          EXISTS(SELECT 1 FROM cash_movements x WHERE x.reverses=m.id) AS reversed
          FROM cash_movements m JOIN users u ON u.id=m.actor WHERE m.kind='TOP_UP' AND m.reverses IS NULL ORDER BY m.id DESC LIMIT 20`,
        )
      ).rows,
    };
  };
  app.get('/api/change-fund', manager, async (req, res) => res.json(await fund(pool)));
  // Money the manager put into the drawer is given back the same ways as a refund the manager
  // paid: cash from the drawer, a transfer from the shop's account, or out of a handover.
  app.post('/api/change-fund/top-ups/:id/settle', manager, async (req, res) => {
    const id = z.coerce.number().int().positive().parse(req.params.id);
    const b = z
      .object({
        amount: z.number().int().min(1).max(1000000000),
        paid_from: z.enum(['drawer', 'transfer']),
        note: blank(200),
      })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const k = (await c.query('SELECT * FROM cash_movements WHERE id=$1 FOR UPDATE', [id])).rows[0];
        if (
          !k ||
          !k.owed_to_manager ||
          (await c.query('SELECT 1 FROM cash_movements WHERE reverses=$1', [id])).rowCount
        )
          throw new ApiError(404, 'ไม่พบเงินที่ผู้จัดการเติมเข้าลิ้นชัก');
        const settled = Number(
          (
            await c.query('SELECT coalesce(sum(amount),0) AS v FROM manager_settlements WHERE top_up_id=$1', [
              id,
            ])
          ).rows[0].v,
        );
        if (settled + b.amount > k.amount)
          throw new ApiError(409, `จ่ายคืนได้อีกไม่เกิน ${baht(k.amount - settled)} บาท`);
        const day = b.paid_from === 'drawer' ? await drawer.drawerPays(c, b.amount) : await bookingDay();
        await c.query(
          'INSERT INTO manager_settlements(top_up_id,amount,paid_from,note,actor,business_date) VALUES($1,$2,$3,$4,$5,$6)',
          [id, b.amount, b.paid_from, b.note, req.user.id, day],
        );
        await audit(c, req, 'top_up.settled', `TU-${String(id).padStart(5, '0')}`, {
          amount: b.amount,
          paid_from: b.paid_from,
        });
        return fund(c);
      }),
    );
  });
  // Real money put into the drawer by the manager, from their own account: the drawer has it
  // from now, and the shop owes it back (taken out of a handover later, as a compensation).
  app.post('/api/change-fund/top-up', manager, async (req, res) => {
    const b = z
      .object({ amount: z.number().int().min(1).max(MAX_TOP_UP, 'เติมเงินได้ครั้งละไม่เกิน 2,000 บาท'), note: blank(200) })
      .strict()
      .parse(req.body);
    res.status(201).json(
      await mutate(req, async c => {
        const day = await bookingDay(c);
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('cash:'||$1,0))", [day]);
        const cash = await drawer.drawerCash(c);
        if (cash >= CHANGE_FUND) throw new ApiError(409, 'ลิ้นชักมี 10,000 บาทขึ้นไปแล้ว เติมเงินไม่ได้');
        if (cash + b.amount > CHANGE_FUND)
          throw new ApiError(409, `เติมได้ไม่เกิน ${baht(CHANGE_FUND - cash)} บาท เพื่อให้ยอดหลังเติมไม่เกิน 10,000 บาท`);
        await drawer.recordCash(c, req, {
          type: 'in',
          amount: b.amount,
          reason: `ผู้จัดการเติมเงินลิ้นชัก${b.note ? `: ${b.note}` : ''}`,
          kind: 'TOP_UP',
          owed: true,
        });
        return fund(c);
      }),
    );
  });
}
