import {sessionFetch,cookieFor} from './session-client.mjs';
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, randomUUID, createHmac } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { once } from 'node:events';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
import EmbeddedPostgres from 'embedded-postgres';
import pg from 'pg';
import { WebSocket } from 'ws';
import { createApp, MIN_APP, clock, roundOf, closesAt } from '../../backend/app.mjs';
import { migrate } from '../../backend/migrate.mjs';
import { reconcile } from '../../backend/scripts/reconcile.mjs';
import { amountQr, storeQrProblem } from '../../backend/transfers.mjs';
import { retention, MASK } from '../../backend/scripts/retention.mjs';

// Own loopback cluster, like api.test.mjs; never reads DATABASE_URL.
let directory, database, pool, server, base, staff, manager, staff2, wss;
const password = '730415';
async function availablePort() {
  const probe = net.createServer();
  probe.listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const port = probe.address().port;
  await new Promise(r => probe.close(r));
  return port;
}

// The API only serves an app that states its version; the tests act as the current app.
const plainFetch = sessionFetch;
const fetch = (url, init = {}) =>
  plainFetch(url, { ...init, headers: { 'X-App-Version': MIN_APP, ...(init.headers ?? {}) } });
// Every goods receipt names a supplier and what a piece was bought for. A test that is about
// something else leaves them out: the test supplier and 100 baht a piece are filled in.
let supplier;
const asReceipt = body =>
  body && Array.isArray(body.items)
    ? {
        ...(supplier && !('supplier_id' in body) ? { supplier_id: supplier } : {}),
        ...body,
        items: body.items.map(i =>
          i && typeof i === 'object' && !('unit_cost' in i) ? { ...i, unit_cost: 10000 } : i,
        ),
      }
    : body;
async function request(route, { token = staff, body, key = randomUUID() } = {}) {
  if (route === '/api/stock/receipts') body = asReceipt(body);
  const response = await fetch(`${base}${route}`, {
    method: body === undefined ? 'GET' : 'POST',
    headers: {
      'Content-Type': 'application/json',
      'Idempotency-Key': key,
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
    signal: AbortSignal.timeout(10000),
  });
  return { status: response.status, body: await response.json() };
}
const sale = (cart = { WW001: 1 }, extra = {}) => ({
  cart,
  location: 'box',
  method: 'เงินสด',
  received: 1000000,
  ...extra,
});
const qty = async (id, loc) =>
  (await pool.query('SELECT quantity FROM stock WHERE product_id=$1 AND location=$2', [id, loc])).rows[0]
    .quantity;
const count = async table => Number((await pool.query(`SELECT count(*) FROM ${table}`)).rows[0].count);
// Money received with no bill. Nobody records it by hand since 2.16.5: the ledger is written here
// as a QR confirmed late, or as money a manager recorded before then.
async function receivedMoney(amount, method = 'พร้อมเพย์', source = 'gateway', evidenceId = null) {
  const id = randomUUID();
  const actor = (await pool.query("SELECT id FROM users WHERE role='manager' ORDER BY username LIMIT 1")).rows[0]
    .id;
  await pool.query('INSERT INTO payment_attempts(id,actor,method,note) VALUES($1,$2,$3,$4)', [
    id,
    actor,
    method,
    'เงินที่รับไว้แล้ว',
  ]);
  await pool.query(
    'INSERT INTO payment_records(id,attempt_id,amount,method,actor,source,business_date,evidence_id) VALUES($1,$1,$2,$3,$4,$5,$6,$7)',
    [id, amount, method, actor, source, today(), evidenceId],
  );
  return { id };
}
// Staff count every closed round that still waits, oldest first, and find what the records say
// (the figure is the manager's to see). [except]: rounds a test counts by itself.
async function countRounds(except = []) {
  const rows = (await request('/api/days', { token: manager })).body.rows
    .filter(r => r.status === 'AUTO_CLOSED' && !except.includes(r.date))
    .reverse();
  for (const r of rows) {
    const expected = (await request(`/api/days/${r.date}`, { token: manager })).body.expected_cash;
    assert.equal(
      (await request(`/api/days/${r.date}/count`, { body: { counted_cash: expected } })).status,
      201,
      r.date,
    );
  }
  return rows.map(r => r.date);
}
// The business day (round) of the test clock. The system closes a round at 17:00 Bangkok time;
// passClose() moves the clock a day on, past the next 17:00, as if the shop came back tomorrow.
let ahead = 0;
clock.now = () => new Date(Date.now() + ahead);
const today = () => roundOf();
const passClose = () => {
  ahead += 24 * 3600000;
};
const prevDay = day => {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() - 1);
  return d.toISOString().slice(0, 10);
};
const nextDay = day => {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + 1);
  return d.toISOString().slice(0, 10);
};
const login = async (username, pw = password) =>
  (await request('/api/auth/login', { token: null, body: { username, password: pw } })).body.csrf_token;

async function waitUntil(check) {
  const deadline = Date.now() + 4000;
  while (Date.now() < deadline) {
    if (await check()) return;
    await new Promise(resolve => setTimeout(resolve, 10));
  }
  assert.fail('Timed out waiting for the controlled concurrent transaction');
}

before(
  async () => {
    directory = await mkdtemp(path.join(tmpdir(), 'ft-store-api-test-'));
    const port = await availablePort();
    database = new EmbeddedPostgres({
      databaseDir: path.join(directory, 'postgres'),
      user: 'ft_store_test',
      password,
      port,
      persistent: true,
      authMethod: 'scram-sha-256',
      initdbFlags: ['--encoding=UTF8', '--locale=C'],
      postgresFlags: ['-h', '127.0.0.1'],
      onLog: () => {},
      onError: () => {},
    });
    await database.initialise();
    await database.start();
    pool = new pg.Pool({
      host: '127.0.0.1',
      port,
      user: 'ft_store_test',
      password,
      database: 'postgres',
      max: 10,
    });
    await migrate(pool, password, { seedDemo: true });
    // WW001-WW004 are sizes of one shirt model; WW005 is a different model at the same price.
    await pool.query("UPDATE products SET model_id='WW001' WHERE id IN ('WW001','WW002','WW003','WW004')");
    // These tests exercise the stock engine at both places, so they ask for the older, wider
    // behaviour. The rule the shop runs with is tested on its own app further down.
    const api = createApp(pool, randomBytes(48).toString('hex'), { sellFromBox: true, manualQr: true });
    server = api.app.listen(0, '127.0.0.1');
    await once(server, 'listening');
    base = `http://127.0.0.1:${server.address().port}`;
    wss = api.attachWebSocket(server);
    staff = await login('02');
    manager = await login('01');
    await request('/api/users', {
      token: manager,
      body: { username: '52', name: 'Second', role: 'staff', active: true, password: '602214' },
    });
    staff2 = await login('52', '602214');
    supplier = (
      await request('/api/suppliers', { token: manager, body: { code: 'TS', name: 'ผู้ขายทดสอบ' } })
    ).body.id;
  },
  { timeout: 60000 },
);

after(async () => {
  if (wss) await new Promise(r => wss.close(r));
  if (server) await new Promise(r => server.close(r));
  if (pool) await pool.end();
  if (database) await database.stop();
  if (
    directory &&
    path.dirname(directory) === path.resolve(tmpdir()) &&
    path.basename(directory).startsWith('ft-store-api-test-')
  )
    await rm(directory, { recursive: true, force: true });
});

beforeEach(async () => {
  ahead = 0;
  await pool.query(`TRUNCATE requests,movements,sale_items,sales,holdings,exchanges,sale_cancellations,sale_cancellation_items,
    refunds,manager_settlements,cash_movements,daily_closes,daily_close_items,stock_counts,stock_count_items,stock_adjustments,
    evidence_files,audit_logs,payment_attempts,payment_records,payment_allocations,
    goods_receipt_items,goods_receipts,stock_transfer_items,stock_transfers,transfer_slips,close_adjustments,transfer_payments,store_qrs,weekly_summaries,bank_deposits RESTART IDENTITY CASCADE`);
  await pool.query('UPDATE stock SET quantity=10');
  // No purchase price is known until a test receives goods at one.
  await pool.query(
    "UPDATE products SET price=18000,unit_cost=NULL WHERE id IN ('WW001','WW002','WW003','WW004','WW005')",
  );
});

test('the shop gives no discounts: a bill that names one is refused, and a bill is the sum of its lines', async () => {
  // Discounts are out of scope (SE02 v.3): nobody may send one, the manager included.
  for (const token of [staff, manager])
    for (const discount of [0, 100]) {
      const refused = await request('/api/sales', { token, body: sale({ WW001: 1 }, { discount }) });
      assert.equal(refused.status, 400, `${token === manager ? 'manager' : 'staff'} ${discount}`);
    }
  assert.equal(await count('sales'), 0);
  const r = await request('/api/sales', { token: manager, body: sale({ WW001: 2, WW002: 1 }) });
  assert.equal(r.status, 201);
  assert.deepEqual([r.body.subtotal, r.body.total, 'discount' in r.body], [54000, 54000, false]);
  assert.deepEqual(
    r.body.lines.map(l => l.net),
    [36000, 18000],
  );
  // What may be exchanged later is each line at the value it was bought for.
  const h = (await request(`/api/holdings?doc=${r.body.id}`)).body.rows;
  assert.deepEqual(
    h.map(x => [x.product_id, x.quantity, x.net]),
    [
      ['WW001', 2, 36000],
      ['WW002', 1, 18000],
    ],
  );
});

// ---- Exchanging goods (SE02 v.3 FR-15 to FR-20). Helpers: the right of a bill's first line, a
// request for pieces of it, and a request the manager has approved.
const rightsOf = async doc => (await request(`/api/exchanges/source?doc=${doc}`)).body;
const askExchange = (s, items, extra = {}) =>
  request('/api/exchanges', { body: { sale_id: s.uuid, items, ...extra } });
const piece = (h, extra = {}) => ({ holding_id: h.id, quantity: 1, condition: 'pass', ...extra });
const approved = async (s, items) => {
  const x = (await askExchange(s, items)).body;
  await request(`/api/exchanges/${x.id}/approve`, { token: manager, body: {} });
  return x.id;
};
const choose = (id, items, token = staff) =>
  request(`/api/exchanges/${id}/items`, { token, body: { items } });
const finish = (id, body, token = staff) => request(`/api/exchanges/${id}/complete`, { token, body });
const reserved = async id =>
  (
    await pool.query(
      "SELECT coalesce(sum(quantity),0)::int n FROM stock_reservations WHERE product_id=$1 AND status='HELD'",
      [id],
    )
  ).rows[0].n;

test('TC-04 exchange: asked with the bill and a clean piece, approved by the manager, new goods kept aside on the shelf, finished with the difference in cash', async () => {
  await pool.query("UPDATE products SET price=25000 WHERE id='WW005'");
  await request('/api/cash', { body: { type: 'opening', amount: 100000 } });
  const s = (await request('/api/sales', { token: manager, body: sale({ WW001: 3 }) })).body;
  const source = await rightsOf(s.id);
  assert.deepEqual([source.sale.document, source.sale.within, source.sale.days], [s.id, true, 7]);
  const h = source.rows[0];
  assert.deepEqual([h.product_id, h.quantity, h.free, h.net], ['WW001', 3, 3, 54000]);
  // FR-15: a piece with a defect, more pieces than were bought, or no piece at all is not a request.
  const defect = await askExchange(s, [piece(h, { condition: 'defect', condition_note: 'ตะเข็บขาด' })]);
  assert.equal(defect.status, 409);
  assert.match(defect.body.error, /มีตำหนิ/);
  assert.equal((await askExchange(s, [piece(h, { quantity: 4 })])).status, 409);
  assert.equal((await askExchange(s, [])).status, 400);
  assert.equal(await count('exchanges'), 0);
  const x = await askExchange(s, [piece(h)], { note: 'ลูกค้าขอเปลี่ยนแบบ' });
  assert.equal(x.status, 201);
  assert.deepEqual(
    [x.body.status, x.body.sale, x.body.return_value_total, x.body.returns[0].value, x.body.goods],
    ['pending', s.id, 18000, 18000, []],
  );
  // That piece is spoken for: only the other two can be asked for.
  assert.equal((await askExchange(s, [piece(h, { quantity: 3 })])).status, 409);
  assert.equal((await rightsOf(s.id)).rows[0].free, 2);
  // Nothing has moved, and no goods are chosen before the manager decides.
  assert.equal(await qty('WW001', 'shelf'), 10);
  assert.equal((await choose(x.body.id, [{ id: 'WW005', quantity: 1 }])).status, 409);
  // FR-16: the manager's decision, once.
  assert.equal((await request(`/api/exchanges/${x.body.id}/approve`, { body: {} })).status, 403);
  const ok = await request(`/api/exchanges/${x.body.id}/approve`, { token: manager, body: {} });
  assert.deepEqual([ok.status, ok.body.status, typeof ok.body.decided_by], [200, 'approved', 'string']);
  assert.equal(
    (await request(`/api/exchanges/${x.body.id}/approve`, { token: manager, body: {} })).status,
    409,
  );
  assert.deepEqual((await request('/api/state')).body.exchanges, { pending: 0, approved: 1 });
  // FR-17: any goods of the shop (another model at another price), kept aside on the shelf.
  await pool.query("UPDATE stock SET quantity=1 WHERE product_id='WW005' AND location='shelf'");
  const short = await choose(x.body.id, [{ id: 'WW005', quantity: 2 }]);
  assert.equal(short.status, 409);
  assert.match(short.body.error, /กันได้ 1 ชิ้น/);
  const kept = await choose(x.body.id, [{ id: 'WW005', quantity: 1 }]);
  assert.equal(kept.status, 200);
  assert.deepEqual(
    [kept.body.new_value_total, kept.body.difference, kept.body.goods[0].kept, kept.body.goods[0].price],
    [25000, 7000, 'HELD', 25000],
  );
  // Still on the shelf, but nobody else can have it: not a sale, not a move to the box.
  assert.equal(await qty('WW005', 'shelf'), 1);
  assert.equal((await request('/api/state')).body.products.find(p => p.id === 'WW005').reserved, 1);
  const sold = await request('/api/sales', { body: sale({ WW005: 1 }, { location: 'shelf' }) });
  assert.equal(sold.status, 409);
  assert.match(sold.body.error, /กันไว้สำหรับการเปลี่ยนสินค้า/);
  const moved = await request('/api/stock/transfers', {
    body: { location: 'shelf', items: [{ id: 'WW005', quantity: 1 }] },
  });
  assert.equal(moved.status, 409);
  assert.match(moved.body.error, /กันไว้สำหรับการเปลี่ยนสินค้า/);
  assert.equal(await qty('WW005', 'shelf'), 1);
  // FR-18, FR-19: 250 - 180 = 70 baht for the customer to pay; the figure seen must be the figure now.
  assert.equal((await finish(x.body.id, { difference: 6000, cash: { received: 6000 } })).status, 409);
  assert.equal((await finish(x.body.id, { difference: 7000 })).status, 400);
  assert.equal((await finish(x.body.id, { difference: 7000, cash: { received: 5000 } })).status, 400);
  assert.equal(
    (await finish(x.body.id, { difference: 7000, refund: { method: 'เงินสด', paid_from: 'drawer' } })).status,
    400,
  );
  assert.equal(await qty('WW005', 'shelf'), 1);
  const done = await finish(x.body.id, { difference: 7000, cash: { received: 10000 } }, staff2);
  assert.equal(done.status, 200);
  assert.deepEqual(
    [
      done.body.status,
      done.body.difference,
      done.body.difference_method,
      done.body.received,
      done.body.goods[0].kept,
    ],
    ['completed', 7000, 'เงินสด', 10000, 'CONSUMED'],
  );
  assert.equal(done.body.completed_by, 'Second');
  assert.equal((await finish(x.body.id, { difference: 7000, cash: { received: 7000 } })).status, 409);
  // The bill and the customer's copy say the exchange was made, and the last day for exchanging.
  const bill = (await request(`/api/sales?q=${s.id}`)).body.rows[0];
  const bought = new Date(Date.parse(s.date) + 7 * 3600000).toISOString().slice(0, 10);
  assert.equal(bill.exchange_until, new Date(Date.parse(bought) + 7 * 86400000).toISOString().slice(0, 10));
  assert.deepEqual(bill.exchanges.map(e => e.number), [x.body.document]);
  const copy = await (await fetch(`${base}/print/${s.uuid}`, { headers: { Authorization: `Bearer ${staff}` } })).text();
  assert.match(copy, new RegExp(`เปลี่ยนสินค้า:</span><span>${x.body.document}`));
  assert.match(copy, /<h1>ใบเสร็จรับเงิน<\/h1>/);
  assert.doesNotMatch(copy, /VAT included|ภาษีมูลค่าเพิ่ม/);
  assert.match(copy, /เปลี่ยนไซซ์หรือสีได้ถึงวันที่/);
  // FR-20: together. The old piece is back on the shelf, the new one has left it.
  assert.deepEqual(
    (
      await pool.query(
        'SELECT product_id,type,quantity,location,balance FROM movements WHERE reference=$1 ORDER BY id',
        [done.body.document],
      )
    ).rows,
    [
      { product_id: 'WW001', type: 'เปลี่ยน-รับคืน', quantity: 1, location: 'shelf', balance: 11 },
      { product_id: 'WW005', type: 'เปลี่ยน-จ่ายออก', quantity: 1, location: 'shelf', balance: 0 },
    ],
  );
  assert.deepEqual(
    [await qty('WW001', 'shelf'), await qty('WW005', 'shelf'), await reserved('WW005')],
    [11, 0, 0],
  );
  // What the customer holds now: two pieces of the bill, and the new piece at what it was exchanged for.
  assert.deepEqual(
    (await rightsOf(s.id)).rows.map(r => [r.product_id, r.quantity, r.net, r.from_exchange]),
    [
      ['WW001', 2, 36000, null],
      ['WW005', 1, 25000, done.body.document],
    ],
  );
  // The 70 baht is in the drawer, shown with the day's exchanges; the bill's own figures stay.
  const day = (await request(`/api/days/${today()}`)).body;
  assert.deepEqual([day.expected_cash, day.net_sales], [100000 + 54000 + 7000, 54000]);
  assert.deepEqual(
    [day.exchanges.count, day.exchanges.received_cash, day.exchanges.received_qr, day.exchanges.refunded],
    [1, 7000, 0, 0],
  );
  const report = (await request(`/api/reports/sales?from=${today()}&to=${today()}`, { token: manager })).body;
  assert.deepEqual([report.total, report.exchanges.count, report.exchanges.received], [54000, 1, 7000]);
  // A bill whose goods were exchanged cannot be cancelled whole.
  assert.equal(
    (
      await request(`/api/sales/${s.uuid}/cancel`, {
        token: manager,
        body: { reason: 'ผิด', returns: [], refund: null },
      })
    ).status,
    409,
  );
  const records = (await request('/api/reconcile', { token: manager })).body;
  assert.equal(records.ok, true, JSON.stringify(records.checks.filter(k => k.bad)));
  const log = (
    await pool.query("SELECT action FROM audit_logs WHERE action LIKE 'exchange.%' ORDER BY id")
  ).rows.map(r => r.action);
  assert.deepEqual(log, [
    'exchange.requested',
    'exchange.approved',
    'exchange.goods_chosen',
    'exchange.completed',
  ]);
});

test('exchange for cheaper goods gives the difference back, from the drawer or by the manager; goods got in an exchange can be exchanged again, within a week of the first purchase', async () => {
  await pool.query("UPDATE products SET price=10000 WHERE id='WW005'");
  await request('/api/cash', { body: { type: 'opening', amount: 50000 } });
  const s = (await request('/api/sales', { body: sale({ WW001: 2 }) })).body;
  const h = (await rightsOf(s.id)).rows[0];
  // One piece (180 baht) for a cheaper one (100 baht): 80 baht goes back, from the drawer.
  const a = await approved(s, [piece(h)]);
  assert.equal((await choose(a, [{ id: 'WW005', quantity: 1 }])).body.difference, -8000);
  assert.equal((await finish(a, { difference: -8000 })).status, 400);
  assert.equal((await finish(a, { difference: -8000, cash: { received: 8000 } })).status, 400);
  const first = await finish(a, { difference: -8000, refund: { method: 'เงินสด', paid_from: 'drawer' } });
  assert.equal(first.status, 200);
  assert.deepEqual(
    [first.body.status, first.body.refund_from, /^RF-\d{5}$/.test(first.body.refund)],
    ['completed', 'drawer', true],
  );
  assert.equal((await request(`/api/days/${today()}`)).body.expected_cash, 50000 + 36000 - 8000);
  // The other piece: the manager pays the 80 baht, so the drawer is not touched (FR-19).
  const b = await approved(s, [piece(h)]);
  await choose(b, [{ id: 'WW005', quantity: 1 }]);
  // The shop owes that money back, so only the manager records it.
  const byStaff = await finish(b, { difference: -8000, refund: { method: 'เงินสด', paid_from: 'manager' } });
  assert.equal(byStaff.status, 403);
  assert.match(byStaff.body.error, /ผู้จัดการเป็นผู้บันทึก/);
  const second = await finish(
    b,
    { difference: -8000, refund: { method: 'เงินสด', paid_from: 'manager' } },
    manager,
  );
  assert.deepEqual([second.status, second.body.refund_from], [200, 'manager']);
  const day = (await request(`/api/days/${today()}`)).body;
  assert.equal(day.expected_cash, 50000 + 36000 - 8000);
  assert.deepEqual(
    [day.exchanges.count, day.exchanges.refunded, day.exchanges.refunded_by_manager],
    [2, 16000, 8000],
  );
  assert.deepEqual(
    (await request('/api/refunds?outstanding=1', { token: manager })).body.rows.map(r => [
      r.amount,
      r.paid_from,
    ]),
    [[8000, 'manager']],
  );
  // The piece the first exchange gave can be exchanged again, found by the bill or by the
  // exchange's own number; it is worth what it was exchanged for.
  const again = await rightsOf(first.body.document);
  assert.equal(again.sale.document, s.id);
  const got = again.rows.find(r => r.from_exchange === first.body.document);
  assert.deepEqual([got.product_id, got.quantity, got.net], ['WW005', 1, 10000]);
  const c = await approved(s, [piece(got)]);
  const seen = (await request(`/api/exchanges/${c}`)).body;
  assert.deepEqual([seen.previous, seen.return_value_total, seen.sale], [first.body.document, 10000, s.id]);
  // For goods at the same price nothing is paid either way.
  assert.equal((await choose(c, [{ id: 'WW005', quantity: 1 }])).body.difference, 0);
  assert.equal((await finish(c, { difference: 0, cash: { received: 100 } })).status, 400);
  assert.equal((await finish(c, { difference: 0 })).status, 200);
  assert.equal(await qty('WW005', 'shelf'), 10 - 2);
  // FR-15: the week runs from the first purchase, whatever was exchanged since. On the seventh
  // day after it a request is still taken; on the eighth it is not.
  const left = (await rightsOf(s.id)).rows.filter(r => r.free > 0);
  assert.equal(left.length, 2);
  ahead += 7 * 86400000;
  assert.equal((await rightsOf(s.id)).sale.within, true);
  assert.equal((await askExchange(s, [piece(left[0])])).status, 201);
  ahead += 86400000;
  const late = await askExchange(s, [piece(left[1])]);
  assert.equal(late.status, 409);
  assert.match(late.body.error, /เกินกำหนดเปลี่ยนสินค้า/);
  assert.equal((await rightsOf(s.id)).sale.within, false);
  const records = (await request('/api/reconcile', { token: manager })).body;
  assert.equal(records.ok, true, JSON.stringify(records.checks.filter(k => k.bad)));
});

