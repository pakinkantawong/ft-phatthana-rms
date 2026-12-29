import {sessionFetch,cookieFor} from './session-client.mjs';
import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp, rm, readFile, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import net from 'node:net';
import { once } from 'node:events';
import EmbeddedPostgres from 'embedded-postgres';
import pg from 'pg';
import { WebSocket } from 'ws';
import { createApp, API_VERSION, MIN_APP, OUTDATED, vatOf, ISSUER, RECEIPT_TITLE, insertSale } from '../../backend/app.mjs';
import { visitorAddress } from '../../backend/auth.mjs';
import { migrate } from '../../backend/migrate.mjs';
import { applyViews } from '../../backend/migration-runner.mjs';
import { runMigrations } from '../../backend/migration-runner.mjs';
import { setupShopUsers, accounts } from '../../backend/scripts/setup-shop-users.mjs';
import { setPassword } from '../../backend/scripts/set-password.mjs';
import { clearData, summary } from '../../backend/scripts/clear-test-data.mjs';
import { missingOpening, writeOpening } from '../../backend/scripts/opening-balance.mjs';
import { reconcile } from '../../backend/scripts/reconcile.mjs';
import { labelCode } from '../../backend/labels.mjs';
import { parseCsv, readProposal, importProducts } from '../../backend/scripts/import-products.mjs';
import { stockForms, readCounts, importOpening } from '../../backend/scripts/opening-stock.mjs';
import { setAlertPoints } from '../../backend/scripts/set-alert-points.mjs';
import { clock } from '../../backend/app.mjs';

// Never use DATABASE_URL: every run owns a fresh loopback-only PostgreSQL cluster.
let directory, database, pool, server, wss, base, staff, manager;
const password = '730415';
async function availablePort() {
  const probe = net.createServer();
  probe.listen(0, '127.0.0.1');
  await once(probe, 'listening');
  const port = probe.address().port;
  await new Promise(resolve => probe.close(resolve));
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
  received: 100000,
  ...extra,
});
async function stock(id = 'WW001') {
  return (await pool.query('SELECT location,quantity FROM stock WHERE product_id=$1 ORDER BY location', [id]))
    .rows;
}
async function counts() {
  const result = {};
  for (const table of ['sales', 'sale_items', 'movements', 'requests']) {
    result[table] = Number((await pool.query(`SELECT count(*) FROM ${table}`)).rows[0].count);
  }
  return result;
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
    const api = createApp(pool, randomBytes(48).toString('hex'), { sellFromBox: true, manualQr: true });
    server = api.app.listen(0, '127.0.0.1');
    wss = api.attachWebSocket(server);
    await once(server, 'listening');
    base = `http://127.0.0.1:${server.address().port}`;
    // The first two accounts are employee numbers: 01 the manager, 02 a member of staff.
    for (const [username, role] of [
      ['02', 'staff'],
      ['01', 'manager'],
    ]) {
      const result = await request('/api/auth/login', { token: null, body: { username, password } });
      assert.equal(result.status, 200);
      assert.equal(result.body.user.role, role);
      if (role === 'staff') staff = result.body.csrf_token;
      else manager = result.body.csrf_token;
    }
    supplier = (
      await request('/api/suppliers', { token: manager, body: { code: 'TS', name: 'ผู้ขายทดสอบ' } })
    ).body.id;
  },
  { timeout: 60000 },
);

after(async () => {
  if (wss) {
    for (const client of wss.clients) client.terminate();
    await new Promise(resolve => wss.close(resolve));
  }
  if (server) await new Promise(resolve => server.close(resolve));
  if (pool) await pool.end();
  if (database) await database.stop();
  // Only remove the test-owned directory created above, never a configured database.
  if (
    directory &&
    path.dirname(directory) === path.resolve(tmpdir()) &&
    path.basename(directory).startsWith('ft-store-api-test-')
  ) {
    await rm(directory, { recursive: true, force: true });
  }
});

beforeEach(async () => {
  await pool.query(
    'TRUNCATE requests,movements,sale_items,sales,goods_receipt_items,goods_receipts,stock_transfer_items,stock_transfers,stock_counts,stock_count_items RESTART IDENTITY CASCADE',
  );
  await pool.query('UPDATE stock SET quantity=10');
});

test('health, authentication and staff/manager permissions', async () => {
  assert.equal((await request('/health', { token: null })).status, 200);
  assert.equal((await request('/api/state', { token: null })).status, 401);
  assert.equal(
    (await request('/api/auth/login', { token: null, body: { username: '02', password: 'wrong' } })).status,
    401,
  );
  assert.equal((await request('/api/auth/me')).body.user.role, 'staff');
  assert.equal((await request('/api/reports/day')).status, 403);
  const denied = (await pool.query(
    "SELECT actor,actor_type,reference,details FROM audit_logs WHERE action='access.denied' ORDER BY id DESC LIMIT 3"
  )).rows;
  assert.equal(denied[0].actor, (await request('/api/auth/me')).body.user.id);
  assert.deepEqual(denied[0].details, {status:403,route:'/api/reports/day'});
  assert.equal(denied[1].actor_type, 'SYSTEM');
  assert.equal(denied[2].details.status, 401);
  assert.ok(!JSON.stringify(denied).includes(staff));
  assert.ok(!JSON.stringify(denied).includes('wrong'));
  assert.equal((await request('/api/reports/day', { token: manager })).status, 200);
  assert.equal(
    (
      await request('/api/products/batch', {
        body: { name: 'x', price: 100, variants: [{ color: '', size: '' }] },
      })
    ).status,
    403,
  );
});

test('cash sale stores receipt, change, lines, stock and audit together', async () => {
  const result = await request('/api/sales', { body: sale({ WW001: 2 }, { received: 40000 }) });
  assert.equal(result.status, 201);
  assert.equal(result.body.total, 36000);
  assert.equal(result.body.change, 4000);
  assert.equal(result.body.lines[0].qty, 2);
  assert.deepEqual(await stock(), [
    { location: 'box', quantity: 8 },
    { location: 'shelf', quantity: 10 },
  ]);
  assert.deepEqual(await counts(), { sales: 1, sale_items: 1, movements: 1, requests: 1 });
  assert.equal((await request('/api/state')).body.movements.length, 0);
  assert.equal((await request('/api/state', { token: manager })).body.movements.length, 1);
});

test('replaying a sale key concurrently creates only one receipt', async () => {
  const key = randomUUID();
  const results = await Promise.all(
    Array.from({ length: 5 }, () => request('/api/sales', { key, body: sale() })),
  );
  for (const result of results) {
    assert.equal(result.status, 201);
    assert.equal(result.body.uuid, results[0].body.uuid);
  }
  assert.equal((await stock())[0].quantity, 9);
  assert.equal((await counts()).sales, 1);
  assert.equal((await request('/api/sales', { key, body: sale({ WW001: 2 }) })).status, 409);
  assert.equal((await request('/api/sales', { key, token: manager, body: sale() })).status, 409);
});

test('concurrent sales cannot oversell the last item', async () => {
  await pool.query("UPDATE stock SET quantity=1 WHERE product_id='WW001' AND location='box'");
  const results = await Promise.all([
    request('/api/sales', { body: sale() }),
    request('/api/sales', { body: sale() }),
  ]);
  assert.deepEqual(results.map(r => r.status).sort(), [201, 409]);
  assert.equal((await stock())[0].quantity, 0);
  assert.equal((await counts()).sales, 1);
});

test('insufficient stock and payment reject the whole cart', async () => {
  assert.equal((await request('/api/sales', { body: sale({ WW001: 1, WW002: 11 }) })).status, 409);
  assert.equal((await request('/api/sales', { body: sale({ WW001: 1 }, { received: 1 }) })).status, 400);
  assert.equal((await stock())[0].quantity, 10);
  assert.deepEqual(await counts(), { sales: 0, sale_items: 0, movements: 0, requests: 0 });
});

test('database failure after writes rolls back sale, stock, audit and request', async () => {
  await pool.query(`CREATE FUNCTION reject_test_movement() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN RAISE EXCEPTION 'test failure' USING ERRCODE='23514'; END; $$;
    CREATE TRIGGER reject_test_movement BEFORE INSERT ON movements
    FOR EACH ROW EXECUTE FUNCTION reject_test_movement()`);
  try {
    assert.equal((await request('/api/sales', { body: sale() })).status, 500);
    assert.equal((await stock())[0].quantity, 10);
    assert.deepEqual(await counts(), { sales: 0, sale_items: 0, movements: 0, requests: 0 });
  } finally {
    await pool.query('DROP TRIGGER reject_test_movement ON movements; DROP FUNCTION reject_test_movement()');
  }
});

test('PromptPay requires confirmation and exact payment', async () => {
  const body = sale({ WW001: 1 }, { method: 'พร้อมเพย์', received: 18000 });
  assert.equal((await request('/api/sales', { body })).status, 400);
  assert.equal(
    (await request('/api/sales', { body: { ...body, confirmed: true, received: 18001 } })).status,
    400,
  );
  assert.equal((await request('/api/sales', { body: { ...body, confirmed: true } })).status, 201);
  assert.equal((await counts()).sales, 1);
});

test('receive and transfer preserve expected quantities and replay safely', async () => {
  const key = randomUUID();
  const receipt = { items: [{ id: 'WW001', location: 'box', quantity: 3 }] };
  const first = await request('/api/stock/receipts', { key, body: receipt });
  assert.equal(first.status, 201);
  assert.deepEqual((await request('/api/stock/receipts', { key, body: receipt })).body, first.body);
  assert.equal(first.body.number, 'GR-00001');
  const move = quantity =>
    request('/api/stock/transfers', { body: { location: 'box', items: [{ id: 'WW001', quantity }] } });
  const moved = await move(4);
  assert.equal(moved.status, 200);
  assert.equal(moved.body.number, 'TR-00001');
  assert.deepEqual(await stock(), [
    { location: 'box', quantity: 9 },
    { location: 'shelf', quantity: 14 },
  ]);
  assert.equal((await move(10)).status, 409);
  // One entry for the receipt, two for the transfer: out of the box and into the shelf.
  assert.equal((await counts()).movements, 3);
  // Each single-SKU request is still one numbered document with one line (SE02 ERD-6).
  assert.deepEqual((await pool.query('SELECT product_id,location,quantity FROM goods_receipt_items')).rows, [
    { product_id: 'WW001', location: 'box', quantity: 3 },
  ]);
  assert.deepEqual(
    (await pool.query('SELECT product_id,from_location,to_location,quantity FROM stock_transfer_items')).rows,
    [{ product_id: 'WW001', from_location: 'box', to_location: 'shelf', quantity: 4 }],
  );
  assert.deepEqual(
    (await pool.query('SELECT reference FROM movements ORDER BY id')).rows.map(r => r.reference),
    ['GR-00001', 'TR-00001', 'TR-00001'],
  );
});

test('one bill can pick lines from box and shelf; a bad line rejects the whole bill', async () => {
  const body = sale({ WW001: 2, WW002: 3 }, { locations: { WW002: 'shelf' } });
  const result = await request('/api/sales', { body });
  assert.equal(result.status, 201);
  assert.equal(result.body.location, 'box');
  assert.deepEqual(
    result.body.lines.map(l => [l.id, l.qty, l.location]),
    [
      ['WW001', 2, 'box'],
      ['WW002', 3, 'shelf'],
    ],
  );
  assert.deepEqual(await stock('WW001'), [
    { location: 'box', quantity: 8 },
    { location: 'shelf', quantity: 10 },
  ]);
  assert.deepEqual(await stock('WW002'), [
    { location: 'box', quantity: 10 },
    { location: 'shelf', quantity: 7 },
  ]);
  assert.deepEqual(
    (await pool.query('SELECT product_id,location,quantity FROM movements ORDER BY id')).rows,
    [
      { product_id: 'WW001', location: 'box', quantity: 2 },
      { product_id: 'WW002', location: 'shelf', quantity: 3 },
    ],
  );
  // The shelf line is short: nothing of the bill is saved, including the box line.
  await pool.query("UPDATE stock SET quantity=1 WHERE product_id='WW002' AND location='shelf'");
  assert.equal(
    (await request('/api/sales', { body: sale({ WW001: 1, WW002: 2 }, { locations: { WW002: 'shelf' } }) }))
      .status,
    409,
  );
  assert.equal((await request('/api/sales', { body: sale({ WW001: 1, WW002: 2 }) })).status, 201); // the box still has it
  assert.equal(
    (await request('/api/sales', { body: sale({ WW001: 1 }, { locations: { WW009: 'shelf' } }) })).status,
    400,
  );
  assert.equal(
    (await request('/api/sales', { body: sale({ WW001: 1 }, { locations: { WW001: 'floor' } }) })).status,
    400,
  );
  assert.equal((await counts()).sales, 2);
  assert.deepEqual(await stock('WW001'), [
    { location: 'box', quantity: 7 },
    { location: 'shelf', quantity: 10 },
  ]);
});

test('counting does not stop a mixed bill, and cancelling returns each line where it is told', async () => {
  // The shop counts while it is open (owner, 2026-10-22): a count holds nothing.
  assert.equal((await request('/api/counts', { body: { location: 'shelf', items: ['WW002'] } })).status, 201);
  const mixed = sale({ WW001: 1, WW002: 1 }, { locations: { WW002: 'shelf' } });
  const sold = await request('/api/sales', { body: mixed });
  assert.equal(sold.status, 201);
  const cancelled = await request(`/api/sales/${sold.body.uuid}/cancel`, {
    token: manager,
    body: {
      reason: 'wrong bill',
      returns: sold.body.lines.map(l => ({ id: l.id, location: l.location, qty: l.qty })),
      refund: null,
    },
  });
  assert.equal(cancelled.status, 200);
  assert.deepEqual(await stock('WW001'), [
    { location: 'box', quantity: 10 },
    { location: 'shelf', quantity: 10 },
  ]);
  assert.deepEqual(await stock('WW002'), [
    { location: 'box', quantity: 10 },
    { location: 'shelf', quantity: 10 },
  ]);
});

test('a writer that predates line locations still saves a valid line', async () => {
  const actor = (await pool.query("SELECT id FROM users WHERE username='02'")).rows[0].id,
    id = randomUUID();
  await pool.query(
    "INSERT INTO sales(id,actor,actor_name,location,method,total,received,change) VALUES($1,$2,'Old API','shelf','เงินสด',18000,18000,0)",
    [id, actor],
  );
  await pool.query(
    "INSERT INTO sale_items(sale_id,product_id,name,color,size,price,quantity) VALUES($1,'WW001','Shirt','White','S',18000,1)",
    [id],
  );
  assert.deepEqual((await pool.query('SELECT location,net FROM sale_items')).rows, [
    { location: 'shelf', net: 18000 },
  ]);
});

test('goods receipt takes many SKUs and locations in one numbered document, atomically and once', async () => {
  const body = {
    supplier_invoice_no: 'INV-7781',
    items: [
      { id: 'WW002', location: 'shelf', quantity: 5, unit_cost: 14000 },
      { id: 'WW001', location: 'box', quantity: 12, unit_cost: 12500 },
      { id: 'WW001', location: 'shelf', quantity: 2, unit_cost: 12500 },
    ],
  };
  assert.equal((await request('/api/stock/receipts', { token: null, body })).status, 401);
  const key = randomUUID();
  const results = await Promise.all([
    request('/api/stock/receipts', { key, body }),
    request('/api/stock/receipts', { key, body }),
  ]);
  assert.deepEqual(
    results.map(r => r.status),
    [201, 201],
  );
  assert.equal(results[0].body.number, 'GR-00001');
  assert.deepEqual(results[1].body, results[0].body);
  assert.deepEqual(await stock('WW001'), [
    { location: 'box', quantity: 22 },
    { location: 'shelf', quantity: 12 },
  ]);
  assert.deepEqual(await stock('WW002'), [
    { location: 'box', quantity: 10 },
    { location: 'shelf', quantity: 15 },
  ]);
  // 5 x 140 + 14 x 125 baht: the receipt keeps its supplier, the supplier's bill and what it cost.
  assert.deepEqual([results[0].body.total_cost, results[0].body.status], [245000, 'UNPAID']);
  assert.deepEqual(
    (
      await pool.query(
        'SELECT supplier_id,supplier_invoice_no,total_cost::int,request_key FROM goods_receipts',
      )
    ).rows,
    [{ supplier_id: supplier, supplier_invoice_no: 'INV-7781', total_cost: 245000, request_key: key }],
  );
  // The purchase price becomes the item's latest cost; an item not received has none.
  assert.deepEqual(
    (await pool.query("SELECT id,unit_cost FROM products WHERE id IN ('WW001','WW002','WW003') ORDER BY id"))
      .rows,
    [
      { id: 'WW001', unit_cost: 12500 },
      { id: 'WW002', unit_cost: 14000 },
      { id: 'WW003', unit_cost: null },
    ],
  );
  assert.equal((await pool.query('SELECT count(*)::int n FROM goods_receipt_items')).rows[0].n, 3);
  assert.deepEqual((await pool.query('SELECT DISTINCT type,reference FROM movements')).rows, [
    { type: 'รับเข้า', reference: 'GR-00001' },
  ]);
  // Any bad line rejects the whole document: unknown SKU, repeated line, held location, bad quantity.
  const before = await counts();
  for (const [items, status] of [
    [
      [
        { id: 'WW001', location: 'box', quantity: 1 },
        { id: 'NOPE', location: 'box', quantity: 1 },
      ],
      404,
    ],
    [[body.items[0], body.items[0]], 400],
    [[{ id: 'WW001', location: 'box', quantity: 0 }], 400],
    [[], 400],
  ])
    assert.equal((await request('/api/stock/receipts', { body: { items } })).status, status);
  // A count does not stop goods coming in; one bad line still refuses the whole document.
  assert.equal((await request('/api/counts', { body: { location: 'shelf', items: ['WW003'] } })).status, 201);
  assert.equal(
    (
      await request('/api/stock/receipts', {
        body: {
          items: [
            { id: 'WW001', location: 'box', quantity: 1 },
            { id: 'WW003', location: 'shelf', quantity: 0 },
          ],
        },
      })
    ).status,
    400,
  );
  assert.deepEqual({ ...(await counts()), requests: before.requests }, before);
  assert.deepEqual(await stock('WW001'), [
    { location: 'box', quantity: 22 },
    { location: 'shelf', quantity: 12 },
  ]);
  assert.equal((await pool.query('SELECT count(*)::int n FROM goods_receipts')).rows[0].n, 1);
});