test('giving up an exchange, or choosing other goods, frees what was kept aside; a refused request leaves the bill as it was', async () => {
  const s = (await request('/api/sales', { body: sale({ WW001: 2 }) })).body;
  const h = (await rightsOf(s.id)).rows[0];
  const x = (await askExchange(s, [piece(h, { quantity: 2 })])).body;
  // Refusing needs a reason; the pieces are the customer's to ask for again.
  assert.equal((await request(`/api/exchanges/${x.id}/reject`, { token: manager, body: {} })).status, 400);
  const no = await request(`/api/exchanges/${x.id}/reject`, {
    token: manager,
    body: { reason: 'เกินเงื่อนไขร้าน' },
  });
  assert.deepEqual([no.body.status, no.body.decision_reason], ['rejected', 'เกินเงื่อนไขร้าน']);
  assert.equal((await rightsOf(s.id)).rows[0].free, 2);
  assert.equal((await choose(x.id, [{ id: 'WW002', quantity: 1 }])).status, 409);
  // Asked again and approved: goods are kept, then the choice is changed.
  const y = await approved(s, [piece(h, { quantity: 2 })]);
  assert.equal((await choose(y, [{ id: 'WW002', quantity: 3 }])).status, 200);
  assert.deepEqual([await reserved('WW002'), await reserved('WW003')], [3, 0]);
  const changed = await choose(y, [
    { id: 'WW003', quantity: 1 },
    { id: 'WW004', quantity: 1 },
  ]);
  assert.deepEqual(
    changed.body.goods.map(g => [g.id, g.quantity, g.kept]),
    [
      ['WW003', 1, 'HELD'],
      ['WW004', 1, 'HELD'],
    ],
  );
  assert.deepEqual([await reserved('WW002'), await reserved('WW003'), await reserved('WW004')], [0, 1, 1]);
  assert.equal(
    (
      await choose(y, [
        { id: 'WW003', quantity: 1 },
        { id: 'WW003', quantity: 1 },
      ])
    ).status,
    400,
  );
  // While the exchange stands the bill cannot be cancelled whole.
  const cancelBill = () =>
    request(`/api/sales/${s.uuid}/cancel`, {
      token: manager,
      body: { reason: 'ผิด', returns: [{ id: 'WW001', location: 'box', qty: 2 }], refund: null },
    });
  assert.equal((await cancelBill()).status, 409);
  // The customer changes their mind: everything kept aside is free, nothing has moved.
  const gone = await request(`/api/exchanges/${y}/cancel`, { body: { reason: 'ลูกค้าเปลี่ยนใจ' } });
  assert.deepEqual(
    [gone.status, gone.body.status, gone.body.cancel_reason],
    [200, 'cancelled', 'ลูกค้าเปลี่ยนใจ'],
  );
  assert.deepEqual([await reserved('WW003'), await reserved('WW004')], [0, 0]);
  assert.deepEqual(
    (await pool.query('SELECT DISTINCT status FROM stock_reservations')).rows.map(r => r.status),
    ['RELEASED'],
  );
  assert.deepEqual(
    [await qty('WW003', 'shelf'), await qty('WW001', 'shelf'), await count('movements')],
    [10, 10, 1],
  );
  assert.equal((await choose(y, [{ id: 'WW003', quantity: 1 }])).status, 409);
  assert.equal((await finish(y, { difference: 0 })).status, 409);
  assert.equal((await request(`/api/exchanges/${y}/cancel`, { body: {} })).status, 409);
  assert.deepEqual((await request('/api/state')).body.exchanges, { pending: 0, approved: 0 });
  assert.equal((await rightsOf(s.id)).rows[0].free, 2);
  // With no exchange standing the bill is an ordinary bill again.
  assert.equal((await cancelBill()).status, 200);
  assert.equal((await askExchange(s, [piece(h)])).status, 409);
  const list = (await request('/api/exchanges')).body.rows;
  assert.deepEqual(
    list.map(r => r.status),
    ['cancelled', 'rejected'],
  );
  assert.equal((await request('/api/exchanges?open=1')).body.rows.length, 0);
});

test('TC-10 cancellation returns actual items once, records refund and bounded manager settlements', async () => {
  const s = (await request('/api/sales', { body: sale({ WW001: 2 }) })).body;
  const cancel = {
    reason: 'คิดเงินผิด',
    returns: [{ id: 'WW001', location: 'box', qty: 1 }],
    refund: { amount: 36000, method: 'เงินสด', paid_from: 'drawer' },
  };
  assert.equal((await request(`/api/sales/${s.uuid}/cancel`, { body: cancel })).status, 403);
  assert.equal(
    (
      await request(`/api/sales/${s.uuid}/cancel`, {
        token: manager,
        body: { ...cancel, returns: [{ id: 'WW001', location: 'box', qty: 3 }] },
      })
    ).status,
    400,
  );
  assert.equal(
    (
      await request(`/api/sales/${s.uuid}/cancel`, {
        token: manager,
        body: { ...cancel, refund: { ...cancel.refund, amount: 36001 } },
      })
    ).status,
    400,
  );
  assert.equal(
    (
      await request(`/api/sales/${s.uuid}/cancel`, {
        token: manager,
        body: { ...cancel, refund: { ...cancel.refund, method: 'พร้อมเพย์' } },
      })
    ).status,
    400,
  );
  const done = await request(`/api/sales/${s.uuid}/cancel`, { token: manager, body: cancel });
  assert.equal(done.status, 200);
  assert.equal(done.body.status, 'cancelled');
  assert.equal(await qty('WW001', 'box'), 9);
  assert.equal((await request(`/api/sales/${s.uuid}/cancel`, { token: manager, body: cancel })).status, 409);
  const h = (await request(`/api/holdings?doc=${s.id}`)).body.rows[0];
  assert.equal(h.quantity, 0);
  assert.equal((await askExchange(s, [piece(h)])).status, 409);
  // An exchanged bill cannot be cancelled as a whole.
  const s2 = (await request('/api/sales', { body: sale({ WW001: 1 }) })).body;
  const h2 = (await request(`/api/holdings?doc=${s2.id}`)).body.rows[0];
  assert.equal((await askExchange(s2, [piece(h2)])).status, 201);
  assert.equal(
    (
      await request(`/api/sales/${s2.uuid}/cancel`, {
        token: manager,
        body: { ...cancel, returns: [], refund: null },
      })
    ).status,
    409,
  );
  // Manager advance from a personal account is repaid partially, then fully, never beyond.
  const s3 = (await request('/api/sales', { body: sale({ WW003: 1 }) })).body;
  await request(`/api/sales/${s3.uuid}/cancel`, {
    token: manager,
    body: { reason: 'ผิด', returns: [], refund: { amount: 18000, method: 'เงินสด', paid_from: 'manager' } },
  });
  const advance = (await request('/api/refunds?outstanding=1', { token: manager })).body.rows;
  assert.equal(advance.length, 1);
  const settle = amount =>
    request(`/api/refunds/${advance[0].id}/settle`, {
      token: manager,
      body: { amount, paid_from: 'drawer' },
    });
  assert.equal((await settle(9000)).body.settled, 9000);
  assert.equal((await settle(9001)).status, 409);
  assert.equal((await settle(9000)).body.settled, 18000);
  assert.equal((await request('/api/refunds?outstanding=1', { token: manager })).body.rows.length, 0);
  // The records still agree with each other after money moved between received, bill and refund.
  assert.deepEqual(
    (await reconcile(pool)).checks.filter(k => k.bad).map(k => k.key),
    [],
  );
});

test('TC-05 cash drawer and day close keep revisions and a correct expected cash', async () => {
  // Before the opening float is recorded the drawer holds nothing by the records.
  const early = await request('/api/cash', {
    token: manager,
    body: { type: 'out', amount: 100, reason: 'ค่าน้ำแข็ง' },
  });
  assert.equal(early.status, 409);
  assert.match(early.body.error, /นับเงินต้น/);
  assert.equal((await request('/api/cash', { body: { type: 'opening', amount: 100000 } })).status, 201);
  assert.equal((await request('/api/cash', { body: { type: 'opening', amount: 1 } })).status, 409);
  assert.equal(
    (await request('/api/cash', { token: manager, body: { type: 'out', amount: 2000 } })).status,
    400,
  );
  // Nothing is recorded as "money in" by itself, by anyone: the manager's own money goes in as a
  // top-up, which the shop owes back.
  const direct = await request('/api/cash', {
    token: manager,
    body: { type: 'in', amount: 5000, reason: 'แลกเหรียญ' },
  });
  assert.equal(direct.status, 400);
  assert.match(direct.body.error, /ผู้จัดการเติมเงินเข้าลิ้นชัก/);
  assert.equal(
    (await request('/api/change-fund/top-up', { token: manager, body: { amount: 5000 } })).status,
    201,
  );
  await request('/api/cash', { token: manager, body: { type: 'out', amount: 2000, reason: 'ค่าน้ำแข็ง' } });
  // 100,000 + 5,000 - 2,000 = 103,000 in the drawer: one satang more cannot be taken out.
  const over = await request('/api/cash', {
    token: manager,
    body: { type: 'out', amount: 103001, reason: 'ฝากธนาคาร' },
  });
  assert.equal(over.status, 409);
  assert.match(over.body.error, /1030\.00 บาท/);
  const s = (await request('/api/sales', { body: sale({ WW001: 1 }) })).body;
  await request('/api/sales', {
    body: sale({ WW002: 1 }, { method: 'พร้อมเพย์', received: 18000, confirmed: true }),
  });
  await request(`/api/sales/${s.uuid}/cancel`, {
    token: manager,
    body: { reason: 'ผิด', returns: [], refund: { amount: 18000, method: 'เงินสด', paid_from: 'drawer' } },
  });
  const d = today();
  // Everyone may look at a round; today's is still being traded in and cannot be counted.
  const live = await request(`/api/days/${d}`);
  assert.equal(live.status, 200);
  assert.deepEqual(
    [live.body.expected_cash, live.body.net_sales, live.body.business.is_open, live.body.round.status],
    [103000, 18000, true, 'OPEN'],
  );
  assert.equal(live.body.round.closes_at, closesAt(d).toISOString());
  for (const token of [staff, manager]) {
    const early = await request(`/api/days/${d}/count`, { token, body: { counted_cash: 103000 } });
    assert.equal(early.status, 409);
    assert.match(early.body.error, /ระบบปิดรอบเองเวลา 17:00/);
  }
  assert.deepEqual((await request('/api/days')).body.rows, []);
  // 17:00 passes: the system has closed the round. Nobody started or closed anything.
  passClose();
  const day = (await request('/api/state')).body.day;
  assert.deepEqual([day.open, day.closes_at], [nextDay(d), closesAt(nextDay(d)).toISOString()]);
  const waiting = (await request('/api/days')).body;
  assert.deepEqual(
    [waiting.to_count, waiting.to_confirm, waiting.rows.map(r => [r.date, r.status])],
    [1, 0, [[d, 'AUTO_CLOSED']]],
  );
  // What is sold from now on is the next day's; the drawer is carried by the records until counted.
  assert.equal((await request('/api/sales', { body: sale({ WW003: 1 }, { received: 18000 }) })).status, 201);
  assert.equal(
    (await request('/api/change-fund/top-up', { token: manager, body: { amount: 100 } })).status,
    201,
  );
  assert.equal(
    (await request('/api/cash', { token: manager, body: { type: 'out', amount: 100, reason: 'แลกเหรียญ' } }))
      .status,
    201,
  );
  let next = (await request(`/api/days/${nextDay(d)}`, { token: manager })).body;
  assert.deepEqual(
    [next.cash.start, next.cash.start_source, next.cash.sales, next.expected_cash, next.business.is_open],
    [103000, 'carried', 18000, 121000, true],
  );
  // The closed round is counted by staff: the system says what it expected and the difference.
  assert.equal(
    (await request(`/api/days/${d}/count`, { body: { counted_cash: 102500, confirm: true } })).status,
    403,
  );
  // A figure the counter was shown that is no longer the system's is refused.
  assert.equal(
    (await request(`/api/days/${d}/count`, { body: { counted_cash: 102500, expected_cash: 1 } })).status,
    409,
  );
  const first = await request(`/api/days/${d}/count`, {
    body: { counted_cash: 102000, expected_cash: 103000 },
  });
  assert.deepEqual(
    [first.status, first.body.revision, first.body.difference, first.body.status, first.body.confirmed_at],
    [201, 1, -1000, 'COUNTED', null],
  );
  // Counted wrongly: it is counted again before the manager confirms, and both counts are kept.
  const again = await request(`/api/days/${d}/count`, { token: staff2, body: { counted_cash: 102500 } });
  assert.deepEqual([again.status, again.body.revision, again.body.difference], [201, 2, -500]);
  const counted = (await request('/api/days')).body;
  assert.deepEqual(
    [counted.to_count, counted.to_confirm, counted.rows[0].status, counted.rows[0].counted_by],
    [0, 1, 'COUNTED', 'Second'],
  );
  // The manager's confirmation is a record of its own, of the count the manager looked at.
  assert.equal((await request(`/api/days/${d}/confirm`, { body: { revision: 2 } })).status, 403);
  const stale = await request(`/api/days/${d}/confirm`, { token: manager, body: { revision: 1 } });
  assert.equal(stale.status, 409);
  assert.match(stale.body.error, /นับเงินใหม่/);
  const confirmed = await request(`/api/days/${d}/confirm`, { token: manager, body: { revision: 2 } });
  assert.deepEqual([confirmed.status, confirmed.body.status], [200, 'CONFIRMED']);
  assert.equal(
    (await request(`/api/days/${d}/confirm`, { token: manager, body: { revision: 2 } })).status,
    409,
  );
  const late = await request(`/api/days/${d}/count`, { token: manager, body: { counted_cash: 103000 } });
  assert.equal(late.status, 409);
  assert.match(late.body.error, /ยืนยันยอดของรอบนี้แล้ว/);
  assert.deepEqual(
    (await pool.query("SELECT action FROM audit_logs WHERE action LIKE 'day.%' ORDER BY id")).rows.map(
      r => r.action,
    ),
    ['day.counted', 'day.counted', 'day.confirmed'],
  );
  // The next day now starts with what was really in the drawer.
  next = (await request(`/api/days/${nextDay(d)}`, { token: manager })).body;
  assert.deepEqual(
    [next.cash.start, next.cash.sales, next.expected_cash, next.business.is_open, next.business.closed],
    [102500, 18000, 120500, true, false],
  );
  const kept = (await request(`/api/days/${d}`, { token: manager })).body;
  assert.deepEqual(
    [kept.expected_cash, kept.changed_since_close, kept.business.is_open, kept.business.closed],
    [103000, false, false, true],
  );
  assert.deepEqual(
    [kept.round.status, kept.round.counted_cash, kept.round.difference, kept.round.counted_by],
    ['CONFIRMED', 102500, -500, 'Second'],
  );
  assert.ok(kept.round.confirmed_by && kept.round.confirmed_at);
  assert.deepEqual(
    kept.closes.map(c => [c.revision, c.counted_cash, c.difference, c.confirmed_at === null]),
    [
      [2, 102500, -500, false],
      [1, 102000, -1000, true],
    ],
  );
  assert.equal(
    (await request('/api/reports/day', { token: manager })).body.rows.find(r => r.method === 'เงินสด').total,
    '18000',
  );
  // A round that has not come yet cannot be counted.
  assert.equal(
    (
      await request(`/api/days/${nextDay(nextDay(d))}/count`, {
        token: manager,
        body: { counted_cash: 0 },
      })
    ).status,
    409,
  );
  // A bill of the confirmed round is cancelled later: the page says that round's figures changed;
  // the money that moves is recorded in the round it moves in.
  const old = (await request('/api/sales?limit=10')).body.rows.find(r => r.lines[0].id === 'WW002');
  assert.equal(
    (
      await request(`/api/sales/${old.uuid}/cancel`, {
        token: manager,
        body: { reason: 'ผิด', returns: [], refund: null },
      })
    ).status,
    200,
  );
  assert.equal((await request(`/api/days/${d}`, { token: manager })).body.changed_since_close, true);
  // The next round closes in its turn; the manager counts and confirms in one step.
  passClose();
  assert.equal((await request('/api/state')).body.day.open, nextDay(nextDay(d)));
  const end = await request(`/api/days/${nextDay(d)}/count`, {
    token: manager,
    body: { counted_cash: 120500, confirm: true },
  });
  assert.deepEqual(
    [end.status, end.body.revision, end.body.difference, end.body.status],
    [201, 1, 0, 'CONFIRMED'],
  );
  assert.ok(end.body.confirmed_at);
  // Selling goes on in the round after it, with nothing to start.
  assert.equal((await request('/api/sales', { body: sale({ WW004: 1 }) })).status, 201);
  assert.equal((await request(`/api/days/${nextDay(nextDay(d))}`)).body.cash.start, 120500);
});

test('the round is cut at 17:00 Bangkok time: sold at 16:59 is that day, sold at 17:00 is the next', async () => {
  const at = iso => {
    ahead = new Date(iso).getTime() - Date.now();
  };
  const booked = async uuid =>
    (await pool.query('SELECT business_date::text AS d FROM sales WHERE id=$1', [uuid])).rows[0].d;
  at('2031-03-14T16:59:30+07:00');
  assert.equal(today(), '2031-03-14');
  const before = (await request('/api/sales', { body: sale({ WW001: 1 }) })).body;
  at('2031-03-14T17:00:00+07:00');
  assert.equal(today(), '2031-03-15');
  const after = (await request('/api/sales', { body: sale({ WW002: 1 }) })).body;
  assert.deepEqual([await booked(before.uuid), await booked(after.uuid)], ['2031-03-14', '2031-03-15']);
  // Midnight changes nothing, and neither does opening the shop in the morning.
  for (const moment of [
    '2031-03-14T23:59:00+07:00',
    '2031-03-15T00:01:00+07:00',
    '2031-03-15T10:00:00+07:00',
  ]) {
    at(moment);
    assert.equal(today(), '2031-03-15', moment);
  }
  const state = (await request('/api/state')).body.day;
  assert.deepEqual(
    [state.open, state.today, state.closes_at],
    ['2031-03-15', '2031-03-15', new Date('2031-03-15T17:00:00+07:00').toISOString()],
  );
  // Staff count a closed round without the figures of the records.
  const blind = (await request('/api/days/2031-03-14')).body;
  assert.deepEqual(
    [blind.blind, blind.round.status, blind.expected_cash, blind.net_sales, blind.entries],
    [true, 'AUTO_CLOSED', undefined, undefined, undefined],
  );
  // Nor can they work it out from what the drawer of the open round began with.
  const openRound = (await request('/api/days/2031-03-15')).body;
  assert.deepEqual([openRound.expected_cash, openRound.cash], [null, null]);
  assert.ok(!openRound.items.some(i => i.category === 'cash_carried'));
  assert.equal((await request('/api/cash?date=2031-03-14')).body.expected_cash, null);
  assert.equal(typeof (await request('/api/days/2031-03-15', { token: manager })).body.expected_cash, 'number');
  const first = (await request('/api/days/2031-03-14', { token: manager })).body,
    second = (await request('/api/days/2031-03-15')).body;
  assert.deepEqual(
    [first.net_sales, first.round.status, first.business.closed],
    [18000, 'AUTO_CLOSED', true],
  );
  assert.deepEqual([second.net_sales, second.round.status, second.business.is_open], [18000, 'OPEN', true]);
  // Money put in the drawer after 17:00 is the next round's as well.
  at('2031-03-15T17:20:00+07:00');
  const entry = await request('/api/change-fund/top-up', { token: manager, body: { amount: 500 } });
  assert.equal(entry.status, 201);
  assert.deepEqual(
    (
      await pool.query(
        'SELECT business_date::text AS d,type,amount FROM cash_movements ORDER BY id DESC LIMIT 1',
      )
    ).rows,
    [{ d: '2031-03-16', type: 'in', amount: 500 }],
  );
});

test('TC-11 a stock count made while the shop is open applies the difference to current stock once and never goes negative', async () => {
  const k = await request('/api/counts', { body: { location: 'shelf', items: ['WW001', 'WW002'] } });
  assert.equal(k.status, 201);
  assert.deepEqual(
    k.body.items.map(i => i.system),
    [10, 10],
  );
  // Nothing is held: selling goes on while counting (owner, 2026-10-22).
  assert.equal(
    (await request('/api/sales', { body: sale({ WW001: 1 }, { location: 'shelf' }) })).status,
    201,
  );
  // A SKU at a place is in one open count at a time.
  assert.equal((await request('/api/counts', { body: { location: 'shelf', items: ['WW001'] } })).status, 409);
  assert.equal((await request('/api/counts', { body: { location: 'box', items: ['WW001'] } })).status, 201);
  assert.equal(
    (
      await request(`/api/counts/${k.body.id}/submit`, {
        token: staff2,
        body: { counted: { WW001: 8, WW002: 10 } },
      })
    ).status,
    403,
  );
  assert.equal(
    (await request(`/api/counts/${k.body.id}/submit`, { body: { counted: { WW001: 8 } } })).status,
    400,
  );
  // WW001 was counted after the sale (9 in the system then, 8 found); WW002 an hour ago.
  const sent = await request(`/api/counts/${k.body.id}/submit`, {
    body: { counted: { WW001: 8, WW002: 10 }, ages: { WW001: 0, WW002: 3600000 } },
  });
  assert.equal(sent.status, 200);
  assert.deepEqual(
    sent.body.items.map(i => [i.id, i.system, i.counted]),
    [
      ['WW001', 9, 8],
      ['WW002', 10, 10],
    ],
  );
  assert.equal(
    (await request('/api/sales', { body: sale({ WW001: 1 }, { location: 'shelf' }) })).status,
    201,
  ); // sold after it was counted
  assert.equal(
    (await request(`/api/counts/${k.body.id}/approve`, { body: { reason: 'นับจริง' } })).status,
    403,
  );
  assert.equal(
    (await request(`/api/counts/${k.body.id}/approve`, { token: manager, body: { reason: 'นับจริง' } }))
      .status,
    200,
  );
  assert.equal(await qty('WW001', 'shelf'), 7); // 10 - 1 before - 1 after the count - 1 missing
  assert.equal(await qty('WW002', 'shelf'), 10);
  assert.equal(
    (await request(`/api/counts/${k.body.id}/approve`, { token: manager, body: { reason: 'ซ้ำ' } })).status,
    409,
  );
  assert.equal(await count('stock_adjustments'), 1);
  const n = await request('/api/counts', { body: { location: 'box', items: ['WW003'] } });
  await request(`/api/counts/${n.body.id}/submit`, { body: { counted: { WW003: 0 } } });
  await request('/api/sales', { body: sale({ WW003: 9 }) });
  assert.equal(
    (await request(`/api/counts/${n.body.id}/approve`, { token: manager, body: { reason: 'หาย' } })).status,
    409,
  );
  assert.equal(await qty('WW003', 'box'), 1);
  assert.equal(
    (await request(`/api/counts/${n.body.id}/reject`, { token: manager, body: { reason: 'นับใหม่' } }))
      .status,
    200,
  );
});

test('NFR-07 evidence is private to its uploader and managers', async () => {
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), randomBytes(64)]);
  const upload = (token, bytes, type = 'image/jpeg') =>
    fetch(`${base}/api/evidence`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': type },
      body: bytes,
    });
  assert.equal((await upload(staff, Buffer.from('not an image'))).status, 400);
  assert.equal((await upload(staff, jpeg, 'image/png')).status, 400);
  const created = await upload(staff, jpeg);
  assert.equal(created.status, 201);
  const { id } = await created.json();
  const read = token =>
    fetch(`${base}/api/evidence/${id}`, token ? { headers: { Authorization: `Bearer ${token}` } } : {});
  assert.equal((await read(null)).status, 401);
  assert.equal((await read(staff2)).status, 404);
  const own = await read(staff);
  assert.equal(own.status, 200);
  assert.equal(own.headers.get('cache-control'), 'private, no-store');
  assert.deepEqual(Buffer.from(await (await read(manager)).arrayBuffer()), jpeg);
  assert.equal(
    (
      await request('/api/legacy-receipts', {
        token: staff2,
        body: {
          paper_no: '9',
          sold_on: '2026-01-01',
          evidence_id: id,
          items: [{ id: 'WW001', qty: 1, price: 18000, net: 18000 }],
        },
      })
    ).status,
    404,
  );
});

test('TC-07 activity lists stock and audited actions for managers with stable paging', async () => {
  await request('/api/sales', { body: sale({ WW001: 1, WW002: 1, WW003: 1 }) });
  await request('/api/cash', { body: { type: 'opening', amount: 0 } });
  assert.equal((await request('/api/activity')).status, 403);
  const seen = [];
  let next = null;
  do {
    const page = (
      await request(`/api/activity?limit=2${next ? `&before=${encodeURIComponent(next)}` : ''}`, {
        token: manager,
      })
    ).body;
    seen.push(...page.rows.map(r => `${r.kind}${r.id}`));
    next = page.next;
  } while (next);
  const denials = (await pool.query("SELECT id FROM audit_logs WHERE action='access.denied' AND details->>'route'='/api/activity'")).rows;
  assert.equal(denials.length, 1);
  assert.ok(seen.includes('audit' + denials[0].id));
  assert.equal(seen.length, 5);
  assert.equal(new Set(seen).size, 5);
});

test('NFR-02 two exchanges cannot keep the last piece on the shelf aside twice', async () => {
  await pool.query("UPDATE stock SET quantity=1 WHERE product_id='WW002' AND location='shelf'");
  const ids = [];
  for (let i = 0; i < 2; i++) {
    const s = (await request('/api/sales', { body: sale({ WW001: 1 }) })).body;
    ids.push(await approved(s, [piece((await rightsOf(s.id)).rows[0])]));
  }
  const results = await Promise.all(ids.map(id => choose(id, [{ id: 'WW002', quantity: 1 }])));
  assert.deepEqual(results.map(r => r.status).sort(), [200, 409]);
  assert.deepEqual([await qty('WW002', 'shelf'), await reserved('WW002')], [1, 1]);
  // The one that has it finishes; the piece is gone and nothing is kept any more.
  const winner = ids[results.findIndex(r => r.status === 200)];
  assert.equal((await finish(winner, { difference: 0 })).status, 200);
  assert.deepEqual([await qty('WW002', 'shelf'), await reserved('WW002')], [0, 0]);
});