test('manager creates products that start with no stock, each with its own code', async () => {
  const body = {
    name: 'Test',
    price: 100,
    threshold: 2,
    variants: [{ color: 'White', size: 'M' }],
  };
  const first = await request('/api/products/batch', { token: manager, body });
  assert.equal(first.status, 201);
  const id = first.body.rows[0].id;
  assert.deepEqual(await stock(id), [
    { location: 'box', quantity: 0 },
    { location: 'shelf', quantity: 0 },
  ]);
  const second = await request('/api/products/batch', { token: manager, body });
  assert.equal(second.status, 201);
  assert.notEqual(second.body.rows[0].id, id);
});

test('invalid quantities and idempotency keys have no side effects', async () => {
  for (const cart of [{}, { WW001: 0 }, { WW001: -1 }, { WW001: 1.5 }]) {
    assert.equal((await request('/api/sales', { body: sale(cart) })).status, 400);
  }
  assert.equal((await request('/api/sales', { key: 'invalid', body: sale() })).status, 400);
  assert.deepEqual(await counts(), { sales: 0, sale_items: 0, movements: 0, requests: 0 });
});

test('daily report separates cash and PromptPay totals', async () => {
  await request('/api/sales', { body: sale() });
  await request('/api/sales', {
    body: sale({ WW001: 2 }, { method: 'พร้อมเพย์', received: 36000, confirmed: true }),
  });
  const result = await request('/api/reports/day', { token: manager });
  assert.deepEqual(
    Object.fromEntries(result.body.rows.map(r => [r.method, { bills: r.bills, total: r.total }])),
    {
      เงินสด: { bills: 1, total: '18000' },
      พร้อมเพย์: { bills: 1, total: '36000' },
    },
  );
});

test('WebSocket broadcasts a stock change and logout revokes the session', async () => {
  const login = await request('/api/auth/login', { token: null, body: { username: '02', password } });
  const token = login.body.csrf_token;
  const socket = new WebSocket(base.replace('http:', 'ws:') + '/ws', {headers:{Cookie:cookieFor(token)}});
  try {
    await once(socket, 'open', { signal: AbortSignal.timeout(5000) });
    const connected = once(socket, 'message', { signal: AbortSignal.timeout(5000) });
    socket.send(JSON.stringify({ csrf_token:token }));
    assert.equal(JSON.parse((await connected)[0]).type, 'connected');
    const changed = once(socket, 'message', { signal: AbortSignal.timeout(5000) });
    assert.equal(
      (
        await request('/api/stock/transfers', {
          body: { location: 'box', items: [{ id: 'WW001', quantity: 1 }] },
        })
      ).status,
      200,
    );
    assert.equal(JSON.parse((await changed)[0]).type, 'stock.changed');
    const closed = once(socket, 'close', { signal: AbortSignal.timeout(5000) });
    assert.equal((await request('/api/auth/logout', { token, body: {} })).status, 200);
    const logout = (await pool.query("SELECT actor,reference,details FROM audit_logs WHERE action='auth.logout' ORDER BY id DESC LIMIT 1")).rows[0];
    assert.ok(logout.actor);
    assert.deepEqual(logout.details, {});
    assert.ok(!JSON.stringify(logout).includes(token));
    assert.equal((await closed)[0], 1008);
    assert.equal((await request('/api/state', { token })).status, 401);
  } finally {
    socket.terminate();
  }
});

test('legacy upgrade and repeat preserve receipt, stock, request and sequence; drift rolls back', async () => {
  const schema = 'legacy_upgrade';
  await pool.query(`CREATE SCHEMA ${schema}`);
  const c = await pool.connect();
  try {
    await c.query(`SET search_path TO ${schema}`);
    await c.query(await readFile(new URL('../../backend/schema.sql', import.meta.url), 'utf8'));
    const uid = randomUUID(),
      sid = randomUUID(),
      key = randomUUID();
    await c.query(
      "INSERT INTO users(id,username,name,password_hash,role) VALUES($1,'legacy','Old actor','unused','manager')",
      [uid],
    );
    await c.query("INSERT INTO products VALUES('OLD','Old product','White','M','OLD-CODE',12000,4)");
    await c.query("INSERT INTO stock VALUES('OLD','box',7),('OLD','shelf',3)");
    await c.query(
      "INSERT INTO sales(id,actor,location,method,total,received,change) VALUES($1,$2,'box','เงินสด',12000,20000,8000)",
      [sid, uid],
    );
    await c.query("INSERT INTO sale_items VALUES($1,'OLD','Old product','White','M',12000,1)", [sid]);
    await c.query(
      "INSERT INTO movements(product_id,type,quantity,location,actor,reference) VALUES('OLD','ขาย',1,'box',$1,'FT-00001')",
      [uid],
    );
    await c.query("INSERT INTO requests VALUES($1,$2,'fp','{\"ok\":true}',now())", [key, uid]);
    const snapshot = async () => ({
      stock: (await c.query('SELECT * FROM stock ORDER BY location')).rows,
      sale: (await c.query('SELECT id,number,actor,total,received,change,created_at FROM sales')).rows,
      items: (await c.query('SELECT sale_id,product_id,name,color,size,price,quantity FROM sale_items')).rows,
      requests: (await c.query('SELECT * FROM requests')).rows,
    });
    const before = await snapshot();
    const wrapper = { connect: async () => ({ query: c.query.bind(c), release() {} }) };
    const preview = await runMigrations(wrapper, { dryRun: true });
    assert.equal(preview.applied.length, 39);
    assert.equal((await c.query("SELECT to_regclass('schema_migrations') name")).rows[0].name, null);
    assert.deepEqual(await snapshot(), before);
    await runMigrations(wrapper);
    await runMigrations(wrapper);
    assert.deepEqual(await snapshot(), before);
    assert.equal((await c.query('SELECT actor_name FROM sales')).rows[0].actor_name, 'Old actor');
    assert.equal((await c.query('SELECT model_id FROM products')).rows[0].model_id, 'OLD');
    // 025: factory barcodes are gone; the shop scans its own labels, which carry the product code.
    assert.equal((await c.query("SELECT to_regclass('barcode_refs') name")).rows[0].name, null);
    assert.equal((await c.query('SELECT count(*)::int n FROM schema_migrations')).rows[0].n, 39);
    // 010: an account made before the upgrade is not locked and has no wrong tries counted.
    assert.deepEqual((await c.query('SELECT failed_logins,locked_until FROM users')).rows, [
      { failed_logins: 0, locked_until: null },
    ]);
    // 008: a movement made before the upgrade has no recorded balance.
    assert.deepEqual((await c.query('SELECT balance FROM movements')).rows, [{ balance: null }]);
    // 007: the box of an existing product starts with the shelf's alert point.
    assert.deepEqual((await c.query('SELECT threshold,box_threshold FROM products')).rows, [
      { threshold: 4, box_threshold: 4 },
    ]);
    // 004: old lines take the location of their bill.
    assert.deepEqual((await c.query('SELECT location FROM sale_items')).rows, [{ location: 'box' }]);
    assert.deepEqual((await c.query('SELECT amount,source FROM payment_records')).rows, [
      { amount: 12000, source: 'legacy_sale' },
    ]);
    assert.equal(
      (
        await c.query(
          "SELECT sum(amount)::integer AS amount FROM payment_allocations WHERE account='unallocated'",
        )
      ).rows[0].amount,
      0,
    );
    assert.deepEqual((await c.query('SELECT username,name,password_hash,role FROM users')).rows, [
      { username: 'legacy', name: 'Old actor', password_hash: 'unused', role: 'manager' },
    ]);
    assert.deepEqual((await c.query('SELECT subtotal,status FROM sales')).rows, [
      { subtotal: 12000, status: 'active' },
    ]);
    assert.deepEqual((await c.query('SELECT product_id,quantity,net FROM holdings')).rows, [
      { product_id: 'OLD', quantity: 1, net: 12000 },
    ]);
    assert.equal(
      (await c.query("SELECT nextval(pg_get_serial_sequence('sales','number')) n")).rows[0].n,
      '2',
    );
    await c.query("UPDATE schema_migrations SET checksum='changed' WHERE version='001_v1_catalog.sql'");
    await assert.rejects(() => runMigrations(wrapper), /Applied migration changed/);
    assert.deepEqual(await snapshot(), before);
  } finally {
    await c.query('SET search_path TO public');
    c.release();
    await pool.query(`DROP SCHEMA ${schema} CASCADE`);
  }
});

test('catalog edits preserve old bill and stock; replay, stale writes and staff edits are rejected', async () => {
  const receipt = (await request('/api/sales', { body: sale() })).body;
  const before = await stock();
  const p = (await request('/api/state')).body.products.find(p => p.id === 'WW001');
  const body = {
    id: p.id,
    name: p.name,
    color: p.color,
    size: p.size,
    model_id: p.model_id,
    unit: p.unit,
    price: 19000,
    threshold: 0,
    version: p.version,
    reason: 'test price',
  };
  assert.equal((await request('/api/products/WW001/update', { body })).status, 403);
  const key = randomUUID();
  assert.equal((await request('/api/products/WW001/update', { token: manager, body, key })).status, 200);
  assert.equal((await request('/api/products/WW001/update', { token: manager, body, key })).status, 200);
  assert.equal((await request('/api/products/WW001/update', { token: manager, body })).status, 409);
  assert.deepEqual(await stock(), before);
  const stored = (await request('/api/sales')).body.rows.find(r => r.uuid === receipt.uuid);
  assert.equal(stored.total, 18000);
  assert.equal(stored.lines[0].price, 18000);
  const history = (await request('/api/products/WW001/prices', { token: manager })).body.rows;
  assert.equal(history.filter(r => r.reason === 'test price').length, 1);
  const current = (await request('/api/state')).body.products.find(p => p.id === 'WW001');
  assert.equal(current.price, 19000);
  const invalid = { ...body, version: current.version, threshold: -1 };
  assert.equal((await request('/api/products/WW001/update', { token: manager, body: invalid })).status, 400);
});

test('account administration enforces permissions, revokes sessions and keeps historical actor', async () => {
  const body = {
    username: '41',
    name: 'Original actor',
    role: 'staff',
    active: true,
    password: '482913',
  };
  assert.equal((await request('/api/users', { body })).status, 403);
  const created = await request('/api/users', { token: manager, body });
  assert.equal(created.status, 201);
  assert.equal(created.body.password_hash, undefined);
  const token = (
    await request('/api/auth/login', {
      token: null,
      body: { username: body.username, password: body.password },
    })
  ).body.csrf_token;
  const receipt = (await request('/api/sales', { token, body: sale() })).body;
  const update = {
    username: body.username,
    name: 'Changed actor',
    role: 'staff',
    active: false,
    version: created.body.version,
  };
  assert.equal(
    (await request(`/api/users/${created.body.id}/update`, { token: manager, body: update })).status,
    200,
  );
  assert.equal((await request('/api/state', { token })).status, 401);
  assert.equal(
    (
      await request('/api/auth/login', {
        token: null,
        body: { username: body.username, password: body.password },
      })
    ).status,
    401,
  );
  assert.equal(
    (await request('/api/sales')).body.rows.find(r => r.uuid === receipt.uuid).actor,
    'Original actor',
  );
  const admin = (await request('/api/users', { token: manager })).body.rows.find(r => r.username === '01');
  assert.equal(
    (
      await request(`/api/users/${admin.id}/update`, {
        token: manager,
        body: {
          username: admin.username,
          name: admin.name,
          role: 'staff',
          active: true,
          version: admin.version,
        },
      })
    ).status,
    400,
  );
  const logs = (await pool.query("SELECT details::text FROM audit_logs WHERE action LIKE 'user.%'")).rows;
  assert.ok(logs.every(r => !r.details.includes(body.password) && !r.details.includes('password_hash')));
});

test('owner password reset script changes one account, revokes its sessions and logs no secret', async () => {
  const body = {
    username: '42',
    name: 'Reset me',
    role: 'staff',
    active: true,
    password: '271828',
  };
  assert.equal((await request('/api/users', { token: manager, body })).status, 201);
  const login = p =>
    request('/api/auth/login', { token: null, body: { username: body.username, password: p } });
  const token = (await login(body.password)).body.csrf_token;
  await assert.rejects(setPassword(pool, body.username, 'short'));
  await assert.rejects(setPassword(pool, body.username, 'a-long-password'));
  await assert.rejects(setPassword(pool, body.username, '111111'));
  await assert.rejects(setPassword(pool, body.username, '12345'));
  await assert.rejects(setPassword(pool, '99', '314159'));
  // A manager's password is longer, here as in the app.
  await pool.query("UPDATE users SET role='manager' WHERE username='42'");
  await assert.rejects(setPassword(pool, body.username, '314159'), /8–12/);
  await pool.query("UPDATE users SET role='staff' WHERE username='42'");
  assert.equal((await request('/api/state', { token })).status, 200);
  // A space typed around the number does not matter.
  const changed = await setPassword(pool, ' 42 ', '314159');
  assert.equal(changed.revoked, 1);
  assert.equal((await request('/api/state', { token })).status, 401);
  assert.equal((await login(body.password)).status, 401);
  assert.equal((await login('314159')).status, 200);
  assert.equal((await request('/api/state')).status, 200);
  const logs = (await pool.query("SELECT details::text FROM audit_logs WHERE action='user.password_reset'"))
    .rows;
  assert.equal(logs.length, 1);
  assert.ok(!logs[0].details.includes('314159'));
});

// A second API on the same database: its own sign-in rate limit, so these many attempts do not
// use up the one the other tests share.
async function secondApi(options = {}) {
  const api = createApp(pool, randomBytes(48).toString('hex'), options);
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
  return { call, close: () => new Promise(resolve => s.close(resolve)) };
}

test('accounts are an employee number and a 6-digit password, digits only', async () => {
  const make = (username, password, name = 'บัญชีทดสอบ') =>
    request('/api/users', {
      token: manager,
      body: { username, name, role: 'staff', active: true, password },
    });
  for (const [username, password, why] of [
    ['7', '482913', /รหัสพนักงานต้องเป็นตัวเลข 2–6 หลัก/],
    ['1234567', '482913', /รหัสพนักงานต้องเป็นตัวเลข 2–6 หลัก/],
    ['somchai', '482913', /รหัสพนักงานต้องเป็นตัวเลข 2–6 หลัก/],
    ['4 3', '482913', /รหัสพนักงานต้องเป็นตัวเลข 2–6 หลัก/],
    ['43', '12345', /รหัสผ่านต้องเป็นตัวเลข 6–12 หลัก/],
    ['43', '4829130571264', /รหัสผ่านต้องเป็นตัวเลข 6–12 หลัก/],
    ['43', 'kaokai', /รหัสผ่านต้องเป็นตัวเลข 6–12 หลัก/],
    ['43', 'long-password-1', /รหัสผ่านต้องเป็นตัวเลข 6–12 หลัก/],
    ['43', '777777', /เดาง่ายเกินไป/],
    ['43', '123456', /เดาง่ายเกินไป/],
    ['482913', '482913', /ต้องไม่เหมือนรหัสพนักงาน/],
  ]) {
    const refused = await make(username, password);
    assert.equal(refused.status, 400, `${username}/${password}`);
    assert.match(refused.body.error, why, `${username}/${password}`);
  }
  // Without a password a new account is refused.
  assert.equal(
    (
      await request('/api/users', {
        token: manager,
        body: { username: '43', name: 'ไม่มีรหัส', role: 'staff', active: true },
      })
    ).status,
    400,
  );
  const created = await make(' 43 ', '905172');
  assert.equal(created.status, 201);
  assert.equal(created.body.username, '43');
  const twice = await make('43', '905173', 'อีกคน');
  assert.equal(twice.status, 409);
  assert.match(twice.body.error, /รหัสพนักงานนี้มีคนใช้แล้ว/);
  const login = (username, password) =>
    request('/api/auth/login', { token: null, body: { username, password } });
  assert.equal((await login('43', '905172')).status, 200);
  assert.equal((await login(' 43 ', '905172')).status, 200);
  const wrong = await login('43', '905173');
  assert.equal(wrong.status, 401);
  assert.equal(wrong.body.error, 'รหัสพนักงานหรือรหัสผ่านไม่ถูกต้อง');
  await pool.query("UPDATE users SET failed_logins=0 WHERE username='43'");
  // An account can be given another number and edited without a new password...
  const renamed = await request(`/api/users/${created.body.id}/update`, {
    token: manager,
    body: { username: '0043', name: 'สมศรี', role: 'staff', active: true, version: created.body.version },
  });
  assert.equal(renamed.status, 200);
  assert.equal(renamed.body.username, '0043');
  assert.equal((await login('0043', '905172')).status, 200);
  assert.equal((await login('43', '905172')).status, 401);
  // ...and a changed password follows the same rule as a new one.
  const still = { username: '0043', name: 'สมศรี', role: 'staff', active: true };
  for (const bad of ['12345', 'abcdef', '000000'])
    assert.equal(
      (
        await request(`/api/users/${created.body.id}/update`, {
          token: manager,
          body: { ...still, password: bad, version: renamed.body.version },
        })
      ).status,
      400,
      bad,
    );
  // The request record of an account change holds neither the password nor a fingerprint of it.
  const kept = (
    await pool.query("SELECT response::text AS response FROM requests WHERE response->>'username'='43'")
  ).rows;
  assert.equal(kept.length, 1);
  assert.ok(!kept[0].response.includes('905172'));
  const again = await request('/api/users', {
    token: manager,
    key: randomUUID(),
    body: { username: '44', name: 'คีย์ซ้ำ', role: 'staff', active: true, password: '905172' },
  });
  assert.equal(again.status, 201);
});