test('cancellation and a concurrent exchange request cannot both succeed', async () => {
  const s = (await request('/api/sales', { body: sale() })).body;
  const h = (await request(`/api/holdings?doc=${s.id}`)).body.rows[0];
  const blocker = await pool.connect();
  let cancellation, exchange;
  try {
    await blocker.query('BEGIN');
    await blocker.query("SELECT 1 FROM stock WHERE product_id='WW001' AND location='box' FOR UPDATE");
    cancellation = request(`/api/sales/${s.uuid}/cancel`, {
      token: manager,
      body: {
        reason: 'concurrent test',
        returns: [{ id: 'WW001', location: 'box', qty: 1 }],
        refund: null,
      },
    });
    await waitUntil(
      async () =>
        (
          await pool.query(
            "SELECT 1 FROM pg_stat_activity WHERE wait_event_type='Lock' AND query LIKE 'SELECT quantity FROM stock%'",
          )
        ).rowCount > 0,
    );
    exchange = askExchange(s, [piece(h)]);
    await waitUntil(
      async () =>
        (await count('exchanges')) > 0 ||
        (
          await pool.query(
            "SELECT 1 FROM pg_stat_activity WHERE wait_event_type='Lock' AND query LIKE 'SELECT 1 FROM sales%'",
          )
        ).rowCount > 0,
    );
  } finally {
    await blocker.query('ROLLBACK');
    blocker.release();
  }
  const results = await Promise.all([cancellation, exchange]);
  assert.deepEqual(
    results.map(r => r.status),
    [200, 409],
  );
  assert.equal(await count('exchanges'), 0);
  assert.equal(await qty('WW001', 'box'), 10);
});

test('received money survives a failed sale, funds one bill, and refunds only its remaining balance', async () => {
  // Nobody records money by hand (owner, 2026-10-24); money received is in the ledger already, and
  // anyone at the till sees it and may make its bill.
  assert.equal(
    (await request('/api/payments', { token: manager, body: { amount: 36000, method: 'เงินสด', note: 'x' } }))
      .status,
    404,
  );
  const { id } = await receivedMoney(36000, 'เงินสด', 'received');
  assert.ok((await request('/api/payments', { token: staff2 })).body.rows.some(r => r.id === id));
  // What is left of the money, and its entries, read from the ledger.
  const money = async () => {
    const entries = (
      await pool.query('SELECT account,amount FROM payment_allocations WHERE payment_id=$1', [id])
    ).rows;
    const available = entries.filter(e => e.account === 'unallocated').reduce((n, e) => n + e.amount, 0);
    return { available, entries };
  };
  assert.equal(
    (await request('/api/sales', { body: sale({ WW001: 11 }, { payment_record_id: id }) })).status,
    409,
  );
  assert.equal((await money()).available, 36000);
  assert.equal((await request(`/api/days/${today()}`, { token: manager })).body.expected_cash, 36000);
  const s = await request('/api/sales', {
    body: sale({ WW001: 1 }, { payment_record_id: id, received: 18000 }),
  });
  assert.equal(s.status, 201);
  assert.equal((await money()).available, 18000);
  assert.equal((await request(`/api/days/${today()}`, { token: manager })).body.expected_cash, 36000);
  const refund = {
    payment_record_id: id,
    amount: 18000,
    method: 'เงินสด',
    paid_from: 'drawer',
    reason: 'Return unused money',
  };
  // Staff give money back only as cash from the drawer (SRS T02 FR-05): not from the manager's own.
  assert.equal((await request('/api/refunds', { body: { ...refund, paid_from: 'manager' } })).status, 403);
  const race = await Promise.all([
    request('/api/refunds', { token: manager, body: refund }),
    request('/api/refunds', { token: manager, body: refund }),
  ]);
  assert.deepEqual(race.map(r => r.status).sort(), [201, 409]);
  const p = await money();
  assert.equal(p.available, 0);
  assert.equal(
    p.entries.reduce((sum, e) => sum + e.amount, 0),
    36000,
  );
  assert.equal((await request(`/api/days/${today()}`, { token: manager })).body.expected_cash, 18000);
  assert.equal(
    (await request('/api/sales', { body: sale({ WW001: 1 }, { payment_record_id: id, received: 18000 }) }))
      .status,
    409,
  );
  assert.equal(await count('sales'), 1);
  await assert.rejects(
    () => pool.query('UPDATE payment_records SET amount=1 WHERE id=$1', [id]),
    /append only/,
  );
  await assert.rejects(
    () => pool.query('DELETE FROM payment_allocations WHERE payment_id=$1', [id]),
    /append only/,
  );
  // The records still agree with each other after money moved between received, bill and refund.
  assert.deepEqual(
    (await reconcile(pool)).checks.filter(k => k.bad).map(k => k.key),
    [],
  );
});

test('sale cancellation moves ledger value to refund without counting the money twice', async () => {
  const s = (await request('/api/sales', { body: sale() })).body;
  const p = (await pool.query('SELECT payment_record_id FROM sales WHERE id=$1', [s.uuid])).rows[0]
    .payment_record_id;
  assert.equal(
    (
      await request(`/api/sales/${s.uuid}/cancel`, {
        token: manager,
        body: {
          reason: 'wrong',
          returns: [],
          refund: { amount: 18000, method: 'เงินสด', paid_from: 'drawer' },
        },
      })
    ).status,
    200,
  );
  const entries = (
    await pool.query('SELECT account,amount FROM payment_allocations WHERE payment_id=$1', [p])
  ).rows;
  const sum = account => entries.filter(e => e.account === account).reduce((n, e) => n + e.amount, 0);
  assert.equal(sum('unallocated'), 0);
  assert.equal(sum('sale'), 0);
  assert.equal(sum('refund'), 18000);
  assert.equal((await request(`/api/days/${today()}`, { token: manager })).body.expected_cash, 0);
  // The records still agree with each other after money moved between received, bill and refund.
  assert.deepEqual(
    (await reconcile(pool)).checks.filter(k => k.bad).map(k => k.key),
    [],
  );
});

test('the drawer is counted once and then carried from day to day', async () => {
  const actor = (await pool.query("SELECT id FROM users WHERE username='02'")).rows[0].id;
  const d0 = today(),
    d1 = prevDay(d0),
    d2 = prevDay(d1);
  const cash = (date, type, amount) =>
    pool.query(
      "INSERT INTO cash_movements(business_date,type,amount,reason,actor) VALUES($1,$2,$3,'ทดสอบ',$4)",
      [date, type, amount, actor],
    );
  const of = async date => (await request(`/api/days/${date}`, { token: manager })).body;
  // Never counted: the day starts from nothing and says so, and the first count is still due.
  let s = await of(d0);
  assert.deepEqual([s.cash.start_source, s.cash.start, s.expected_cash], ['none', 0, 0]);
  assert.equal((await request('/api/cash')).body.opening_needed, true);
  // Counted two days ago; nobody has counted that round or the next. Today still starts with
  // the count plus everything recorded since.
  await cash(d2, 'opening', 100000);
  await cash(d2, 'in', 5000);
  await cash(d1, 'out', 2000);
  s = await of(d1);
  assert.deepEqual(
    [s.cash.start_source, s.cash.start_from, s.cash.start, s.expected_cash],
    ['carried', d2, 105000, 103000],
  );
  s = await of(d0);
  assert.deepEqual(
    [s.cash.start_source, s.cash.start_from, s.cash.start, s.expected_cash],
    ['carried', d2, 103000, 103000],
  );
  assert.deepEqual(
    s.items.find(i => i.category === 'cash_carried'),
    { category: 'cash_carried', method: '-', count: 1, amount: 103000 },
  );
  // Yesterday's round is counted 5 baht short: today starts with what was counted. Nothing has
  // to be started: today's round has been running since 17:00 yesterday.
  const closed = await request(`/api/days/${d1}/count`, { body: { counted_cash: 102500 } });
  assert.deepEqual(
    [closed.status, closed.body.expected_cash, closed.body.difference, closed.body.status],
    [201, 103000, -500, 'COUNTED'],
  );
  s = await of(d0);
  assert.deepEqual([s.cash.start_from, s.cash.start, s.business.is_open], [d1, 102500, true]);
  // Money recorded on yesterday after its count (an entry made directly) is not lost, and
  // the page says yesterday's figures changed.
  await cash(d1, 'in', 1000);
  assert.equal((await of(d1)).changed_since_close, true);
  assert.equal((await of(d0)).cash.start, 103500);
  // Today's own entries: the net of the day and the list of what happened.
  assert.equal(
    (
      await request('/api/cash', {
        token: manager,
        body: { type: 'out', amount: 103501, reason: 'ซื้อสินค้าเพิ่ม' },
      })
    ).status,
    409,
  );
  assert.equal(
    (
      await request('/api/cash', {
        token: manager,
        body: { type: 'out', amount: 3500, reason: 'ซื้อสินค้าเพิ่ม' },
      })
    ).status,
    201,
  );
  assert.equal((await request('/api/sales', { body: sale({ WW001: 1 }) })).status, 201);
  s = await of(d0);
  assert.deepEqual(s.cash, {
    start: 103500,
    start_source: 'carried',
    start_from: d1,
    sales: 18000,
    sales_received: 1000000,
    sales_change: 982000,
    sales_bills: 1,
    other_in: 0,
    out: 3500,
    net: 14500,
    adjust_in: 0,
    adjust_out: 0,
  });
  assert.equal(s.expected_cash, 118000);
  assert.deepEqual(
    s.entries.map(e => [e.kind, e.amount, e.note, e.actor]),
    [['cash_out', -3500, 'ซื้อสินค้าเพิ่ม', 'ผู้จัดการ']],
  );
  // The float was counted once. Counting again would replace the carried figure, which is an
  // adjustment: nobody can do it that way, and the staff page is told no count is due.
  for (const token of [staff, manager]) {
    const again = await request('/api/cash', { token, body: { type: 'opening', amount: 90000 } });
    assert.equal(again.status, 409);
    assert.match(again.body.error, /นับเงินต้นได้ครั้งเดียว/);
  }
  assert.equal((await request('/api/cash')).body.opening_needed, false);
  assert.equal((await of(d0)).expected_cash, 118000);
  // Real cash that differs is the manager's adjustment, shown apart.
  assert.equal(
    (
      await request('/api/cash', {
        body: { type: 'out', amount: 13500, reason: 'ปรับยอดให้ตรงเงินจริง', adjustment: true },
      })
    ).status,
    403,
  );
  assert.equal(
    (
      await request('/api/cash', {
        token: manager,
        body: { type: 'out', amount: 13500, reason: 'ปรับยอดให้ตรงเงินจริง', adjustment: true },
      })
    ).status,
    201,
  );
  s = await of(d0);
  assert.deepEqual(
    [s.cash.start_source, s.cash.start, s.expected_cash, s.cash.adjust_out],
    ['carried', 103500, 104500, 13500],
  );
  // After 17:00 today's round is counted, and its figure is what tomorrow starts with.
  passClose();
  assert.equal(
    (
      await request(`/api/days/${d0}/count`, {
        token: manager,
        body: { counted_cash: 104500, confirm: true },
      })
    ).body.difference,
    0,
  );
  const tomorrow = await of(nextDay(d0));
  assert.deepEqual(
    [tomorrow.business.is_open, tomorrow.cash.start_from, tomorrow.cash.start],
    [true, d0, 104500],
  );
});

test("suppliers are kept by everyone; taking one out of use is the manager's", async () => {
  const fresh = { code: 'bc', name: 'BCS', contact_name: 'คุณสมชาย', phone: '053-000000' };
  assert.equal((await request('/api/suppliers', { token: null, body: fresh })).status, 401);
  for (const [code, why] of [
    ['B', /2–6 ตัว/],
    ['TOO-LONG', /2–6 ตัว/],
    ['บีซี', /2–6 ตัว/],
  ])
    assert.match((await request('/api/suppliers', { body: { ...fresh, code } })).body.error, why);
  // Staff add a supplier; the code is kept in capitals and is taken once.
  const made = await request('/api/suppliers', { body: fresh });
  assert.deepEqual(
    [made.status, made.body.code, made.body.name, made.body.active, made.body.version],
    [201, 'BC', 'BCS', true, 1],
  );
  assert.equal((await request('/api/suppliers', { body: { ...fresh, name: 'อีกราย' } })).status, 409);
  // Staff correct how to reach the supplier; a change made on another device meanwhile is refused.
  const edit = { name: 'BCS สปอร์ต', contact_name: 'คุณสมศรี', phone: '081-0000000', address: 'เชียงใหม่' };
  const edited = await request(`/api/suppliers/${made.body.id}/update`, { body: { ...edit, version: 1 } });
  assert.deepEqual([edited.status, edited.body.name, edited.body.version], [200, 'BCS สปอร์ต', 2]);
  assert.equal(
    (await request(`/api/suppliers/${made.body.id}/update`, { body: { ...edit, version: 1 } })).status,
    409,
  );
  // The code starts the codes of that supplier's products: it does not change.
  assert.equal(
    (await request(`/api/suppliers/${made.body.id}/update`, { body: { ...edit, code: 'BX', version: 2 } }))
      .status,
    400,
  );
  // Taking a supplier out of use is the manager's; goods cannot be received from it then.
  assert.equal(
    (await request(`/api/suppliers/${made.body.id}/update`, { body: { ...edit, active: false, version: 2 } }))
      .status,
    403,
  );
  const closed = await request(`/api/suppliers/${made.body.id}/update`, {
    token: manager,
    body: { ...edit, active: false, version: 2 },
  });
  assert.deepEqual([closed.status, closed.body.active], [200, false]);
  const refused = await request('/api/stock/receipts', {
    body: { supplier_id: made.body.id, items: [{ id: 'WW001', location: 'box', quantity: 1 }] },
  });
  assert.equal(refused.status, 409);
  assert.match(refused.body.error, /ปิดใช้งาน/);
  const list = (await request('/api/suppliers')).body.rows;
  assert.deepEqual(
    list.map(s => [s.code, s.active, s.receipts, s.unpaid]),
    [
      ['TS', true, 0, 0],
      ['BC', false, 0, 0],
    ],
  );
  await pool.query("DELETE FROM suppliers WHERE code='BC'");
});

test("goods come in from a supplier at a purchase price; paying is the manager's record, apart", async () => {
  const d = today();
  const of = async () => (await request(`/api/days/${d}`, { token: manager })).body;
  await request('/api/cash', { body: { type: 'opening', amount: 100000 } });
  // A receipt must name its supplier and what each piece was bought for.
  const items = [
    { id: 'WW001', location: 'box', quantity: 5, unit_cost: 12000 },
    { id: 'WW002', location: 'shelf', quantity: 2, unit_cost: 15000 },
  ];
  for (const bad of [
    { supplier_id: undefined, items },
    { supplier_id: randomUUID(), items },
    { items: [{ id: 'WW001', location: 'box', quantity: 5 }], raw: true },
    { items: [{ ...items[0], unit_cost: -1 }] },
    { items, paid_cash: 60000 },
    { items, supplier_ref: 'INV-77' },
    // One item, one price in a receipt.
    { items: [items[0], { id: 'WW001', location: 'shelf', quantity: 1, unit_cost: 11000 }] },
  ]) {
    const { raw, ...body } = bad;
    const r = raw
      ? await fetch(`${base}/api/stock/receipts`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'Idempotency-Key': randomUUID(),
            Authorization: `Bearer ${staff}`,
            'X-App-Version': MIN_APP,
          },
          body: JSON.stringify({ supplier_id: supplier, ...body }),
        })
      : await request('/api/stock/receipts', { body });
    assert.ok([400, 404].includes(r.status), JSON.stringify(bad).slice(0, 80));
  }
  assert.equal(await qty('WW001', 'box'), 10);
  const got = await request('/api/stock/receipts', { body: { supplier_invoice_no: 'INV-77', items } });
  assert.deepEqual(
    [got.status, got.body.number, got.body.total_cost, got.body.status, got.body.supplier.code],
    [201, 'GR-00001', 90000, 'UNPAID', 'TS'],
  );
  // Receiving moves no money: the drawer is as it was.
  let s = await of();
  assert.deepEqual(
    [s.stock_in.receipts, s.stock_in.pieces, s.stock_in.cost, s.cash.out, s.expected_cash],
    [1, 7, 90000, 0, 100000],
  );
  assert.deepEqual(
    [s.stock_in.rows[0].supplier, s.stock_in.rows[0].supplier_invoice_no, s.stock_in.rows[0].total_cost],
    ['ผู้ขายทดสอบ', 'INV-77', 90000],
  );
  assert.deepEqual(
    s.stock_in.rows[0].items.map(i => [i.id, i.location, i.quantity]),
    [
      ['WW001', 'box', 5],
      ['WW002', 'shelf', 2],
    ],
  );
  const id = got.body.id;
  // Paying: staff cannot; more than is owed, or more cash than the drawer holds, is refused.
  const pay = (amount, channel = 'drawer', extra = {}) =>
    request('/api/suppliers/payments', {
      token: manager,
      body: { receipt_id: id, amount, channel, ...extra },
    });
  assert.equal(
    (await request('/api/suppliers/payments', { body: { receipt_id: id, amount: 1000, channel: 'drawer' } }))
      .status,
    403,
  );
  assert.equal((await pay(90001, 'transfer')).status, 409);
  await request('/api/cash', { token: manager, body: { type: 'out', amount: 50000, reason: 'ฝากธนาคาร' } });
  const dry = await pay(60000);
  assert.equal(dry.status, 409);
  assert.match(dry.body.error, /ลิ้นชัก/);
  // Part in cash from the drawer, the rest by transfer: the receipt goes from unpaid to paid.
  const first = await pay(30000);
  assert.deepEqual(
    [first.status, first.body.number, first.body.paid, first.body.unpaid, first.body.status],
    [201, 'SP-00001', 30000, 60000, 'PARTIAL'],
  );
  s = await of();
  assert.deepEqual([s.cash.out, s.expected_cash], [80000, 20000]);
  // The drawer entry names the payment and cannot be cancelled on its own.
  const entry = s.entries.find(e => e.reference === 'SP-00001');
  assert.deepEqual(
    [entry.kind, entry.amount, entry.note],
    ['cash_out', -30000, 'จ่ายผู้ขาย ผู้ขายทดสอบ · GR-00001'],
  );
  const alone = await request(`/api/cash/${entry.id}/reverse`, { token: manager, body: {} });
  assert.equal(alone.status, 409);
  assert.match(alone.body.error, /SP-00001/);
  const second = await pay(60000, 'transfer', { reference_no: 'KB-778899' });
  assert.deepEqual([second.status, second.body.unpaid, second.body.status], [201, 0, 'PAID']);
  assert.equal((await of()).expected_cash, 20000); // a transfer leaves the drawer alone
  assert.equal((await pay(1, 'transfer')).status, 409); // nothing left to pay
  const detail = (await request(`/api/suppliers/${supplier}`)).body;
  assert.deepEqual(
    [detail.supplier.received, detail.supplier.paid, detail.supplier.unpaid],
    [90000, 90000, 0],
  );
  assert.deepEqual(
    detail.receipts.map(r => [r.number, r.total_cost, r.paid, r.status]),
    [['GR-00001', 90000, 90000, 'PAID']],
  );
  assert.deepEqual(
    detail.payments.map(p => [p.number, p.amount, p.channel, p.receipt, p.reference_no]),
    [
      ['SP-00002', 60000, 'transfer', 'GR-00001', 'KB-778899'],
      ['SP-00001', 30000, 'drawer', 'GR-00001', ''],
    ],
  );
  // A receipt that has been paid for is not cancelled until its payments are.
  const blocked = await request(`/api/stock/receipts/${id}/cancel`, {
    token: manager,
    body: { reason: 'รับผิด' },
  });
  assert.equal(blocked.status, 409);
  assert.match(blocked.body.error, /จ่ายเงินผู้ขายแล้ว/);
  // A payment recorded by mistake is cancelled, not erased: the cash comes back to the drawer.
  const cancelPay = n =>
    request(`/api/suppliers/payments/${detail.payments.find(p => p.number === n).id}/cancel`, {
      token: manager,
      body: { reason: 'บันทึกผิด' },
    });
  assert.equal(
    (
      await request(`/api/suppliers/payments/${detail.payments[0].id}/cancel`, {
        body: { reason: 'บันทึกผิด' },
      })
    ).status,
    403,
  );
  assert.equal((await cancelPay('SP-00001')).status, 200);
  assert.equal((await cancelPay('SP-00001')).status, 409);
  assert.equal((await of()).expected_cash, 50000);
  assert.equal((await cancelPay('SP-00002')).status, 200);
  assert.deepEqual(
    (await request(`/api/suppliers/${supplier}`)).body.receipts.map(r => [r.paid, r.status]),
    [[0, 'UNPAID']],
  );
  // Cancelling the receipt: staff cannot; goods already sold block it; then the goods go back.
  assert.equal(
    (await request(`/api/stock/receipts/${id}/cancel`, { body: { reason: 'รับผิด' } })).status,
    403,
  );
  await pool.query("UPDATE stock SET quantity=1 WHERE product_id='WW002' AND location='shelf'");
  const short = await request(`/api/stock/receipts/${id}/cancel`, {
    token: manager,
    body: { reason: 'รับผิด' },
  });
  assert.equal(short.status, 409);
  assert.match(short.body.error, /ตรวจนับ/);
  assert.equal(await qty('WW001', 'box'), 15);
  await pool.query("UPDATE stock SET quantity=12 WHERE product_id='WW002' AND location='shelf'");
  const undone = await request(`/api/stock/receipts/${id}/cancel`, {
    token: manager,
    body: { reason: 'รับผิด' },
  });
  assert.equal(undone.status, 200);
  assert.deepEqual([await qty('WW001', 'box'), await qty('WW002', 'shelf')], [10, 10]);
  assert.equal(
    (await request(`/api/stock/receipts/${id}/cancel`, { token: manager, body: { reason: 'รับผิด' } }))
      .status,
    409,
  );
  s = await of();
  assert.deepEqual(
    [s.stock_in.receipts, s.stock_in.pieces, s.stock_in.cost, s.stock_in.rows[0].cancelled, s.expected_cash],
    [0, 0, 0, true, 50000],
  );
  assert.deepEqual(
    (
      await pool.query(
        "SELECT type,quantity,location,balance FROM movements WHERE type='ยกเลิกรับเข้า' ORDER BY product_id",
      )
    ).rows,
    [
      { type: 'ยกเลิกรับเข้า', quantity: 5, location: 'box', balance: 10 },
      { type: 'ยกเลิกรับเข้า', quantity: 2, location: 'shelf', balance: 10 },
    ],
  );
});

test('a sale keeps what each piece had cost when it was sold; the report shows gross profit', async () => {
  const receive = (id, unit_cost, quantity = 5) =>
    request('/api/stock/receipts', { body: { items: [{ id, location: 'box', quantity, unit_cost }] } });
  const costOf = async id =>
    (await pool.query('SELECT unit_cost FROM products WHERE id=$1', [id])).rows[0].unit_cost;
  const sold = async () =>
    (
      await pool.query(
        'SELECT i.product_id AS id,i.quantity,i.unit_cost FROM sale_items i JOIN sales s ON s.id=i.sale_id ORDER BY s.number,i.product_id',
      )
    ).rows;
  // Nothing received yet: the opening stock has no purchase price, and the sale says so.
  assert.equal(await costOf('WW001'), null);
  assert.equal((await request('/api/sales', { body: sale({ WW001: 1 }) })).status, 201);
  // Received at 120 baht, sold; received again at 130: the first sale keeps 120.
  const first = await receive('WW001', 12000);
  assert.equal(await costOf('WW001'), 12000);
  assert.equal((await request('/api/sales', { body: sale({ WW001: 2 }) })).status, 201);
  await receive('WW001', 13000);
  assert.equal(await costOf('WW001'), 13000);
  assert.equal((await request('/api/sales', { body: sale({ WW001: 1, WW002: 1 }) })).status, 201);
  assert.deepEqual(await sold(), [
    { id: 'WW001', quantity: 1, unit_cost: null },
    { id: 'WW001', quantity: 2, unit_cost: 12000 },
    { id: 'WW001', quantity: 1, unit_cost: 13000 },
    { id: 'WW002', quantity: 1, unit_cost: null },
  ]);
  // The state the pages read carries the latest cost.
  assert.equal((await request('/api/state')).body.products.find(p => p.id === 'WW001').unit_cost, 13000);
  // Sales of 180 a piece: three pieces with a known cost (540 against 370), two without.
  const report = (await request(`/api/reports/sales?from=${today()}&to=${today()}`, { token: manager })).body;
  assert.deepEqual(report.profit, {
    sales: 54000,
    cost: 37000,
    gross: 17000,
    sales_without_cost: 36000,
    pieces_without_cost: 2,
  });
  assert.equal(report.total, 90000);
  // A cancelled receipt takes its price with it: the cost is again that of the receipt before.
  const latest = (await request(`/api/suppliers/${supplier}`)).body.receipts[0];
  assert.equal(
    (
      await request(`/api/stock/receipts/${latest.id}/cancel`, {
        token: manager,
        body: { reason: 'รับผิด' },
      })
    ).status,
    200,
  );
  assert.equal(await costOf('WW001'), 12000);
  // What was already sold keeps the cost it was sold at.
  assert.equal((await sold())[2].unit_cost, 13000);
  assert.equal(first.status, 201);
});