test('NFR-18 five failures per account and IP in a five minute window, with identical unknown-account answers', async () => {
  const api=await secondApi();
  try {
    const login=(username,password='000001')=>api.call('/api/auth/login',{body:{username,password}});
    for(let i=1;i<=5;i++) {
      const known=await login('02'),unknown=await login('99');
      assert.equal(known.status,i===5?429:401);
      assert.deepEqual([known.status,known.body],[unknown.status,unknown.body]);
    }
    assert.equal((await login('02',password)).status,429);
    await pool.query("UPDATE login_failures SET window_started_at=now()-interval '6 minutes'");
    assert.equal((await login('02',password)).status,200);
  } finally {await api.close();}
});

test('the list of bills can be narrowed to one business day', async () => {
  const sold = (await request('/api/sales', { body: sale() })).body;
  // The round being traded in, as the service names it: after 17:00 it is not the calendar day.
  const day = (await request('/api/state')).body.day.open;
  const before = new Date(Date.parse(`${day}T00:00:00Z`) - 86400000).toISOString().slice(0, 10);
  const today = await request(`/api/sales?day=${day}`);
  assert.equal(today.status, 200);
  assert.ok(today.body.rows.some(r => r.uuid === sold.uuid));
  const yesterday = await request(`/api/sales?day=${before}`);
  assert.equal(yesterday.status, 200);
  assert.equal(yesterday.body.rows.length, 0);
  assert.equal((await request('/api/sales?day=4-10-2026')).status, 400);
});

test('history pages newest bills beyond 5000 without duplicates; aggregates include all bills', async () => {
  const actor = (await pool.query("SELECT id FROM users WHERE username='02'")).rows[0].id;
  await pool.query(
    `INSERT INTO sales(id,actor,actor_name,location,method,total,received,change)
    SELECT gen_random_uuid(),$1,'Batch actor','box','เงินสด',100,100,0 FROM generate_series(1,5003)`,
    [actor],
  );
  const state = (await request('/api/state')).body;
  assert.equal(state.sales.length, 100);
  assert.equal(state.sales.at(-1).number, '5003');
  const first = (await request('/api/sales?limit=2&q=Batch')).body;
  assert.deepEqual(
    first.rows.map(r => r.number),
    ['5003', '5002'],
  );
  const second = (await request(`/api/sales?limit=2&before=${first.next}&q=Batch`)).body;
  assert.deepEqual(
    second.rows.map(r => r.number),
    ['5001', '5000'],
  );
  assert.equal((await request('/api/sales?before=not-a-number')).status, 400);
});

test('labels are a PDF of two kinds: a line barcode for the shelf, a QR code for the box; nothing moves', async () => {
  const body = {
    items: [
      { id: 'WW001', count: 2 },
      { id: 'WW002', count: 1 },
    ],
  };
  const before = await stock();
  const file = async (token, extra = {}) => {
    const r = await fetch(base + '/api/labels', {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ ...body, ...extra }),
    });
    const bytes = Buffer.from(await r.arrayBuffer());
    if (process.env.LABEL_SAMPLE && r.status === 200)
      await writeFile(process.env.LABEL_SAMPLE.replace(/\.pdf$/, `-${extra.place ?? 'shelf'}.pdf`), bytes);
    return [r.status, r.headers.get('content-disposition') ?? '', bytes.subarray(0, 5).toString()];
  };
  // What each kind carries: the product code as a line barcode, or "BOX:" and the code as a QR.
  assert.deepEqual(
    [labelCode('WW001', 'shelf').bcid, labelCode('WW001', 'shelf').text],
    ['code128', 'WW001'],
  );
  assert.deepEqual([labelCode('WW001', 'box').bcid, labelCode('WW001', 'box').text], ['qrcode', 'BOX:WW001']);
  // Staff make label files too: sticking labels is stock work.
  assert.deepEqual(await file(staff), [200, 'attachment; filename="labels-shelf-barcode.pdf"', '%PDF-']);
  assert.deepEqual(await file(manager, { place: 'box' }), [
    200,
    'attachment; filename="labels-box-qr.pdf"',
    '%PDF-',
  ]);
  assert.equal((await file(manager, { place: 'drawer' }))[0], 400);
  // A price not yet confirmed is never printed: it would stay on the goods. Without the price the
  // label can be made; the file may hold up to 1,000 labels.
  await pool.query("UPDATE products SET price_confirmed=false WHERE id='WW002'");
  assert.equal((await file(manager))[0], 409);
  assert.equal((await file(manager, { price: false }))[0], 200);
  await pool.query("UPDATE products SET price_confirmed=true WHERE id='WW002'");
  assert.equal((await file(manager, { price: false, items: [{ id: 'WW001', count: 1000 }] }))[0], 200);
  assert.equal(
    (await file(manager, { items: [{ id: 'WW001', count: 1000 }, { id: 'WW002', count: 1 }] }))[0],
    400,
  );
  assert.equal((await file(manager, { items: [{ id: 'WW001', count: 0 }] }))[0], 400);
  assert.equal((await file(manager, { items: [{ id: 'missing', count: 1 }] }))[0], 404);
  assert.equal(
    (
      await file(manager, {
        items: [
          { id: 'WW001', count: 1 },
          { id: 'WW001', count: 1 },
        ],
      })
    )[0],
    400,
  );
  // Not signed in: no file.
  assert.equal(
    (
      await fetch(base + '/api/labels', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      })
    ).status,
    401,
  );
  assert.deepEqual(
    (
      await pool.query(
        "SELECT details->>'place' AS place FROM audit_logs WHERE action='labels.exported' AND details->>'price'='true' ORDER BY id DESC LIMIT 2",
      )
    ).rows.map(r => r.place),
    ['box', 'shelf'],
  );
  assert.deepEqual(await stock(), before);
});

test("the shop's products come in from the proposal table: once, with stock at zero, and the table is checked first", async () => {
  // The table as the preview tool writes it; a quoted name with a comma, a price with decimals.
  const head =
    'ผู้ขาย,รหัสผู้ขาย,แถวในไฟล์,ชื่อในไฟล์,รหัสรุ่น (เสนอ),ชื่อสินค้า,สี,รหัสสี,ไซซ์,รหัสสินค้า (เสนอ),ราคาขาย (ราคาในไฟล์),ทุนต่อชิ้น (ไม่มีในไฟล์),จำนวนในไฟล์ของแถวนี้,แถวนี้แตกเป็นกี่ไซซ์,ต้องตรวจ';
  const table = lines => '\uFEFF' + [head, ...lines].join('\r\n') + '\r\n';
  const good = table([
    'ลีก้า,LG,2,L -105 S-M,L105,L-105,,,S,LG-L105-S,49,,282,2,',
    'ลีก้า,LG,2,L -105 S-M,L105,L-105,,,M,LG-L105-M,49,,,,',
    'BCS,BC,7,J9006,J9006,"เสื้อโปโล, คอปก",ชมพู,PK,3L,BC-J9006-PK-3L,"1,250.50",,-3,,จำนวนในไฟล์ติดลบ',
  ]);
  assert.deepEqual(parseCsv('a,"b ""c"", d"\r\n1,2\n'), [
    ['a', 'b "c", d'],
    ['1', '2'],
  ]);
  const { items, problems } = readProposal(good);
  assert.deepEqual(problems, []);
  assert.deepEqual(
    items.map(i => [i.id, i.model, i.name, i.color, i.size, i.price]),
    [
      ['LG-L105-S', 'LG-L105', 'L-105', '', 'S', 4900],
      ['LG-L105-M', 'LG-L105', 'L-105', '', 'M', 4900],
      ['BC-J9006-PK-3L', 'BC-J9006', 'เสื้อโปโล, คอปก', 'ชมพู', '3L', 125050],
    ],
  );
  // A table with something wrong in it is not imported at all.
  const bad = readProposal(
    table([
      'ลีก้า,LG,2,x,L105,L-105,,,S,LG-L105-S,49,,,,',
      'ลีก้า,LG,3,x,L105,L-105,,,S,LG-L105-S,49,,,,',
      'ลีก้า,LG,4,x,L106,L-106,,,S,LG L106,0,,,,',
      'ใคร,ZZ,5,x,Q1,Q,,,S,ZZ-Q1-S,10,,,,',
    ]),
  );
  assert.equal(bad.problems.length, 4);
  assert.match(
    bad.problems.join(' | '),
    /รหัสสินค้าซ้ำในตาราง.*รหัสสินค้าใช้ไม่ได้.*ราคาใช้ไม่ได้.*ไม่รู้จักรหัสผู้ขาย/,
  );
  const count = async () =>
    (
      await pool.query(
        "SELECT (SELECT count(*)::int FROM products WHERE id LIKE 'LG-%' OR id LIKE 'BC-%') AS products,(SELECT count(*)::int FROM suppliers) AS suppliers,(SELECT count(*)::int FROM audit_logs WHERE action='products.imported') AS records",
      )
    ).rows[0];
  const before = await count();
  // Reading only: nothing is written.
  const preview = await importProducts(pool, items, { file: 'test.csv' });
  assert.deepEqual([preview.applied, preview.products_added, preview.models], [false, 3, 2]);
  assert.deepEqual(await count(), before);
  const done = await importProducts(pool, items, { apply: true, file: 'test.csv' });
  assert.deepEqual(
    [done.applied, done.products_added, done.models, done.by_supplier],
    [true, 3, 2, { LG: 2, BC: 1 }],
  );
  assert.equal(done.suppliers_added > 0, true);
  const after = await count();
  assert.deepEqual([after.products - before.products, after.records - before.records], [3, 1]);
  // The seventeen suppliers of the shop's file, beside the one the tests already had.
  assert.equal(after.suppliers - before.suppliers, 17);
  assert.deepEqual(
    (
      await pool.query(
        `SELECT p.id,p.name,p.color,p.size,p.price,p.model_id,p.threshold,p.box_threshold,p.unit_cost,
        (SELECT json_agg(s.quantity ORDER BY s.location) FROM stock s WHERE s.product_id=p.id) AS stock,
        (SELECT h.reason FROM price_history h WHERE h.product_id=p.id) AS priced
        FROM products p WHERE p.id='BC-J9006-PK-3L'`,
      )
    ).rows,
    [
      {
        id: 'BC-J9006-PK-3L',
        name: 'เสื้อโปโล, คอปก',
        color: 'ชมพู',
        size: '3L',
        price: 125050,
        model_id: 'BC-J9006',
        threshold: 3,
        box_threshold: 3,
        unit_cost: null,
        stock: [0, 0],
        priced: 'นำเข้าจากไฟล์ของร้าน test.csv',
      },
    ],
  );
  // The imported products are what the pages get, and can be sold once goods are received.
  const listed = (await request('/api/state')).body.products.filter(p => p.model_id === 'LG-L105');
  assert.deepEqual(
    listed.map(p => [p.id, p.box, p.shelf]),
    [
      ['LG-L105-M', 0, 0],
      ['LG-L105-S', 0, 0],
    ],
  );
  // Run again: nothing is added a second time, and a product edited since is left as it is.
  await pool.query("UPDATE products SET price=5900 WHERE id='LG-L105-S'");
  const again = await importProducts(pool, items, { apply: true, file: 'test.csv' });
  assert.deepEqual([again.applied, again.already_there, again.products_added], [false, 3, 0]);
  assert.deepEqual(await count(), after);
  assert.equal((await pool.query("SELECT price FROM products WHERE id='LG-L105-S'")).rows[0].price, 5900);
  // Tidy up: other tests count products.
  await pool.query("DELETE FROM price_history WHERE product_id LIKE 'LG-%' OR product_id LIKE 'BC-%'");
  await pool.query("DELETE FROM stock WHERE product_id LIKE 'LG-%' OR product_id LIKE 'BC-%'");
  await pool.query("DELETE FROM products WHERE id LIKE 'LG-%' OR id LIKE 'BC-%'");
  await pool.query("DELETE FROM product_models WHERE id LIKE 'LG-%' OR id LIKE 'BC-%'");
  await pool.query("DELETE FROM audit_logs WHERE action='products.imported'");
  await pool.query(
    "DELETE FROM suppliers WHERE code IN ('VK','LG','PT','JR','BC','NT','NP','RS','GS','GG','AN','CS','UN','PY','FB','MS','MR')",
  );
});

test('stale price confirmation cannot create a sale or change stock', async () => {
  const before = await stock();
  const r = await request('/api/sales', { body: sale({ WW001: 1 }, { expectedPrices: { WW001: 1 } }) });
  assert.equal(r.status, 409);
  assert.deepEqual(await stock(), before);
  assert.equal((await counts()).sales, 0);
});

test('multi-SKU transfer is atomic, idempotent and cannot overspend stock concurrently', async () => {
  const body = {
    location: 'box',
    items: [
      { id: 'WW001', quantity: 3 },
      { id: 'WW002', quantity: 4 },
    ],
  };
  assert.equal((await request('/api/stock/transfers', { token: null, body })).status, 401);
  assert.deepEqual(await stock('WW001'), [
    { location: 'box', quantity: 10 },
    { location: 'shelf', quantity: 10 },
  ]);
  const key = randomUUID();
  const results = await Promise.all([
    request('/api/stock/transfers', { key, body }),
    request('/api/stock/transfers', { key, body }),
  ]);
  assert.deepEqual(
    results.map(r => r.status),
    [200, 200],
  );
  assert.deepEqual(await stock('WW001'), [
    { location: 'box', quantity: 7 },
    { location: 'shelf', quantity: 13 },
  ]);
  assert.deepEqual(await stock('WW002'), [
    { location: 'box', quantity: 6 },
    { location: 'shelf', quantity: 14 },
  ]);
  assert.equal((await counts()).movements, 4);
  const before = await stock('WW001');
  assert.equal(
    (
      await request('/api/stock/transfers', {
        body: {
          ...body,
          items: [
            { id: 'WW001', quantity: 1 },
            { id: 'WW002', quantity: 7 },
          ],
        },
      })
    ).status,
    409,
  );
  assert.deepEqual(await stock('WW001'), before);
  assert.equal((await counts()).movements, 4);
  assert.equal(
    (await request('/api/stock/transfers', { body: { ...body, items: [body.items[0], body.items[0]] } }))
      .status,
    400,
  );
  const race = await Promise.all(
    Array.from({ length: 2 }, () =>
      request('/api/stock/transfers', {
        body: {
          location: 'box',
          items: [
            { id: 'WW002', quantity: 6 },
            { id: 'WW001', quantity: 7 },
          ],
        },
      }),
    ),
  );
  assert.deepEqual(race.map(r => r.status).sort(), [200, 409]);
  assert.deepEqual(await stock('WW001'), [
    { location: 'box', quantity: 0 },
    { location: 'shelf', quantity: 20 },
  ]);
  assert.deepEqual(await stock('WW002'), [
    { location: 'box', quantity: 0 },
    { location: 'shelf', quantity: 20 },
  ]);
});

test('a multi-SKU transfer that cannot be done in full is refused whole; a count does not stop it', async () => {
  assert.equal((await request('/api/counts', { body: { location: 'shelf', items: ['WW002'] } })).status, 201);
  const before = await stock('WW001');
  assert.equal(
    (
      await request('/api/stock/transfers', {
        body: {
          location: 'box',
          items: [
            { id: 'WW001', quantity: 1 },
            { id: 'WW002', quantity: 11 },
          ],
        },
      })
    ).status,
    409,
  );
  assert.deepEqual(await stock('WW001'), before);
  assert.equal((await counts()).movements, 0);
});

test('owner adds a product with several sizes at once and edits the whole model; the server makes the codes', async () => {
  const body = {
    name: 'เสื้อพละ',
    price: 15000,
    variants: [
      { color: 'ขาว', size: 'S' },
      { color: 'ขาว', size: 'M' },
      { color: 'ขาว', size: 'L' },
    ],
  };
  assert.equal((await request('/api/products/batch', { body })).status, 403);
  const key = randomUUID();
  const made = await request('/api/products/batch', { token: manager, key, body });
  assert.equal(made.status, 201);
  assert.equal(made.body.rows.length, 3);
  assert.ok(
    made.body.rows.every(
      r =>
        /^P\d{4,}$/.test(r.id) &&
        r.model_id === made.body.model_id &&
        r.box === 0 &&
        r.shelf === 0 &&
        r.threshold === 3 &&
        r.price === 15000 &&
        r.unit === 'ชิ้น',
    ),
  );
  assert.deepEqual((await request('/api/products/batch', { token: manager, key, body })).body, made.body);
  assert.equal(
    (await pool.query('SELECT count(*)::int n FROM products WHERE model_id=$1', [made.body.model_id])).rows[0]
      .n,
    3,
  );
  // Another size joins the same model; a colour and size it already has is refused, in any letter case.
  const more = await request('/api/products/batch', {
    token: manager,
    body: { ...body, model_id: made.body.model_id, variants: [{ color: 'ขาว', size: 'XL' }] },
  });
  assert.equal(more.status, 201);
  assert.equal(more.body.model_id, made.body.model_id);
  for (const [extra, status] of [
    [{ model_id: made.body.model_id, variants: [{ color: 'ขาว', size: 's' }] }, 409],
    [{ variants: [body.variants[0], body.variants[0]] }, 400],
    [{ model_id: 'NOPE', variants: [{ color: 'x', size: 'y' }] }, 404],
    [{ variants: [] }, 400],
  ])
    assert.equal(
      (await request('/api/products/batch', { token: manager, body: { ...body, ...extra } })).status,
      status,
    );
  assert.equal(
    (await pool.query('SELECT count(*)::int n FROM products WHERE model_id=$1', [made.body.model_id])).rows[0]
      .n,
    4,
  );
  // One edit renames and reprices every size; a bill sold before keeps its own name and price.
  const first = made.body.rows[0].id;
  await pool.query('UPDATE stock SET quantity=2 WHERE product_id=$1', [first]);
  const bill = await request('/api/sales', { body: sale({ [first]: 1 }) });
  assert.equal(bill.status, 201);
  assert.equal(
    (await request(`/api/models/${made.body.model_id}/update`, { body: { price: 15000 } })).status,
    200,
  );
  assert.equal(
    (await request(`/api/models/${made.body.model_id}/update`, { token: manager, body: {} })).status,
    400,
  );
  const edited = await request(`/api/models/${made.body.model_id}/update`, {
    token: manager,
    body: { name: 'เสื้อพละใหม่', price: 16000 },
  });
  assert.equal(edited.status, 200);
  assert.ok(
    edited.body.rows.length === 4 &&
      edited.body.rows.every(r => r.name === 'เสื้อพละใหม่' && r.price === 16000 && r.threshold === 3),
  );
  assert.equal(
    (
      await pool.query(
        "SELECT count(*)::int n FROM price_history WHERE reason='แก้ราคาทั้งรุ่น' AND old_price=15000 AND price=16000",
      )
    ).rows[0].n,
    4,
  );
  assert.deepEqual(
    (await pool.query('SELECT name,price FROM sale_items WHERE sale_id=$1', [bill.body.uuid])).rows,
    [{ name: 'เสื้อพละ', price: 15000 }],
  );
  // The record of the edit keeps what was replaced, so the manager can read old → new.
  const logged = (
    await pool.query(
      "SELECT details FROM audit_logs WHERE action='model.updated' AND reference=$1 ORDER BY id DESC LIMIT 1",
      [made.body.model_id],
    )
  ).rows[0].details;
  assert.deepEqual(logged.changes, { name: 'เสื้อพละใหม่', price: 16000 });
  assert.equal(logged.before.length, 4);
  assert.ok(logged.before.every(p => p.name === 'เสื้อพละ' && p.price === 15000));
  const activity = await request('/api/activity', { token: manager });
  assert.ok(
    activity.body.rows.some(
      r =>
        r.action === 'model.updated' && r.reference === made.body.model_id && r.details.before.length === 4,
    ),
  );
});

test('owner removes products: unused ones vanish, used ones stay on old bills but leave the shop', async () => {
  const made = await request('/api/products/batch', {
    token: manager,
    body: {
      name: 'หมวก',
      price: 9000,
      variants: [
        { color: 'ดำ', size: 'F' },
        { color: 'ขาว', size: 'F' },
        { color: 'เทา', size: 'F' },
      ],
    },
  });
  const [used, counted, unused] = made.body.rows.map(r => r.id);
  await pool.query('UPDATE stock SET quantity=3 WHERE product_id=$1', [used]);
  assert.equal((await request('/api/sales', { body: sale({ [used]: 1 }) })).status, 201);
  assert.equal((await request(`/api/products/${unused}/delete`, { token: null, body: {} })).status, 401);
  // A product inside a running stock count cannot be removed.
  const count = await request('/api/counts', { body: { location: 'shelf', items: [counted] } });
  assert.equal((await request(`/api/products/${counted}/delete`, { token: manager, body: {} })).status, 409);
  assert.equal((await request(`/api/counts/${count.body.id}/cancel`, { body: {} })).status, 200);
  assert.equal((await request(`/api/products/${counted}/delete`, { token: manager, body: {} })).status, 200);
  // The count sheet still names it, so its row stays; the one nothing refers to is gone.
  assert.equal(
    (await pool.query('SELECT deleted_at IS NOT NULL kept FROM products WHERE id=$1', [counted])).rows[0]
      .kept,
    true,
  );
  assert.equal((await request(`/api/products/${unused}/delete`, { token: manager, body: {} })).status, 200);
  assert.equal((await pool.query('SELECT 1 FROM products WHERE id=$1', [unused])).rowCount, 0);
  assert.equal((await request(`/api/products/${used}/delete`, { token: manager, body: {} })).status, 200);
  assert.equal(
    (await pool.query('SELECT deleted_at IS NOT NULL kept FROM products WHERE id=$1', [used])).rows[0].kept,
    true,
  );
  assert.equal((await pool.query('SELECT 1 FROM stock WHERE product_id=$1', [used])).rowCount, 0);
  const state = (await request('/api/state')).body;
  assert.ok(!state.products.some(p => [used, counted, unused].includes(p.id)));
  assert.equal(state.sales.at(-1).lines[0].id, used);
  const log = Object.fromEntries(
    (
      await pool.query(
        "SELECT reference,details FROM audit_logs WHERE action='product.deleted' AND reference=ANY($1::text[])",
        [[used, unused]],
      )
    ).rows.map(r => [r.reference, r.details]),
  );
  assert.deepEqual([log[used].stock, log[used].kept_for_history], [{ box: 2, shelf: 3 }, true]);
  assert.deepEqual([log[unused].stock, log[unused].kept_for_history], [{ box: 0, shelf: 0 }, false]);
  // It can no longer be sold, received, edited or removed again.
  assert.equal((await request('/api/sales', { body: sale({ [used]: 1 }) })).status, 404);
  assert.equal(
    (await request('/api/stock/receipts', { body: { items: [{ id: used, location: 'box', quantity: 1 }] } }))
      .status,
    404,
  );
  assert.equal(
    (
      await request(`/api/products/${used}/update`, {
        token: manager,
        body: { id: used, name: 'หมวก', color: 'ดำ', size: 'F', price: 9000, threshold: 5, version: 2 },
      })
    ).status,
    404,
  );
  assert.equal((await request(`/api/products/${used}/delete`, { token: manager, body: {} })).status, 404);
  // Removing a whole model takes every size with it.
  const pair = await request('/api/products/batch', {
    token: manager,
    body: {
      name: 'เข็มขัด',
      price: 5000,
      variants: [
        { color: 'ดำ', size: 'S' },
        { color: 'ดำ', size: 'M' },
      ],
    },
  });
  const removed = await request(`/api/models/${pair.body.model_id}/delete`, { token: manager, body: {} });
  assert.equal(removed.status, 200);
  assert.equal(removed.body.deleted.length, 2);
  assert.equal(
    (await pool.query('SELECT 1 FROM product_models WHERE id=$1', [pair.body.model_id])).rowCount,
    0,
  );
  assert.equal(
    (await request(`/api/models/${pair.body.model_id}/delete`, { token: manager, body: {} })).status,
    404,
  );
});

test('staff and managers set and replace model photos; signed-in users read them and only managers remove them', async () => {
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), randomBytes(400)]);
  const send = (token, bytes, type = 'image/jpeg', model = 'WW001', key = randomUUID()) =>
    fetch(`${base}/api/models/${model}/image`, {
      method: 'POST',
      headers: { 'Content-Type': type, Authorization: `Bearer ${token}`, 'Idempotency-Key': key },
      body: bytes,
    });
  assert.equal((await send(staff, jpeg)).status, 201);
  assert.equal((await send(manager, Buffer.from('not an image'))).status, 400);
  assert.equal((await send(manager, jpeg, 'image/png')).status, 400);
  assert.equal((await send(manager, jpeg, 'image/jpeg', 'NOPE')).status, 404);
  assert.equal((await send(manager, Buffer.concat([jpeg, randomBytes(600 * 1024)]))).status, 413);
  const key = randomUUID();
  const auditsBefore = (await pool.query("SELECT count(*)::int n FROM audit_logs WHERE action='model.image'"))
    .rows[0].n;
  const up = await send(manager, jpeg, 'image/jpeg', 'WW001', key);
  assert.equal((await send(manager, jpeg, 'image/jpeg', 'WW001', key)).status, 201);
  assert.equal(
    (await pool.query("SELECT count(*)::int n FROM audit_logs WHERE action='model.image'")).rows[0].n,
    auditsBefore + 1,
  );
  assert.equal(
    (await send(manager, Buffer.concat([jpeg, Buffer.from([1])]), 'image/jpeg', 'WW001', key)).status,
    409,
  );
  assert.equal(up.status, 201);
  const tag = (await up.json()).image;
  assert.equal((await request('/api/state')).body.products.find(p => p.id === 'WW001').image, tag);
  assert.equal((await request('/api/state')).body.products.find(p => p.id === 'WW002').image, null);
  const got = await fetch(`${base}/api/models/WW001/image`, {
    headers: { Authorization: `Bearer ${staff}` },
  });
  assert.equal(got.status, 200);
  assert.equal(got.headers.get('content-type'), 'image/jpeg');
  assert.ok(Buffer.from(await got.arrayBuffer()).equals(jpeg));
  assert.equal((await fetch(`${base}/api/models/WW001/image`)).status, 401);
  const png = Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    randomBytes(100),
  ]);
  assert.notEqual((await (await send(staff, png, 'image/png')).json()).image, tag);
  assert.equal(
    (await pool.query("SELECT uploaded_by FROM product_images WHERE model_id='WW001'")).rows[0].uploaded_by,
    (await pool.query("SELECT id FROM users WHERE username='02'")).rows[0].id,
  );
  assert.equal((await pool.query('SELECT count(*)::int n FROM product_images')).rows[0].n, 1);
  assert.equal((await request('/api/models/WW001/image/delete', { body: {} })).status, 403);
  assert.equal((await request('/api/models/WW001/image/delete', { token: manager, body: {} })).status, 200);
  assert.equal((await request('/api/state')).body.products.find(p => p.id === 'WW001').image, null);
  assert.equal(
    (await fetch(`${base}/api/models/WW001/image`, { headers: { Authorization: `Bearer ${staff}` } })).status,
    404,
  );
});

test('products can have a category and need no colour or size', async () => {
  // Sports gear: a name and a price are enough.
  const ball = await request('/api/products/batch', {
    token: manager,
    body: { name: 'ลูกฟุตบอล', price: 35000, category: 'อุปกรณ์กีฬา', variants: [{ color: '', size: '' }] },
  });
  assert.equal(ball.status, 201);
  assert.deepEqual(
    [ball.body.rows[0].color, ball.body.rows[0].size, ball.body.rows[0].category],
    ['', '', 'อุปกรณ์กีฬา'],
  );
  // The same category in another letter case or with spaces is not created twice.
  const net = await request('/api/products/batch', {
    token: manager,
    body: { name: 'ตาข่าย', price: 12000, category: ' อุปกรณ์กีฬา ', variants: [{ color: '', size: '' }] },
  });
  assert.equal(net.body.rows[0].category, 'อุปกรณ์กีฬา');
  assert.equal((await pool.query('SELECT count(*)::int n FROM product_categories')).rows[0].n, 1);
  const state = (await request('/api/state')).body;
  assert.deepEqual(state.categories, ['อุปกรณ์กีฬา']);
  assert.equal(state.products.find(p => p.id === 'WW001').category, null);
  // It sells like any other product.
  await pool.query('UPDATE stock SET quantity=2 WHERE product_id=$1', [ball.body.rows[0].id]);
  const bill = await request('/api/sales', { body: sale({ [ball.body.rows[0].id]: 1 }) });
  assert.equal(bill.status, 201);
  assert.deepEqual([bill.body.lines[0].color, bill.body.lines[0].size], ['', '']);
  // Two sizeless items of one product would be the same thing twice.
  assert.equal(
    (
      await request('/api/products/batch', {
        token: manager,
        body: {
          name: 'x',
          price: 100,
          variants: [
            { color: '', size: '' },
            { color: '', size: '' },
          ],
        },
      })
    ).status,
    400,
  );
  // The owner moves a product to another category, or takes it out of one; an unused category disappears.
  assert.equal(
    (await request(`/api/models/${ball.body.model_id}/update`, { body: { category: 'x' } })).status,
    403,
  );
  const moved = await request(`/api/models/${ball.body.model_id}/update`, {
    token: manager,
    body: { category: 'กีฬา' },
  });
  assert.equal(moved.body.rows[0].category, 'กีฬา');
  assert.deepEqual((await request('/api/state')).body.categories, ['กีฬา', 'อุปกรณ์กีฬา']);
  await request(`/api/models/${net.body.model_id}/update`, { token: manager, body: { category: '' } });
  assert.deepEqual((await request('/api/state')).body.categories, ['กีฬา']);
  assert.deepEqual((await pool.query('SELECT name FROM product_categories')).rows, [{ name: 'กีฬา' }]);
  assert.equal(
    (await request(`/api/models/${ball.body.model_id}/delete`, { token: manager, body: {} })).status,
    200,
  );
  // Sold once, so its row stays for the bill; the category stays with it but is no longer offered.
  assert.deepEqual((await request('/api/state')).body.categories, []);
  // An existing size-and-colour product can be edited to have neither.
  const p = (await request('/api/state')).body.products.find(p => p.id === 'WW002');
  const plain = await request('/api/products/WW002/update', {
    token: manager,
    body: {
      id: 'WW002',
      name: p.name,
      color: '',
      size: '',
      price: p.price,
      threshold: p.threshold,
      version: p.version,
    },
  });
  assert.equal(plain.status, 200);
  assert.deepEqual([plain.body.color, plain.body.size], ['', '']);
});