test('after a day of every kind of transaction the records agree; a figure changed by hand is caught', async () => {
  const bad = r => r.checks.filter(k => k.bad).map(k => k.key);
  await request('/api/cash', { body: { type: 'opening', amount: 500000 } });
  // Goods in (one receipt paid for from the drawer, one cancelled), box to shelf and back, sales
  // from both places.
  const paid = await request('/api/stock/receipts', {
    body: {
      supplier_invoice_no: 'INV-1',
      items: [
        { id: 'WW001', location: 'box', quantity: 6, unit_cost: 9000 },
        { id: 'WW002', location: 'shelf', quantity: 4, unit_cost: 9000 },
      ],
    },
  });
  assert.equal(
    (
      await request('/api/suppliers/payments', {
        token: manager,
        body: { receipt_id: paid.body.id, amount: 90000, channel: 'drawer' },
      })
    ).status,
    201,
  );
  const wrong = await request('/api/stock/receipts', {
    body: { items: [{ id: 'WW003', location: 'box', quantity: 3 }] },
  });
  const day = (await request(`/api/days/${today()}`, { token: manager })).body;
  const wrongId = day.stock_in.rows.find(r => r.number === wrong.body.number).id;
  assert.equal(
    (
      await request(`/api/stock/receipts/${wrongId}/cancel`, {
        token: manager,
        body: { reason: 'รับผิดรายการ' },
      })
    ).status,
    200,
  );
  assert.equal(
    (
      await request('/api/stock/transfers', {
        body: {
          location: 'box',
          items: [
            { id: 'WW001', quantity: 5 },
            { id: 'WW004', quantity: 2 },
          ],
        },
      })
    ).status,
    200,
  );
  assert.equal(
    (
      await request('/api/stock/transfers', {
        body: { location: 'shelf', items: [{ id: 'WW004', quantity: 1 }] },
      })
    ).status,
    200,
  );
  const cash = await request('/api/sales', {
    body: { ...sale({ WW001: 2, WW002: 1 }), location: 'shelf', locations: { WW002: 'box' } },
  });
  const transfer = await request('/api/sales', {
    body: sale({ WW005: 3 }, { method: 'พร้อมเพย์', received: 54000, confirmed: true }),
  });
  assert.deepEqual([paid.status, cash.status, transfer.status], [201, 201, 201]);
  // A bill cancelled with one piece taken back, the money returned from the drawer.
  const gone = await request('/api/sales', { body: sale({ WW003: 2 }) });
  assert.equal(
    (
      await request(`/api/sales/${gone.body.uuid}/cancel`, {
        token: manager,
        body: {
          reason: 'คิดเงินผิด',
          returns: [{ id: 'WW003', location: 'box', qty: 1 }],
          refund: { amount: 36000, method: 'เงินสด', paid_from: 'drawer' },
        },
      })
    ).status,
    200,
  );
  // A drawer entry made by mistake and cancelled, and a product deleted with stock left.
  const slip = (
    await request('/api/cash', {
      token: manager,
      body: { type: 'out', amount: 7000, reason: 'ค่าใช้จ่ายร้าน' },
    })
  ).body;
  assert.equal((await request(`/api/cash/${slip.id}/reverse`, { token: manager, body: {} })).status, 201);
  const traded = today();
  passClose();
  assert.equal(
    (
      await request(`/api/days/${traded}/count`, {
        token: manager,
        body: {
          counted_cash: (await request(`/api/days/${traded}`, { token: manager })).body.expected_cash,
          confirm: true,
          note: '',
        },
      })
    ).status,
    201,
  );
  let r = await reconcile(pool);
  assert.deepEqual([r.ok, bad(r)], [true, []]);
  assert.deepEqual(
    [r.counts.bills, r.counts.active_bills, r.counts.receipts, r.counts.transfers],
    [3, 2, 2, 2],
  );
  // Every place a transaction touched can be checked against the ledger, the shelf a transfer filled included.
  const touched = (await pool.query('SELECT count(DISTINCT (product_id,location))::int n FROM movements'))
    .rows[0].n;
  assert.equal(r.stockRowsChecked, touched);
  assert.ok(touched >= 8);
  // Stock changed behind the system's back, a bill line edited, a movement removed: each is reported.
  await pool.query("UPDATE stock SET quantity=quantity-1 WHERE product_id='WW001' AND location='shelf'");
  assert.deepEqual(bad(await reconcile(pool)), ['stock_ledger']);
  await pool.query("UPDATE stock SET quantity=quantity+1 WHERE product_id='WW001' AND location='shelf'");
  await pool.query("UPDATE sale_items SET quantity=quantity+1 WHERE product_id='WW005'");
  assert.deepEqual(bad(await reconcile(pool)), ['bills_lines', 'bills_stock_out']);
  await pool.query("UPDATE sale_items SET quantity=quantity-1 WHERE product_id='WW005'");
  // A ledger entry removed: the transfer no longer adds up, and neither does the place it filled.
  await pool.query("DELETE FROM movements WHERE type='ย้ายเข้า' AND product_id='WW004'");
  assert.deepEqual(bad(await reconcile(pool)), ['stock_ledger', 'transfers_ledger']);
  // The check itself wrote nothing.
  assert.equal(
    (await pool.query("SELECT count(*)::int n FROM audit_logs WHERE action LIKE 'reconcil%'")).rows[0].n,
    0,
  );
});

test("adjusting the drawer to the real cash is the manager's entry; a wrong entry is cancelled, not erased", async () => {
  const d = today();
  const of = async () => (await request(`/api/days/${d}`, { token: manager })).body;
  await request('/api/cash', { body: { type: 'opening', amount: 100000 } });
  // Staff record ordinary money in and out, but not an adjustment.
  assert.equal(
    (
      await request('/api/cash', {
        body: { type: 'out', amount: 500, reason: 'ปรับยอดให้ตรงเงินจริง', adjustment: true },
      })
    ).status,
    403,
  );
  assert.equal(
    (await request('/api/cash', { token: manager, body: { type: 'opening', amount: 1, adjustment: true } }))
      .status,
    400,
  );
  assert.equal(
    (
      await request('/api/cash', {
        token: manager,
        body: { type: 'out', amount: 500, reason: 'ปรับยอดให้ตรงเงินจริง', adjustment: true },
      })
    ).status,
    201,
  );
  // An adjustment only takes out: cash found above the records is kept with the round's count.
  assert.equal(
    (
      await request('/api/cash', {
        token: manager,
        body: { type: 'in', amount: 200, reason: 'ปรับยอดให้ตรงเงินจริง', adjustment: true },
      })
    ).status,
    400,
  );
  const wrong = await request('/api/cash', {
    token: manager,
    body: { type: 'out', amount: 30000, reason: 'ค่าใช้จ่ายร้าน' },
  });
  assert.equal(wrong.status, 201);
  let s = await of();
  // Shown apart at the close, and kept with the close.
  assert.deepEqual(
    [s.cash.adjust_in, s.cash.adjust_out, s.cash.out, s.expected_cash],
    [0, 500, 30500, 69500],
  );
  assert.deepEqual(
    s.entries.filter(e => e.adjustment).map(e => e.amount),
    [-500],
  );
  // The wrong entry: staff cannot cancel it, the manager can, once.
  assert.equal((await request(`/api/cash/${wrong.body.id}/reverse`, { body: {} })).status, 403);
  const back = await request(`/api/cash/${wrong.body.id}/reverse`, { token: manager, body: {} });
  assert.deepEqual(
    [back.status, back.body.type, back.body.amount, back.body.reverses, back.body.reason],
    [201, 'in', 30000, wrong.body.id, 'ยกเลิกรายการ: ค่าใช้จ่ายร้าน'],
  );
  assert.equal(
    (await request(`/api/cash/${wrong.body.id}/reverse`, { token: manager, body: {} })).status,
    409,
  );
  assert.equal(
    (await request(`/api/cash/${back.body.id}/reverse`, { token: manager, body: {} })).status,
    400,
  );
  s = await of();
  assert.equal(s.expected_cash, 99500);
  assert.deepEqual(
    s.entries
      .filter(e => e.id === wrong.body.id || e.reverses === wrong.body.id)
      .map(e => [e.amount, e.reversed]),
    [
      [-30000, true],
      [30000, false],
    ],
  );
  // The opening count is not cancelled; it is corrected by an adjustment.
  const opening = s.entries.find(e => e.kind === 'cash_opening');
  assert.equal((await request(`/api/cash/${opening.id}/reverse`, { token: manager, body: {} })).status, 400);
  // After 17:00 the round is closed. Its entries can no longer be cancelled: the next round
  // adjusts instead.
  passClose();
  const late = await request(
    `/api/cash/${s.entries.find(e => e.adjustment && e.amount === -500).id}/reverse`,
    { token: manager, body: {} },
  );
  assert.equal(late.status, 409);
  assert.match(late.body.error, /รอบที่ปิดแล้วให้บันทึกปรับยอดแทน/);
  // The count keeps what was checked: the adjustments, goods out and goods in.
  const closed = await request(`/api/days/${d}/count`, { body: { counted_cash: 99500 } });
  assert.deepEqual(
    [
      closed.body.difference,
      closed.body.summary.cash.adjust_out,
      closed.body.summary.stock_out.ok,
      closed.body.summary.stock_in.receipts,
    ],
    [0, 500, true, 0],
  );
});

test('money in is checked against goods out, and the day is closed by confirming the figure shown', async () => {
  const d = today();
  await request('/api/cash', { body: { type: 'opening', amount: 100000 } });
  // Three pieces on two bills, one of them picked from the shelf.
  await request('/api/sales', { body: sale({ WW001: 2 }) });
  await request('/api/sales', { body: { ...sale({ WW001: 1 }), location: 'shelf' } });
  let s = (await request(`/api/days/${d}`, { token: manager })).body;
  assert.deepEqual(
    [s.stock_out.bills, s.stock_out.billed, s.stock_out.deducted, s.stock_out.amount, s.stock_out.ok],
    [2, 3, 3, 54000, true],
  );
  assert.deepEqual(
    s.stock_out.rows.map(r => [r.id, r.location, r.billed, r.deducted, r.left]),
    [
      ['WW001', 'box', 2, 2, 8],
      ['WW001', 'shelf', 1, 1, await qty('WW001', 'shelf')],
    ],
  );
  // A ledger line that went missing is reported, never hidden.
  await pool.query(
    "UPDATE movements SET quantity=1 WHERE type='ขาย' AND location='box' AND product_id='WW001'",
  );
  s = (await request(`/api/days/${d}`, { token: manager })).body;
  assert.deepEqual([s.stock_out.billed, s.stock_out.deducted, s.stock_out.ok], [3, 2, false]);
  await pool.query(
    "UPDATE movements SET quantity=2 WHERE type='ขาย' AND location='box' AND product_id='WW001'",
  );
  // A cancelled bill's goods that came back are counted as returned.
  const wrong = (await request('/api/sales', { body: sale({ WW002: 1 }) })).body;
  await request(`/api/sales/${wrong.uuid}/cancel`, {
    token: manager,
    body: {
      reason: 'ผิด',
      returns: [{ id: 'WW002', location: 'box', qty: 1 }],
      refund: { amount: 18000, method: 'เงินสด', paid_from: 'drawer' },
    },
  });
  s = (await request(`/api/days/${d}`, { token: manager })).body;
  assert.deepEqual(
    [s.stock_out.bills, s.stock_out.billed, s.stock_out.returned, s.stock_out.ok],
    [3, 4, 1, true],
  );
  // One more sale before 17:00; then the round closes and is counted. The counted amount must
  // be typed, and a figure that is no longer the system's is refused.
  assert.equal(s.expected_cash, 154000);
  await request('/api/sales', { body: sale({ WW003: 1 }) });
  passClose();
  assert.equal((await request(`/api/days/${d}/count`, { token: manager, body: {} })).status, 400);
  const stale = await request(`/api/days/${d}/count`, {
    body: { counted_cash: 154000, expected_cash: 154000 },
  });
  assert.equal(stale.status, 409);
  assert.match(stale.body.error, /ยอดเปลี่ยน/);
  const closed = await request(`/api/days/${d}/count`, {
    body: { counted_cash: 172000, expected_cash: 172000 },
  });
  assert.deepEqual(
    [
      closed.status,
      closed.body.revision,
      closed.body.counted_cash,
      closed.body.expected_cash,
      closed.body.difference,
      closed.body.status,
    ],
    [201, 1, 172000, 172000, 0, 'COUNTED'],
  );
  s = (await request(`/api/days/${d}`, { token: manager })).body;
  assert.deepEqual([s.changed_since_close, s.closes.length, s.round.status], [false, 1, 'COUNTED']);
});

test('two simultaneous sales cannot spend the same received money twice', async () => {
  const payment = await receivedMoney(18000, 'เงินสด', 'received');
  assert.equal(
    (
      await request('/api/refunds', {
        token: manager,
        body: { amount: 18000, method: 'เงินสด', paid_from: 'drawer', reason: 'missing reference' },
      })
    ).status,
    400,
  );
  const results = await Promise.all(
    ['WW001', 'WW002'].map(id =>
      request('/api/sales', { body: sale({ [id]: 1 }, { received: 18000, payment_record_id: payment.id }) }),
    ),
  );
  assert.deepEqual(results.map(r => r.status).sort(), [201, 409]);
  assert.equal(await count('sales'), 1);
  assert.equal((await qty('WW001', 'box')) + (await qty('WW002', 'box')), 19);
});

test('money received yesterday is not counted as new drawer cash when sold today', async () => {
  const id = randomUUID(),
    actor = (await pool.query("SELECT id FROM users WHERE username='02'")).rows[0].id;
  await pool.query(
    "INSERT INTO payment_attempts(id,actor,method,note,created_at) VALUES($1,$2,'เงินสด','Previous day payment',now()-interval '1 day')",
    [id, actor],
  );
  await pool.query(
    "INSERT INTO payment_records(id,attempt_id,amount,method,actor,source,created_at) VALUES($1,$1,18000,'เงินสด',$2,'received',now()-interval '1 day')",
    [id, actor],
  );
  const yesterday = (await pool.query("SELECT ((now() AT TIME ZONE 'Asia/Bangkok')::date-1)::text AS day"))
    .rows[0].day;
  assert.equal((await request(`/api/days/${yesterday}`, { token: manager })).body.expected_cash, 18000);
  assert.equal(
    (await request('/api/sales', { body: sale({ WW001: 1 }, { received: 18000, payment_record_id: id }) }))
      .status,
    201,
  );
  assert.equal((await request(`/api/days/${today()}`, { token: manager })).body.expected_cash, 0);
  assert.equal((await request(`/api/days/${yesterday}`, { token: manager })).body.expected_cash, 18000);
});

test('sales over a period: every day of the range, active bills only, best sellers first', async () => {
  // The round being traded in and the one before it: after 17:00 that is not the calendar day.
  const d = today();
  const yesterday = prevDay(d);
  await request('/api/sales', { body: sale({ WW001: 3 }) });
  await request('/api/sales', {
    body: sale({ WW002: 1, WW001: 1 }, { method: 'พร้อมเพย์', received: 36000, confirmed: true }),
  });
  const gone = await request('/api/sales', { body: sale({ WW003: 5 }) });
  await request(`/api/sales/${gone.body.uuid}/cancel`, {
    token: manager,
    body: { reason: 'ผิด', returns: [{ id: 'WW003', location: 'box', qty: 5 }], refund: null },
  });
  const r = await request(`/api/reports/sales?from=${yesterday}&to=${d}`, { token: manager });
  assert.equal(r.status, 200);
  assert.deepEqual(r.body.days, [
    { date: yesterday, bills: 0, total: 0, cash: 0, promptpay: 0, cost: 0, costed: 0 },
    { date: d, bills: 2, total: 90000, cash: 54000, promptpay: 36000, cost: 0, costed: 0 },
  ]);
  assert.deepEqual([r.body.bills, r.body.total, r.body.cash, r.body.promptpay], [2, 90000, 54000, 36000]);
  assert.deepEqual(
    r.body.top.map(t => [t.id, t.quantity, t.amount]),
    [
      ['WW001', 4, 72000],
      ['WW002', 1, 18000],
    ],
  );
  assert.equal(r.body.top[0].name.length > 0, true);
  // The manager's report; a range that runs backwards or is longer than a year is refused.
  assert.equal((await request(`/api/reports/sales?from=${d}&to=${d}`)).status, 403);
  assert.equal(
    (await request(`/api/reports/sales?from=${d}&to=${yesterday}`, { token: manager })).status,
    400,
  );
  assert.equal((await request(`/api/reports/sales?from=2020-01-01&to=${d}`, { token: manager })).status, 400);
});

test('the manager can ask the system whether its records agree; staff cannot', async () => {
  await request('/api/sales', { body: sale({ WW001: 2 }) });
  const r = await request('/api/reconcile', { token: manager });
  assert.deepEqual(
    [r.status, r.body.checks.filter(k => k.bad).map(k => k.key), r.body.checks.length, r.body.counts.bills],
    [200, [], 15, 1],
  );
  assert.equal(r.body.ok, true);
  assert.ok(r.body.checks.every(k => k.label && k.bad === 0));
  assert.equal((await request('/api/reconcile')).status, 403);
  await pool.query("UPDATE stock SET quantity=quantity+1 WHERE product_id='WW001' AND location='box'");
  const after = (await request('/api/reconcile', { token: manager })).body;
  assert.deepEqual([after.ok, after.checks.filter(k => k.bad).map(k => k.key)], [false, ['stock_ledger']]);
});

test('NFR-17 one sign-in lasts at most eight hours', async () => {
  await login('02');
  const left = (
    await pool.query('SELECT extract(epoch FROM max(expires_at)-now())/3600 AS hours FROM sessions')
  ).rows[0].hours;
  assert.ok(left > 7.9 && left <= 8, `session lasts ${left} hours`);
});

test('money is not given back from the drawer beyond what the drawer holds', async () => {
  // A cash bill, then the same cash taken to the bank: the drawer is empty by the records.
  const bill = await request('/api/sales', { body: sale({ WW001: 1 }) });
  assert.equal(
    (
      await request('/api/cash', {
        token: manager,
        body: { type: 'out', amount: 18000, reason: 'นำเงินไปฝากธนาคาร' },
      })
    ).status,
    201,
  );
  assert.equal((await request(`/api/days/${today()}`, { token: manager })).body.expected_cash, 0);
  const cancel = refund =>
    request(`/api/sales/${bill.body.uuid}/cancel`, {
      token: manager,
      body: { reason: 'คิดเงินผิด', returns: [{ id: 'WW001', location: 'box', qty: 1 }], refund },
    });
  // Refunding it from the drawer is refused, and the whole cancellation with it.
  const refused = await cancel({ amount: 18000, method: 'เงินสด', paid_from: 'drawer' });
  assert.equal(refused.status, 409);
  assert.match(refused.body.error, /ลิ้นชักมีเงินสด 0\.00 บาท จ่ายคืน 180\.00 บาทไม่ได้/);
  assert.deepEqual(
    [
      (await pool.query('SELECT status FROM sales')).rows[0].status,
      await qty('WW001', 'box'),
      await count('refunds'),
    ],
    ['active', 9, 0],
  );
  // The manager pays it personally instead; being repaid from the still empty drawer is refused too.
  const done = await cancel({ amount: 18000, method: 'เงินสด', paid_from: 'manager' });
  assert.equal(done.status, 200);
  const owed = (await request('/api/refunds?outstanding=1', { token: manager })).body.rows[0];
  const repay = body => request(`/api/refunds/${owed.id}/settle`, { token: manager, body });
  const empty = await repay({ amount: 18000, paid_from: 'drawer', note: '' });
  assert.equal(empty.status, 409);
  assert.match(empty.body.error, /จ่ายคืน 180\.00 บาทไม่ได้/);
  assert.equal(await count('manager_settlements'), 0);
  // Once the drawer has the money, both work.
  assert.equal(
    (await request('/api/change-fund/top-up', { token: manager, body: { amount: 20000 } })).status,
    201,
  );
  assert.equal((await repay({ amount: 18000, paid_from: 'drawer', note: '' })).status, 200);
  const day = (await request(`/api/days/${today()}`, { token: manager })).body;
  assert.equal(day.expected_cash, 2000);
  assert.deepEqual(
    (await reconcile(pool)).checks.filter(k => k.bad).map(k => k.key),
    [],
  );
  // A refund of money received earlier is held to the same rule: money that came by transfer
  // is not in the drawer, so it cannot be handed back in cash from an empty one.
  await request('/api/cash', {
    token: manager,
    body: { type: 'out', amount: 2000, reason: 'ค่าใช้จ่ายร้าน' },
  });
  const got = await receivedMoney(5000);
  const back = body =>
    request('/api/refunds', {
      token: manager,
      body: {
        payment_record_id: got.id,
        amount: 5000,
        method: 'เงินสด',
        reason: 'ลูกค้าไม่ซื้อ',
        ...body,
      },
    });
  assert.equal((await back({ paid_from: 'drawer' })).status, 409);
  assert.equal((await back({ paid_from: 'manager' })).status, 201);
});

test('the shop sells from the shelf only; the box is still counted and shown', async () => {
  // An app made the way production makes it: no options.
  const api = createApp(pool, randomBytes(48).toString('hex'));
  const s = api.app.listen(0, '127.0.0.1');
  await once(s, 'listening');
  const at = `http://127.0.0.1:${s.address().port}`;
  const call = async (route, { token, body } = {}) => {
    const r = await fetch(at + route, {
      method: body === undefined ? 'GET' : 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Idempotency-Key': randomUUID(),
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
      },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      signal: AbortSignal.timeout(10000),
    });
    return { status: r.status, body: await r.json() };
  };
  try {
    const token = (await call('/api/auth/login', { body: { username: '02', password } })).body.csrf_token;
    const before = { box: await qty('WW003', 'box'), shelf: await qty('WW003', 'shelf') };
    assert.ok(before.shelf >= 2 && before.box >= 1, JSON.stringify(before));
    const bills = await count('sales');

    // From the box: refused, in words that say what to do, and nothing moves.
    const box = await call('/api/sales', { token, body: sale({ WW003: 1 }) });
    assert.equal(box.status, 400);
    assert.match(box.body.error, /ขายได้จากเชลฟ์เท่านั้น.*ย้ายมาเชลฟ์ก่อนขาย/);
    // A shelf bill with one line named as a box line: refused as a whole.
    const mixed = await call('/api/sales', {
      token,
      body: sale({ WW003: 1, WW004: 1 }, { location: 'shelf', locations: { WW004: 'box' } }),
    });
    assert.equal(mixed.status, 400);
    assert.match(mixed.body.error, /เชลฟ์เท่านั้น/);
    assert.equal(await count('sales'), bills);
    assert.deepEqual({ box: await qty('WW003', 'box'), shelf: await qty('WW003', 'shelf') }, before);

    // From the shelf: sold, the shelf goes down and the box is untouched.
    const shelf = await call('/api/sales', { token, body: sale({ WW003: 2 }, { location: 'shelf' }) });
    assert.equal(shelf.status, 201);
    assert.equal(await qty('WW003', 'shelf'), before.shelf - 2);
    assert.equal(await qty('WW003', 'box'), before.box);
    // The box is still part of what the app is told.
    const product = (await call('/api/state', { token })).body.products.find(p => p.id === 'WW003');
    assert.deepEqual([product.box, product.shelf], [before.box, before.shelf - 2]);

    // More than the shelf holds is refused even though the box has plenty.
    const more = await call('/api/sales', {
      token,
      body: sale({ WW003: before.shelf - 1 }, { location: 'shelf' }),
    });
    assert.equal(more.status, 409);
    // After moving goods from the box to the shelf the same sale goes through.
    const moved = await call('/api/stock/transfers', {
      token,
      body: { location: 'box', items: [{ id: 'WW003', quantity: 1 }] },
    });
    assert.equal(moved.status, 200, JSON.stringify(moved.body));
    assert.equal(
      (await call('/api/sales', { token, body: sale({ WW003: before.shelf - 1 }, { location: 'shelf' }) }))
        .status,
      201,
    );
    assert.equal(await qty('WW003', 'shelf'), 0);
    assert.equal(await qty('WW003', 'box'), before.box - 1);
  } finally {
    await new Promise(resolve => s.close(resolve));
  }
});

test('a claim to a supplier: asked by anyone, approved by the manager, stock leaves when sent, closed when settled', async () => {
  await request('/api/cash', { body: { type: 'opening', amount: 100000 } });
  // Two receipts of the test supplier: 5 + 2 pieces at 120 and 150 baht, then 3 pieces at 100 baht.
  const first = (
    await request('/api/stock/receipts', {
      body: {
        supplier_invoice_no: 'INV-1',
        items: [
          { id: 'WW001', location: 'box', quantity: 5, unit_cost: 12000 },
          { id: 'WW002', location: 'shelf', quantity: 2, unit_cost: 15000 },
        ],
      },
    })
  ).body;
  const second = (
    await request('/api/stock/receipts', {
      body: { items: [{ id: 'WW003', location: 'box', quantity: 3, unit_cost: 10000 }] },
    })
  ).body;
  const other = (await request('/api/suppliers', { token: manager, body: { code: 'OT', name: 'อีกราย' } }))
    .body;
  const foreign = (
    await request('/api/stock/receipts', {
      body: {
        supplier_id: other.id,
        items: [{ id: 'WW004', location: 'box', quantity: 1, unit_cost: 5000 }],
      },
    })
  ).body;
  // The damaged piece first: the receipts it came in on and what of each can still be claimed.
  // The purchase price is not said to the person asking.
  const source = async id => (await request(`/api/claims/source?product=${id}`)).body;
  let found = await source('WW001');
  assert.deepEqual(
    found.receipts.map(r => [r.number, r.supplier_name, r.received, r.claimed, r.claimable]),
    [['GR-00001', 'ผู้ขายทดสอบ', 5, 0, 5]],
  );
  assert.ok(!('unit_cost' in found.receipts[0]));
  assert.deepEqual([found.product.box, found.product.shelf], [15, 10]);
  const ask = (items, extra = {}) =>
    request('/api/claims', {
      body: { reason: 'ตะเข็บหลุด', items: items.map(i => ({ receipt_id: first.id, ...i })), ...extra },
    });
  // Refused: goods not on the receipt, more than came in, the same line twice, no reason.
  assert.equal((await ask([{ id: 'WW003', location: 'box', quantity: 1 }])).status, 400);
  assert.equal((await ask([{ id: 'WW001', location: 'box', quantity: 6 }])).status, 409);
  assert.equal(
    (
      await ask([
        { id: 'WW001', location: 'box', quantity: 1 },
        { id: 'WW001', location: 'box', quantity: 1 },
      ])
    ).status,
    400,
  );
  assert.equal((await ask([{ id: 'WW001', location: 'box', quantity: 1 }], { reason: ' ' })).status, 400);
  assert.equal(await count('supplier_claims'), 0);
  // Staff ask: 2 pieces from the box and 1 that was moved to the shelf, 3 x 120 baht.
  const made = await ask([
    { id: 'WW001', location: 'box', quantity: 2, reason: 'ตะเข็บหลุด' },
    { id: 'WW001', location: 'shelf', quantity: 1 },
  ]);
  assert.deepEqual(
    [
      made.status,
      made.body.number,
      made.body.status,
      made.body.total_cost,
      made.body.remaining,
      made.body.pieces,
    ],
    [201, 'CL-00001', 'REQUESTED', 36000, 36000, 3],
  );
  assert.deepEqual(
    [made.body.items.map(i => i.receipt), made.body.supplier_code, made.body.requested_by],
    [['GR-00001', 'GR-00001'], 'TS', 'พนักงาน'],
  );
  const id = made.body.id;
  // Asking moves no stock; what is in a claim cannot be claimed again.
  assert.deepEqual([await qty('WW001', 'box'), await qty('WW001', 'shelf')], [15, 10]);
  assert.equal((await ask([{ id: 'WW001', location: 'box', quantity: 3 }])).status, 409);
  assert.equal((await request('/api/state', { token: manager })).body.approvals.claims, 1);
  // Nothing happens before the manager decides; staff cannot decide.
  assert.equal((await request(`/api/claims/${id}/ship`, { body: {} })).status, 409);
  assert.equal((await request(`/api/claims/${id}/approve`, { body: {} })).status, 403);
  assert.equal((await request(`/api/claims/${id}/reject`, { body: { reason: 'x' } })).status, 403);
  const settle = (body, token = staff, claim = id) =>
    request(`/api/claims/${claim}/settlements`, {
      token,
      body: { settled_on: today(), ...body },
    });
  assert.equal(
    (await settle({ type: 'CASH_REFUND', amount: 1000, channel: 'transfer' })).status,
    409,
    'no result before the goods are sent',
  );
  const approved = await request(`/api/claims/${id}/approve`, { token: manager, body: {} });
  assert.deepEqual(
    [approved.status, approved.body.status, approved.body.decided_by],
    [200, 'APPROVED', 'ผู้จัดการ'],
  );
  assert.equal((await request(`/api/claims/${id}/approve`, { token: manager, body: {} })).status, 409);
  // A second claim is refused by the manager: its pieces can be claimed again.
  const refusedClaim = (await ask([{ id: 'WW002', location: 'shelf', quantity: 2 }])).body;
  assert.equal((await ask([{ id: 'WW002', location: 'shelf', quantity: 1 }])).status, 409);
  const no = await request(`/api/claims/${refusedClaim.id}/reject`, {
    token: manager,
    body: { reason: 'ของไม่เสีย' },
  });
  assert.deepEqual([no.status, no.body.status, no.body.decision_reason], [200, 'REJECTED', 'ของไม่เสีย']);
  assert.equal((await request(`/api/claims/${refusedClaim.id}/ship`, { body: {} })).status, 409);
  assert.deepEqual(
    [(await source('WW001')).receipts[0], (await source('WW002')).receipts[0]].map(r => [r.claimed, r.claimable]),
    [
      [3, 2],
      [0, 2],
    ],
  );
  // Sending needs the goods to be where the claim says. One was sold from the shelf... not here:
  // the shelf is emptied by a count instead, then filled again.
  await pool.query("UPDATE stock SET quantity=0 WHERE product_id='WW001' AND location='shelf'");
  const short = await request(`/api/claims/${id}/ship`, { body: {} });
  assert.equal(short.status, 409);
  assert.match(short.body.error, /เชลฟ์/);
  assert.equal(await qty('WW001', 'box'), 15, 'nothing left the box when one line could not go');
  await pool.query("UPDATE stock SET quantity=10 WHERE product_id='WW001' AND location='shelf'");
  // Anyone confirms the goods were sent: only now do they leave stock, each from its place.
  const key = randomUUID();
  const shipped = await request(`/api/claims/${id}/ship`, { body: {}, key });
  assert.deepEqual(
    [shipped.status, shipped.body.status, shipped.body.shipped_by],
    [200, 'SHIPPED', 'พนักงาน'],
  );
  await request(`/api/claims/${id}/ship`, { body: {}, key });
  assert.equal((await request(`/api/claims/${id}/ship`, { body: {} })).status, 409);
  assert.deepEqual([await qty('WW001', 'box'), await qty('WW001', 'shelf')], [13, 9]);
  assert.deepEqual(
    (
      await pool.query(
        "SELECT product_id,location,quantity,balance,reference FROM movements WHERE type='เคลม-ส่งคืน' ORDER BY location",
      )
    ).rows,
    [
      { product_id: 'WW001', location: 'box', quantity: 2, balance: 13, reference: 'CL-00001' },
      { product_id: 'WW001', location: 'shelf', quantity: 1, balance: 9, reference: 'CL-00001' },
    ],
  );
  // Sent goods cannot be un-approved, and a receipt with a claim cannot be cancelled.
  assert.equal(
    (await request(`/api/claims/${id}/reject`, { token: manager, body: { reason: 'เปลี่ยนใจ' } })).status,
    409,
  );
  assert.equal(
    (await request(`/api/stock/receipts/${first.id}/cancel`, { token: manager, body: { reason: 'ผิด' } }))
      .status,
    409,
  );
  // ---- The result. Refused: more than the claim, a bill of another supplier, a future date,
  // a type without where it lands.
  assert.equal((await settle({ type: 'CASH_REFUND', amount: 36001, channel: 'transfer' })).status, 409);
  assert.equal(
    (await settle({ type: 'DEDUCT_BILL', amount: 1000, deduct_receipt_id: foreign.id })).status,
    404,
  );
  assert.equal(
    (await settle({ type: 'CASH_REFUND', amount: 1000, channel: 'transfer', settled_on: nextDay(today()) }))
      .status,
    400,
  );
  assert.equal((await settle({ type: 'DEDUCT_BILL', amount: 1000 })).status, 400);
  assert.equal((await settle({ type: 'CASH_REFUND', amount: 1000 })).status, 400);
  assert.equal(await count('claim_settlements'), 0);
  // The supplier takes 200 baht off the bill of the second receipt (300 baht): staff record it.
  const off = await settle({
    type: 'DEDUCT_BILL',
    amount: 20000,
    deduct_receipt_id: second.id,
    ref_doc_no: 'CN-55',
  });
  assert.deepEqual(
    [off.status, off.body.settlement, off.body.settled, off.body.remaining, off.body.status],
    [201, 'CS-00001', 20000, 16000, 'SHIPPED'],
  );
  assert.deepEqual(
    off.body.settlements.map(x => [x.number, x.type, x.amount, x.deduct_receipt, x.ref_doc_no, x.cancelled]),
    [['CS-00001', 'DEDUCT_BILL', 20000, 'GR-00002', 'CN-55', false]],
  );
  // The bill it was taken off is owed that much less; no more can be taken off it than is owed.
  let page = (await request(`/api/suppliers/${supplier}`)).body;
  assert.deepEqual(
    page.receipts.map(r => [r.number, r.total_cost, r.paid, r.deducted, r.unpaid, r.status]),
    [
      ['GR-00002', 30000, 0, 20000, 10000, 'PARTIAL'],
      ['GR-00001', 90000, 0, 0, 90000, 'UNPAID'],
    ],
  );
  assert.deepEqual(
    [
      page.supplier.received,
      page.supplier.paid,
      page.supplier.deducted,
      page.supplier.unpaid,
      page.supplier.open_claims,
    ],
    [120000, 0, 20000, 100000, 1],
  );
  assert.equal(
    (await settle({ type: 'DEDUCT_BILL', amount: 10001, deduct_receipt_id: second.id })).status,
    409,
  );
  const overpay = await request('/api/suppliers/payments', {
    token: manager,
    body: { receipt_id: second.id, amount: 10001, channel: 'transfer' },
  });
  assert.equal(overpay.status, 409);
  const paid = await request('/api/suppliers/payments', {
    token: manager,
    body: { receipt_id: second.id, amount: 10000, channel: 'transfer' },
  });
  assert.deepEqual([paid.status, paid.body.unpaid, paid.body.status], [201, 0, 'PAID']);
  // The rest comes back as cash into the drawer: the claim closes by itself. Money into the
  // drawer is the manager's to record; staff are told so and nothing is written.
  const d = today();
  const before = (await request(`/api/days/${d}`, { token: manager })).body.expected_cash;
  const byStaff = await settle({ type: 'CASH_REFUND', amount: 16000, channel: 'drawer' });
  assert.deepEqual([byStaff.status, byStaff.body.error], [403, 'เงินเข้าลิ้นชักบันทึกได้เฉพาะผู้จัดการ']);
  const cash = await settle({ type: 'CASH_REFUND', amount: 16000, channel: 'drawer' }, manager);
  assert.deepEqual(
    [cash.status, cash.body.settlement, cash.body.remaining, cash.body.status, cash.body.closed_at !== null],
    [201, 'CS-00002', 0, 'CLOSED', true],
  );
  assert.equal((await request(`/api/days/${d}`, { token: manager })).body.expected_cash, before + 16000);
  assert.deepEqual(
    (await pool.query("SELECT type,amount,reference FROM cash_movements WHERE reference LIKE 'CS-%'")).rows,
    [{ type: 'in', amount: 16000, reference: 'CS-00002' }],
  );
  assert.equal(
    (await settle({ type: 'CASH_REFUND', amount: 100, channel: 'transfer' })).status,
    409,
    'a closed claim takes no more',
  );
  // A result recorded by mistake: the manager cancels it, the cash leaves the drawer again and
  // the claim is open with that amount left.
  const wrong = cash.body.settlements[1].id;
  assert.equal(
    (await request(`/api/claims/settlements/${wrong}/cancel`, { body: { reason: 'ผิด' } })).status,
    403,
  );
  const undone = await request(`/api/claims/settlements/${wrong}/cancel`, {
    token: manager,
    body: { reason: 'ผู้ขายยังไม่ได้คืนเงิน' },
  });
  assert.deepEqual(
    [
      undone.status,
      undone.body.status,
      undone.body.remaining,
      undone.body.closed_at,
      undone.body.settlements[1].cancelled,
    ],
    [200, 'SHIPPED', 16000, null, true],
  );
  assert.equal((await request(`/api/days/${d}`, { token: manager })).body.expected_cash, before);
  assert.equal(
    (await request(`/api/claims/settlements/${wrong}/cancel`, { token: manager, body: { reason: 'ซ้ำ' } }))
      .status,
    409,
  );
  // The lists: every claim, or only those still open; one supplier's.
  const all = (await request('/api/claims')).body.rows;
  assert.deepEqual(
    all.map(k => [k.number, k.status, k.total_cost, k.settled, k.remaining]),
    [
      ['CL-00002', 'REJECTED', 30000, 0, 30000],
      ['CL-00001', 'SHIPPED', 36000, 20000, 16000],
    ],
  );
  assert.deepEqual(
    (await request('/api/claims?open=1')).body.rows.map(k => k.number),
    ['CL-00001'],
  );
  assert.equal((await request(`/api/claims?supplier=${other.id}`)).body.rows.length, 0);
  // Everything that happened is in the activity record, with who did it.
  const actions = (
    await pool.query("SELECT action,reference FROM audit_logs WHERE action LIKE 'claim.%' ORDER BY id")
  ).rows.map(a => `${a.action} ${a.reference}`);
  assert.deepEqual(actions, [
    'claim.requested CL-00001',
    'claim.approved CL-00001',
    'claim.requested CL-00002',
    'claim.rejected CL-00002',
    'claim.shipped CL-00001',
    'claim.settled CS-00001',
    'claim.settled CS-00002',
    'claim.closed CL-00001',
    'claim.settlement_cancelled CS-00002',
  ]);
  // The records still agree with each other.
  const check = (await request('/api/reconcile', { token: manager })).body;
  assert.equal(check.ok, true, JSON.stringify(check.checks.filter(k => k.bad)));
});

test('a claim needs the purchase receipt of its goods; a free piece has nothing to claim back; a photo may go with it', async () => {
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), randomBytes(64)]);
  const upload = async token =>
    (
      await (
        await fetch(`${base}/api/evidence`, {
          method: 'POST',
          headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/jpeg' },
          body: jpeg,
        })
      ).json()
    ).id;
  // Goods counted in, never received: no receipt, so no claim.
  const line = extra => ({ id: 'WW005', location: 'box', quantity: 1, ...extra });
  const ask = body => request('/api/claims', { body: { reason: 'สีตก', ...body } });
  assert.equal((await ask({ items: [line({ receipt_id: null })] })).status, 400);
  assert.equal((await ask({ items: [line()] })).status, 400);
  const source = (await request('/api/claims/source?product=WW005')).body;
  assert.deepEqual(source.receipts, []);
  // A piece given free (price 0) on its receipt: nothing to claim back.
  const free = (
    await request('/api/stock/receipts', {
      body: { items: [{ id: 'WW005', location: 'box', quantity: 1, unit_cost: 0, free: true }] },
    })
  ).body;
  const refused = await ask({ items: [line({ receipt_id: free.id })] });
  assert.equal(refused.status, 409);
  assert.match(refused.body.error, /ของแถม/);
  // Bought: claimed at the price paid, with a photo; somebody else's photo is not taken.
  const bought = (
    await request('/api/stock/receipts', {
      body: { items: [{ id: 'WW005', location: 'box', quantity: 2, unit_cost: 7000 }] },
    })
  ).body;
  assert.equal(
    (await ask({ items: [line({ receipt_id: bought.id })], evidence_id: await upload(staff2) })).status,
    404,
  );
  const photo = await upload(staff);
  const made = await ask({ items: [line({ receipt_id: bought.id, quantity: 2 })], evidence_id: photo });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  assert.deepEqual(
    [made.body.total_cost, made.body.evidence_id, made.body.items[0].receipt, made.body.items[0].unit_cost],
    [14000, photo, bought.number, 7000],
  );
  const seen = await fetch(`${base}/api/evidence/${photo}`, { headers: { Authorization: `Bearer ${manager}` } });
  assert.equal(seen.status, 200);
  // Approving asks for nothing more.
  assert.equal((await request(`/api/claims/${made.body.id}/approve`, { token: manager, body: {} })).status, 200);
  await request(`/api/claims/${made.body.id}/reject`, { token: manager, body: { reason: 'ทดสอบ' } });
});

// ---- Money by transfer through the shop's own QR, checked by a person (SRS T02 F-08).
const image = (seed = randomBytes(64)) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), seed]);
async function uploadImage(token, bytes = image()) {
  const r = await fetch(`${base}/api/evidence`, {
    method: 'POST',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/jpeg' },
    body: bytes,
  });
  return (await r.json()).id;
}
// A made-up PromptPay QR (phone 000-000-0000) with no amount.
const SHOP_QR = '00020101021129370016A000000677010111011300660000000005802TH530376463048956';
async function setQr() {
  const r = await request('/api/store-qr', {
    token: manager,
    body: {
      image_id: await uploadImage(manager),
      receiver_name: 'ร้าน เอฟ.ที. พัฒนา',
      account_text: 'xxx-x-x1234-x',
      payload: SHOP_QR,
    },
  });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.active;
}
const startTransfer = (body, token = staff) => request('/api/transfers', { token, body });
const slip = async (t, extra = {}, token = staff) =>
  request(`/api/transfers/${t.id}/slips`, {
    token,
    body: {
      evidence_id: extra.evidence_id ?? (await uploadImage(token)),
      amount: t.amount,
      transferred_at: clock.now().toISOString(),
      reference_no: `REF-${randomUUID()}`,
      ...extra,
    },
  });
const ALL = { receiver: true, amount: true, time: true, account: true };
const review = (t, slipId, result = 'PASS', extra = {}, token = staff) =>
  request(`/api/transfers/${t.id}/review`, { token, body: { slip_id: slipId, result, checks: ALL, ...extra } });
const transferMoney = async () =>
  (
    await pool.query(
      "SELECT count(*)::int n,coalesce(sum(amount),0)::int v FROM payment_records WHERE source='transfer'",
    )
  ).rows[0];

test("a transfer's QR is the shop's PromptPay QR with exactly the amount to pay in it", async () => {
  assert.equal(storeQrProblem(SHOP_QR), null);
  // The amount, the dynamic mark and a new checksum; the account is the shop's, untouched.
  assert.equal(
    amountQr(SHOP_QR, 36050),
    '00020101021229370016A0000006770101110113006600000000053037645406360.505802TH6304' +
      amountQr(SHOP_QR, 36050).slice(-4),
  );
  // A QR that is read back is whole: its own checksum passes, and it now has an amount.
  assert.match(storeQrProblem(amountQr(SHOP_QR, 36050)), /กำหนดยอดไว้แล้ว/);
  for (const [bad, why] of [
    ['https://example.com/pay/12345', /ไม่ใช่ QR พร้อมเพย์/],
    [SHOP_QR.replace('66000000000', '66000000001'), /ไม่ครบ/],
    [SHOP_QR.slice(0, -6), /ไม่ครบ|ไม่ใช่/],
  ]) {
    assert.match(storeQrProblem(bad), why);
    const r = await request('/api/store-qr', {
      token: manager,
      body: { image_id: await uploadImage(manager), receiver_name: 'x', payload: bad },
    });
    assert.equal(r.status, 400);
    assert.match(r.body.error, why);
  }
  const noText = await request('/api/store-qr', {
    token: manager,
    body: { image_id: await uploadImage(manager), receiver_name: 'x' },
  });
  assert.equal(noText.status, 400);
  const set = await setQr();
  assert.equal(set.with_amount, true);
  assert.equal(set.payload, undefined);
  const t = (await startTransfer({ cart: { WW001: 2 } })).body;
  assert.equal(t.qr, amountQr(SHOP_QR, t.amount));
  assert.match(t.qr, /5406360\.00/);
  assert.equal(t.payload, undefined);
  // A QR set before its text was read: the picture is shown, with no amount in it.
  await pool.query('UPDATE store_qrs SET payload=NULL');
  assert.equal((await request(`/api/transfers/${t.id}`)).body.qr, null);
  assert.equal((await request('/api/store-qr')).body.active.with_amount, false);
});