test('the box has its own alert point, separate from the shelf', async () => {
  // A new product: 3 for both unless told otherwise.
  const made = await request('/api/products/batch', {
    token: manager,
    body: { name: 'ถุงเท้า', price: 4500, variants: [{ color: 'ขาว', size: 'F' }] },
  });
  assert.deepEqual([made.body.rows[0].threshold, made.body.rows[0].box_threshold], [3, 3]);
  const set = await request('/api/products/batch', {
    token: manager,
    body: {
      name: 'เข็มขัด',
      price: 9000,
      threshold: 3,
      box_threshold: 20,
      variants: [{ color: '', size: '' }],
    },
  });
  assert.deepEqual([set.body.rows[0].threshold, set.body.rows[0].box_threshold], [3, 20]);
  // Everyone sees both numbers with the product.
  assert.equal(
    (await request('/api/state')).body.products.find(p => p.id === set.body.rows[0].id).box_threshold,
    20,
  );
  // The whole product at once; the shelf's number is untouched.
  const model = await request(`/api/models/${set.body.model_id}/update`, {
    token: manager,
    body: { box_threshold: 12 },
  });
  assert.deepEqual([model.body.rows[0].threshold, model.body.rows[0].box_threshold], [3, 12]);
  assert.equal(
    (
      await request(`/api/models/${set.body.model_id}/update`, {
        token: manager,
        body: { box_threshold: -1 },
      })
    ).status,
    400,
  );
  assert.equal(
    (await request(`/api/models/${set.body.model_id}/update`, { body: { box_threshold: 1 } })).status,
    403,
  );
  // One item: an app that does not send the box's number leaves it as it is.
  const row = model.body.rows[0];
  const item = { id: row.id, name: row.name, color: '', size: '', price: row.price, threshold: 4 };
  const old = await request(`/api/products/${row.id}/update`, {
    token: manager,
    body: { ...item, version: row.version },
  });
  assert.deepEqual([old.body.threshold, old.body.box_threshold], [4, 12]);
  const now = await request(`/api/products/${row.id}/update`, {
    token: manager,
    body: { ...item, box_threshold: 0, version: old.body.version },
  });
  assert.deepEqual([now.body.threshold, now.body.box_threshold], [4, 0]);
  // The owner's stock view judges the shelf and the box each against its own number.
  const status = async (shelf, box) => {
    await pool.query(
      "UPDATE stock SET quantity=CASE location WHEN 'shelf' THEN $2::int ELSE $3::int END WHERE product_id=$1",
      [row.id, shelf, box],
    );
    const v = (await pool.query('SELECT * FROM report."สินค้าคงเหลือ" WHERE "รหัสสินค้า"=$1', [row.id]))
      .rows[0];
    return [v['จุดเตือนเชลฟ์'], v['จุดเตือนกล่อง'], v['สถานะเชลฟ์'], v['สถานะกล่อง']];
  };
  assert.deepEqual(await status(4, 30), [4, 0, 'ใกล้หมด', 'ปกติ']);
  assert.deepEqual(await status(5, 0), [4, 0, 'ปกติ', 'หมด']);
  assert.deepEqual(await status(0, 1), [4, 0, 'หมด', 'ปกติ']);
  assert.deepEqual(
    (await pool.query('SELECT "ReorderPoint","BoxReorderPoint" FROM se02."SKU" WHERE "ID"=$1', [row.id]))
      .rows,
    [{ ReorderPoint: 4, BoxReorderPoint: 0 }],
  );
});

test('deleting a product that still has stock writes the stock off in the ledger', async () => {
  const made = (
    await request('/api/products/batch', {
      token: manager,
      body: { name: 'หมวกแก๊ป', price: 9000, variants: [{ color: 'ดำ', size: '' }] },
    })
  ).body.rows[0];
  await request('/api/stock/receipts', {
    body: {
      items: [
        { id: made.id, location: 'box', quantity: 4 },
        { id: made.id, location: 'shelf', quantity: 1 },
      ],
    },
  });
  assert.equal((await request(`/api/products/${made.id}/delete`, { token: manager, body: {} })).status, 200);
  assert.deepEqual(
    (
      await pool.query(
        "SELECT type,quantity,location,balance,reference FROM movements WHERE product_id=$1 AND type LIKE 'ตัดออก%' ORDER BY location",
        [made.id],
      )
    ).rows,
    [
      { type: 'ตัดออก (ลบสินค้า)', quantity: 4, location: 'box', balance: 0, reference: 'ลบสินค้า' },
      { type: 'ตัดออก (ลบสินค้า)', quantity: 1, location: 'shelf', balance: 0, reference: 'ลบสินค้า' },
    ],
  );
  // It is gone from the shop but its ledger stays readable.
  assert.equal(
    (await request('/api/state')).body.products.some(p => p.id === made.id),
    false,
  );
  assert.equal(
    (await pool.query('SELECT deleted_at IS NOT NULL AS gone FROM products WHERE id=$1', [made.id])).rows[0]
      .gone,
    true,
  );
});

test('every stock movement records what was left, and a bill line shows it', async () => {
  const left = async (id, at) =>
    (await pool.query('SELECT quantity q FROM stock WHERE product_id=$1 AND location=$2', [id, at])).rows[0]
      .q;
  const last = async id =>
    (
      await pool.query(
        'SELECT type,quantity,location,balance FROM movements WHERE product_id=$1 ORDER BY id DESC LIMIT 1',
        [id],
      )
    ).rows[0];
  const [box, shelf] = [await left('WW001', 'box'), await left('WW001', 'shelf')];
  // Selling two from the box: the bill line says what the box held afterwards.
  const bill = await request('/api/sales', { body: sale({ WW001: 2 }) });
  assert.equal(bill.status, 201);
  assert.deepEqual(
    [bill.body.lines[0].qty, bill.body.lines[0].location, bill.body.lines[0].left],
    [2, 'box', box - 2],
  );
  assert.deepEqual(await last('WW001'), { type: 'ขาย', quantity: 2, location: 'box', balance: box - 2 });
  // The same bill read again later still says what was left at the time, not what is left now.
  await request('/api/stock/receipts', { body: { items: [{ id: 'WW001', location: 'box', quantity: 5 }] } });
  assert.deepEqual(await last('WW001'), { type: 'รับเข้า', quantity: 5, location: 'box', balance: box + 3 });
  const again = (await request('/api/sales?limit=1')).body.rows[0];
  assert.equal(again.lines[0].left, box - 2);
  // A transfer records both places: what left the box and what reached the shelf.
  await request('/api/stock/transfers', { body: { location: 'box', items: [{ id: 'WW001', quantity: 1 }] } });
  assert.deepEqual(
    (
      await pool.query(
        "SELECT type,quantity,location,balance,reference FROM movements WHERE product_id='WW001' ORDER BY id DESC LIMIT 2",
      )
    ).rows.reverse(),
    [
      { type: 'ย้ายออก', quantity: 1, location: 'box', balance: box + 2, reference: 'TR-00001' },
      { type: 'ย้ายเข้า', quantity: 1, location: 'shelf', balance: shelf + 1, reference: 'TR-00001' },
    ],
  );
  assert.equal(await left('WW001', 'shelf'), shelf + 1);
  // One bill from two places: each line has its own place and balance.
  const two = await request('/api/sales', {
    body: { ...sale({ WW001: 1, WW002: 1 }), location: 'shelf', locations: { WW002: 'box' } },
  });
  assert.equal(two.status, 201);
  assert.deepEqual(
    two.body.lines.map(l => [l.id, l.location, l.left]),
    [
      ['WW001', 'shelf', shelf],
      ['WW002', 'box', await left('WW002', 'box')],
    ],
  );
  // The owner's view shows the balance beside every movement.
  const view = (
    await pool.query('SELECT "ประเภท","คงเหลือหลังรายการ" FROM report."ความเคลื่อนไหวสต็อก" LIMIT 1')
  ).rows[0];
  assert.equal(view['คงเหลือหลังรายการ'], await left('WW002', 'box'));
});

test('readable views show the shop in Thai and under the SE02 names without exposing secrets', async () => {
  assert.equal((await request('/api/sales', { body: sale({ WW001: 2 }) })).status, 201);
  const stock = (await pool.query('SELECT * FROM report."สินค้าคงเหลือ" WHERE "รหัสสินค้า"=$1', ['WW001']))
    .rows[0];
  assert.deepEqual([stock['กล่อง'], stock['เชลฟ์'], stock['รวม']], [8, 10, 18]);
  assert.equal(
    stock['ราคาขาย (บาท)'],
    (await pool.query("SELECT (price/100.0)::numeric(12,2)::text v FROM products WHERE id='WW001'")).rows[0]
      .v,
  );
  const bill = (await pool.query('SELECT * FROM report."บิลขาย"')).rows[0];
  assert.equal(bill['เลขบิล'], 'FT-00001');
  assert.equal(bill['สถานะ'], 'ปกติ');
  assert.equal((await pool.query('SELECT "จำนวน" n FROM report."รายการในบิล"')).rows[0].n, 2);
  // The SE02 names line up with the real rows.
  assert.equal(
    (await pool.query('SELECT count(*)::int n FROM se02."SKU"')).rows[0].n,
    (await pool.query('SELECT count(*)::int n FROM products')).rows[0].n,
  );
  assert.deepEqual(
    (await pool.query('SELECT "BillNo","NetAmount","Status" FROM se02."Sale"')).rows.map(r => [
      r.BillNo,
      r.Status,
    ]),
    [['FT-00001', 'active']],
  );
  assert.deepEqual(
    (await pool.query('SELECT "Quantity","HeldQuantity","Location_ID" FROM se02."SaleItem"')).rows,
    [{ Quantity: 2, HeldQuantity: 2, Location_ID: 'box' }],
  );
  // A payment attempt points at the bill it paid, through its payment record.
  assert.equal(
    (
      await pool.query(
        'SELECT count(*)::int n FROM se02."PaymentAttempt" a JOIN se02."PaymentRecord" r ON r."PaymentAttempt_ID"=a."ID" JOIN se02."Sale" s ON s."ID"=a."Sale_ID"',
      )
    ).rows[0].n,
    1,
  );
  // Every view can be read, and none shows a password hash or image bytes.
  const views = (
    await pool.query(
      "SELECT table_schema s,table_name n FROM information_schema.views WHERE table_schema IN ('report','se02') ORDER BY 1,2",
    )
  ).rows;
  assert.equal(views.filter(v => v.s === 'se02').length, 46);
  assert.equal(views.filter(v => v.s === 'report').length, 17);
  for (const v of views) await pool.query(`SELECT * FROM ${v.s}."${v.n}" LIMIT 1`);
  const columns = (
    await pool.query(
      "SELECT column_name c,data_type t FROM information_schema.columns WHERE table_schema IN ('report','se02')",
    )
  ).rows;
  assert.ok(!columns.some(c => /password|hash$/i.test(c.c) && c.c !== 'RequestHash'));
  assert.ok(!columns.some(c => c.t === 'bytea'));
  // They are rebuilt, not migrated: applying again changes nothing and loses nothing.
  await applyViews(pool);
  assert.equal(
    (
      await pool.query(
        "SELECT count(*)::int n FROM information_schema.views WHERE table_schema IN ('report','se02')",
      )
    ).rows[0].n,
    63,
  );
  assert.equal((await pool.query('SELECT count(*)::int n FROM sales')).rows[0].n, 1);
  // The two schemas are rebuilt by dropping them, so one that holds anything else is left alone.
  await pool.query('CREATE TABLE report.keep_me(id integer)');
  await assert.rejects(applyViews(pool), /not views/);
  await assert.rejects(migrate(pool), /not views/);
  assert.equal(
    (await pool.query("SELECT to_regclass('report.keep_me')::text t")).rows[0].t,
    'report.keep_me',
  );
  await pool.query('DROP TABLE report.keep_me');
});

test('owner clear-data script removes trial records, keeps accounts and chosen products, and selling works again', async () => {
  assert.equal((await request('/api/sales', { body: sale({ WW001: 2 }) })).status, 201);
  assert.equal(
    (
      await request('/api/stock/receipts', {
        body: { items: [{ id: 'WW002', location: 'box', quantity: 4 }] },
      })
    ).status,
    201,
  );
  // Money received with no bill (a QR confirmed late): written to the ledger as the gateway would.
  {
    const id = randomUUID();
    const actor = (await pool.query("SELECT id FROM users WHERE role='manager' LIMIT 1")).rows[0].id;
    await pool.query('INSERT INTO payment_attempts(id,actor,method,note) VALUES($1,$2,$3,$4)', [
      id,
      actor,
      'พร้อมเพย์',
      'trial',
    ]);
    await pool.query(
      "INSERT INTO payment_records(id,attempt_id,amount,method,actor,source,business_date) VALUES($1,$1,5000,'พร้อมเพย์',$2,'gateway',CURRENT_DATE)",
      [id, actor],
    );
  }
  assert.equal((await request('/api/counts', { body: { location: 'shelf', items: ['WW003'] } })).status, 201);
  const users = (
    await pool.query('SELECT id,username,password_hash,role,active,version FROM users ORDER BY username')
  ).rows;
  const preview = await summary(pool, { products: true, keep: ['WW001', 'WW002'] });
  assert.equal(preview.recordsRemoved.sales, 1);
  assert.deepEqual(preview.productsKept, ['WW001', 'WW002']);
  assert.equal(
    (await pool.query('SELECT count(*)::int n FROM sales')).rows[0].n,
    1,
    'a report changes nothing',
  );
  const c = await pool.connect();
  try {
    // An unknown code to keep is refused and leaves everything in place.
    await c.query('BEGIN');
    await assert.rejects(() => clearData(c, { products: true, keep: ['NOPE'] }), /Unknown product codes/);
    await c.query('ROLLBACK');
    assert.equal((await pool.query('SELECT count(*)::int n FROM sales')).rows[0].n, 1);
    await c.query('BEGIN');
    await clearData(c, { products: true, keep: ['WW001', 'WW002'], zeroStock: true });
    await c.query('COMMIT');
  } finally {
    c.release();
  }
  for (const table of [
    'sales',
    'sale_items',
    'movements',
    'requests',
    'holdings',
    'payment_records',
    'payment_allocations',
    'goods_receipts',
    'stock_counts',
  ])
    assert.equal((await pool.query(`SELECT count(*)::int n FROM ${table}`)).rows[0].n, 0, table);
  assert.deepEqual(
    (await pool.query('SELECT id FROM products ORDER BY id')).rows.map(r => r.id),
    ['WW001', 'WW002'],
  );
  assert.deepEqual(
    (await pool.query('SELECT DISTINCT product_id FROM price_history ORDER BY 1')).rows.map(
      r => r.product_id,
    ),
    ['WW001', 'WW002'],
  );
  assert.deepEqual(await stock('WW001'), [
    { location: 'box', quantity: 0 },
    { location: 'shelf', quantity: 0 },
  ]);
  assert.deepEqual(
    (await pool.query('SELECT id,username,password_hash,role,active,version FROM users ORDER BY username'))
      .rows,
    users,
  );
  assert.deepEqual((await pool.query('SELECT action FROM audit_logs')).rows, [{ action: 'data.cleared' }]);
  // The same sign-in still works, numbering restarts and the money ledger triggers are intact.
  assert.equal(
    (
      await request('/api/stock/receipts', {
        body: { items: [{ id: 'WW001', location: 'shelf', quantity: 3 }] },
      })
    ).body.number,
    'GR-00001',
  );
  const first = await request('/api/sales', { body: sale({ WW001: 1 }, { location: 'shelf' }) });
  assert.equal(first.status, 201);
  assert.equal(first.body.id, 'FT-00001');
  assert.equal(
    (await pool.query("SELECT sum(amount)::int n FROM payment_allocations WHERE account='sale'")).rows[0].n,
    first.body.total,
  );
  // Put the shared fixture back for the tests that follow.
  await pool.query('TRUNCATE requests,movements,sale_items,sales RESTART IDENTITY CASCADE');
  await migrate(pool, null, { seedDemo: true });
});

test('an app that is too old, or does not say its version, is told to update and nothing else', async () => {
  const call = (route, version, init = {}) =>
    plainFetch(`${base}${route}`, {
      ...init,
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${staff}`,
        ...(version ? { 'X-App-Version': version } : {}),
      },
    });
  // Pages from before this version, or that say no version, are refused whatever they ask,
  // signing in included, and told to load the pages again.
  for (const version of [
    null,
    '1.15.0',
    '1.99.99',
    '0.99.99',
    'latest',
    '2.0',
    '2.0.0',
    '2.1.0',
    '2.2.0',
    '2.2.99',
    '2.3.0',
    '2.3.1',
    '2.4.0',
    '2.5.0',
    '2.6.0',
    '2.16.12',
    '2.19.0',
    '2.19.1',
  ]) {
    const r = await call('/api/state', version);
    assert.equal(r.status, 426, String(version));
    assert.equal((await r.json()).error, OUTDATED);
  }
  assert.match(OUTDATED, /เปิดใหม่/);
  const signIn = await call('/api/auth/login', null, {
    method: 'POST',
    body: JSON.stringify({ username: '02', password }),
  });
  assert.equal(signIn.status, 426);
  const before = (await pool.query('SELECT count(*)::int n FROM sales')).rows[0].n;
  const sold = await call('/api/sales', '1.15.0', {
    method: 'POST',
    body: JSON.stringify(sale({ WW001: 1 })),
  });
  assert.equal(sold.status, 426);
  assert.equal((await pool.query('SELECT count(*)::int n FROM sales')).rows[0].n, before);
  // The current pages and later ones are served; the comparison is by number, not by text.
  for (const version of [MIN_APP, '2.19.8', '2.19.9', '2.19.10', '2.19.11', '2.19.12', '2.19.13', '3.0.0'])
    assert.equal((await call('/api/state', version)).status, 200, version);
  // Anyone may ask which version is needed, without signing in.
  const health = await (await plainFetch(`${base}/health`)).json();
  assert.deepEqual([health.api, health.min_app, health.schema], [API_VERSION, MIN_APP, '038_amount_qr']);
  assert.equal(API_VERSION, '2.19.13');
});

test('the same service hands out the web pages; the API stays behind sign-in', async () => {
  const web = await mkdtemp(path.join(tmpdir(), 'ft-rms-web-'));
  await writeFile(path.join(web, 'index.html'), '<!doctype html><title>F.T.</title>');
  await writeFile(path.join(web, 'main.dart.js'), '// pages');
  const api = createApp(pool, randomBytes(48).toString('hex'), { webDir: web });
  const s = api.app.listen(0, '127.0.0.1');
  await once(s, 'listening');
  const at = `http://127.0.0.1:${s.address().port}`;
  try {
    for (const route of ['/', '/index.html', '/main.dart.js']) {
      const r = await plainFetch(at + route);
      assert.equal(r.status, 200, route);
      // Asked for again at every load, so an update reaches every browser.
      assert.equal(r.headers.get('cache-control'), 'no-cache', route);
      await r.text();
    }
    const page = await plainFetch(at + '/');
    assert.match(page.headers.get('content-type'), /text\/html/);
    assert.match(await page.text(), /F\.T\./);
    // The pages may load only what this service hands out; Flutter Web needs WebAssembly.
    const rule = page.headers.get('content-security-policy');
    assert.match(rule, /default-src 'self'/);
    assert.match(rule, /script-src 'self' 'wasm-unsafe-eval'/);
    assert.match(rule, /connect-src 'self' blob:/);
    assert.doesNotMatch(rule, /connect-src[^;]*(?:https?:|\*)/);
    assert.match(rule, /frame-ancestors 'none'/);
    assert.match(rule, /upgrade-insecure-requests/);
    assert.doesNotMatch(rule, /https?:\/\//);
    // The API under the same address still asks for the pages' version and a sign-in.
    assert.equal((await plainFetch(at + '/api/state')).status, 426);
    assert.equal(
      (await plainFetch(at + '/api/state', { headers: { 'X-App-Version': MIN_APP } })).status,
      401,
    );
    assert.equal((await plainFetch(at + '/health')).status, 200);
    // Nothing outside the folder, and no page for an unknown address.
    for (const route of ['/no-such-file.js', '/../package.json', '/.env']) {
      const r = await plainFetch(at + route);
      assert.equal(r.status, 404, route);
      await r.text();
    }
  } finally {
    await new Promise(resolve => s.close(resolve));
    await rm(web, { recursive: true, force: true });
  }
  // On this computer the service is reached by plain http: nothing is upgraded.
  const local = createApp(pool, randomBytes(48).toString('hex'), { https: false });
  const l = local.app.listen(0, '127.0.0.1');
  await once(l, 'listening');
  try {
    const r = await plainFetch(`http://127.0.0.1:${l.address().port}/health`);
    assert.doesNotMatch(r.headers.get('content-security-policy'), /upgrade-insecure-requests/);
    // Without a web folder the service is the API alone.
    assert.equal((await plainFetch(`http://127.0.0.1:${l.address().port}/`)).status, 404);
  } finally {
    await new Promise(resolve => l.close(resolve));
  }
  // A web folder without its first page is a mistake in the settings, said at start.
  assert.throws(() => createApp(pool, randomBytes(48).toString('hex'), { webDir: tmpdir() + '/none-here' }));
});

test('stock that stays after a clear starts the new ledger; stock without history can be given its opening line', async () => {
  await pool.query('TRUNCATE requests,movements,sale_items,sales RESTART IDENTITY CASCADE');
  await pool.query('UPDATE stock SET quantity=10');
  await pool.query("UPDATE stock SET quantity=0 WHERE product_id='WW002' AND location='shelf'");
  assert.equal((await request('/api/sales', { body: sale({ WW001: 2 }) })).status, 201);
  const held = (
    await pool.query('SELECT product_id,location,quantity FROM stock WHERE quantity>0 ORDER BY 1,2')
  ).rows;
  const c = await pool.connect();
  try {
    await c.query('BEGIN');
    await clearData(c, {});
    await c.query('COMMIT');
    // One opening line per place that holds stock, for exactly what is there, and nothing else.
    const ledger = (
      await pool.query(
        'SELECT product_id,location,quantity,type,balance,reference FROM movements ORDER BY product_id,location',
      )
    ).rows;
    assert.deepEqual(
      ledger,
      held.map(r => ({ ...r, type: 'ยอดยกมา', balance: r.quantity, reference: 'ล้างข้อมูล' })),
    );
    assert.equal(
      ledger.some(r => r.product_id === 'WW002' && r.location === 'shelf'),
      false,
    );
    let r = await reconcile(pool);
    assert.deepEqual([r.ok, r.stockRowsNotCheckable, r.stockRowsChecked], [true, 0, held.length]);
    // Selling goes on from the opening line, and the records still agree.
    assert.equal((await request('/api/sales', { body: sale({ WW001: 1 }) })).status, 201);
    assert.equal((await reconcile(pool)).ok, true);
    // A shop cleared before this version has stock with no history: the owner's command adds
    // the same lines, only where none exists, and a second run finds nothing to do.
    await pool.query("DELETE FROM movements WHERE type='ยอดยกมา' AND product_id IN ('WW003','WW004')");
    const missing = await missingOpening(pool);
    assert.deepEqual(
      missing.map(m => m.product_id),
      ['WW003', 'WW003', 'WW004', 'WW004'],
    );
    assert.equal((await reconcile(pool)).stockRowsNotCheckable, 4);
    const before = (await pool.query('SELECT product_id,location,quantity FROM stock ORDER BY 1,2')).rows;
    await c.query('BEGIN');
    const wrote = await writeOpening(c);
    await c.query('COMMIT');
    assert.equal(wrote.length, 4);
    assert.deepEqual(
      (await pool.query('SELECT product_id,location,quantity FROM stock ORDER BY 1,2')).rows,
      before,
    );
    r = await reconcile(pool);
    assert.deepEqual([r.ok, r.stockRowsNotCheckable], [true, 0]);
    await c.query('BEGIN');
    assert.equal((await writeOpening(c)).length, 0);
    await c.query('COMMIT');
    assert.equal(
      (await pool.query("SELECT count(*)::int n FROM audit_logs WHERE action='stock.opening_balance'"))
        .rows[0].n,
      1,
    );
  } finally {
    c.release();
  }
  // Put the shared fixture back for the tests that follow.
  await pool.query('TRUNCATE requests,movements,sale_items,sales,audit_logs RESTART IDENTITY CASCADE');
  await pool.query('UPDATE stock SET quantity=10');
});

test('every module the service loads is named in the files the cloud image is built from', async () => {
  const { serviceModules, modulesNotInImage } = await import('../../backend/image-files.mjs');
  const folder = fileURLToPath(new URL('../../backend/', import.meta.url));
  const loaded = await serviceModules(folder);
  // The check follows the imports: it sees the modules that make up the service today.
  for (const f of ['server.mjs', 'app.mjs', 'operations.mjs', 'exchanges.mjs', 'transfers.mjs'])
    assert.ok(loaded.includes(f), f);
  assert.deepEqual(await modulesNotInImage(folder), []);
});

test("the shop's opening stock: a form to count on for every supplier, and the count brought in once, place by place", async () => {
  // Two products that have never had stock, of a supplier and of none.
  await pool.query(
    "INSERT INTO suppliers(id,code,name,created_by) SELECT gen_random_uuid(),'ZZ','ร้านทดสอบ',id FROM users WHERE username='01'",
  );
  await pool.query("INSERT INTO product_models(id,name) VALUES('ZZ-T1','เสื้อทดสอบ')");
  await pool.query(
    "INSERT INTO products(id,name,color,size,price,threshold,model_id,unit,box_threshold) VALUES('ZZ-T1-S','เสื้อทดสอบ','ขาว, ครีม','S',12000,3,'ZZ-T1','ชิ้น',3),('ZZ-T1-M','เสื้อทดสอบ','ขาว, ครีม','M',12000,3,'ZZ-T1','ชิ้น',3)",
  );
  await pool.query(
    "INSERT INTO stock(product_id,location,quantity) SELECT id,place,0 FROM (VALUES('ZZ-T1-S'),('ZZ-T1-M')) AS t(id) CROSS JOIN (VALUES('box'),('shelf')) AS p(place)",
  );
  // Other tests of this file may have left records that do not agree: the import adds none.
  const disagree = async () => (await reconcile(pool)).checks.filter(k => k.bad).map(k => k.label);
  const base = await disagree();
  try {
    const forms = await stockForms(pool);
    const form = forms.find(f => f.name === 'ZZ-ร้านทดสอบ.csv');
    assert.equal(form.products, 2);
    assert.equal(
      forms.reduce((a, f) => a + f.products, 0),
      (await pool.query('SELECT count(*)::int n FROM products WHERE deleted_at IS NULL')).rows[0].n,
    );
    // The form reads back as nothing counted; a colour with a comma survives.
    const empty = readCounts(form.text, form.name);
    assert.deepEqual(
      [empty.problems, empty.rows.map(r => [r.id, r.shelf, r.box])],
      [
        [],
        [
          ['ZZ-T1-M', null, null],
          ['ZZ-T1-S', null, null],
        ],
      ],
    );
    assert.equal(parseCsv(form.text)[1][2], 'ขาว, ครีม');
    // What cannot be used is said line by line, and nothing is written.
    const head = 'รหัสสินค้า,ชื่อสินค้า,สี,ไซซ์,ราคาขาย (บาท),นับได้บนเชลฟ์,นับได้ในกล่อง\n';
    const wrong = readCounts(head + 'ZZ-T1-S,x,,,,สาม,-1\n,x,,,,1,1\n', 'f.csv');
    assert.equal(wrong.problems.length, 3);
    assert.throws(() => readCounts('รหัส,จำนวน\nA,1\n'), /ไม่มีคอลัมน์/);
    const unknown = await importOpening(
      pool,
      readCounts(head + 'ZZ-NONE,x,,,,1,1\nZZ-T1-S,x,,,,1,\nZZ-T1-S,x,,,,2,\n').rows,
      { apply: true },
    );
    assert.deepEqual([unknown.applied, unknown.problems.length], [false, 2]);
    // The shop counted: S 4 on the shelf and 10 in the box; M none on the shelf, box not counted yet.
    const counted = readCounts(head + 'ZZ-T1-S,x,,,,4,"10"\nZZ-T1-M,x,,,,0,\n').rows;
    const stockOf = async () =>
      (
        await pool.query(
          "SELECT product_id,location,quantity FROM stock WHERE product_id LIKE 'ZZ-%' ORDER BY 1,2",
        )
      ).rows.map(r => [r.product_id, r.location, r.quantity]);
    const preview = await importOpening(pool, counted, { file: 'นับ' });
    assert.deepEqual(
      [preview.applied, preview.places_to_write, preview.pieces, preview.counted_zero, preview.not_counted],
      [false, 2, 14, 1, 1],
    );
    assert.deepEqual(
      (await stockOf()).map(r => r[2]),
      [0, 0, 0, 0],
    );
    const done = await importOpening(pool, counted, { apply: true, file: 'นับ' });
    assert.deepEqual([done.applied, done.places_to_write, done.pieces], [true, 2, 14]);
    assert.deepEqual(await stockOf(), [
      ['ZZ-T1-M', 'box', 0],
      ['ZZ-T1-M', 'shelf', 0],
      ['ZZ-T1-S', 'box', 10],
      ['ZZ-T1-S', 'shelf', 4],
    ]);
    assert.deepEqual(
      (
        await pool.query(
          "SELECT type,reference,location,quantity FROM movements WHERE product_id='ZZ-T1-S' ORDER BY location",
        )
      ).rows,
      [
        { type: 'ยอดยกมา', reference: 'ยอดยกมา', location: 'box', quantity: 10 },
        { type: 'ยอดยกมา', reference: 'ยอดยกมา', location: 'shelf', quantity: 4 },
      ],
    );
    assert.equal(
      (await pool.query("SELECT count(*)::int n FROM audit_logs WHERE action='stock.opening_count'")).rows[0]
        .n,
      1,
    );
    assert.deepEqual(await disagree(), base);
    // Run again, with the box of M counted meanwhile: only that is added; what has stock stays.
    const more = readCounts(head + 'ZZ-T1-S,x,,,,99,99\nZZ-T1-M,x,,,,0,6\n').rows;
    const again = await importOpening(pool, more, { apply: true });
    assert.deepEqual([again.applied, again.places_to_write, again.left_as_they_are], [true, 1, 2]);
    assert.deepEqual(
      (await stockOf()).map(r => r[2]),
      [6, 0, 10, 4],
    );
    assert.equal((await importOpening(pool, more, { apply: true })).applied, false);
    assert.deepEqual(await disagree(), base);
  } finally {
    await pool.query("DELETE FROM movements WHERE product_id LIKE 'ZZ-%'");
    await pool.query("DELETE FROM stock WHERE product_id LIKE 'ZZ-%'");
    await pool.query("DELETE FROM products WHERE id LIKE 'ZZ-%'");
    await pool.query("DELETE FROM product_models WHERE id='ZZ-T1'");
    await pool.query("DELETE FROM suppliers WHERE code='ZZ'");
    await pool.query("DELETE FROM audit_logs WHERE action='stock.opening_count'");
  }
});

test('the alert point of every product is set to one number, shelf and box each, once', async () => {
  const before = (await pool.query('SELECT id,threshold,box_threshold,version FROM products ORDER BY id'))
    .rows;
  const points = async () =>
    (await pool.query('SELECT DISTINCT threshold,box_threshold FROM products WHERE deleted_at IS NULL')).rows;
  await assert.rejects(setAlertPoints(pool, 2.5), /whole number/);
  const preview = await setAlertPoints(pool, 3);
  assert.deepEqual([preview.applied, preview.to_change > 0], [false, true]);
  assert.deepEqual(
    (await pool.query('SELECT id,threshold,box_threshold,version FROM products ORDER BY id')).rows,
    before,
  );
  try {
    const done = await setAlertPoints(pool, 3, { apply: true });
    assert.deepEqual([done.applied, done.to_change], [true, preview.to_change]);
    assert.deepEqual(await points(), [{ threshold: 3, box_threshold: 3 }]);
    assert.deepEqual(
      (await pool.query("SELECT details FROM audit_logs WHERE action='products.alert_points'")).rows,
      [{ details: { alert_point: 3, products: preview.to_change } }],
    );
    const again = await setAlertPoints(pool, 3, { apply: true });
    assert.deepEqual([again.applied, again.to_change], [false, 0]);
  } finally {
    for (const p of before)
      await pool.query('UPDATE products SET threshold=$2,box_threshold=$3,version=$4 WHERE id=$1', [
        p.id,
        p.threshold,
        p.box_threshold,
        p.version,
      ]);
    await pool.query("DELETE FROM audit_logs WHERE action='products.alert_points'");
  }
});

test('clearing can remove only the named trial products, with everything of theirs, and leaves the rest of the list', async () => {
  await pool.query(
    "INSERT INTO product_models(id,name) VALUES('ZR-T1','เสื้อทดลอง'),('ZR-T2','กางเกงทดลอง')",
  );
  await pool.query(
    "INSERT INTO products(id,name,color,size,price,threshold,model_id,unit,box_threshold) VALUES('ZR-1','เสื้อทดลอง','','30',23500,3,'ZR-T1','ชิ้น',3),('ZR-2','เสื้อทดลอง','','32',24000,3,'ZR-T1','ชิ้น',3),('ZR-3','กางเกงทดลอง','','30',20000,3,'ZR-T2','ชิ้น',3)",
  );
  await pool.query(
    "INSERT INTO stock(product_id,location,quantity) SELECT id,place,4 FROM (VALUES('ZR-1'),('ZR-2'),('ZR-3')) AS t(id) CROSS JOIN (VALUES('box'),('shelf')) AS p(place)",
  );
  await pool.query(
    "INSERT INTO price_history(product_id,old_price,price,actor,reason) SELECT p.id,NULL,p.price,u.id,'ทดลอง' FROM products p,users u WHERE p.id LIKE 'ZR-%' AND u.username='01'",
  );
  const others = (await pool.query("SELECT count(*)::int n FROM products WHERE id NOT LIKE 'ZR-%'")).rows[0]
    .n;
  const preview = await summary(pool, { remove: ['ZR-1', 'ZR-2'] });
  assert.deepEqual(
    [
      preview.productsRemoved.map(p => p.split(' ')[0]),
      preview.productsKept.includes('ZR-3'),
      preview.unknownRemove,
    ],
    [['ZR-1', 'ZR-2'], true, []],
  );
  const c = await pool.connect();
  try {
    // A code that is not there, or both ways of removing at once, is refused and nothing changes.
    await c.query('BEGIN');
    await assert.rejects(
      () => clearData(c, { remove: ['ZR-1', 'NOPE'] }),
      /Unknown product codes in --remove: NOPE/,
    );
    await c.query('ROLLBACK');
    await c.query('BEGIN');
    await assert.rejects(
      () => clearData(c, { products: true, keep: ['ZR-3'], remove: ['ZR-1'] }),
      /not both/,
    );
    await c.query('ROLLBACK');
    assert.equal(
      (await pool.query("SELECT count(*)::int n FROM products WHERE id LIKE 'ZR-%'")).rows[0].n,
      3,
    );
    await c.query('BEGIN');
    await clearData(c, { remove: ['ZR-1', 'ZR-2'] });
    await c.query('COMMIT');
  } finally {
    c.release();
  }
  // The two are gone with their stock, prices and the model nothing else used; the rest stays.
  assert.deepEqual(
    (
      await pool.query(
        `SELECT (SELECT count(*) FROM products WHERE id IN ('ZR-1','ZR-2'))::int products,(SELECT count(*) FROM stock WHERE product_id IN ('ZR-1','ZR-2'))::int stock,
        (SELECT count(*) FROM price_history WHERE product_id IN ('ZR-1','ZR-2'))::int prices,(SELECT count(*) FROM product_models WHERE id='ZR-T1')::int model,
        (SELECT count(*) FROM products WHERE id NOT LIKE 'ZR-%')::int others,(SELECT count(*) FROM product_models WHERE id='ZR-T2')::int kept_model`,
      )
    ).rows[0],
    { products: 0, stock: 0, prices: 0, model: 0, others, kept_model: 1 },
  );
  // What stays with stock starts the new ledger, and the one line of history names what went.
  assert.deepEqual(
    (
      await pool.query(
        "SELECT location,quantity,type FROM movements WHERE product_id='ZR-3' ORDER BY location",
      )
    ).rows,
    [
      { location: 'box', quantity: 4, type: 'ยอดยกมา' },
      { location: 'shelf', quantity: 4, type: 'ยอดยกมา' },
    ],
  );
  const log = (await pool.query("SELECT details FROM audit_logs WHERE action='data.cleared'")).rows;
  assert.deepEqual([log.length, log[0].details.removedProducts], [1, ['ZR-1', 'ZR-2']]);
  assert.equal((await reconcile(pool)).ok, true);
  await pool.query("DELETE FROM movements WHERE product_id='ZR-3'");
  await pool.query("DELETE FROM price_history WHERE product_id='ZR-3'");
  await pool.query("DELETE FROM stock WHERE product_id='ZR-3'");
  await pool.query("DELETE FROM products WHERE id='ZR-3'");
  await pool.query("DELETE FROM product_models WHERE id='ZR-T2'");
});

test('staff adds unpriced products, edits sizes, and cannot sell until a manager confirms price', async () => {
  const body = { name: 'สินค้ารอราคา', variants: [{ color: 'ขาว', size: 'M' }] };
  const key = randomUUID();
  const made = await request('/api/products/batch', { key, body });
  assert.equal(made.status, 201);
  assert.deepEqual((await request('/api/products/batch', { key, body })).body, made.body);
  const p = made.body.rows[0];
  assert.equal(p.price, null);
  assert.equal(
    (await pool.query('SELECT count(*)::int n FROM price_history WHERE product_id=$1', [p.id])).rows[0].n,
    0,
  );
  const change = { id: p.id, version: p.version, color: 'ขาว', size: 'XL' };
  for (const forbidden of [{ name: 'เปลี่ยนชื่อ' }, { model_id: 'WW001' }, { threshold: 0 }])
    assert.equal(
      (await request(`/api/products/${p.id}/update`, { body: { ...change, ...forbidden } })).status,
      403,
    );
  const changed = await request(`/api/products/${p.id}/update`, { body: change });
  assert.equal(changed.status, 200);
  assert.equal(changed.body.size, 'XL');
  assert.equal(changed.body.price, null);
  assert.equal((await request(`/api/products/${p.id}/update`, { body: change })).status, 409);
  const provisional = await request(`/api/products/${p.id}/update`, {
    body: { ...change, version: changed.body.version, price: 19000 },
  });
  assert.equal(provisional.status, 200);
  assert.equal(provisional.body.price, 19000);
  assert.equal(provisional.body.price_confirmed, false);
  const whole = await request(`/api/models/${p.model_id}/update`, { body: { price: 19000 } });
  assert.equal(whole.status, 200);
  assert.equal(whole.body.rows[0].price_confirmed, false);
  assert.equal(
    (await request(`/api/models/${p.model_id}/update`, { body: { price: 19000, name: 'not allowed' } }))
      .status,
    403,
  );
  await pool.query("UPDATE stock SET quantity=3 WHERE product_id=$1 AND location='shelf'", [p.id]);
  for (const [route, data] of [
    ['/api/sales', sale({ [p.id]: 1 }, { location: 'shelf' })],
    ['/api/transfers', { cart: { [p.id]: 1 } }],
  ]) {
    const result = await request(route, { body: data });
    assert.equal(result.status, 409);
    assert.match(result.body.error, /ยืนยันราคา/);
  }
  const priced = await request(`/api/models/${p.model_id}/update`, {
    token: manager,
    body: { price: 19000 },
  });
  assert.equal(priced.status, 200);
  assert.equal(priced.body.rows[0].price, 19000);
  assert.equal(priced.body.rows[0].price_confirmed, true);
  assert.equal(
    (await pool.query('SELECT old_price,price FROM price_history WHERE product_id=$1 ORDER BY id', [p.id]))
      .rows[0].old_price,
    null,
  );
  const sold = await request('/api/sales', { body: sale({ [p.id]: 1 }, { location: 'shelf' }) });
  assert.equal(sold.status, 201);
  assert.equal(sold.body.total, 19000);
  const more = {
    name: 'ignored',
    model_id: p.model_id,
    source_product_id: p.id,
    variants: [{ color: 'ขาว', size: '2XL' }],
  };
  const added = await request('/api/products/batch', { body: more });
  assert.equal(added.status, 201);
  assert.equal(added.body.rows[0].price, 19000);
  assert.equal(added.body.rows[0].name, body.name);
  assert.equal((await request('/api/products/batch', { body: { ...more, price: 1 } })).status, 403);
  assert.equal(
    (
      await request('/api/products/batch', {
        body: { ...more, source_product_id: 'WW001', variants: [{ color: 'ขาว', size: '3XL' }] },
      })
    ).status,
    400,
  );
});

test('only the manager reprices; staff delete products with stock history and old bills intact', async () => {
  const made = await request('/api/products/batch', {
    token: manager,
    body: {
      name: 'Staff managed',
      price: 10000,
      variants: [
        { color: '', size: 'M' },
        { color: '', size: 'L' },
      ],
    },
  });
  assert.equal(made.status, 201);
  const [used, unused] = made.body.rows;
  // The selling price is the manager's (owner, 2026-10-23): staff cannot change a confirmed one,
  // one size or the whole product; sending the price as it is changes nothing and is taken.
  const staffChange = { id: used.id, version: used.version, color: '', size: 'M', price: 12000 };
  const refused = await request(`/api/products/${used.id}/update`, { body: staffChange });
  assert.deepEqual([refused.status, refused.body.error], [403, 'ราคาขายเปลี่ยนได้เฉพาะผู้จัดการ']);
  assert.equal((await request(`/api/models/${used.model_id}/update`, { body: { price: 14000 } })).status, 403);
  assert.equal(
    (await request(`/api/products/${used.id}/update`, { body: { ...staffChange, price: 10000, size: 'M' } }))
      .status,
    200,
  );
  assert.equal((await pool.query('SELECT price FROM products WHERE id=$1', [used.id])).rows[0].price, 10000);
  const current = (await pool.query('SELECT * FROM products WHERE id=$1', [used.id])).rows[0];
  const changed = await request(`/api/products/${used.id}/update`, {
    token: manager,
    body: {
      id: used.id,
      name: current.name,
      color: '',
      size: 'M',
      model_id: current.model_id,
      unit: current.unit,
      price: 12000,
      threshold: current.threshold,
      version: current.version,
    },
  });
  assert.equal(changed.status, 200, JSON.stringify(changed.body));
  assert.equal(changed.body.price, 12000);
  assert.equal(changed.body.price_confirmed, true);
  await request('/api/stock/receipts', {
    body: {
      items: [
        { id: used.id, quantity: 2, location: 'shelf' },
        { id: unused.id, quantity: 2, location: 'shelf' },
      ],
    },
  });
  const sold = await request('/api/sales', { body: sale({ [used.id]: 1 }, { location: 'shelf' }) });
  assert.equal(sold.status, 201);
  const changedAll = await request(`/api/models/${used.model_id}/update`, {
    token: manager,
    body: { price: 14000 },
  });
  assert.equal(changedAll.status, 200);
  assert.equal(
    (await pool.query('SELECT price FROM sale_items WHERE sale_id=$1', [sold.body.uuid])).rows[0].price,
    12000,
  );
  assert.equal((await request(`/api/products/${unused.id}/delete`, { body: {} })).status, 200);
  assert.equal((await request(`/api/models/${used.model_id}/delete`, { body: {} })).status, 200);
  assert.ok((await pool.query('SELECT deleted_at FROM products WHERE id=$1', [used.id])).rows[0].deleted_at);
  assert.equal(
    (await pool.query('SELECT price FROM sale_items WHERE sale_id=$1', [sold.body.uuid])).rows[0].price,
    12000,
  );
  assert.equal(
    (
      await pool.query(
        "SELECT count(*)::int n FROM movements WHERE product_id=$1 AND type='ตัดออก (ลบสินค้า)'",
        [used.id],
      )
    ).rows[0].n,
    1,
  );
  assert.equal(
    (await request('/api/state')).body.products.some(p => p.model_id === used.model_id),
    false,
  );
});

test('owner shop account setup is atomic, preserves existing passwords and history, and replays without resetting anyone', async () => {
  const old = (
    await pool.query("SELECT id,password_hash FROM users WHERE username IN ('01','02') ORDER BY username")
  ).rows;
  await assert.rejects(setupShopUsers(pool, { '03': '729415', '04': 'bad', '05': '835720' }));
  assert.equal((await pool.query("SELECT id FROM users WHERE username IN ('03','04','05')")).rowCount, 0);
  const made = await setupShopUsers(pool, { '03': '729415', '04': '638152', '05': '835720' });
  assert.equal(made.filter(u => u.created).length, 3);
  assert.deepEqual(
    (
      await pool.query(
        "SELECT username,name,role FROM users WHERE username IN ('01','02','03','04','05') ORDER BY username",
      )
    ).rows,
    accounts,
  );
  assert.deepEqual(
    (await pool.query("SELECT id,password_hash FROM users WHERE username IN ('01','02') ORDER BY username"))
      .rows,
    old,
  );
  assert.equal((await request('/api/state', { token: manager })).status, 200);
  assert.equal(
    (await request('/api/auth/login', { token: null, body: { username: '03', password: '729415' } })).status,
    200,
  );
  const logCount = (await pool.query("SELECT id FROM audit_logs WHERE details->>'via'='owner setup'"))
    .rowCount;
  assert.equal((await setupShopUsers(pool)).filter(u => u.created).length, 0);
  assert.equal(
    (await pool.query("SELECT id FROM audit_logs WHERE details->>'via'='owner setup'")).rowCount,
    logCount,
  );
  const logs = JSON.stringify(
    (await pool.query("SELECT details FROM audit_logs WHERE details->>'via'='owner setup'")).rows,
  );
  for (const secret of ['729415', '638152', '835720', 'password_hash']) assert.ok(!logs.includes(secret));
});

// The preview tool's product table with `count` made-up lines: three sizes per model, spread over
// known suppliers, codes that cannot clash with other tests (SYN models), prices of 100–590 baht.
function syntheticProposal(count) {
  const head =
    'ผู้ขาย,รหัสผู้ขาย,แถวในไฟล์,ชื่อในไฟล์,รหัสรุ่น (เสนอ),ชื่อสินค้า,สี,รหัสสี,ไซซ์,รหัสสินค้า (เสนอ),ราคาขาย (ราคาในไฟล์),ทุนต่อชิ้น (ไม่มีในไฟล์),จำนวนในไฟล์ของแถวนี้,แถวนี้แตกเป็นกี่ไซซ์,ต้องตรวจ';
  const suppliers = [['V.K', 'VK'], ['ลีก้า', 'LG'], ['BCS', 'BC'], ['NPB', 'NP'], ['CSB', 'CS']];
  const sizes = ['S', 'M', 'L'];
  const lines = [];
  for (let i = 0; i < count; i++) {
    const n = Math.floor(i / sizes.length);
    const [sheet, code] = suppliers[n % suppliers.length];
    const model = `SYN${String(n).padStart(4, '0')}`;
    const size = sizes[i % sizes.length];
    lines.push(
      `${sheet},${code},${n + 2},${model},${model},เสื้อทดสอบ ${n},ขาว,WH,${size},${code}-${model}-WH-${size},${100 + (n % 50) * 10},,,,`,
    );
  }
  return '﻿' + [head, ...lines].join('\r\n') + '\r\n';
}

test(
  'five signed-in users load the shop catalog and refresh stock together, and cannot oversell the last three pieces',
  { timeout: 60000 },
  async t => {
    // A fresh API keeps this run independent of earlier sign-in throttling tests.
    const api = createApp(pool, randomBytes(48).toString('hex'), { sellFromBox: true, manualQr: true });
    const localServer = api.app.listen(0, '127.0.0.1');
    const localWss = api.attachWebSocket(localServer);
    await once(localServer, 'listening');
    const localBase = `http://127.0.0.1:${localServer.address().port}`;
    const call = async (route, { token, body } = {}) => {
      const r = await fetch(localBase + route, {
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
    const sockets = [];
    try {
      // A synthetic catalog the size of the shop's (3117 lines), in the preview tool's table format,
      // so the run needs no file from outside the repository. All imports and sales below use this
      // test-owned local database.
      const { items, problems } = readProposal(syntheticProposal(3117));
      assert.deepEqual(problems, []);
      assert.equal(items.length, 3117);
      const deletedStock = (
        await pool.query(
          'SELECT s.* FROM stock s JOIN products p ON p.id=s.product_id WHERE p.deleted_at IS NOT NULL ORDER BY s.product_id,s.location',
        )
      ).rows;
      await importProducts(pool, items, { apply: true, file: 'local five-user test' });
      assert.deepEqual(
        (
          await pool.query(
            'SELECT s.* FROM stock s JOIN products p ON p.id=s.product_id WHERE p.deleted_at IS NOT NULL ORDER BY s.product_id,s.location',
          )
        ).rows,
        deletedStock,
      );
      const passwords = [password, password, '729415', '638152', '835720'];
      const tokens = [];
      for (let i = 0; i < 5; i++) {
        const result = await call('/api/auth/login', {
          token: null,
          body: { username: String(i + 1).padStart(2, '0'), password: passwords[i] },
        });
        assert.equal(result.status, 200);
        tokens.push(result.body.csrf_token);
      }
      const timings = [];
      for (let round = 0; round < 20; round++) {
        await Promise.all(
          tokens.map(async token => {
            const start = performance.now();
            const state = await call('/api/state', { token });
            assert.equal(state.status, 200);
            assert.ok(state.body.products.length >= items.length);
            assert.ok(state.body.products.some(p => p.id === items[round].id));
            timings.push(performance.now() - start);
          }),
        );
      }
      const passing = timings.filter(ms => ms <= 2000).length;
      assert.ok(passing >= 95, `catalog responses within 2 seconds: ${passing}/100`);
      timings.sort((a, b) => a - b);
      t.diagnostic(
        `Local catalog with five simultaneous users: ${passing}/100 within 2s; p95 ${Math.ceil(timings[94])}ms`,
      );
      for (const token of tokens) {
        const socket = new WebSocket(localBase.replace('http:', 'ws:') + '/ws', {headers:{Cookie:cookieFor(token)}});
        sockets.push(socket);
        await once(socket, 'open', { signal: AbortSignal.timeout(5000) });
        const connected = once(socket, 'message', { signal: AbortSignal.timeout(5000) });
        socket.send(JSON.stringify({ csrf_token:token }));
        assert.equal(JSON.parse((await connected)[0]).type, 'connected');
      }
      const started = performance.now();
      const changed = sockets.map(socket => once(socket, 'message', { signal: AbortSignal.timeout(5000) }));
      assert.equal(
        (
          await call('/api/stock/transfers', {
            token: tokens[1],
            body: { location: 'box', items: [{ id: 'WW001', quantity: 1 }] },
          })
        ).status,
        200,
      );
      const events = await Promise.all(changed);
      assert.ok(events.every(event => JSON.parse(event[0]).type === 'stock.changed'));
      const refreshed = await Promise.all(tokens.map(token => call('/api/state', { token })));
      assert.ok(
        refreshed.every(r => r.status === 200 && r.body.products.find(p => p.id === 'WW001').shelf === 11),
      );
      const elapsed = performance.now() - started;
      assert.ok(elapsed <= 3000, `five stock refreshes: ${elapsed}ms`);
      t.diagnostic(`Local stock event and five refreshed states: ${Math.ceil(elapsed)}ms`);
      // One remaining shelf, five different users: only the three pieces can be sold.
      await pool.query("UPDATE stock SET quantity=3 WHERE product_id='WW001' AND location='shelf'");
      const price = (await pool.query("SELECT price FROM products WHERE id='WW001'")).rows[0].price;
      const sold = await Promise.all(
        tokens.map(token =>
          call('/api/sales', { token, body: sale({ WW001: 1 }, { location: 'shelf', received: price }) }),
        ),
      );
      assert.deepEqual(
        sold.map(r => r.status).sort(),
        [201, 201, 201, 409, 409],
        JSON.stringify(sold.map(r => r.body.error)),
      );
      assert.equal((await stock()).find(s => s.location === 'shelf').quantity, 0);
      assert.equal(
        Number(
          (await pool.query("SELECT sum(quantity) AS n FROM sale_items WHERE product_id='WW001'")).rows[0].n,
        ),
        3,
      );
    } finally {
      for (const socket of sockets) socket.terminate();
      for (const socket of localWss.clients) socket.terminate();
      await new Promise(resolve => localWss.close(resolve));
      await new Promise(resolve => localServer.close(resolve));
    }
  },
);

test('a bill prints on A4 for signed-in staff only, and the page prints itself', async () => {
  const sold = await request('/api/sales', { body: sale({ WW001: 2 }) });
  assert.equal(sold.status, 201);
  // The customer's QR link is gone (owner, 2026-12-18): the shop prints the bill instead.
  assert.equal(sold.body.receipt_token, undefined);
  const printed = (id, token = staff) =>
    plainFetch(`${base}/print/${id}`, token ? { headers: { Authorization: `Bearer ${token}` } } : {});
  const pdfPath = sold.body.uuid + '/pdf';
  const pdf = await printed(pdfPath);
  assert.equal(pdf.status, 200);
  assert.match(pdf.headers.get('content-type'), /^application\/pdf/);
  assert.equal(pdf.headers.get('content-disposition'), `inline; filename="${sold.body.id}.pdf"`);
  assert.match(pdf.headers.get('cache-control'), /no-store/);
  const bytes = Buffer.from(await pdf.arrayBuffer());
  assert.equal(bytes.subarray(0, 5).toString(), '%PDF-');
  assert.ok(bytes.subarray(-32).includes('%%EOF'));
  assert.equal((await printed(pdfPath, null)).status, 401);
  assert.equal((await printed(randomUUID() + '/pdf')).status, 404);
  const page = await printed(sold.body.uuid);
  assert.equal(page.status, 200);
  assert.match(page.headers.get('content-type'), /text\/html/);
  assert.equal(page.headers.get('cache-control'), 'no-store');
  const html = await page.text();
  assert.match(html, /ใบเสร็จรับเงิน/);
  // It prints on its own, on A4, with worded buttons to print again or close.
  assert.ok(html.includes('<script src="/print.js" defer></script>'));
  assert.match(html, /@page\{size:A4 portrait;margin:15mm\}/);
  assert.match(html, /<th>ลำดับ.*<th>รายละเอียดสินค้า.*<th>ไซซ์.*<th>จำนวน.*<th>ราคา<br>ต่อหน่วย.*<th>รวมเป็นเงิน/);
  assert.doesNotMatch(html, /<img|<svg|logo|class="mark"/i);
  assert.ok(html.indexOf(ISSUER.name) < html.indexOf('<table'));
  assert.doesNotMatch(html, /ลูกค้า|ผู้จ่ายเงิน|class="buyer"/);
  assert.match(html, /ชำระโดย:.*เงินสด/);
  assert.equal((await printed(sold.body.uuid + '/customer')).status, 404);
  for (const path of [sold.body.uuid, pdfPath]) {
    const result = await plainFetch(`${base}/print/${path}`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${staff}` },
      body: new URLSearchParams({ name: 'ทดสอบ', csrf: staff }),
    });
    assert.equal(result.status, 404);
  }
  assert.match(html, /THSarabunNew-Regular\.ttf/);
  assert.match(html, /ข้อมูลการชำระเงิน.*box checked.*ผู้รับเงิน/);
  assert.ok(html.includes('<div class="signature">ผู้รับเงิน</div>'));
  assert.doesNotMatch(html, /\b80mm|พิมพ์แบบแบ่งหน้า/);
  assert.ok(html.includes('>พิมพ์อีกครั้ง</button>') && html.includes('>ปิดหน้านี้</button>'));
  const script = await plainFetch(`${base}/print.js`);
  assert.equal(script.status, 200);
  assert.match(script.headers.get('content-type'), /javascript/);
  const js = await script.text();
  assert.match(js, /print\(\)/);
  assert.doesNotMatch(js, /afterprint/);
  assert.match(js, /await document.fonts.ready/);
  assert.doesNotMatch(js, /insertRule|80mm/);
  assert.match(html, new RegExp(sold.body.id));
  const money = v => (v / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  assert.ok(html.includes(`<strong>${money(sold.body.total)}</strong>`));
  assert.doesNotMatch(html, /ยกเลิกแล้ว/);
  // มาตรา 105 ทวิ: who issued it, with its tax number.
  assert.ok(html.includes(ISSUER.name) && html.includes('ต.ช้างม่อย<br>อ.เมือง จ.เชียงใหม่ 50300'));
  // Headed as a receipt until the shop has ภ.พ.06 approval for abbreviated tax invoices (มาตรา 86/6);
  // Only the Thai title and the amounts paid appear on the receipt.
  assert.equal(ISSUER.taxInvoice, false);
  assert.equal(RECEIPT_TITLE, 'ใบเสร็จรับเงิน');
  assert.ok(html.includes('<h1>ใบเสร็จรับเงิน</h1>'));
  assert.doesNotMatch(html, /ใบกำกับภาษี/);
  assert.doesNotMatch(html, /RECEIPT|ภาษีมูลค่าเพิ่ม|VAT included/);
  assert.match(html, /เก็บใบเสร็จเพื่อทำการแลกเปลี่ยนสินค้า/);
  assert.ok(html.includes(`<span>รวมมูลค่าสินค้า</span><span>${money(sold.body.total)}</span>`));
  assert.match(html, /เลขประจำตัวผู้เสียภาษี 0503556006443<br>โทร 083-152-1326/);
  // Who sold it, as on a till slip.
  const seller = (await pool.query('SELECT actor_name FROM sales WHERE id=$1', [sold.body.uuid])).rows[0].actor_name;
  assert.ok(html.includes(`<span>พนักงานขาย:</span><span>${seller}</span>`));
  // The owner asked for no amount in words (2026-12-18).
  assert.doesNotMatch(html, /บาทถ้วน/);
  // Without signing in, nothing of the bill; the old link /r/ opens nothing either.
  const outside = await printed(sold.body.uuid, null);
  assert.equal(outside.status, 401);
  const text = await outside.text();
  assert.match(text, /กรุณาเข้าสู่ระบบในแอปก่อน/);
  assert.ok(!text.includes(sold.body.id) && !text.includes('print.js'));
  assert.notEqual((await plainFetch(`${base}/r/${'0'.repeat(32)}`)).status, 200);
  // A bill that is not there, or a made-up id, shows nothing.
  for (const wrong of [randomUUID(), 'not-a-bill']) {
    const r = await printed(wrong);
    assert.equal(r.status, 404);
    assert.match(await r.text(), /ไม่พบใบเสร็จ/);
  }
  // A cancelled bill says so.
  await request(`/api/sales/${sold.body.uuid}/cancel`, {
    token: manager,
    body: {
      reason: 'wrong bill',
      returns: sold.body.lines.map(l => ({ id: l.id, location: l.location, qty: l.qty })),
      refund: null,
    },
  });
  assert.match(await (await printed(sold.body.uuid)).text(), /ยกเลิกแล้ว/);
});

test('bill numbers run without gaps: a bill that is rolled back gives its number to the next', async () => {
  const first = await request('/api/sales', { body: sale() });
  assert.equal(first.status, 201);
  const n = Number(first.body.number);
  const c = await pool.connect();
  try {
    await c.query('BEGIN');
    const actor = (await c.query("SELECT id,name FROM users WHERE username='02'")).rows[0];
    const p = (await c.query("SELECT * FROM products WHERE id='WW001'")).rows[0];
    const lost = await insertSale(c, {
      actor: actor.id,
      actorName: actor.name,
      location: 'shelf',
      method: 'เงินสด',
      lines: [{ ...p, qty: 1 }],
      received: p.price,
    });
    assert.equal(Number(lost.number), n + 1);
    await c.query('ROLLBACK');
  } finally {
    c.release();
  }
  const next = await request('/api/sales', { body: sale() });
  assert.equal(next.status, 201);
  assert.equal(Number(next.body.number), n + 1);
  // Two bills at once still get two numbers in a row.
  const both = await Promise.all([request('/api/sales', { body: sale() }), request('/api/sales', { body: sale() })]);
  assert.deepEqual(both.map(r => Number(r.body.number)).sort((a, b) => a - b), [n + 2, n + 3]);
});

test('the VAT inside a price is 7/107 of it, to the satang', () => {
  // The app counts it the same way (app/lib/receipt_tax.dart).
  assert.deepEqual([vatOf(62000), vatOf(10988900), vatOf(0)], [4056, 718900, 0]);
});

test('out-of-scope integration endpoints are unavailable', async () => {
  for (const route of ['/integrations/v1/line/health', '/integrations/v1/reports/daily',
    '/integrations/v1/stock', '/integrations/v1/reports/weekly',
    '/integrations/v1/reports/analysis', '/integrations/v1/purchasing/draft']) {
    assert.equal((await plainFetch(base + route)).status, 404, route);
  }
  const reply = await plainFetch(base + '/integrations/v1/line/ask', {
    method: 'POST', headers: {'Content-Type': 'application/json'}, body: '{}',
  });
  assert.equal(reply.status, 404);
});


test('NFR-17 HttpOnly cookies, CSRF, idle timeout, absolute expiry, logout and revoked accounts',async()=>{
  const raw=globalThis.fetch;
  const signIn=async()=>{
    const r=await raw(base+'/api/auth/login',{method:'POST',headers:{'Content-Type':'application/json','X-App-Version':MIN_APP},body:JSON.stringify({username:'02',password})});
    assert.equal(r.status,200);const b=await r.json();
    assert.equal(b.token,undefined);assert.match(r.headers.get('set-cookie'),/HttpOnly/);assert.match(r.headers.get('set-cookie'),/Secure/);assert.match(r.headers.get('set-cookie'),/SameSite=Strict/);
    return {cookie:r.headers.get('set-cookie').split(';')[0],csrf:b.csrf_token};
  };
  const invoke=(client,path='/api/auth/me',method='GET',extra={})=>raw(base+path,{method,headers:{'X-App-Version':MIN_APP,Cookie:client.cookie,'X-CSRF-Token':client.csrf,...extra},...(method==='POST'?{body:'{}'}:{})});
  let c=await signIn();
  assert.equal((await raw(base+'/api/state',{headers:{'X-App-Version':MIN_APP,Authorization:'Bearer '+c.csrf}})).status,401);
  assert.equal((await invoke(c,'/api/auth/activity','POST',{'X-CSRF-Token':''})).status,403);
  assert.equal((await invoke(c,'/api/auth/activity','POST',{Origin:'https://another.example'})).status,403);
  assert.equal((await invoke(c,'/api/auth/activity','POST')).status,200);
  const id=c.cookie.split('=')[1];
  await pool.query("UPDATE sessions SET last_seen_at=now()-interval '29 minutes' WHERE id=$1",[id]);
  assert.equal((await invoke(c,'/api/state')).status,200);
  assert.ok(Number((await pool.query('SELECT extract(epoch FROM now()-last_seen_at) AS idle FROM sessions WHERE id=$1',[id])).rows[0].idle)>28*60);
  await pool.query("UPDATE sessions SET last_seen_at=now()-interval '31 minutes' WHERE id=$1",[id]);
  assert.equal((await invoke(c)).status,401);
  c=await signIn();await pool.query("UPDATE sessions SET created_at=now()-interval '8 hours 1 second' WHERE id=$1",[c.cookie.split('=')[1]]);
  assert.equal((await invoke(c)).status,401);
  c=await signIn();assert.equal((await invoke(c,'/api/auth/logout','POST')).status,200);assert.equal((await invoke(c)).status,401);
});

test('SRS T02 F-08: the payment gateway and Omise routes are gone; transfers are checked by a person',async()=>{
  for(const [route,body] of [['/api/omise-transfers',{}],['/api/gateway/payments',{cart:{}}],['/api/gateway/simulator',{action:'pay'}],['/gateway/webhook',{}]])
    assert.equal((await request(route,{token:manager,body})).status,404,route);
  const report=(await request('/api/reports/sales?from=2026-10-27&to=2026-10-27',{token:manager})).body;
  assert.equal(report.omise_transfers,undefined);
  assert.deepEqual(report.transfers.pending,{count:0,amount:0});
});

test('NFR-21 evidence accepts PDF through 5 MB, rejects spoofed types and oversized files, and stays private',async()=>{
  const pdf=Buffer.alloc(4*1024*1024,32);pdf.write('%PDF-1.7');pdf.write('%%EOF',pdf.length-5);
  const upload=(bytes,type='application/pdf')=>fetch(base+'/api/evidence',{method:'POST',headers:{Authorization:'Bearer '+staff,'Content-Type':type},body:bytes});
  const accepted=await upload(pdf);assert.equal(accepted.status,201);const id=(await accepted.json()).id;
  const own=await fetch(base+'/api/evidence/'+id,{headers:{Authorization:'Bearer '+staff}});
  assert.equal(own.status,200);assert.match(own.headers.get('content-disposition'),/attachment.*[a-f0-9-]+.pdf/);
  assert.equal((await globalThis.fetch(base+'/api/evidence/'+id,{headers:{'X-App-Version':MIN_APP}})).status,401);
  assert.equal((await upload(Buffer.from('<script>spoof</script>'))).status,400);
  assert.equal((await upload(pdf,'image/png')).status,400);
  assert.equal((await upload(Buffer.alloc(5*1024*1024+1))).status,413);
});


test('NFR-18 separate IPs do not lock each other and parallel failures cannot bypass the five-attempt limit',async()=>{
  const api=createApp(pool,randomBytes(48).toString('hex'),{https:false});api.app.set('trust proxy',1);
  const http=api.app.listen(0,'127.0.0.1');await once(http,'listening');
  const login=(ip,pw)=>globalThis.fetch('http://127.0.0.1:'+http.address().port+'/api/auth/login',{method:'POST',headers:{'Content-Type':'application/json','X-App-Version':MIN_APP,'X-Forwarded-For':ip},body:JSON.stringify({username:'02',password:pw})});
  try{
    const replies=await Promise.all(Array.from({length:5},()=>login('203.0.113.10','wrong')));
    assert.equal(replies.filter(r=>r.status===401).length,4);assert.equal(replies.filter(r=>r.status===429).length,1);
    assert.equal((await login('203.0.113.10',password)).status,429);
    assert.equal((await login('203.0.113.11',password)).status,200);
    // A home's IPv6 block is one address: moving about inside it gives no new tries.
    for(let i=1;i<=5;i++)await login('2001:db8:aa:bb::'+i,'wrong');
    assert.equal((await login('2001:db8:aa:bb::99',password)).status,429);
    assert.equal((await login('2001:db8:cc:1::1',password)).status,200);
  } finally {await new Promise(resolve=>http.close(resolve));}
});

test('on Render the visitor is told apart by the address Cloudflare names; elsewhere that header is not believed',async()=>{
  const req=(ip,named)=>({ip,headers:named===undefined?{}:{'cf-connecting-ip':named}});
  assert.equal(visitorAddress(req('172.70.1.1','203.0.113.5'),true),'203.0.113.5');
  assert.equal(visitorAddress(req('172.70.1.1','not an address'),true),'172.70.1.1');
  assert.equal(visitorAddress(req('172.70.1.1'),true),'172.70.1.1');
  assert.equal(visitorAddress(req('127.0.0.1','203.0.113.5'),false),'127.0.0.1');
});

test("a new manager password has eight digits or more, also when staff become manager; a longer one signs in",async()=>{
  const b={username:'47',name:'ทดสอบสิทธิ์',role:'manager',active:true};
  const make=(body,id)=>request('/api/users'+(id?`/${id}/update`:''),{token:manager,body});
  assert.equal((await make({...b,password:'905172'})).status,400);
  assert.equal((await make({...b,password:'12345678'})).status,400);
  const staffOne=(await make({...b,role:'staff',password:'905172'})).body;
  assert.equal((await make({...b,version:staffOne.version},staffOne.id)).status,400);
  const up=await make({...b,version:staffOne.version,password:'9051726384'},staffOne.id);
  assert.equal(up.status,200,JSON.stringify(up.body));
  const signed=await request('/api/auth/login',{token:null,body:{username:'47',password:'9051726384'}});
  assert.deepEqual([signed.status,signed.body.user?.role],[200,'manager']);
  // Editing the name alone asks for no new password.
  assert.equal((await make({...b,name:'ทดสอบ',active:false,version:up.body.version},staffOne.id)).status,200);
});

test('one address may try to sign in only so often a minute, whatever names it tries; another address is not held up',async()=>{
  const api=createApp(pool,randomBytes(48).toString('hex'),{https:false});api.app.set('trust proxy',1);
  const http=api.app.listen(0,'127.0.0.1');await once(http,'listening');
  const login=(ip,name)=>globalThis.fetch('http://127.0.0.1:'+http.address().port+'/api/auth/login',{method:'POST',headers:{'Content-Type':'application/json','X-App-Version':MIN_APP,'X-Forwarded-For':ip},body:JSON.stringify({username:name,password:'wrong'})});
  try{
    const replies=[];
    for(let i=0;i<31;i++)replies.push((await login('203.0.113.20','nobody'+i)).status);
    assert.equal(replies.filter(s=>s===401).length,30);
    assert.equal(replies.at(-1),429);
    assert.equal((await login('203.0.113.21','02')).status,401);
  } finally {await new Promise(resolve=>http.close(resolve));}
});