test('a transfer is money only when a person has checked its slip; the bill is then written once', async () => {
  // No QR set: the till is told to take cash or ask the manager.
  const none = await startTransfer({ cart: { WW001: 1 } });
  assert.equal(none.status, 409);
  assert.match(none.body.error, /ตั้งค่า QR/);
  // Only the manager sets the QR; staff and everyone signed in see it.
  assert.equal(
    (
      await request('/api/store-qr', {
        body: { image_id: await uploadImage(staff), receiver_name: 'x', payload: SHOP_QR },
      })
    ).status,
    403,
  );
  const qr = await setQr();
  assert.equal((await request('/api/store-qr')).body.active.id, qr.id);
  assert.equal((await fetch(`${base}/api/store-qr/image`, { headers: { Authorization: `Bearer ${staff}` } })).status, 200);
  // A transfer for exactly what the cart comes to. Shown QR is not money and moves no stock.
  const t0 = await startTransfer({ cart: { WW001: 2 } });
  assert.equal(t0.status, 201, JSON.stringify(t0.body));
  const t = t0.body;
  assert.deepEqual([t.amount, t.status, t.follow, t.receiver_name], [36000, 'AWAITING_SLIP', 'slip', qr.receiver_name]);
  assert.match(t.reference, /^TRF\d{6}-\d{5}$/);
  assert.equal((await startTransfer({ cart: { WW002: 1 } })).status, 409, 'one open transfer per cashier');
  assert.equal(await qty('WW001', 'shelf'), 10);
  // A PDF is not a slip.
  const pdf = await (
    await fetch(`${base}/api/evidence`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${staff}`, 'Content-Type': 'application/pdf' },
      body: Buffer.from('%PDF-1.4\n%test\n%%EOF\n'),
    })
  ).json();
  if (pdf.id) assert.equal((await slip(t, { evidence_id: pdf.id })).status, 400);
  // First slip fails the check: a reason is needed, the transfer needs a new slip.
  const first = (await slip(t)).body;
  assert.deepEqual([first.status, first.follow, first.slips.length], ['TO_REVIEW', 'review', 1]);
  // Every device is told how many slips wait for their check.
  const waiting = (await request('/api/state', { token: staff2 })).body.transfers;
  assert.deepEqual([waiting.follow, waiting.review], [1, 1]);
  // Whoever checks it sees the slip, though somebody else attached it.
  const get = (path, token = staff2) => fetch(`${base}${path}`, { headers: { Authorization: `Bearer ${token}` } });
  assert.equal((await get(`/api/evidence/${first.slips[0].evidence_id}`)).status, 404);
  const pic = await get(`/api/transfers/${t.id}/slips/${first.slips[0].id}/image`);
  assert.equal(pic.status, 200);
  assert.equal(pic.headers.get('content-type'), 'image/jpeg');
  assert.equal((await get(`/api/transfers/${randomUUID()}/slips/${first.slips[0].id}/image`)).status, 404);
  // The list of what is left to do finds it.
  assert.deepEqual(
    (await request('/api/transfers?follow=1')).body.rows.map(x => x.id),
    [t.id],
  );
  assert.equal((await review(t, first.slips[0].id, 'FAIL')).status, 400);
  const failed = (await review(t, first.slips[0].id, 'FAIL', { reason: 'ชื่อผู้รับไม่ตรง' })).body;
  assert.deepEqual([failed.status, failed.slips[0].result], ['NEEDS_FIX', 'FAIL']);
  assert.deepEqual(await transferMoney(), { n: 0, v: 0 });
  // A slip for another amount cannot be confirmed, and every point must be checked.
  const wrong = (await slip(t, { amount: 35000 })).body;
  assert.equal((await review(t, wrong.slips[1].id)).status, 409);
  const good = (await slip(t)).body;
  assert.deepEqual(
    good.slips.map(x => x.result),
    ['FAIL', 'REPLACED', 'PENDING'],
  );
  const pending = good.slips[2].id;
  assert.equal(
    (await review(t, pending, 'PASS', { checks: { ...ALL, account: false } })).status,
    400,
  );
  // Confirmed: the money, the bill and the shelf stock together, once.
  const key = randomUUID();
  const done = await request(`/api/transfers/${t.id}/review`, {
    key,
    body: { slip_id: pending, result: 'PASS', checks: ALL },
  });
  assert.equal(done.status, 200, JSON.stringify(done.body));
  assert.deepEqual(
    [done.body.status, done.body.follow, done.body.sale_error, done.body.receipt.method, done.body.receipt.total],
    ['CONFIRMED', null, null, 'พร้อมเพย์', 36000],
  );
  assert.equal(await qty('WW001', 'shelf'), 8);
  // Asked again (same key, or anew): nothing changes.
  assert.equal((await request(`/api/transfers/${t.id}/review`, { key, body: { slip_id: pending, result: 'PASS', checks: ALL } })).status, 200);
  assert.equal((await review(t, pending)).body.status, 'CONFIRMED');
  assert.equal((await request(`/api/transfers/${t.id}/cancel`, { body: { reason: 'x' } })).status, 409);
  assert.deepEqual(await transferMoney(), { n: 1, v: 36000 });
  assert.equal(await count('sales'), 1);
  assert.equal(await qty('WW001', 'shelf'), 8);
  assert.deepEqual((await request('/api/transfers?follow=1')).body.rows, []);
  assert.equal((await request('/api/transfers')).body.rows.length, 1);
  // A new QR set later: this transfer still shows the QR it was paid to.
  const before = await (await get(`/api/store-qr/image?id=${t.store_qr_id}`)).arrayBuffer();
  await setQr();
  assert.notEqual((await request('/api/store-qr')).body.active.id, t.store_qr_id);
  const old = await get(`/api/store-qr/image?id=${t.store_qr_id}`);
  assert.equal(old.status, 200);
  assert.deepEqual(Buffer.from(await old.arrayBuffer()), Buffer.from(before));
  // The same slip file cannot confirm a second transfer.
  const reused = (await pool.query('SELECT evidence_id FROM transfer_slips WHERE id=$1', [pending])).rows[0].evidence_id;
  const t2 = (await startTransfer({ cart: { WW002: 1 } })).body;
  const s2 = (await slip(t2, { evidence_id: reused })).body;
  const dup = await review(t2, s2.slips[0].id);
  assert.equal(dup.status, 409);
  assert.match(dup.body.error, /ใช้ยืนยันรายการ/);
  // Given up by somebody else: refused; by its starter, with a reason.
  assert.equal((await request(`/api/transfers/${t2.id}/cancel`, { token: staff2, body: { reason: 'x' } })).status, 403);
  const gone = (await request(`/api/transfers/${t2.id}/cancel`, { body: { reason: 'ลูกค้าเปลี่ยนใจ' } })).body;
  assert.deepEqual([gone.status, gone.slips[0].result], ['CANCELLED', 'REPLACED']);
  // Transfers are not drawer cash; the report shows confirmed money with its slip.
  const day = (await request(`/api/days/${today()}`, { token: manager })).body;
  assert.equal(day.expected_cash, 0);
  const report = (await request(`/api/reports/sales?from=${today()}&to=${today()}`, { token: manager })).body;
  assert.equal(report.transfers.confirmed.length, 1);
  assert.match(report.transfers.confirmed[0].reference_no, /^REF-/);
  assert.equal(report.transfers.pending.count, 0);
  const state = (await request('/api/state')).body;
  assert.deepEqual([state.transfers.qr, state.transfers.follow, state.transfers.review], [true, 0, 0]);
  const audits = (
    await pool.query("SELECT action FROM audit_logs WHERE action LIKE 'transfer.%' ORDER BY id")
  ).rows.map(r => r.action);
  for (const a of ['transfer.requested', 'transfer.slip_attached', 'transfer.slip_failed', 'transfer.confirmed', 'transfer.cancelled'])
    assert.ok(audits.includes(a), a);
  assert.equal((await request('/api/reconcile', { token: manager })).body.ok, true);
});

test('a transfer confirmed after its round closed is an adjustment of that round for the manager to approve; a bill that cannot be made leaves the money to follow up', async () => {
  await setQr();
  const t = (await startTransfer({ cart: { WW001: 1 } })).body;
  const started = t.business_date;
  // The goods sell out before the slip is checked, and the round closes.
  await pool.query("UPDATE stock SET quantity=0 WHERE product_id='WW001' AND location='shelf'");
  passClose();
  const s = (await slip(t)).body;
  const done = (await review(t, s.slips[0].id)).body;
  assert.equal(done.status, 'CONFIRMED');
  assert.equal(done.receipt, null);
  assert.ok(done.sale_error);
  assert.deepEqual([done.follow, done.available], ['money', 18000]);
  assert.deepEqual([done.adjustment.business_date, done.adjustment.status], [started, 'PENDING']);
  assert.equal((await request('/api/state', { token: manager })).body.transfers.adjustments, 1);
  const list = (await request(`/api/close-adjustments?pending=1`, { token: manager })).body.rows;
  assert.equal(list.length, 1);
  assert.equal(list[0].reference, t.reference);
  assert.equal(
    (await request(`/api/close-adjustments/${list[0].id}/approve`, { token: staff, body: {} })).status,
    403,
  );
  const ok = (await request(`/api/close-adjustments/${list[0].id}/approve`, { token: manager, body: {} })).body;
  assert.equal(ok.status, 'APPROVED');
  assert.equal((await request('/api/state', { token: manager })).body.transfers.adjustments, 0);
  // The money waits for a bill: anyone at the till makes it with that money.
  await pool.query("UPDATE stock SET quantity=10 WHERE product_id='WW001' AND location='shelf'");
  const bill = await request('/api/sales', {
    token: staff2,
    body: sale({ WW001: 1 }, { location: 'shelf', method: 'พร้อมเพย์', received: 18000, payment_record_id: done.payment_record_id }),
  });
  assert.equal(bill.status, 201, JSON.stringify(bill.body));
  assert.equal((await request(`/api/transfers/${t.id}`)).body.follow, null);
});

test('the difference of an exchange is paid by transfer: the exchange is finished the moment the slip is confirmed, and nothing changes while the transfer is open', async () => {
  await setQr();
  await pool.query("UPDATE products SET price=25000 WHERE id='WW005'");
  const s = (await request('/api/sales', { body: sale({ WW001: 1 }, { location: 'shelf' }) })).body;
  const h = (await rightsOf(s.id)).rows[0];
  const id = await approved(s, [piece(h)]);
  await choose(id, [{ id: 'WW005', quantity: 1 }]);
  assert.equal((await startTransfer({ exchange_id: id, difference: 6000 })).status, 409);
  const t = (await startTransfer({ exchange_id: id, difference: 7000 })).body;
  assert.deepEqual([t.amount, t.status, t.exchange_status], [7000, 'AWAITING_SLIP', 'approved']);
  assert.equal((await startTransfer({ exchange_id: id, difference: 7000 }, staff2)).status, 409);
  for (const [route, body] of [
    ['cancel', {}],
    ['items', { items: [{ id: 'WW002', quantity: 1 }] }],
    ['complete', { difference: 7000, cash: { received: 7000 } }],
  ]) {
    const r = await request(`/api/exchanges/${id}/${route}`, { body });
    assert.equal(r.status, 409, route);
    assert.match(r.body.error, /รายการโอน/, route);
  }
  const x = (await request(`/api/exchanges/${id}`)).body;
  assert.equal(x.qr_open.internal_ref, t.reference);
  const sl = (await slip(t)).body;
  const done = (await review(t, sl.slips[0].id)).body;
  assert.deepEqual([done.status, done.exchange_status, done.available, done.sale_error], ['CONFIRMED', 'completed', 0, null]);
  const after = (await request(`/api/exchanges/${id}`)).body;
  assert.deepEqual([after.status, after.difference, after.difference_method], ['completed', 7000, 'พร้อมเพย์']);
  assert.equal(await reserved('WW005'), 0);
  assert.equal((await request('/api/reconcile', { token: manager })).body.ok, true);
});

test('no transfer is started for goods kept aside for an exchange: the customer would pay for a bill that cannot be made', async () => {
  await setQr();
  const s = (await request('/api/sales', { body: sale({ WW001: 1 }, { location: 'shelf' }) })).body;
  const id = await approved(s, [piece((await rightsOf(s.id)).rows[0])]);
  await pool.query("UPDATE stock SET quantity=1 WHERE product_id='WW002' AND location='shelf'");
  assert.equal((await choose(id, [{ id: 'WW002', quantity: 1 }])).status, 200);
  const t = await startTransfer({ cart: { WW002: 1 } });
  assert.equal(t.status, 409, JSON.stringify(t.body));
  assert.match(t.body.error, /กันไว้/);
});

test('a product busy in another entry while the slip is confirmed: nothing is kept, and confirming again writes the bill', async () => {
  await setQr();
  const t = (await startTransfer({ cart: { WW001: 1 } })).body;
  const s = (await slip(t)).body;
  const other = await pool.connect();
  try {
    await other.query('BEGIN');
    await other.query("UPDATE products SET price=price WHERE id='WW001'");
    const busy = await review(t, s.slips[0].id);
    assert.equal(busy.status, 409, JSON.stringify(busy.body));
  } finally {
    await other.query('ROLLBACK');
    other.release();
  }
  assert.equal((await request(`/api/transfers/${t.id}`)).body.status, 'TO_REVIEW');
  const done = (await review(t, s.slips[0].id)).body;
  assert.deepEqual([done.status, done.sale_error, done.receipt?.total], ['CONFIRMED', null, 18000]);
});

test('a reference number that confirmed one transfer is refused for another, however it is typed', async () => {
  await setQr();
  const first = (await startTransfer({ cart: { WW001: 1 } })).body;
  const a = (await slip(first, { reference_no: 'ab12-3456 cd' })).body;
  // A second transfer takes the same number while neither is confirmed: the confirmation decides.
  const second = (await startTransfer({ cart: { WW001: 1 } }, staff2)).body;
  const b = (await slip(second, { reference_no: 'AB123456CD' }, staff2)).body;
  assert.equal((await review(first, a.slips[0].id)).body.status, 'CONFIRMED');
  const again = await review(second, b.slips[0].id);
  assert.equal(again.status, 409);
  assert.match(again.body.error, new RegExp(first.reference));
  const attached = await slip(second, { reference_no: 'AB12 3456 CD' }, staff2);
  assert.equal(attached.status, 409);
  // No number at all is not "the same number".
  const blank = await slip(second, { reference_no: '' }, staff2);
  assert.equal(blank.status, 201);
  assert.equal((await review(second, blank.body.slips.at(-1).id)).body.status, 'CONFIRMED');
});

test('one receipt paid twice at the same moment is paid once: the second sees what the first paid', async () => {
  const g = (
    await request('/api/stock/receipts', {
      body: { items: [{ id: 'WW001', location: 'box', quantity: 1, unit_cost: 12000 }] },
    })
  ).body;
  const pay = () =>
    request('/api/suppliers/payments', {
      token: manager,
      body: { receipt_id: g.id, amount: 12000, channel: 'transfer' },
    });
  const other = await pool.connect();
  let both;
  try {
    await other.query('BEGIN');
    await other.query('SELECT 1 FROM goods_receipts WHERE id=$1 FOR UPDATE', [g.id]);
    both = [pay(), pay()];
    await new Promise(done => setTimeout(done, 800));
  } finally {
    await other.query('COMMIT');
    other.release();
  }
  assert.deepEqual((await Promise.all(both)).map(r => r.status).sort(), [201, 409]);
});

test('cash and a transfer for the same exchange at the same moment: only one is taken', async () => {
  await setQr();
  await pool.query("UPDATE products SET price=25000 WHERE id='WW005'");
  const s = (await request('/api/sales', { body: sale({ WW001: 1 }, { location: 'shelf' }) })).body;
  const id = await approved(s, [piece((await rightsOf(s.id)).rows[0])]);
  await choose(id, [{ id: 'WW005', quantity: 1 }]);
  const other = await pool.connect();
  const wait = ms => new Promise(done => setTimeout(done, ms));
  let both;
  try {
    await other.query('BEGIN');
    await other.query('SELECT 1 FROM exchanges WHERE id=$1 FOR UPDATE', [id]);
    const asked = startTransfer({ exchange_id: id, difference: 7000 });
    await wait(500);
    const paid = finish(id, { difference: 7000, cash: { received: 7000 } }, staff2);
    await wait(500);
    both = [asked, paid];
  } finally {
    await other.query('COMMIT');
    other.release();
  }
  const [asked, paid] = await Promise.all(both);
  assert.deepEqual([asked.status, paid.status], [201, 409], JSON.stringify(paid.body));
});

// ---- The week (FR-29, FR-30). The test clock is moved to a weekday and an hour in Bangkok.
const goTo = (weekday, hour, minute = 0) => {
  // Bangkok's wall clock read through UTC fields.
  const now = new Date(Date.now() + ahead + 7 * 3600000);
  const target = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate(), hour, minute));
  let days = (weekday - now.getUTCDay() + 7) % 7;
  if (days === 0 && target <= now) days = 7;
  ahead += target.getTime() + days * 86400000 - now.getTime();
};
const daysOn = (day, n) => {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};

test('a bill made after 17:00 is in the next round only: the round that closed with nothing in it is not listed', async () => {
  // 18:00 on a Wednesday: that day's round closed an hour ago with nothing recorded in it.
  goTo(3, 18);
  const open = today();
  assert.equal((await request('/api/cash', { body: { type: 'opening', amount: 100000 } })).status, 201);
  const cash = await request('/api/sales', { body: sale({ WW001: 1 }) });
  const qr = await request('/api/sales', {
    body: sale({ WW002: 1 }, { method: 'พร้อมเพย์', received: 18000, confirmed: true }),
  });
  assert.deepEqual([cash.status, qr.status], [201, 201]);
  const days = (await request('/api/days')).body;
  assert.equal(days.business.open, open);
  assert.deepEqual(days.rows, []);
  assert.equal(days.to_count, 0);
  const round = (await request(`/api/days/${open}`)).body;
  assert.deepEqual([round.net_sales, round.round.status], [36000, 'OPEN']);
  // The next 17:00 passes: now that round is the one to count, and it is the only one.
  passClose();
  assert.deepEqual(
    (await request('/api/days')).body.rows.map(r => [r.date, r.status]),
    [[open, 'AUTO_CLOSED']],
  );
});

test("staff record ordinary drawer expenses; manager top-ups remain restricted; what the manager puts in from their own account is owed back and comes out of the handover", async () => {
  const drawerCash = async () => (await request('/api/weeks', { token: manager })).body.drawer_cash;
  // ---- Wednesday: the drawer is counted for the first time (anyone may), 10,000 baht.
  goTo(3, 11);
  assert.equal((await request('/api/cash', { body: { type: 'opening', amount: 1000000 } })).status, 201);
  // FR-26 permits staff expenses. Use a zero-net round trip to leave the following figures intact.
  const expense = await request('/api/cash', {body:{type:'out',amount:1000,reason:'ค่าใช้จ่ายร้าน'}});
  assert.equal(expense.status,201);
  assert.equal((await request(`/api/cash/${expense.body.id}/reverse`,{body:{}})).status,403);
  assert.equal((await request(`/api/cash/${expense.body.id}/reverse`,{token:manager,body:{}})).status,201);
  assert.equal((await request('/api/change-fund/top-up', { body: { amount: 200000 } })).status, 403);
  assert.equal(await count('cash_movements'), 3);
  // The drawer runs low in the middle of the week: 9,000 baht goes out for goods.
  assert.equal(
    (
      await request('/api/cash', {
        token: manager,
        body: { type: 'out', amount: 900000, reason: 'จ่ายค่าสินค้า' },
      })
    ).status,
    201,
  );
  // Staff see what the drawer holds, and the entries of the day.
  const seen = (await request('/api/cash')).body;
  assert.deepEqual([seen.expected_cash, seen.rows.length], [100000, 4]);
  // The manager puts in 2,000 baht of their own: the drawer has it, and the shop owes it.
  const topped = await request('/api/change-fund/top-up', {
    token: manager,
    body: { amount: 200000, note: 'เงินหมดกลางสัปดาห์' },
  });
  assert.equal(topped.status, 201);
  assert.deepEqual(
    [topped.body.drawer_cash, topped.body.top_up_needed, topped.body.owed],
    [300000, 700000, 200000],
  );
  assert.deepEqual(
    topped.body.advances.map(a => [a.kind, a.amount, a.owed, a.reason]),
    [['top_up', 200000, 200000, 'ผู้จัดการเติมเงินลิ้นชัก: เงินหมดกลางสัปดาห์']],
  );
  const topUp = topped.body.advances[0];
  assert.match(topUp.number, /^TU-\d{5}$/);
  // A top-up recorded by mistake is cancelled the same day: nothing is owed for it.
  const wrong = await request('/api/change-fund/top-up', { token: manager, body: { amount: 50000 } });
  assert.equal(wrong.body.owed, 250000);
  const wrongId = wrong.body.top_ups[0].id;
  assert.equal((await request(`/api/cash/${wrongId}/reverse`, { token: manager, body: {} })).status, 201);
  let fund = (await request('/api/change-fund', { token: manager })).body;
  assert.deepEqual([fund.owed, fund.drawer_cash, fund.advances.length], [200000, 300000, 1]);
  // ---- Sales fill the drawer again; on Saturday the week closes with 12,000 baht in it.
  await request('/api/sales', {
    body: sale({ WW001: 10, WW002: 10, WW003: 10, WW004: 10 }, { received: 720000 }),
  });
  const start = (await request('/api/weeks')).body.rows[0].week_start;
  goTo(6, 16);
  const saturday = today();
  await request('/api/sales', { body: sale({ WW005: 10 }, { received: 180000 }) });
  goTo(6, 17, 30);
  assert.equal(await drawerCash(), 1200000);
  // The rounds of the week are counted before the money is handed over.
  await countRounds([saturday]);
  assert.equal(
    (
      await request(`/api/days/${saturday}/count`, {
        body: { counted_cash: 1200000, expected_cash: 1200000 },
      })
    ).status,
    201,
  );
  // Staff hand over what is above the 10,000 baht that stays (they do not take money out otherwise).
  const handed = await request(`/api/weeks/${start}/handover`, {
    body: { amount: 200000, receiver_name: 'ผู้จัดการ', drawer_cash: 1200000 },
  });
  assert.deepEqual([handed.status, handed.body.to_deposit], [201, 200000]);
  await request(`/api/weeks/${start}/confirm`, { token: manager, body: {} });
  const w = (await request(`/api/weeks/${start}`, { token: manager })).body;
  assert.deepEqual(
    w.advances.map(a => [a.kind, a.number, a.owed]),
    [['top_up', topUp.number, 200000]],
  );
  // ---- The manager takes the top-up back out of the handed money: one source named, never
  // more than is owed, and the drawer is not touched.
  const compensate = (body, token = manager) => request(`/api/weeks/${start}/compensations`, { token, body });
  const id = Number(topUp.id);
  assert.equal((await compensate({ amount: 1000 })).status, 400);
  assert.equal((await compensate({ top_up_id: id, refund_id: randomUUID(), amount: 1000 })).status, 400);
  assert.equal((await compensate({ top_up_id: id, amount: 300001 })).status, 409);
  assert.equal((await compensate({ top_up_id: wrongId, amount: 1000 })).status, 404);
  assert.equal((await compensate({ top_up_id: id, amount: 1000 }, staff)).status, 403);
  const back = await compensate({ top_up_id: id, amount: 100000, note: 'หักคืนบางส่วน' });
  assert.deepEqual([back.status, back.body.compensated, back.body.to_deposit], [201, 100000, 100000]);
  assert.equal(await drawerCash(), 1000000);
  fund = (await request('/api/change-fund', { token: manager })).body;
  assert.deepEqual(
    [fund.owed, fund.advances[0].owed, fund.top_up_needed, fund.top_ups.find(x => x.id === id).settled],
    [100000, 100000, 0, 100000],
  );
  assert.deepEqual(
    (await request(`/api/weeks/${start}`, { token: manager })).body.compensations.map(k => [
      k.kind,
      k.refund,
      k.amount,
    ]),
    [['top_up', topUp.number, 100000]],
  );
  // A top-up that was taken back, even in part, stands: it is not cancelled any more.
  const late = await request(`/api/cash/${id}/reverse`, { token: manager, body: {} });
  assert.equal(late.status, 409);
  assert.match(late.body.error, /หักคืนผู้จัดการไปแล้ว/);
  // The rest is taken back; nothing is owed any more.
  assert.equal((await compensate({ top_up_id: id, amount: 100000 })).status, 201);
  assert.equal((await compensate({ top_up_id: id, amount: 1 })).status, 409);
  fund = (await request('/api/change-fund', { token: manager })).body;
  assert.deepEqual([fund.owed, fund.advances.length], [0, 0]);
  const records = (await request('/api/reconcile', { token: manager })).body;
  assert.equal(records.ok, true, JSON.stringify(records.checks.filter(k => k.bad)));
});

test('the week ends on Saturday: the drawer keeps its 10,000 baht, the rest is handed over once, and what the manager is owed comes out of that money', async () => {
  const week = async start => (await request(`/api/weeks/${start}`, { token: manager })).body;
  const drawerCash = async () => (await request('/api/weeks', { token: manager })).body.drawer_cash;
  // ---- Wednesday: the drawer starts with its change fund of 10,000 baht.
  goTo(3, 11);
  await request('/api/cash', { body: { type: 'opening', amount: 1000000 } });
  await request('/api/sales', { body: sale({ WW001: 5 }, { received: 90000 }) });
  await request('/api/sales', {
    body: sale({ WW002: 1 }, { method: 'พร้อมเพย์', received: 18000, confirmed: true }),
  });
  await request('/api/cash', { token: manager, body: { type: 'out', amount: 30000, reason: 'ค่าน้ำแข็ง' } });
  // A bill is cancelled and the manager gives the customer the money from their own pocket: the
  // cash of that bill stays in the drawer, and the shop owes the manager 180 baht.
  const gone = (await request('/api/sales', { body: sale({ WW003: 1 }, { received: 18000 }) })).body;
  const refunded = await request(`/api/sales/${gone.uuid}/cancel`, {
    token: manager,
    body: {
      reason: 'ลูกค้าเปลี่ยนใจ',
      returns: [{ id: 'WW003', location: 'box', qty: 1 }],
      refund: { amount: 18000, method: 'เงินสด', paid_from: 'manager' },
    },
  });
  assert.equal(refunded.status, 200);
  assert.equal(await drawerCash(), 1078000);
  let list = (await request('/api/weeks')).body;
  const start = list.rows[0].week_start;
  assert.deepEqual(
    [list.rows.length, list.rows[0].status, list.rows[0].total, list.expected_handover, list.top_up_needed],
    [1, 'OPEN', 108000, 78000, 0],
  );
  assert.equal(new Date(`${start}T00:00:00Z`).getUTCDay(), 0, 'a week begins on Sunday');
  assert.equal(list.rows[0].week_end, daysOn(start, 6));
  const hand = (body, token = staff) => request(`/api/weeks/${start}/handover`, { token, body });
  // Not before the week has ended; and a week is named by its Sunday.
  assert.equal((await hand({ amount: 78000, receiver_name: 'ผู้จัดการ' })).status, 409);
  assert.equal((await request(`/api/weeks/${daysOn(start, 1)}`)).status, 400);
  // ---- Saturday afternoon: one more cash bill. At 17:00 the round, and the week, are closed.
  goTo(6, 16);
  const saturday = today();
  assert.equal(saturday, daysOn(start, 6));
  await request('/api/sales', { body: sale({ WW004: 2 }, { received: 36000 }) });
  goTo(6, 17, 30);
  assert.equal(today(), daysOn(start, 7));
  list = (await request('/api/weeks')).body;
  assert.deepEqual(
    list.rows.map(r => [r.week_start, r.status, r.bills, r.total]),
    [
      [daysOn(start, 7), 'OPEN', 0, 0],
      [start, 'WAITING', 3, 144000],
    ],
  );
  // Staff are not shown what the drawer holds while the closed round waits for its count.
  assert.deepEqual([list.drawer_cash, list.expected_handover, list.count_first], [null, null, saturday]);
  assert.deepEqual(
    [(await request('/api/cash')).body.expected_cash, (await request('/api/cash')).body.count_first],
    [null, saturday],
  );
  list = (await request('/api/weeks', { token: manager })).body;
  assert.deepEqual([list.drawer_cash, list.expected_handover], [1114000, 114000]);
  assert.deepEqual((await request('/api/state')).body.week, { to_confirm: 0, waiting: 1 });
  let w = await week(start);
  assert.deepEqual([w.status, w.total, w.cash, w.qr, w.bills], ['WAITING', 144000, 126000, 18000, 3]);
  assert.deepEqual(
    w.days.map(d => d.total),
    [0, 0, 0, 108000, 0, 0, 36000],
  );
  assert.deepEqual(
    w.advances.map(a => [a.number, a.amount, a.owed]),
    [['RF-00001', 18000, 18000]],
  );
  // Every round of the week is counted first: Wednesday's as well as Saturday's, whose count is
  // of the drawer before the money leaves.
  const early = await hand({ amount: 114000, receiver_name: 'ผู้จัดการ' });
  assert.equal(early.status, 409);
  assert.match(early.body.error, /นับเงินปิดรอบให้ครบทุกวันของสัปดาห์ก่อน/);
  assert.deepEqual(w.uncounted, [daysOn(start, 3), saturday]);
  assert.deepEqual(await countRounds([saturday]), [daysOn(start, 3)]);
  assert.deepEqual((await week(start)).uncounted, [saturday]);
  assert.equal((await hand({ amount: 114000, receiver_name: 'ผู้จัดการ' })).status, 409);
  assert.equal(
    (
      await request(`/api/days/${saturday}/count`, {
        body: { counted_cash: 1114000, expected_cash: 1114000 },
      })
    ).status,
    201,
  );
  // Refused: an amount chosen against a figure that has changed, more than the drawer holds, no receiver.
  assert.equal((await hand({ amount: 114000, receiver_name: 'ผู้จัดการ', drawer_cash: 1 })).status, 409);
  assert.equal((await hand({ amount: 1114001, receiver_name: 'ผู้จัดการ' })).status, 409);
  assert.equal((await hand({ amount: 114000, receiver_name: ' ' })).status, 400);
  assert.equal(await count('weekly_summaries'), 0);
  // ---- FR-29: staff hand over what is above the change fund. The drawer goes down once.
  const key = randomUUID();
  const handed = await request(`/api/weeks/${start}/handover`, {
    key,
    body: { amount: 114000, receiver_name: 'ผู้จัดการ', drawer_cash: 1114000, note: 'นับต่อหน้ากัน' },
  });
  await request(`/api/weeks/${start}/handover`, {
    key,
    body: { amount: 114000, receiver_name: 'ผู้จัดการ', drawer_cash: 1114000, note: 'นับต่อหน้ากัน' },
  });
  assert.deepEqual(
    [
      handed.status,
      handed.body.number,
      handed.body.drawer_cash,
      handed.body.expected_handover,
      handed.body.handed_amount,
      handed.body.handed_by,
      handed.body.to_deposit,
    ],
    [201, 'WK-00001', 1114000, 114000, 114000, 'พนักงาน', 114000],
  );
  assert.deepEqual(
    [handed.body.total_sales, handed.body.total_cost, handed.body.gross_profit],
    [144000, 0, 0],
  );
  assert.equal((await hand({ amount: 1000, receiver_name: 'ผู้จัดการ' })).status, 409);
  assert.equal(await drawerCash(), 1000000);
  const entry = (
    await pool.query("SELECT id,type,amount,reference,kind FROM cash_movements WHERE kind='HANDOVER'")
  ).rows;
  assert.deepEqual(
    entry.map(e => [e.type, e.amount, e.reference]),
    [['out', 114000, 'WK-00001']],
  );
  // It is undone where it was made, not from the list of drawer entries.
  assert.equal((await request(`/api/cash/${entry[0].id}/reverse`, { token: manager, body: {} })).status, 409);
  assert.deepEqual((await request('/api/state')).body.week, { to_confirm: 1, waiting: 0 });
  // ---- The manager confirms having received it: a record apart from the handover.
  const deposit = body => request(`/api/weeks/${start}/deposits`, { token: manager, body });
  const compensate = body => request(`/api/weeks/${start}/compensations`, { token: manager, body });
  const advance = w.advances[0].id;
  assert.equal((await deposit({ amount: 1000, deposited_on: today() })).status, 409);
  assert.equal((await compensate({ refund_id: advance, amount: 1000 })).status, 409);
  assert.equal((await request(`/api/weeks/${start}/confirm`, { body: {} })).status, 403);
  const confirmed = await request(`/api/weeks/${start}/confirm`, { token: manager, body: {} });
  assert.deepEqual([confirmed.status, confirmed.body.confirmed_by], [200, 'ผู้จัดการ']);
  assert.equal((await request(`/api/weeks/${start}/confirm`, { token: manager, body: {} })).status, 409);
  assert.equal((await week(start)).status, 'CONFIRMED');
  // ---- FR-30: what the manager paid for the shop comes out of the handed money. The amount owed
  // goes down; the drawer is not touched; no second refund to the customer is recorded.
  assert.equal((await compensate({ refund_id: advance, amount: 18001 })).status, 409);
  assert.equal(
    (await request(`/api/weeks/${start}/compensations`, { body: { refund_id: advance, amount: 18000 } }))
      .status,
    403,
  );
  const repaid = await compensate({ refund_id: advance, amount: 18000 });
  assert.deepEqual([repaid.status, repaid.body.compensated, repaid.body.to_deposit], [201, 18000, 96000]);
  assert.equal((await compensate({ refund_id: advance, amount: 1 })).status, 409);
  assert.deepEqual([await drawerCash(), await count('refunds')], [1000000, 1]);
  assert.deepEqual((await request('/api/refunds?outstanding=1', { token: manager })).body.rows, []);
  assert.deepEqual(
    (
      await pool.query(
        'SELECT amount,paid_from,weekly_summary_id IS NOT NULL AS linked FROM manager_settlements',
      )
    ).rows,
    [{ amount: 18000, paid_from: 'handover', linked: true }],
  );
  // ---- The rest is put in the bank: records of where the money went, the drawer as it was.
  assert.equal((await deposit({ amount: 96001, deposited_on: today() })).status, 409);
  assert.equal((await deposit({ amount: 1000, deposited_on: daysOn(today(), 1) })).status, 400);
  assert.equal(
    (await request(`/api/weeks/${start}/deposits`, { body: { amount: 1000, deposited_on: today() } })).status,
    403,
  );
  const first = await deposit({ amount: 60000, deposited_on: today(), reference_no: 'SLIP-1' });
  assert.deepEqual([first.status, first.body.deposit, first.body.to_deposit], [201, 'BD-00001', 36000]);
  const second = await deposit({ amount: 36000, deposited_on: today() });
  assert.deepEqual(
    [second.body.deposit, second.body.deposited, second.body.to_deposit],
    ['BD-00002', 96000, 0],
  );
  assert.equal(await drawerCash(), 1000000);
  // A deposit recorded by mistake is cancelled, not erased; what stands cannot be pulled from under.
  w = await week(start);
  const undone = await request(`/api/weeks/deposits/${w.deposits[1].id}/cancel`, {
    token: manager,
    body: { reason: 'ยังไม่ได้ไปธนาคาร' },
  });
  assert.equal(undone.status, 200);
  w = await week(start);
  assert.deepEqual(
    w.deposits.map(d => [d.number, d.amount, d.cancelled]),
    [
      ['BD-00001', 60000, false],
      ['BD-00002', 36000, true],
    ],
  );
  assert.deepEqual([w.handover.deposited, w.handover.to_deposit], [60000, 36000]);
  assert.deepEqual(
    w.compensations.map(k => [k.refund, k.amount]),
    [['RF-00001', 18000]],
  );
  assert.equal(
    (await request(`/api/weeks/${start}/handover/cancel`, { token: manager, body: { reason: 'ผิด' } }))
      .status,
    409,
  );
  // ---- The change fund against 10,000 baht: real money put in is a drawer entry of its own.
  assert.equal((await request('/api/change-fund')).status, 403);
  let fund = (await request('/api/change-fund', { token: manager })).body;
  assert.deepEqual(
    [fund.drawer_cash, fund.change_fund, fund.top_up_needed, fund.owed, fund.top_ups.length],
    [1000000, 1000000, 0, 0, 0],
  );
  await request('/api/cash', { token: manager, body: { type: 'out', amount: 50000, reason: 'ซื้อถุง' } });
  fund = (await request('/api/change-fund', { token: manager })).body;
  assert.deepEqual([fund.drawer_cash, fund.top_up_needed], [950000, 50000]);
  assert.equal((await request('/api/change-fund/top-up', { body: { amount: 50000 } })).status, 403);
  const topped = await request('/api/change-fund/top-up', {
    token: manager,
    body: { amount: 50000, note: 'แบงก์ย่อย' },
  });
  assert.deepEqual(
    [topped.status, topped.body.drawer_cash, topped.body.top_up_needed, topped.body.top_ups.length],
    [201, 1000000, 0, 1],
  );
  assert.deepEqual(
    (await pool.query("SELECT type,amount,reason,owed_to_manager FROM cash_movements WHERE kind='TOP_UP'"))
      .rows,
    [{ type: 'in', amount: 50000, reason: 'ผู้จัดการเติมเงินลิ้นชัก: แบงก์ย่อย', owed_to_manager: true }],
  );
  // It came from the manager's own account, so the shop owes it back.
  assert.deepEqual(
    [topped.body.owed, topped.body.advances.map(a => [a.kind, a.amount, a.owed])],
    [50000, [['top_up', 50000, 50000]]],
  );
  // ---- A handover recorded wrongly: the manager cancels it, the money is back in the drawer by
  // the records, the cancelled record stays, and the week can be handed over again.
  goTo(6, 17, 30);
  const next = daysOn(start, 7);
  // That week's rounds are counted before its money is handed over, too.
  assert.equal(
    (await request(`/api/weeks/${next}/handover`, { body: { amount: 20000, receiver_name: 'ผู้จัดการ' } }))
      .status,
    409,
  );
  await countRounds();
  const wrong = await request(`/api/weeks/${next}/handover`, {
    body: { amount: 20000, receiver_name: 'ผู้จัดการ' },
  });
  assert.deepEqual([wrong.status, wrong.body.number, wrong.body.expected_handover], [201, 'WK-00002', 0]);
  assert.equal(await drawerCash(), 980000);
  assert.equal(
    (await request(`/api/weeks/${next}/handover/cancel`, { body: { reason: 'ผิด' } })).status,
    403,
  );
  const cancelled = await request(`/api/weeks/${next}/handover/cancel`, {
    token: manager,
    body: { reason: 'ไม่ต้องส่งมอบ ลิ้นชักมีแค่เงินทอน' },
  });
  assert.equal(cancelled.status, 200);
  assert.equal(await drawerCash(), 1000000);
  // Nothing above the change fund: the week is closed with a handover of nothing, and no drawer entry.
  const nothing = await request(`/api/weeks/${next}/handover`, {
    body: { amount: 0, receiver_name: 'ผู้จัดการ' },
  });
  assert.deepEqual([nothing.status, nothing.body.number, nothing.body.handed_amount], [201, 'WK-00003', 0]);
  assert.deepEqual(
    (
      await pool.query(
        'SELECT number::int,handed_amount,cancelled_at IS NOT NULL AS cancelled FROM weekly_summaries ORDER BY number',
      )
    ).rows,
    [
      { number: 1, handed_amount: 114000, cancelled: false },
      { number: 2, handed_amount: 20000, cancelled: true },
      { number: 3, handed_amount: 0, cancelled: false },
    ],
  );
  assert.equal(
    Number((await pool.query("SELECT count(*) FROM cash_movements WHERE kind='HANDOVER'")).rows[0].count),
    3,
  );
  // Who did what is on record, and the records still agree.
  assert.deepEqual(
    (
      await pool.query("SELECT action,reference FROM audit_logs WHERE action LIKE 'week.%' ORDER BY id")
    ).rows.map(a => `${a.action} ${a.reference}`),
    [
      'week.handed WK-00001',
      'week.confirmed WK-00001',
      'week.compensated WK-00001',
      'week.deposited BD-00001',
      'week.deposited BD-00002',
      'week.deposit_cancelled BD-00002',
      'week.handed WK-00002',
      'week.handover_cancelled WK-00002',
      'week.handed WK-00003',
    ],
  );
  const check = (await request('/api/reconcile', { token: manager })).body;
  assert.equal(check.ok, true, JSON.stringify(check.checks.filter(k => k.bad)));
});

test('what the shop owes the manager is given back the same ways, whichever kind it is: cash from the drawer or a transfer, never more than is owed', async () => {
  await request('/api/cash', { body: { type: 'opening', amount: 200000 } });
  const fund = async () => (await request('/api/change-fund', { token: manager })).body;
  const topped = await request('/api/change-fund/top-up', { token: manager, body: { amount: 200000 } });
  assert.equal(topped.status, 201);
  const owed = topped.body.advances[0];
  // Who put the money in is named with it.
  assert.deepEqual([owed.kind, owed.owed, typeof owed.actor], ['top_up', 200000, 'string']);
  const settle = (body, token = manager) =>
    request(`/api/change-fund/top-ups/${owed.id}/settle`, { token, body });
  assert.equal((await settle({ amount: 1000, paid_from: 'drawer' }, staff)).status, 403);
  assert.equal((await settle({ amount: 1000, paid_from: 'handover' })).status, 400);
  assert.equal((await settle({ amount: 300001, paid_from: 'transfer' })).status, 409);
  // More than the drawer holds cannot come out of it.
  assert.equal((await settle({ amount: 600000, paid_from: 'drawer' })).status, 409);
  // A transfer from the shop's account does not touch the drawer.
  const moved = await settle({ amount: 100000, paid_from: 'transfer', note: 'โอนคืน' });
  assert.deepEqual([moved.status, moved.body.owed, moved.body.drawer_cash], [200, 100000, 400000]);
  // Cash from the drawer does, and is listed among the day's entries under the top-up's number.
  const paid = await settle({ amount: 50000, paid_from: 'drawer' });
  assert.deepEqual([paid.status, paid.body.owed, paid.body.drawer_cash], [200, 50000, 350000]);
  const day = (await request(`/api/days/${today()}`, { token: manager })).body;
  assert.equal(day.expected_cash, 350000);
  assert.deepEqual(
    day.entries.filter(e => e.kind === 'settlement').map(e => [e.amount, e.reference]),
    [[-50000, owed.number]],
  );
  assert.equal((await settle({ amount: 50001, paid_from: 'transfer' })).status, 409);
  assert.equal((await settle({ amount: 50000, paid_from: 'transfer' })).status, 200);
  assert.deepEqual([(await fund()).owed, (await fund()).advances], [0, []]);
  // Given back: the top-up can no longer be cancelled.
  assert.equal((await request(`/api/cash/${owed.id}/reverse`, { token: manager, body: {} })).status, 409);
  const check = (await request('/api/reconcile', { token: manager })).body;
  assert.equal(check.ok, true, JSON.stringify(check.checks.filter(k => k.bad)));
});

test('a purchase price of 0 is taken only for goods said to be given free, and does not become what the item costs', async () => {
  const receive = items => request('/api/stock/receipts', { body: { items } });
  const line = extra => ({ id: 'WW001', location: 'box', quantity: 2, ...extra });
  assert.equal((await receive([line({ unit_cost: 12000 })])).status, 201);
  const cost = async () =>
    (await pool.query("SELECT unit_cost FROM products WHERE id='WW001'")).rows[0].unit_cost;
  assert.equal(await cost(), 12000);
  // A forgotten price is refused; so is "free" with a price.
  const forgotten = await receive([line({ unit_cost: 0 })]);
  assert.equal(forgotten.status, 400);
  assert.match(forgotten.body.error, /ของแถม/);
  assert.equal((await receive([line({ unit_cost: 500, free: true })])).status, 400);
  const free = await receive([line({ unit_cost: 0, free: true })]);
  assert.deepEqual([free.status, free.body.total_cost], [201, 0]);
  // The goods are in stock, and the last price paid is still the item's cost.
  assert.equal(await cost(), 12000);
});

test('an exchange still open after the last day of the week since the first purchase is closed by the system; what was kept aside can be sold again', async () => {
  const s = (await request('/api/sales', { body: sale({ WW001: 1 }) })).body;
  const h = (await rightsOf(s.id)).rows[0];
  const x = await approved(s, [piece(h)]);
  assert.equal((await choose(x, [{ id: 'WW002', quantity: 1 }])).status, 200);
  assert.equal(await reserved('WW002'), 1);
  const look = async () => (await request(`/api/exchanges/${x}`)).body;
  // Bought on the 1st: until the 8th the request stands, with its goods kept aside.
  for (let day = 0; day < 7; day++) passClose();
  await request('/api/state');
  assert.deepEqual([(await look()).status, await reserved('WW002')], ['approved', 1]);
  // On the 9th the system closes it, whoever looks first: the goods are free, nothing has moved.
  passClose();
  const state = (await request('/api/state')).body;
  assert.deepEqual(state.exchanges, { pending: 0, approved: 0 });
  const closed = await look();
  assert.deepEqual([closed.status, await reserved('WW002')], ['cancelled', 0]);
  assert.match(closed.cancel_reason, /พ้นกำหนดเปลี่ยนสินค้า 7 วัน/);
  assert.equal((await finish(x, { difference: 0 })).status, 409);
  assert.equal((await rightsOf(s.id)).rows[0].free, 1);
  assert.deepEqual(
    (
      await pool.query(
        "SELECT actor_type,details->>'was' AS was FROM audit_logs WHERE action='exchange.expired'",
      )
    ).rows,
    [{ actor_type: 'SYSTEM', was: 'approved' }],
  );
  const check = (await request('/api/reconcile', { token: manager })).body;
  assert.equal(check.ok, true, JSON.stringify(check.checks.filter(k => k.bad)));
});

test('an exchange cannot reserve a staff-created product awaiting its price', async () => {
  const bill = (await request('/api/sales', { body: sale() })).body;
  const source = await rightsOf(bill.id);
  const x = await approved(bill, [piece(source.rows[0])]);
  const made = await request('/api/products/batch', {
    body: { name: 'ยังไม่ตั้งราคา', variants: [{ color: '', size: 'XL' }] },
  });
  assert.equal(made.status, 201);
  const p = made.body.rows[0];
  await pool.query("UPDATE stock SET quantity=3 WHERE product_id=$1 AND location='shelf'", [p.id]);
  const result = await choose(x, [{ id: p.id, quantity: 1 }]);
  assert.equal(result.status, 409);
  assert.match(result.body.error, /ยืนยันราคา/);
  assert.equal(await reserved(p.id), 0);
});

test('top-ups respect the per-entry and drawer limits, including concurrent requests; sales may exceed the drawer target', async () => {
  await request('/api/cash', { body: { type: 'opening', amount: 950000 } });
  const top = (amount, key = randomUUID()) =>
    request('/api/change-fund/top-up', { token: manager, key, body: { amount } });
  assert.equal((await top(200001)).status, 400);
  assert.equal((await top(100000)).status, 409);
  assert.equal(await count('cash_movements'), 1);
  const keys = [randomUUID(), randomUUID()];
  const attempts = await Promise.all(keys.map(key => top(50000, key)));
  assert.deepEqual(attempts.map(r => r.status).sort(), [201, 409]);
  const winning = attempts.findIndex(r => r.status === 201);
  assert.equal((await top(50000, keys[winning])).status, 201);
  let fund = (await request('/api/change-fund', { token: manager })).body;
  assert.deepEqual([fund.drawer_cash, fund.owed, fund.advances.length], [1000000, 50000, 1]);
  assert.equal((await top(1)).status, 409);
  assert.equal((await request('/api/sales', { body: sale({ WW001: 1 }, { received: 18000 }) })).status, 201);
  assert.equal((await top(1)).status, 409);
  fund = (await request('/api/change-fund', { token: manager })).body;
  assert.equal(fund.drawer_cash, 1018000);
  assert.equal((await request('/api/reconcile', { token: manager })).body.ok, true);
});

test('cash tender and customer change are deducted exactly once, including replay and next-round carry', async () => {
  await request('/api/cash', { body: { type: 'opening', amount: 100000 } });
  const key = randomUUID();
  const body = sale({ WW001: 1 }, { received: 50000 });
  const sold = await request('/api/sales', { key, body });
  assert.equal(sold.status, 201);
  assert.deepEqual([sold.body.total, sold.body.received, sold.body.change], [18000, 50000, 32000]);
  const replay = await request('/api/sales', { key, body });
  assert.equal(replay.body.uuid, sold.body.uuid);
  const exact = await request('/api/sales', { body: sale({ WW002: 1 }, { received: 18000 }) });
  assert.equal(exact.status, 201);
  const qr = await request('/api/sales', {
    body: sale({ WW003: 1 }, { method: 'พร้อมเพย์', received: 18000, confirmed: true }),
  });
  assert.equal(qr.status, 201);
  const day = (await request(`/api/days/${today()}`, { token: manager })).body;
  assert.deepEqual(
    [day.cash.sales_received, day.cash.sales_change, day.cash.sales, day.cash.net, day.expected_cash],
    [68000, 32000, 36000, 36000, 136000],
  );
  assert.equal(await count('sales'), 3);
  passClose();
  const next = (await request(`/api/days/${today()}`, { token: manager })).body;
  assert.equal(next.cash.start, 136000);
  assert.equal(next.expected_cash, 136000);
});

test('every staff member can submit manager-requested counts; simultaneous results never overwrite and approval remains manager-only', async () => {
  for (const token of [staff, staff2]) {
    const k = await request('/api/counts', { token: manager, body: { location: 'shelf', items: ['WW001'] } });
    assert.equal(k.body.created_role, 'manager');
    assert.ok((await request('/api/counts', { token })).body.rows.some(r => r.id === k.body.id));
    assert.equal((await request(`/api/counts/${k.body.id}/cancel`, { token, body: {} })).status, 403);
    const submitted = await request(`/api/counts/${k.body.id}/submit`, {
      token,
      body: { counted: { WW001: 8 } },
    });
    assert.equal(submitted.status, 200);
    assert.equal(
      (await request(`/api/counts/${k.body.id}/approve`, { token, body: { reason: 'นับแล้ว' } })).status,
      403,
    );
    assert.equal(
      (await request(`/api/counts/${k.body.id}/approve`, { token: manager, body: { reason: 'ยืนยันผล' } }))
        .status,
      200,
    );
  }
  const k = (await request('/api/counts', { token: manager, body: { location: 'box', items: ['WW002'] } }))
    .body;
  const attempts = await Promise.all(
    [staff, staff2].map((token, i) =>
      request(`/api/counts/${k.id}/submit`, { token, body: { counted: { WW002: 7 + i } } }),
    ),
  );
  assert.deepEqual(attempts.map(r => r.status).sort(), [200, 409]);
  const accepted = attempts.find(r => r.status === 200).body.items[0].counted;
  assert.equal(
    (await pool.query('SELECT counted FROM stock_count_items WHERE count_id=$1', [k.id])).rows[0].counted,
    accepted,
  );
  assert.equal(
    (
      await pool.query(
        "SELECT count(*)::int n FROM audit_logs WHERE action='count.submitted' AND reference=$1",
        [k.number],
      )
    ).rows[0].n,
    1,
  );
});

test('a staff member reads the latest manager count directly after another employee submits it', async () => {
  const k = (await request('/api/counts', { token: manager, body: { location: 'shelf', items: ['WW001'] } }))
    .body;
  assert.equal((await request(`/api/counts/${k.id}`, { token: staff })).body.status, 'counting');
  assert.equal(
    (await request(`/api/counts/${k.id}/submit`, { token: staff2, body: { counted: { WW001: 7 } } })).status,
    200,
  );
  const seen = await request(`/api/counts/${k.id}`, { token: staff });
  assert.deepEqual([seen.body.status, seen.body.items[0].counted], ['submitted', 7]);
  assert.equal((await request(`/api/counts/${randomUUID()}`, { token: staff })).status, 404);
});

test('two signed-in devices receive count and cash mutations over WebSocket', async () => {
  const sockets = [];
  try {
    for (const token of [staff, staff2]) {
      const socket = new WebSocket(base.replace('http:', 'ws:') + '/ws', {headers:{Cookie:cookieFor(token)}});
      sockets.push(socket);
      await once(socket, 'open', { signal: AbortSignal.timeout(5000) });
      const ready = once(socket, 'message', { signal: AbortSignal.timeout(5000) });
      socket.send(JSON.stringify({ csrf_token:token }));
      await ready;
    }
    const both = async action => {
      const received = sockets.map(s => once(s, 'message', { signal: AbortSignal.timeout(5000) }));
      const result = await action();
      assert.ok(result.status >= 200 && result.status < 300);
      for (const [data] of await Promise.all(received))
        assert.equal(JSON.parse(data.toString()).type, 'stock.changed');
      return result.body;
    };
    const k = await both(() =>
      request('/api/counts', { token: manager, body: { location: 'shelf', items: ['WW001'] } }),
    );
    await both(() =>
      request(`/api/counts/${k.id}/submit`, { token: staff2, body: { counted: { WW001: 7 } } }),
    );
    assert.equal((await request(`/api/counts/${k.id}`, { token: staff })).body.status, 'submitted');
    await both(() => request('/api/cash', { token: manager, body: { type: 'opening', amount: 900000 } }));
    await both(() => request('/api/change-fund/top-up', { token: manager, body: { amount: 50000 } }));
    assert.equal((await request('/api/change-fund', { token: manager })).body.drawer_cash, 950000);
  } finally {
    for (const socket of sockets) socket.terminate();
  }
});

test('a model names the company it comes from; a receipt can start from the last one of that company', async () => {
  const product = async id => (await request('/api/state')).body.products.find(p => p.id === id);
  assert.deepEqual([(await product('WW001')).supplier, (await product('WW001')).supplier_id], [null, null]);
  // Only the manager sets the company of a model, and only to a supplier that exists.
  assert.equal((await request('/api/models/WW001/update', { body: { supplier_id: supplier } })).status, 403);
  assert.equal(
    (await request('/api/models/WW001/update', { token: manager, body: { supplier_id: randomUUID() } }))
      .status,
    404,
  );
  const set = await request('/api/models/WW001/update', { token: manager, body: { supplier_id: supplier } });
  assert.equal(set.status, 200);
  assert.deepEqual(
    [set.body.rows[0].supplier, (await product('WW001')).supplier_id],
    ['ผู้ขายทดสอบ', supplier],
  );
  // A new product can be given its company by whoever adds it.
  const made = await request('/api/products/batch', {
    body: {
      name: 'L-105',
      supplier_id: supplier,
      variants: [
        { color: '', size: 'S' },
        { color: '', size: 'M' },
      ],
    },
  });
  assert.equal(made.status, 201);
  assert.deepEqual(
    made.body.rows.map(r => r.supplier),
    ['ผู้ขายทดสอบ', 'ผู้ขายทดสอบ'],
  );
  // Taken away again: the record keeps what it was.
  await request('/api/models/WW001/update', { token: manager, body: { supplier_id: null } });
  assert.equal((await product('WW001')).supplier, null);
  const record = await pool.query(
    "SELECT details FROM audit_logs WHERE action='model.updated' AND reference='WW001' ORDER BY id DESC LIMIT 1",
  );
  assert.equal(record.rows[0].details.supplier_before, 'ผู้ขายทดสอบ');

  // The last receipt of a supplier: its products, places, quantities and prices; none at first.
  const last = () => request(`/api/stock/receipts/last?supplier=${supplier}`);
  assert.deepEqual((await last()).body, { receipt: null, items: [] });
  assert.equal((await request('/api/stock/receipts/last?supplier=nope')).status, 400);
  const items = [
    { id: 'WW002', location: 'shelf', quantity: 2, unit_cost: 15000 },
    { id: 'WW001', location: 'box', quantity: 5, unit_cost: 12000 },
  ];
  await request('/api/stock/receipts', { body: { items } });
  const second = await request('/api/stock/receipts', { body: { items: [items[0]] } });
  let got = (await last()).body;
  assert.equal(got.receipt.number, second.body.number);
  assert.deepEqual(got.items, [{ id: 'WW002', location: 'shelf', quantity: 2, unit_cost: 15000 }]);
  // A cancelled receipt is not the last one.
  await request(`/api/stock/receipts/${second.body.id}/cancel`, {
    token: manager,
    body: { reason: 'ผิดใบ' },
  });
  got = (await last()).body;
  assert.deepEqual(
    got.items.map(i => [i.id, i.location, i.quantity, i.unit_cost]),
    [
      ['WW001', 'box', 5, 12000],
      ['WW002', 'shelf', 2, 15000],
    ],
  );
});

test('the whole shop is counted at once, split by company, each part taken by one person', async () => {
  await request('/api/models/WW001/update', { token: manager, body: { supplier_id: supplier } });
  await request('/api/models/WW002/update', { token: manager, body: { supplier_id: supplier } });
  // Only the manager starts it; a SKU in another open count is left out and said.
  assert.equal((await request('/api/counts/round', { body: { location: 'shelf' } })).status, 403);
  const single = await request('/api/counts', { body: { location: 'shelf', items: ['WW003'] } });
  const round = await request('/api/counts/round', { token: manager, body: { location: 'shelf' } });
  assert.equal(round.status, 201);
  const total = (await pool.query('SELECT count(*)::int n FROM products WHERE deleted_at IS NULL')).rows[0].n;
  assert.equal(round.body.skipped, 1);
  assert.equal(
    round.body.parts.reduce((a, p) => a + p.items, 0),
    total - 1,
  );
  const ofSupplier = (
    await pool.query(
      'SELECT p.id FROM products p JOIN product_models m ON m.id=p.model_id WHERE m.supplier_id=$1 AND p.deleted_at IS NULL ORDER BY p.id',
      [supplier],
    )
  ).rows
    .map(r => r.id)
    // WW003 is in the other open count.
    .filter(id => id !== 'WW003');
  assert.deepEqual(round.body.parts[0], { label: 'ผู้ขายทดสอบ', items: ofSupplier.length });
  assert.equal(round.body.parts.at(-1).label, 'ไม่ระบุบริษัท');
  const parts = (await request('/api/counts?status=counting', { token: manager })).body.rows.filter(
    k => k.round_id === round.body.round_id,
  );
  assert.equal(parts.length, round.body.parts.length);
  const part = parts.find(k => k.part_label === 'ผู้ขายทดสอบ');
  assert.deepEqual(
    part.items.map(i => i.id),
    ofSupplier,
  );
  const counted = Object.fromEntries(ofSupplier.map(id => [id, id === 'WW002' ? 9 : 10]));
  // Nobody sends a part without taking it first, the manager included.
  for (const token of [staff, manager]) {
    const early = await request(`/api/counts/${part.id}/submit`, { token, body: { counted } });
    assert.equal(early.status, 409);
    assert.match(early.body.error, /รับนับกองนี้/);
  }
  // Taken by one: the others see who, and cannot send it, the manager included.
  const taken = await request(`/api/counts/${part.id}/claim`, { body: {} });
  assert.deepEqual([taken.status, taken.body.claimed_name], [200, 'พนักงาน']);
  const other = await request(`/api/counts/${part.id}/claim`, { token: staff2, body: {} });
  assert.equal(other.status, 409);
  assert.match(other.body.error, /กำลังนับกองนี้/);
  assert.equal((await request(`/api/counts/${part.id}/claim`, { token: manager, body: {} })).status, 409);
  assert.equal(
    (await request(`/api/counts/${part.id}/submit`, { token: manager, body: { counted } })).status,
    409,
  );
  assert.equal(
    (
      await request(`/api/counts/${part.id}/submit`, {
        token: staff2,
        body: { counted },
      })
    ).status,
    409,
  );
  assert.equal((await request(`/api/counts/${part.id}/submit`, { body: { counted } })).status, 200);
  // The round is approved with one reason: every part that was sent, and only those.
  assert.equal(
    (await request(`/api/counts/round/${round.body.round_id}/approve`, { body: { reason: 'x' } })).status,
    403,
  );
  const approved = await request(`/api/counts/round/${round.body.round_id}/approve`, {
    token: manager,
    body: { reason: 'นับทั้งร้าน' },
  });
  assert.equal(approved.status, 200);
  assert.equal(approved.body.approved.length, 1);
  assert.equal(await qty('WW002', 'shelf'), 9);
  assert.equal(
    (
      await request(`/api/counts/round/${round.body.round_id}/approve`, {
        token: manager,
        body: { reason: 'อีก' },
      })
    ).status,
    409,
  );
  assert.equal((await request(`/api/counts/${single.body.id}`)).body.round_id, null);
});

test('a part nobody sent is cancelled by the system at the close of its round; one that was sent stays', async () => {
  await request('/api/models/WW001/update', { token: manager, body: { supplier_id: supplier } });
  const round = await request('/api/counts/round', { token: manager, body: { location: 'box' } });
  assert.equal(round.status, 201);
  const parts = () =>
    request('/api/counts', { token: manager }).then(r =>
      r.body.rows.filter(k => k.round_id === round.body.round_id),
    );
  const sent = (await parts()).find(k => k.part_label === 'ผู้ขายทดสอบ');
  await request(`/api/counts/${sent.id}/claim`, { body: {} });
  const counted = Object.fromEntries(sent.items.map(i => [i.id, 10]));
  assert.equal((await request(`/api/counts/${sent.id}/submit`, { body: { counted } })).status, 200);
  // Still the same round: nothing is cancelled.
  assert.ok((await parts()).filter(k => k.id !== sent.id).every(k => k.status === 'counting'));
  passClose();
  const after = await parts();
  assert.equal(after.find(k => k.id === sent.id).status, 'submitted');
  const left = after.filter(k => k.id !== sent.id);
  assert.ok(left.length > 0 && left.every(k => k.status === 'cancelled'));
  assert.match(left[0].decision_reason, /ปิดรอบ 17:00/);
  const record = await pool.query("SELECT actor_type FROM audit_logs WHERE action='count.expired'");
  assert.equal(record.rows.length, left.length);
  assert.ok(record.rows.every(r => r.actor_type === 'SYSTEM'));
  // The goods of the cancelled parts can be counted again.
  const again = await request('/api/counts/round', { token: manager, body: { location: 'box' } });
  assert.equal(again.body.skipped, sent.items.length);
});

test("a sale retains its supplier internally while the customer sees product codes", async () => {
  await request('/api/models/WW001/update', { token: manager, body: { supplier_id: supplier } });
  // WW005 is a product of another model, with no company.
  await request('/api/models/WW005/update', { token: manager, body: { supplier_id: null } });
  const s = await request('/api/sales', { body: sale({ WW001: 1, WW005: 1 }) });
  assert.equal(s.status, 201);
  assert.deepEqual(
    s.body.lines.map(l => [l.id, l.supplier]),
    [
      ['WW001', 'ผู้ขายทดสอบ'],
      ['WW005', null],
    ],
  );
  // Changing the company later does not change the bill.
  await request('/api/models/WW001/update', { token: manager, body: { supplier_id: null } });
  const html = await (await fetch(`${base}/print/${s.body.uuid}`, { headers: { Authorization: `Bearer ${staff}` } })).text();
  assert.match(html, /WW001/);
  assert.match(html, /WW005/);
  assert.doesNotMatch(html, /ผู้ขายทดสอบ/);
});

test('a receipt takes more than 100 lines in one document', async () => {
  const made = await request('/api/products/batch', {
    token: manager,
    body: {
      name: 'ถุงเท้า',
      price: 2000,
      variants: Array.from({ length: 60 }, (_, i) => ({ color: `สี${i}`, size: '' })),
    },
  });
  const made2 = await request('/api/products/batch', {
    token: manager,
    body: {
      name: 'ถุงเท้ายาว',
      price: 2500,
      variants: Array.from({ length: 60 }, (_, i) => ({ color: `สี${i}`, size: '' })),
    },
  });
  const ids = [...made.body.rows, ...made2.body.rows].map(r => r.id);
  assert.equal(ids.length, 120);
  const r = await request('/api/stock/receipts', {
    body: { items: ids.map(id => ({ id, location: 'box', quantity: 2, unit_cost: 1000 })) },
  });
  assert.equal(r.status, 201);
  assert.equal((await pool.query('SELECT count(*)::int n FROM goods_receipt_items')).rows[0].n, 120);
});

test('one claim names one purchase bill: goods from another bill are claimed apart', async () => {
  const bill = async id =>
    (
      await request('/api/stock/receipts', {
        body: { items: [{ id, location: 'box', quantity: 1, unit_cost: 7000 }] },
      })
    ).body.id;
  const [a, b] = [await bill('WW005'), await bill('WW004')];
  const line = (receipt_id, id = 'WW005') => ({ id, location: 'box', quantity: 1, receipt_id });
  const mixed = await request('/api/claims', {
    body: { reason: 'สีตก', items: [line(a), line(b, 'WW004')] },
  });
  assert.equal(mixed.status, 400);
  assert.match(mixed.body.error, /บิลเดียว/);
  assert.equal((await request('/api/claims', { body: { reason: 'สีตก', items: [line(a)] } })).status, 201);
});

test('everyone reads the privacy notice once; a new version from the manager is read again', async () => {
  const first = (await request('/api/privacy')).body;
  assert.equal(first.acknowledged, false);
  assert.ok(first.body.length > 20);
  assert.equal((await request('/api/privacy/ack', { body: { version: first.version + 1 } })).status, 409);
  assert.equal((await request('/api/privacy/ack', { body: { version: first.version } })).status, 200);
  assert.equal((await request('/api/privacy')).body.acknowledged, true);
  const ackCount = async () => (await pool.query(
    "SELECT id FROM audit_logs WHERE action='privacy.acknowledged' AND reference=$1", [String(first.version)]
  )).rowCount;
  const acknowledgements = await ackCount();
  assert.ok(acknowledgements > 0);
  assert.equal((await request('/api/privacy/ack', { body: { version: first.version } })).status, 200);
  assert.equal(await ackCount(), acknowledgements);
  assert.equal((await request('/api/privacy', { body: { body: 'ข้อความใหม่ที่ยาวพอสำหรับการทดสอบระบบ' } })).status, 403);
  const made = await request('/api/privacy', {
    token: manager,
    body: { body: 'ข้อความใหม่ที่ยาวพอสำหรับการทดสอบระบบ' },
  });
  assert.equal(made.status, 201);
  assert.equal((await request('/api/privacy', { token: manager })).body.acknowledged, true);
  const again = (await request('/api/privacy')).body;
  assert.deepEqual([again.version, again.acknowledged], [made.body.version, false]);
  const seen = (await request('/api/privacy/history', { token: manager })).body;
  assert.ok(seen.rows.length >= 2);
  assert.ok((await pool.query("SELECT 1 FROM audit_logs WHERE action='privacy.updated'")).rowCount);
});

test('retention preserves aged evidence for open transfers, unallocated money and unfinished claims', async () => {
  await setQr();
  const evidence = [];
  const transfers = [];
  for (const [i, status] of ['AWAITING_SLIP', 'TO_REVIEW', 'NEEDS_FIX'].entries()) {
    const token = [staff, manager, staff2][i];
    const started = await startTransfer({ cart: { WW001: 1 } }, token);
    assert.equal(started.status, 201, JSON.stringify(started.body));
    const t = started.body;
    const attached = await slip(t, {}, token);
    assert.equal(attached.status, 201, JSON.stringify(attached.body));
    const s = attached.body.slips.at(-1);
    await pool.query('UPDATE transfer_payments SET status=$2 WHERE id=$1', [t.id, status]);
    evidence.push(s.evidence_id); transfers.push(t);
  }
  // Money without a bill must retain its evidence even when no transfer row refers to it.
  const moneyEvidence = await uploadImage(staff, image());
  const money = await receivedMoney(1000, 'พร้อมเพย์', 'transfer', moneyEvidence);
  evidence.push(moneyEvidence);
  const receiptEvidence = await uploadImage(staff, image());
  const claimEvidence = await uploadImage(staff, image());
  const receipt = await request('/api/stock/receipts', { body: {
    supplier_id: supplier,
    items: [{ id: 'WW001', location: 'box', quantity: 1, unit_cost: 1000 }],
  } });
  assert.equal(receipt.status, 201);
  assert.equal((await request('/api/suppliers/payments', { token: manager, body: {
    receipt_id: receipt.body.id, amount: 1000, channel: 'other', evidence_id: receiptEvidence,
  } })).status, 201);
  const claim = await request('/api/claims', { body: {
    reason: 'ทดสอบเก็บหลักฐานงานค้าง', evidence_id: claimEvidence,
    items: [{ receipt_id: receipt.body.id, id: 'WW001', location: 'box', quantity: 1 }],
  } });
  assert.equal(claim.status, 201);
  evidence.push(receiptEvidence, claimEvidence);
  // An unrelated old file is the control: the protection must not disable retention entirely.
  const expired = await uploadImage(staff, image());
  await pool.query("UPDATE evidence_files SET created_at=now()-interval '7 years' WHERE id=ANY($1::uuid[])", [[...evidence, expired]]);
  const erased = async id => (await pool.query('SELECT erased_at FROM evidence_files WHERE id=$1', [id])).rows[0].erased_at;
  await retention(pool);
  assert.equal(await erased(expired), null, 'preview does not erase');
  await retention(pool, { apply: true });
  for (const id of evidence) assert.equal(await erased(id), null, 'open work keeps the picture');
  assert.notEqual(await erased(expired), null, 'unrelated old picture is erased');
  // Complete the work through the real routes, then retention may erase the same old pictures.
  for (const t of transfers) assert.equal((await request(`/api/transfers/${t.id}/cancel`, { token: manager, body: { reason: 'จบทดสอบ' } })).status, 200);
  assert.equal((await request('/api/refunds', { token: manager, body: { payment_record_id: money.id,
    amount: 1000, method: 'เงินสด', paid_from: 'manager', reason: 'คืนเงินทดสอบ' } })).status, 201);
  assert.equal((await request(`/api/claims/${claim.body.id}/reject`, { token: manager, body: { reason: 'จบทดสอบ' } })).status, 200);
  await retention(pool, { apply: true });
  for (const id of evidence) assert.notEqual(await erased(id), null, 'finished work follows the age policy');
  assert.ok((await reconcile(pool)).ok);
});

test('synthetic backup restores bills, stock, file bytes and ledger into a separate local database', async () => {
  const run = promisify(execFile);
  const windows = process.platform === 'win32';
  const bin = process.env.POSTGRES_BIN ?? (windows ? fileURLToPath(new URL('../../tools/postgres18/pgsql/bin/', import.meta.url)) : '');
  const inContainer = process.platform === 'linux' && process.env.GITHUB_ACTIONS === 'true' && !bin;
  const scratch = await mkdtemp(path.join(tmpdir(), 'ft-recovery-'));
  const dump = path.join(inContainer ? '/recovery' : scratch, 'synthetic-recovery.dump');
  const target = 'retention_recovery_test';
  const args = ['-h', '127.0.0.1', '-p', String(pool.options.port), '-U', 'ft_store_test'];
  const env = { ...process.env, PGPASSWORD: password, PGSSLMODE: 'disable' };
  // Match the embedded server's major version on Linux CI. Mount only the temporary dump.
  const client = (tool, params) => inContainer
    ? run('docker', ['run', '--rm', '--network=host', '--user', process.getuid() + ':' + process.getgid(),
        '-e', 'PGPASSWORD', '-e', 'PGSSLMODE', '-v', scratch + ':/recovery',
        'postgres:18-bookworm', tool, ...args, ...params], { env })
    : run(path.join(bin, windows ? tool + '.exe' : tool), [...args, ...params], { env, windowsHide: true });
  const uploaded = await uploadImage(staff, image());
  assert.equal((await request('/api/sales', { body: sale({ WW001: 1 }) })).status, 201);
  const expected = (await pool.query(`SELECT
    (SELECT jsonb_agg(to_jsonb(s) ORDER BY s.id) FROM sales s) bills,
    (SELECT jsonb_agg(to_jsonb(s) ORDER BY s.product_id,s.location) FROM stock s) stock,
    (SELECT jsonb_agg(to_jsonb(a) ORDER BY a.id) FROM payment_allocations a) allocations,
    (SELECT encode(bytes,'hex') FROM evidence_files WHERE id=$1) picture`, [uploaded])).rows[0];
  try {
    await client('pg_dump', ['-d', 'postgres', '--format=custom', '--file', dump]);
    await pool.query(`CREATE DATABASE ${target}`);
    await client('pg_restore', ['-d', target, '--exit-on-error', '--no-owner', '--no-acl', dump]);
    const restored = new pg.Pool({ host: '127.0.0.1', port: pool.options.port,
      user: 'ft_store_test', password, database: target, connectionTimeoutMillis: 10000 });
    try {
      const actual = (await restored.query(`SELECT
        (SELECT jsonb_agg(to_jsonb(s) ORDER BY s.id) FROM sales s) bills,
        (SELECT jsonb_agg(to_jsonb(s) ORDER BY s.product_id,s.location) FROM stock s) stock,
        (SELECT jsonb_agg(to_jsonb(a) ORDER BY a.id) FROM payment_allocations a) allocations,
        (SELECT encode(bytes,'hex') FROM evidence_files WHERE id=$1) picture`, [uploaded])).rows[0];
      assert.deepEqual(actual, expected);
      assert.ok((await reconcile(restored)).ok);
    } finally { await restored.end(); }
  } finally {
    await rm(scratch, { recursive: true, force: true });
    await pool.query(`DROP DATABASE IF EXISTS ${target} WITH (FORCE)`);
  }
});

// ---- DR-04: personal data past the shop's retention policy is erased or masked (last test:
// its later runs erase every picture the tests above left).
test('retention: counted first, then erased or masked by the policy, with one record of the run', async () => {
  const day = 24 * 60 * 60 * 1000;
  const later = days => new Date(Date.now() + days * day);
  const qr = await setQr();
  // A slip that failed, on a transfer then cancelled; and a slip that passed.
  const bad = (await startTransfer({ cart: { WW001: 1 } })).body;
  const badPicture = image();
  const badSlip = (await slip(bad, { evidence_id: await uploadImage(staff, badPicture) })).body.slips.at(-1);
  assert.equal((await review(bad, badSlip.id, 'FAIL', { reason: 'ชื่อผู้รับไม่ตรง' })).status, 200);
  assert.equal((await request(`/api/transfers/${bad.id}/cancel`, { body: { reason: 'ลูกค้าจ่ายเงินสด' } })).status, 200);
  const good = (await startTransfer({ cart: { WW001: 1 } })).body;
  const goodSlip = (await slip(good)).body.slips.at(-1);
  assert.equal((await review(good, goodSlip.id)).status, 200);
  const owner = (await pool.query("SELECT id FROM users WHERE role='manager' LIMIT 1")).rows[0].id;
  // Someone who left six years ago, an old session, and a supplier not used for seven years.
  const left = randomUUID();
  await pool.query("INSERT INTO users(id,username,name,password_hash,role,active) VALUES($1,'9901','สมหญิง ลาออก','x','staff',false)", [left]);
  await pool.query(
    `INSERT INTO audit_logs(actor,action,reference,details,created_at)
     VALUES($1,'user.updated',$2,'{"name":"สมหญิง ลาออก","active":false}',now()-interval '6 years')`,
    [owner, left],
  );
  await pool.query("INSERT INTO sessions(id,user_id,expires_at) VALUES($1,$2,now()-interval '40 days')", [randomUUID(), left]);
  const quiet = randomUUID();
  await pool.query(
    `INSERT INTO suppliers(id,code,name,contact_name,phone,address,active,created_by,created_at)
     VALUES($1,'OLD99','ผู้ขายเก่า','คุณติดต่อ','0812345678','เชียงใหม่',false,$2,now()-interval '7 years')`,
    [quiet, owner],
  );
  const erased = async id => (await pool.query('SELECT erased_at FROM evidence_files WHERE id=$1', [id])).rows[0].erased_at;
  const picture = (t, s) =>
    fetch(`${base}/api/transfers/${t.id}/slips/${s.id}/image`, { headers: { Authorization: `Bearer ${staff}` } });

  // Counting changes nothing.
  const counted = await retention(pool, { at: later(400) });
  assert.equal(counted.applied, false);
  assert.ok(counted.due.failed_slips >= 1 && counted.due.former_staff >= 1 && counted.due.supplier_contacts >= 1);
  assert.equal(await erased(badSlip.evidence_id), null);

  // After a year: the failed slip goes; the one that was money stays (5 years).
  await retention(pool, { apply: true, at: later(400) });
  // Run "a year ahead", it also cleared today's sign-ins as older than 30 days: sign in again.
  staff = await login('02');
  manager = await login('01');
  assert.notEqual(await erased(badSlip.evidence_id), null);
  assert.equal(await erased(goodSlip.evidence_id), null);
  const gone = await picture(bad, badSlip);
  assert.equal(gone.status, 410);
  assert.match((await gone.json()).error, /ระยะเวลาเก็บข้อมูล/);
  assert.equal((await picture(good, goodSlip)).status, 200);
  // Its hash still stops the same file being used to confirm another transfer.
  assert.ok((await pool.query('SELECT 1 FROM transfer_slips WHERE id=$1 AND sha256 IS NOT NULL', [badSlip.id])).rowCount);
  assert.equal((await pool.query('SELECT name FROM users WHERE id=$1', [left])).rows[0].name, MASK);
  const history = (await pool.query("SELECT details FROM audit_logs WHERE reference=$1 AND action='user.updated'", [left])).rows;
  assert.ok(history.every(h => h.details.name === MASK));
  assert.deepEqual(
    (await pool.query('SELECT contact_name,phone,address,name FROM suppliers WHERE id=$1', [quiet])).rows[0],
    { contact_name: '', phone: '', address: '', name: 'ผู้ขายเก่า' },
  );
  assert.equal((await pool.query('SELECT 1 FROM sessions WHERE user_id=$1', [left])).rowCount, 0);
  const run = (await pool.query("SELECT actor,actor_type,details FROM audit_logs WHERE action='privacy.retention' ORDER BY id DESC LIMIT 1")).rows[0];
  assert.deepEqual([run.actor, run.actor_type], [null, 'SYSTEM']);
  assert.ok(run.details.failed_slips >= 1);
  // A second run finds nothing more of the same.
  assert.equal((await retention(pool, { at: later(400) })).due.failed_slips, 0);

  // After the 5 years: the confirmed slip goes too, never the shop's active QR; bills stay.
  const bills = (await pool.query('SELECT count(*)::int n FROM sales')).rows[0].n;
  await retention(pool, { apply: true, at: later(7 * 366) });
  staff = await login('02');
  manager = await login('01');
  assert.notEqual(await erased(goodSlip.evidence_id), null);
  assert.equal(await erased(qr.image_id), null);
  assert.equal((await pool.query('SELECT count(*)::int n FROM sales')).rows[0].n, bills);
  assert.ok((await reconcile(pool)).ok);

  // The same picture sent again comes back whole.
  assert.equal(await uploadImage(staff, badPicture), badSlip.evidence_id);
  assert.equal(await erased(badSlip.evidence_id), null);
  assert.equal((await picture(bad, badSlip)).status, 200);

  // Sign-in data older than 30 days goes at the next sign-in, without a run.
  const stale = randomUUID();
  await pool.query("INSERT INTO sessions(id,user_id,expires_at) VALUES($1,$2,now()-interval '31 days')", [stale, owner]);
  await pool.query(
    "INSERT INTO login_failures(key_hash,user_id,attempts,window_started_at) VALUES('old-try',$1,1,now()-interval '31 days')",
    [owner],
  );
  manager = await login('01');
  assert.equal((await pool.query('SELECT 1 FROM sessions WHERE id=$1', [stale])).rowCount, 0);
  assert.equal((await pool.query("SELECT 1 FROM login_failures WHERE key_hash='old-try'")).rowCount, 0);
});
