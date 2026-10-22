// The API itself: version gate, sign-in and account lock, sessions, the idempotent write helper,
// selling, goods receipts and transfers, and the error answers. The other route modules are mounted here.
// The same service hands out the web pages (the Flutter Web build), so the pages and the API share
// one address.
//
// Routes:
//   GET  /health
//   POST /api/auth/login
//   GET  /api/auth/me
//   POST /api/auth/logout
//   GET  /api/state
//   GET  /api/reports/day
//   POST /api/sales
//   POST /api/stock
//   POST /api/stock/receipts
//   POST /api/stock/transfers
//   GET  /api/requests/:key
//   POST /gateway/webhook      (handled in gateway.mjs)
import { cleanUsername, mountCatalog } from './catalog.mjs';
import { mountOperations } from './operations.mjs';
import { mountLabels } from './labels.mjs';
import { mountExchanges } from './exchanges.mjs';
import { mountPayments } from './payments.mjs';
import { mountSuppliers } from './suppliers.mjs';
import { mountClaims } from './claims.mjs';
import { mountGateway, createSimulator, QR_MINUTES } from './gateway.mjs';
import { mountWeekly, weekOf } from './weekly.mjs';
import express from 'express';
import fs from 'node:fs';
import path from 'node:path';
import helmet from 'helmet';
import { rateLimit } from 'express-rate-limit';
import jwt from 'jsonwebtoken';
import argon2 from 'argon2';
import { z } from 'zod';
import { createHash, randomUUID } from 'node:crypto';
import { WebSocketServer, WebSocket } from 'ws';

export class ApiError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}
// This API's version, and the oldest web pages it still serves. The pages say their version with
// each request. A browser can keep pages from before an update open or stored; those may lack a
// screen the shop now depends on, so they are told to load the pages again instead of being let in.
export const API_VERSION = '2.10.0';
export const MIN_APP = '2.10.0';
// The newest migration this build knows: /health shows it, so a deploy can be seen to be live
// before the database is migrated for it.
const SCHEMA = fs
  .readdirSync(new URL('./migrations/', import.meta.url))
  .filter(f => f.endsWith('.sql'))
  .sort()
  .at(-1)
  .replace(/\.sql$/, '');
// The customer's copy of a bill as a small page of its own (no app to load on the customer's
// phone); null says the link leads nowhere.
const escapeHtml = v =>
  String(v ?? '').replace(
    /[&<>"']/g,
    c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c],
  );
// Money as the shop writes it: ฿1,250.00.
const bahtText = satang =>
  `฿${(satang / 100).toLocaleString('th-TH', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
// The page's look: the app's colours and font (the service hands both out), a paper bill on a
// cream table. Nothing is loaded from elsewhere.
const RECEIPT_STYLE = `
@font-face{font-family:Sarabun;src:url(/assets/assets/fonts/Sarabun-Regular.ttf);font-weight:400}
@font-face{font-family:Sarabun;src:url(/assets/assets/fonts/Sarabun-SemiBold.ttf);font-weight:600}
@font-face{font-family:Sarabun;src:url(/assets/assets/fonts/Sarabun-Bold.ttf);font-weight:700}
*{box-sizing:border-box}
body{margin:0;background:#F5F0E6;color:#17222E;font:17px/1.55 Sarabun,system-ui,sans-serif;-webkit-text-size-adjust:100%}
main{max-width:440px;margin:0 auto;padding:20px 16px 32px}
.bill{background:#fff;border-radius:20px;overflow:hidden;box-shadow:0 2px 10px rgba(10,41,71,.12)}
.top{background:#0A2947;color:#F3E4C9;padding:20px 20px 18px;display:flex;align-items:center;gap:14px}
.top img{width:52px;height:52px;border-radius:12px;background:#0A2947}
.shop{font-size:22px;font-weight:700;line-height:1.2}
.town{font-size:14px;opacity:.85}
.body{padding:18px 20px 6px}
.head{display:flex;justify-content:space-between;align-items:center;gap:10px}
h1{font-size:21px;margin:0;font-weight:700}
.chip{font-size:14px;font-weight:600;padding:3px 12px;border-radius:999px;white-space:nowrap}
.paid{background:#E3EFE8;color:#21644E}.void{background:#FBE4E4;color:#9B1C1C}
.meta{display:grid;grid-template-columns:1fr 1fr;gap:10px 16px;margin:14px 0 6px;padding:12px 14px;background:#F5F0E6;border-radius:14px}
.meta div{font-size:13px;color:#525860}.meta b{display:block;font-size:16px;color:#17222E;font-weight:600}
.items{margin:8px 0 0;padding:0;list-style:none}
.items li{display:flex;justify-content:space-between;gap:12px;padding:12px 0;border-bottom:1px dashed #D3D4C0}
.items li:last-child{border-bottom:0}
.name{font-weight:600}.sub{font-size:14px;color:#525860}
.amt{font-weight:600;white-space:nowrap;text-align:right}
.sum{margin:4px -20px 0;padding:16px 20px;background:#E7E9DA;border-top:2px dashed #8C8E79}
.row{display:flex;justify-content:space-between;gap:12px;font-size:15px;color:#525860}
.grand{display:flex;justify-content:space-between;align-items:baseline;margin:2px 0 8px}
.grand span{font-weight:700;font-size:18px}.grand strong{font-size:30px;font-weight:700;color:#0A2947}
.note{text-align:center;font-size:14px;color:#525860;padding:16px 20px 20px}
.thanks{font-size:16px;color:#17222E;font-weight:600;display:block;margin-bottom:2px}
.lost{padding:28px 20px;text-align:center}
@media print{body{background:#fff}.bill{box-shadow:none}}`;
export function receiptPage(s) {
  const page = inner =>
    '<!doctype html><html lang="th"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">' +
    `<meta name="robots" content="noindex"><title>ใบเสร็จ F.T. พัฒนา</title><style>${RECEIPT_STYLE}</style></head>` +
    '<body><main><div class="bill"><div class="top"><img src="/logo.svg" alt=""><div><div class="shop">F.T. พัฒนา</div><div class="town">เชียงใหม่</div></div></div>' +
    `${inner}</div></main></body></html>`;
  if (!s)
    return page(
      '<div class="lost"><h1>ไม่พบใบเสร็จ</h1><p class="sub">ลิงก์นี้ไม่ถูกต้อง หรือไม่มีบิลนี้ในระบบ</p></div>',
    );
  const at = new Date(s.created_at);
  const part = o => at.toLocaleString('th-TH', { timeZone: 'Asia/Bangkok', ...o });
  const lines = s.lines ?? [];
  const pieces = lines.reduce((a, l) => a + l.qty, 0);
  const items = lines
    .map(l => {
      const variant = [
        l.color && l.color !== '-' && `สี${l.color}`,
        l.size && l.size !== '-' && `ไซซ์ ${l.size}`,
      ]
        .filter(Boolean)
        .join(' · ');
      return (
        `<li><div><div class="name">${escapeHtml(l.name)}</div>` +
        `<div class="sub">${escapeHtml([variant, `${l.qty} × ${bahtText(l.price)}`].filter(Boolean).join(' · '))}</div></div>` +
        `<div class="amt">${bahtText(l.net ?? l.price * l.qty)}</div></li>`
      );
    })
    .join('');
  const cancelled = s.status === 'cancelled';
  return page(
    '<div class="body"><div class="head"><h1>ใบเสร็จรับเงิน</h1>' +
      `<span class="chip ${cancelled ? 'void">ยกเลิกแล้ว' : 'paid">ชำระแล้ว'}</span></div>` +
      '<div class="meta">' +
      `<div>เลขที่บิล<b>${escapeHtml(s.number)}</b></div>` +
      `<div>วันที่<b>${escapeHtml(part({ day: 'numeric', month: 'short', year: 'numeric' }))}</b></div>` +
      `<div>ชำระโดย<b>${escapeHtml(s.method)}</b></div>` +
      `<div>เวลา<b>${escapeHtml(part({ hour: '2-digit', minute: '2-digit' }))} น.</b></div>` +
      `</div><ul class="items">${items}</ul>` +
      '<div class="sum">' +
      `<div class="row"><span>จำนวน</span><span>${pieces} ชิ้น</span></div>` +
      `<div class="grand"><span>รวมทั้งสิ้น</span><strong>${bahtText(s.total)}</strong></div>` +
      `<div class="row"><span>รับเงิน</span><span>${bahtText(s.received)}</span></div>` +
      (s.change ? `<div class="row"><span>เงินทอน</span><span>${bahtText(s.change)}</span></div>` : '') +
      '</div></div>' +
      '<div class="note"><span class="thanks">ขอบคุณที่อุดหนุน</span>ไม่ใช่ใบกำกับภาษี<br>เก็บใบเสร็จนี้ไว้ใช้ตอนขอเปลี่ยนไซซ์หรือสี</div>',
  );
}
export const OUTDATED = 'หน้าเว็บนี้เป็นรุ่นเก่า กรุณาปิดหน้านี้แล้วเปิดใหม่ จากนั้นเข้าสู่ระบบอีกครั้ง';
const olderThan = (a, b) => {
  const x = a.split('.').map(Number),
    y = b.split('.').map(Number);
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] < y[i];
  return false;
};
const quantity = z.number().int().min(1).max(9999);
const location = z.enum(['box', 'shelf']);
// locations overrides the bill's pick location for single lines (SE02 ERD-2).
const saleSchema = z
  .object({
    payment_record_id: z.uuid().optional(),
    cart: z.record(z.string().min(1).max(40), quantity),
    location,
    locations: z.record(z.string().min(1).max(40), location).optional(),
    method: z.enum(['เงินสด', 'พร้อมเพย์']),
    received: z.number().int().min(0).max(1000000000),
    confirmed: z.boolean().optional(),
    expectedPrices: z.record(z.string(), z.number().int().positive()).optional(),
  })
  .strict();
const stockSchema = z
  .object({ id: z.string().min(1).max(40), quantity, location, transfer: z.boolean() })
  .strict();
const productSQL = `SELECT p.*, (SELECT substr(i.sha256,1,16) FROM product_images i WHERE i.model_id=p.model_id) AS image, (SELECT k.name FROM product_models m JOIN product_categories k ON k.id=m.category_id WHERE m.id=p.model_id) AS category, (SELECT m.supplier_id FROM product_models m WHERE m.id=p.model_id) AS supplier_id, (SELECT v.name FROM product_models m JOIN suppliers v ON v.id=m.supplier_id WHERE m.id=p.model_id) AS supplier, coalesce((SELECT json_agg(code ORDER BY code) FROM barcode_refs WHERE product_id=p.id),'[]'::json) AS barcodes, b.quantity AS box, s.quantity AS shelf, (SELECT coalesce(sum(v.quantity),0)::integer FROM stock_reservations v WHERE v.product_id=p.id AND v.location='shelf' AND v.status='HELD') AS reserved FROM products p JOIN stock b ON b.product_id=p.id AND b.location='box' JOIN stock s ON s.product_id=p.id AND s.location='shelf' ORDER BY p.id`;
const saleSQL = `SELECT 'FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0') AS id,s.id AS uuid,s.number::text AS number,s.created_at AS date,s.recorded_at,s.actor_name AS actor,s.location,s.method,s.subtotal,s.discount,s.total,s.received,s.change,s.status,s.receipt_token,
 (SELECT json_agg(json_build_object('id',i.product_id,'name',i.name,'color',i.color,'size',i.size,'price',i.price,'qty',i.quantity,'net',i.net,'location',i.location,
   'left',(SELECT m.balance FROM movements m WHERE m.product_id=i.product_id AND m.location=i.location AND m.type LIKE 'ขาย%'
     AND m.reference='FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0') ORDER BY m.id LIMIT 1)) ORDER BY i.product_id) FROM sale_items i WHERE i.sale_id=s.id) AS lines,
 (SELECT json_build_object('reason',x.reason,'date',x.created_at) FROM sale_cancellations x WHERE x.sale_id=s.id) AS cancellation
 FROM sales s JOIN users u ON u.id=s.actor`;
// Call after locking the stock row, so a hold committed concurrently is always seen.
export async function assertFree(c, productId, location, exceptSource = null) {
  const r = (
    await c.query(
      'SELECT 1 FROM sku_holds WHERE product_id=$1 AND location=$2 AND released_at IS NULL AND ($3::uuid IS NULL OR source_id<>$3) LIMIT 1',
      [productId, location, exceptSource],
    )
  ).rows[0];
  if (r)
    throw new ApiError(409, `${productId} ที่${location === 'box' ? 'กล่อง' : 'เชลฟ์'}พักไว้ระหว่างตรวจนับ`);
}
// ---- The daily round (SE02 v.3 FR-27). The shop is open 10:00-17:00 and the system closes the
// round of a business day by itself at 17:00, Bangkok time. What is sold or recorded from 17:00
// on belongs to the next day's round. Nobody starts or closes a day by hand: the clock does.
const BKK = "AT TIME ZONE 'Asia/Bangkok'";
export const CLOSE_HOUR = 17;
const HOUR = 3600000;
/** The clock; tests move it. */
export const clock = { now: () => new Date() };
/** The business day that the moment [at] belongs to. Bangkok is UTC+7 the whole year. */
export const roundOf = (at = clock.now()) =>
  new Date(at.getTime() + (7 + 24 - CLOSE_HOUR) * HOUR).toISOString().slice(0, 10);
/** The moment the round of [day] is closed: 17:00 of that day in Bangkok. */
export const closesAt = day => new Date(`${day}T${String(CLOSE_HOUR).padStart(2, '0')}:00:00+07:00`);
// The same rule in SQL, for a row that names its own time (a paper bill written earlier).
const ROUND_SQL = at => `((${at} ${BKK}) + interval '${24 - CLOSE_HOUR} hours')::date`;
export async function currentDay() {
  const open = roundOf();
  return {
    // The round being traded in, and the calendar day in Bangkok (they differ after 17:00).
    open,
    today: new Date(clock.now().getTime() + 7 * HOUR).toISOString().slice(0, 10),
    closes_at: closesAt(open).toISOString(),
  };
}
// The day a transaction is booked to: the round of this moment.
export async function bookingDay() {
  return roundOf();
}
// Persist a sale with its lines, stock deduction, movements and exchange rights.
// A line is picked from its own location when it has one, else from the bill's.
export async function insertSale(
  c,
  {
    actor,
    actorName,
    location,
    method,
    lines,
    received,
    createdAt = null,
    movementType = 'ขาย',
    paymentId = null,
    paymentManager = false,
    businessDate = null,
  },
) {
  lines = lines.map(p => ({ ...p, location: p.location ?? location }));
  for (const p of lines) {
    const row = (
      await c.query('SELECT quantity FROM stock WHERE product_id=$1 AND location=$2 FOR UPDATE', [
        p.id,
        p.location,
      ])
    ).rows[0];
    if (!row || row.quantity < p.qty) throw new ApiError(409, `${p.id} มีสินค้าไม่พอ`);
    // Pieces kept aside for an approved exchange are not for sale (FR-17).
    const held = (
      await c.query(
        "SELECT coalesce(sum(quantity),0)::integer AS n FROM stock_reservations WHERE product_id=$1 AND location=$2 AND status='HELD'",
        [p.id, p.location],
      )
    ).rows[0].n;
    if (row.quantity - held < p.qty)
      throw new ApiError(409, `${p.id} มีสินค้าไม่พอ: กันไว้สำหรับการเปลี่ยนสินค้า ${held} ชิ้น`);
    await assertFree(c, p.id, p.location);
  }
  const gross = lines.map(p => p.price * p.qty),
    subtotal = gross.reduce((a, v) => a + v, 0);
  if (!Number.isSafeInteger(subtotal) || subtotal > 1000000000)
    throw new ApiError(400, 'ยอดขายสูงเกินที่ระบบรับได้');
  // The shop gives no discounts (out of scope): a bill's total is the sum of its lines.
  const total = subtotal,
    nets = gross;
  if (received < total) throw new ApiError(400, 'เงินที่รับน้อยกว่ายอดขาย');
  if (method === 'พร้อมเพย์' && received !== total) throw new ApiError(400, 'พร้อมเพย์ต้องรับเท่ายอดขายพอดี');
  if (paymentId) {
    if (received !== total)
      throw new ApiError(400, 'เมื่อใช้เงินรับเดิม ยอดรับต้องตรงยอดบิลและไม่รับเงินซ้ำ');
    const p = (
      await c.query(
        "SELECT p.*,u.role='manager' AS by_manager FROM payment_records p JOIN users u ON u.id=p.actor WHERE p.id=$1 FOR UPDATE OF p",
        [paymentId],
      )
    ).rows[0];
    // Money the gateway confirmed went to the shop's account, not through one cashier's hands, and
    // money the manager recorded is the shop's: anyone at the till may make its bill.
    if (!p || (!paymentManager && p.actor !== actor && p.source !== 'gateway' && !p.by_manager))
      throw new ApiError(404, 'ไม่พบเงินรับ');
    const available = Number(
      (
        await c.query(
          "SELECT coalesce(sum(amount),0) AS amount FROM payment_allocations WHERE payment_id=$1 AND account='unallocated'",
          [paymentId],
        )
      ).rows[0].amount,
    );
    if (p.method !== method || available < total)
      throw new ApiError(409, 'เงินรับคงเหลือหรือช่องทางชำระไม่ตรงกับบิล');
  }
  const id = randomUUID();
  const saved = (
    await c.query(
      'INSERT INTO sales(id,actor,location,method,subtotal,discount,total,received,change,actor_name,created_at,payment_record_id,business_date) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,coalesce($11::timestamptz,now()),$12,coalesce($13::date,' +
        ROUND_SQL('coalesce($11::timestamptz,now())') +
        ')) RETURNING number',
      [
        id,
        actor,
        location,
        method,
        subtotal,
        0,
        total,
        received,
        received - total,
        actorName,
        createdAt,
        paymentId,
        businessDate,
      ],
    )
  ).rows[0];
  const reference = `FT-${String(saved.number).padStart(5, '0')}`;
  for (const [i, p] of lines.entries()) {
    await c.query(
      // unit_cost: the latest purchase price at this moment (FR-32). A later receipt at another
      // price does not change it; empty while no purchase price is known for the item.
      'INSERT INTO sale_items(sale_id,product_id,name,color,size,price,quantity,net,location,unit_cost) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)',
      [id, p.id, p.name, p.color, p.size, p.price, p.qty, nets[i], p.location, p.unit_cost ?? null],
    );
    await c.query('UPDATE stock SET quantity=quantity-$3 WHERE product_id=$1 AND location=$2', [
      p.id,
      p.location,
      p.qty,
    ]);
    await c.query(
      'INSERT INTO movements(product_id,type,quantity,location,actor,reference) VALUES($1,$2,$3,$4,$5,$6)',
      [p.id, movementType, p.qty, p.location, actor, reference],
    );
  }
  return (await c.query(saleSQL + ' WHERE s.id=$1', [id])).rows[0];
}

// The shop sells from the shelf only: goods in the box are moved to the shelf first, so that
// the shelf count is what the customer can be handed. `sellFromBox` restores the older, wider
// behaviour and exists for the tests of the stock engine; production never sets it.
export const SHELF_ONLY = 'ขายได้จากเชลฟ์เท่านั้น ถ้าของอยู่ในกล่อง ให้ย้ายมาเชลฟ์ก่อนขาย';
// A QR payment is confirmed by the payment gateway, never by the cashier's own word (SE02 v.3
// FR-12). `manualQr` restores the older tick and exists for the tests of the payment ledger;
// production never sets it.
export const QR_ONLY = 'รับชำระผ่าน QR ต้องสร้างรายการชำระ แล้วรอผลยืนยันจาก Payment Gateway';
// `webDir` is the folder of the built web pages (flutter build web); without it only the API is served.
// `gateway` is the payment gateway to talk to; without one the simulator stands in for it.
export function createApp(
  pool,
  secret,
  { sellFromBox = false, webDir = null, https = true, manualQr = false, gateway = null } = {},
) {
  if (!secret || secret.length < 32) throw Error('JWT_SECRET must contain at least 32 characters');
  const app = express();
  const sockets = new Set();
  const proxyHops = Number(process.env.TRUST_PROXY_HOPS ?? '0');
  if (!Number.isInteger(proxyHops) || proxyHops < 0 || proxyHops > 3) throw Error('Invalid TRUST_PROXY_HOPS');
  app.set('trust proxy', proxyHops);
  // What the pages may load: only what this service hands out. Flutter Web draws with a WebAssembly
  // module, reads its files with fetch, and makes images and workers from memory (blob:).
  app.use(
    helmet({
      contentSecurityPolicy: {
        useDefaults: false,
        directives: {
          defaultSrc: ["'self'"],
          baseUri: ["'self'"],
          scriptSrc: ["'self'", "'wasm-unsafe-eval'"],
          styleSrc: ["'self'", "'unsafe-inline'"],
          imgSrc: ["'self'", 'data:', 'blob:'],
          fontSrc: ["'self'", 'data:'],
          connectSrc: ["'self'", 'blob:'],
          workerSrc: ["'self'", 'blob:'],
          mediaSrc: ["'self'", 'blob:'],
          objectSrc: ["'none'"],
          frameAncestors: ["'none'"],
          formAction: ["'self'"],
          // Only where the service is reached by https; on this computer it is plain http.
          ...(https ? { upgradeInsecureRequests: [] } : {}),
        },
      },
    }),
  );
  // The gateway's notification is checked against its raw bytes, so it is read before any JSON
  // parsing. Nobody signs in to send it: it is believed only if its signature is right.
  const gw =
    gateway ?? createSimulator(pool, { now: () => clock.now(), secret: process.env.GATEWAY_WEBHOOK_SECRET });
  const hook = {};
  const broadcast = () => {
    for (const socket of sockets)
      if (socket.readyState === WebSocket.OPEN && socket.user)
        socket.send(JSON.stringify({ type: 'stock.changed' }));
  };
  app.post(
    '/gateway/webhook',
    rateLimit({ windowMs: 60000, limit: 300, standardHeaders: true, legacyHeaders: false }),
    express.raw({ type: () => true, limit: '64kb' }),
    async (req, res) => {
      const answer = await hook.receive(req.body, req.headers['x-gateway-signature'], req.headers);
      res.status(answer.status).json(answer.body);
    },
  );
  app.use(express.json({ limit: '128kb' }));
  app.get('/health', async (req, res) => {
    await pool.query('SELECT 1');
    res.json({ status: 'ok', database: 'PostgreSQL', api: API_VERSION, min_app: MIN_APP, schema: SCHEMA });
  });
  // The customer's copy of a bill (owner, 2026-10-22): the QR code on the bill's screen opens this
  // on the customer's phone. Anyone with the link sees that one bill, and nothing else of the shop.
  app.get('/r/:token', async (req, res) => {
    const token = String(req.params.token);
    const page = (status, body) =>
      res
        .status(status)
        .set({ 'Cache-Control': 'no-store', 'X-Robots-Tag': 'noindex' })
        .type('html')
        .send(receiptPage(body));
    if (!/^[0-9a-f]{32}$/.test(token)) return page(404, null);
    const s = (
      await pool.query(
        `SELECT 'FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0') AS number,s.created_at,s.method,s.total,s.received,s.change,s.status,
          (SELECT json_agg(json_build_object('name',i.name,'color',i.color,'size',i.size,'price',i.price,'qty',i.quantity,'net',i.net) ORDER BY i.product_id) FROM sale_items i WHERE i.sale_id=s.id) AS lines
          FROM sales s WHERE s.receipt_token=$1`,
        [token],
      )
    ).rows[0];
    page(s ? 200 : 404, s ?? null);
  });
  // Before anything else under /api, signing in included.
  app.use('/api', (req, res, next) => {
    const version = req.headers['x-app-version'];
    if (
      typeof version !== 'string' ||
      !/^\d{1,4}\.\d{1,4}\.\d{1,4}$/.test(version) ||
      olderThan(version, MIN_APP)
    )
      throw new ApiError(426, OUTDATED);
    next();
  });
  const loginLimit = rateLimit({
    windowMs: 60000,
    limit: 15,
    standardHeaders: true,
    legacyHeaders: false,
    message: { error: 'ลองเข้าสู่ระบบใหม่ในอีกหนึ่งนาที' },
  });
  // Five wrong passwords in a row lock the account for five minutes: a 6-digit password cannot be
  // guessed through this door. A locked account is refused before its password is looked at.
  const lockedText = minutes =>
    `กดรหัสผ่านผิดหลายครั้ง บัญชีนี้พักชั่วคราว ลองใหม่ในอีก ${Math.max(1, minutes)} นาที`;
  const wrongSecret = async id =>
    (
      await pool.query(
        `UPDATE users SET failed_logins=CASE WHEN failed_logins>=4 THEN 0 ELSE failed_logins+1 END,
    locked_until=CASE WHEN failed_logins>=4 THEN now()+interval '5 minutes' ELSE locked_until END WHERE id=$1
    RETURNING failed_logins,coalesce(locked_until>now(),false) AS locked`,
        [id],
      )
    ).rows[0];
  const lockSQL =
    'coalesce(locked_until>now(),false) AS locked,ceil(extract(epoch FROM locked_until-now())/60)::integer AS wait';
  app.post('/api/auth/login', loginLimit, async (req, res) => {
    const body = z
      .object({ username: z.string().min(1).max(80), password: z.string().min(1).max(128) })
      .parse(req.body);
    const { rows } = await pool.query(`SELECT *,${lockSQL} FROM users WHERE username=$1 AND active=true`, [
      cleanUsername(body.username),
    ]);
    const user = rows[0];
    if (user?.locked) throw new ApiError(429, lockedText(user.wait));
    if (!user || !(await argon2.verify(user.password_hash, body.password))) {
      const after = user && (await wrongSecret(user.id));
      if (after?.locked) throw new ApiError(429, lockedText(5));
      throw new ApiError(
        401,
        'รหัสพนักงานหรือรหัสผ่านไม่ถูกต้อง' +
          (after?.failed_logins >= 3 ? ` กดผิดอีก ${5 - after.failed_logins} ครั้งบัญชีจะพัก 5 นาที` : ''),
      );
    }
    if (user.failed_logins || user.locked_until)
      await pool.query('UPDATE users SET failed_logins=0,locked_until=NULL WHERE id=$1', [user.id]);
    // One sign-in lasts the whole working day, from opening the shop to closing it.
    const id = randomUUID();
    await pool.query("INSERT INTO sessions(id,user_id,expires_at) VALUES($1,$2,now()+interval '16 hours')", [
      id,
      user.id,
    ]);
    const token = jwt.sign({ sub: user.id, jti: id }, secret, {
      expiresIn: '16h',
      issuer: 'ft-rms',
      audience: 'ft-rms-web',
      algorithm: 'HS256',
    });
    res.json({ token, user: { id: user.id, name: user.name, role: user.role } });
  });
  async function authenticate(token) {
    let payload;
    try {
      payload = jwt.verify(token, secret, {
        issuer: 'ft-rms',
        audience: 'ft-rms-web',
        algorithms: ['HS256'],
      });
    } catch {
      throw new ApiError(401, 'กรุณาเข้าสู่ระบบใหม่');
    }
    const { rows } = await pool.query(
      'SELECT u.id,u.name,u.role FROM users u JOIN sessions s ON s.user_id=u.id WHERE s.id=$1 AND u.id=$2 AND s.expires_at>now() AND u.active=true',
      [payload.jti, payload.sub],
    );
    if (!rows[0]) throw new ApiError(401, 'เข้าสู่ระบบไว้นานเกินไป กรุณาเข้าสู่ระบบใหม่');
    return { ...rows[0], session: payload.jti };
  }
  app.use('/api', async (req, res, next) => {
    req.user = await authenticate((req.headers.authorization ?? '').replace(/^Bearer /, ''));
    next();
  });
  app.get('/api/auth/me', (req, res) => res.json({ user: req.user }));
  app.post('/api/auth/logout', async (req, res) => {
    await pool.query('DELETE FROM sessions WHERE id=$1', [req.user.session]);
    for (const client of sockets) if (client.user?.session === req.user.session) client.close(1008, 'Logout');
    res.json({ ok: true });
  });
  const manager = (req, res, next) => {
    req.requiresManager = true;
    if (req.user.role !== 'manager') throw new ApiError(403, 'รายการนี้ทำได้เฉพาะผู้จัดการ');
    next();
  };
  app.get('/api/state', async (req, res) => {
    // Exchanges past their last day are closed first, so the shelf figures below are free of them.
    await context.exchange.expire?.();
    const c = await pool.connect();
    try {
      await c.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
      const products = (await c.query(productSQL)).rows;
      // Only categories that still have a product to show.
      const categories = [...new Set(products.map(p => p.category).filter(Boolean))].sort((a, b) =>
        a.localeCompare(b, 'th'),
      );
      const sales = (await c.query(saleSQL + ' ORDER BY s.number DESC LIMIT 100')).rows.reverse();
      const movements =
        req.user.role === 'manager'
          ? (
              await c.query(
                `SELECT m.type,m.product_id AS sku,m.quantity AS qty,m.location,m.reference,m.created_at AS date,u.name AS actor FROM movements m JOIN users u ON u.id=m.actor ORDER BY m.id DESC LIMIT 200`,
              )
            ).rows.reverse()
          : [];
      const holds = (
        await c.query(
          'SELECT product_id,location,source FROM sku_holds WHERE released_at IS NULL ORDER BY id',
        )
      ).rows;
      const approvals =
        req.user.role === 'manager'
          ? (
              await c.query(
                `SELECT (SELECT count(*) FROM exchanges WHERE status='pending')::integer AS exchanges,(SELECT count(*) FROM stock_counts WHERE status='submitted')::integer AS counts,(SELECT count(*) FROM supplier_claims WHERE status='REQUESTED')::integer AS claims`,
              )
            ).rows[0]
          : null;
      const day = await currentDay();
      // Exchanges that are not finished: waiting for the manager, or approved and waiting for the
      // cashier to choose the new goods and settle the difference.
      const exchanges = (
        await c.query(
          "SELECT count(*) FILTER (WHERE status='pending')::integer AS pending,count(*) FILTER (WHERE status='approved')::integer AS approved FROM exchanges WHERE status IN ('pending','approved')",
        )
      ).rows[0];
      // QR payments somebody still has to look at: a result not known, or money with no bill yet.
      const follow = (
        await c.query(
          `SELECT count(*)::integer AS n FROM gateway_payments g WHERE g.status='UNKNOWN' OR (g.status='PENDING' AND g.expires_at<=$1)
          OR (g.status='SUCCEEDED' AND coalesce((SELECT sum(a.amount) FROM payment_allocations a WHERE a.payment_id=g.payment_record_id AND a.account='unallocated'),0)>0)`,
          [clock.now()],
        )
      ).rows[0].n;
      // Weeks whose money waits to be handed over, and handovers the manager has not confirmed.
      const week = (
        await c.query(
          `SELECT (SELECT count(*) FROM weekly_summaries WHERE cancelled_at IS NULL AND confirmed_at IS NULL)::integer AS to_confirm,
          (SELECT count(*) FROM (SELECT DISTINCT (d-extract(dow FROM d)::integer) AS start FROM (
              SELECT coalesce(business_date,(created_at ${BKK})::date) AS d FROM sales WHERE status='active') x
            WHERE d>=$1::date-77 AND d<$1::date) y
            WHERE NOT EXISTS(SELECT 1 FROM weekly_summaries w WHERE w.week_start=y.start AND w.cancelled_at IS NULL))::integer AS waiting`,
          [weekOf(day.open)],
        )
      ).rows[0];
      await c.query('COMMIT');
      res.json({
        products,
        categories,
        sales,
        movements,
        holds,
        approvals,
        exchanges,
        day,
        week,
        gateway: {
          provider: gw.provider,
          simulated: gw.simulated === true,
          ...(gw.testMode ? { test_mode: true } : {}),
          qr_minutes: QR_MINUTES,
          follow,
        },
        serverTime: new Date().toISOString(),
      });
    } catch (e) {
      await c.query('ROLLBACK');
      throw e;
    } finally {
      c.release();
    }
  });
  app.get('/api/reports/day', manager, async (req, res) => {
    const day = await currentDay();
    const { rows } = await pool.query(
      `SELECT method, count(*)::integer AS bills, coalesce(sum(total),0)::bigint::text AS total FROM sales
      WHERE status='active' AND coalesce(business_date,(created_at ${BKK})::date)=$1 GROUP BY method ORDER BY method`,
      [day.open],
    );
    res.json({ rows, date: day.open });
  });
  // Serialize each idempotency key, then bind it to the actor, endpoint and payload.
  async function mutate(req, action) {
    const key = z.uuid().parse(req.headers['idempotency-key']);
    const fingerprint = createHash('sha256')
      .update(JSON.stringify([req.user.id, req.path, req.fingerprintBody ?? req.body]))
      .digest('hex');
    const c = await pool.connect();
    let response,
      replay = false;
    try {
      await c.query('BEGIN');
      await c.query("SET LOCAL lock_timeout='5s'");
      await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1,0))', [key]);
      const access = (
        await c.query(
          'SELECT u.role FROM users u JOIN sessions s ON s.user_id=u.id WHERE u.id=$1 AND u.active AND s.id=$2 AND s.expires_at>now()',
          [req.user.id, req.user.session],
        )
      ).rows[0];
      if (!access) throw new ApiError(401, 'กรุณาเข้าสู่ระบบใหม่');
      if (req.requiresManager && access.role !== 'manager')
        throw new ApiError(403, 'บัญชีนี้ไม่ได้เป็นผู้จัดการแล้ว');
      const old = (await c.query('SELECT * FROM requests WHERE key=$1', [key])).rows[0];
      if (old) {
        if (old.user_id !== req.user.id || old.fingerprint !== fingerprint)
          throw new ApiError(409, 'รายการนี้ซ้ำกับรายการอื่น กรุณาทำรายการใหม่');
        response = old.response;
        replay = true;
      } else {
        response = await action(c);
        await c.query('INSERT INTO requests(key,user_id,fingerprint,response) VALUES($1,$2,$3,$4)', [
          key,
          req.user.id,
          fingerprint,
          JSON.stringify(response),
        ]);
      }
      await c.query('COMMIT');
    } catch (e) {
      await c.query('ROLLBACK');
      throw e;
    } finally {
      c.release();
    }
    if (!replay) broadcast();
    return response;
  }
  app.post('/api/sales', async (req, res) => {
    const body = saleSchema.parse(req.body);
    const entries = Object.entries(body.cart).sort(([a], [b]) => a.localeCompare(b));
    if (!entries.length || entries.length > 100) throw new ApiError(400, 'เลือกสินค้า 1–100 รายการ');
    // By QR the bill is made from money the gateway has confirmed (gateway.mjs makes it the
    // moment the money is confirmed; a bill made later names that money).
    if (body.method === 'พร้อมเพย์' && !body.payment_record_id) {
      if (!manualQr) throw new ApiError(400, QR_ONLY);
      if (!body.confirmed) throw new ApiError(400, 'ติ๊กยืนยันว่าเงินเข้าบัญชีร้านครบก่อน');
    }
    if (Object.keys(body.locations ?? {}).some(id => !(id in body.cart)))
      throw new ApiError(400, 'ตำแหน่งหยิบอ้างถึงสินค้าที่ไม่อยู่ในบิล');
    if (!sellFromBox && [body.location, ...Object.values(body.locations ?? {})].some(l => l !== 'shelf'))
      throw new ApiError(400, SHELF_ONLY);
    const receipt = await mutate(req, async c => {
      const businessDate = await bookingDay(c);
      const lines = [];
      for (const [id, qty] of entries) {
        const p = (await c.query('SELECT * FROM products WHERE id=$1 AND deleted_at IS NULL FOR SHARE', [id]))
          .rows[0];
        if (!p) throw new ApiError(404, 'ไม่พบสินค้า');
        if (p.price == null || !p.price_confirmed) throw new ApiError(409, 'สินค้านี้รอผู้จัดการยืนยันราคา');
        if (body.expectedPrices && body.expectedPrices[id] !== p.price)
          throw new ApiError(409, 'ราคาสินค้าเปลี่ยน กรุณาตรวจยอดใหม่อีกครั้ง');
        lines.push({ ...p, qty, location: body.locations?.[id] ?? body.location });
      }
      return insertSale(c, {
        actor: req.user.id,
        actorName: req.user.name,
        location: body.location,
        method: body.method,
        lines,
        received: body.received,
        paymentId: body.payment_record_id ?? null,
        paymentManager: req.user.role === 'manager',
        businessDate,
      });
    });
    res.status(201).json(receipt);
  });
  // SE02 ERD-6: every receipt and transfer is a numbered document with its lines; the
  // document number is the movement reference. Lock and validate the whole document
  // before changing any SKU, so one bad line rejects all of it.
  const docNo = (prefix, n) => `${prefix}-${String(n).padStart(5, '0')}`;
  const move = (c, req, id, type, qty, at, reference) =>
    c.query(
      'INSERT INTO movements(product_id,type,quantity,location,actor,reference) VALUES($1,$2,$3,$4,$5,$6)',
      [id, type, qty, at, req.user.id, reference],
    );
  // Filled by the cash module once it is mounted: receipts paid from the drawer write a drawer entry.
  const drawer = {};
  // Goods received from a supplier at a purchase price (FR-08). The price becomes the item's
  // latest cost. Paying the supplier is not part of this: the manager records it apart (FR-09).
  async function receiveStock(c, req, lines, supplierId, invoiceNo = '') {
    const items = [...lines].sort((a, b) => a.id.localeCompare(b.id) || a.location.localeCompare(b.location));
    const supplier = (
      await c.query('SELECT code,name,active FROM suppliers WHERE id=$1 FOR SHARE', [supplierId])
    ).rows[0];
    if (!supplier) throw new ApiError(404, 'ไม่พบผู้ขาย');
    if (!supplier.active) throw new ApiError(409, `ผู้ขาย ${supplier.name} ปิดใช้งานอยู่ รับสินค้าไม่ได้`);
    // One item is one price in a receipt, whatever place its pieces go to.
    const price = new Map();
    for (const i of items) {
      if (price.has(i.id) && price.get(i.id) !== i.unit_cost)
        throw new ApiError(400, `${i.id} มีราคาซื้อสองราคาในใบเดียว ใส่ราคาเดียวกันทั้งสองที่`);
      price.set(i.id, i.unit_cost);
    }
    const totalCost = items.reduce((a, i) => a + i.unit_cost * i.quantity, 0);
    if (!Number.isSafeInteger(totalCost) || totalCost > 1000000000)
      throw new ApiError(400, 'ยอดรวมของใบรับสูงเกินที่ระบบรับได้');
    for (const i of items) {
      if (
        !(
          await c.query('SELECT 1 FROM stock WHERE product_id=$1 AND location=$2 FOR UPDATE', [
            i.id,
            i.location,
          ])
        ).rowCount
      )
        throw new ApiError(404, `ไม่พบสินค้า ${i.id}`);
      await assertFree(c, i.id, i.location);
    }
    const id = randomUUID();
    // Goods that arrive after 17:00 are booked to the next day's round, like everything else.
    const booked = await bookingDay();
    const number = docNo(
      'GR',
      (
        await c.query(
          'INSERT INTO goods_receipts(id,received_by,supplier_id,supplier_invoice_no,total_cost,request_key,business_date) VALUES($1,$2,$3,$4,$5,$6,$7) RETURNING number',
          [id, req.user.id, supplierId, invoiceNo, totalCost, req.headers['idempotency-key'], booked],
        )
      ).rows[0].number,
    );
    for (const i of items) {
      await c.query(
        'INSERT INTO goods_receipt_items(receipt_id,product_id,location,quantity,unit_cost) VALUES($1,$2,$3,$4,$5)',
        [id, i.id, i.location, i.quantity, i.unit_cost],
      );
      await c.query('UPDATE stock SET quantity=quantity+$3 WHERE product_id=$1 AND location=$2', [
        i.id,
        i.location,
        i.quantity,
      ]);
      await move(c, req, i.id, 'รับเข้า', i.quantity, i.location, number);
    }
    // Goods given free do not change what the item costs: the last price paid stays.
    for (const [product, cost] of price)
      if (cost > 0) await c.query('UPDATE products SET unit_cost=$2 WHERE id=$1', [product, cost]);
    await c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      req.user.id,
      'receipt.recorded',
      number,
      JSON.stringify({
        supplier: supplier.code,
        invoice: invoiceNo,
        total_cost: totalCost,
        pieces: items.reduce((n, i) => n + i.quantity, 0),
      }),
    ]);
    return {
      ok: true,
      id,
      number,
      items,
      supplier: { code: supplier.code, name: supplier.name },
      total_cost: totalCost,
      status: 'UNPAID',
    };
  }
  async function transferStock(c, req, lines, from) {
    const items = [...lines].sort((a, b) => a.id.localeCompare(b.id)),
      to = from === 'box' ? 'shelf' : 'box';
    for (const i of items) {
      const rows = (
        await c.query('SELECT * FROM stock WHERE product_id=$1 ORDER BY location FOR UPDATE', [i.id])
      ).rows;
      if (rows.length !== 2) throw new ApiError(404, `ไม่พบสินค้า ${i.id}`);
      for (const r of rows) await assertFree(c, i.id, r.location);
      if (rows.find(r => r.location === from).quantity < i.quantity)
        throw new ApiError(409, `${i.id} สินค้าในตำแหน่งต้นทางไม่พอ`);
    }
    const id = randomUUID();
    const number = docNo(
      'TR',
      (
        await c.query(
          'INSERT INTO stock_transfers(id,created_by,request_key) VALUES($1,$2,$3) RETURNING number',
          [id, req.user.id, req.headers['idempotency-key']],
        )
      ).rows[0].number,
    );
    for (const i of items) {
      await c.query(
        'INSERT INTO stock_transfer_items(transfer_id,product_id,from_location,to_location,quantity) VALUES($1,$2,$3,$4,$5)',
        [id, i.id, from, to, i.quantity],
      );
      await c.query(
        'UPDATE stock SET quantity=quantity+CASE WHEN location=$2 THEN -($3::integer) ELSE $3::integer END WHERE product_id=$1',
        [i.id, from, i.quantity],
      );
      // Both places get a ledger entry with what they hold afterwards, so each one's history is complete.
      await move(c, req, i.id, 'ย้ายออก', i.quantity, from, number);
      await move(c, req, i.id, 'ย้ายเข้า', i.quantity, to, number);
    }
    return { ok: true, number, items, location: from };
  }
  const sku = z.string().regex(/^[A-Za-z0-9_-]{1,40}$/);
  // Moving one SKU between its two places. Goods coming in are a receipt (below): they name a
  // supplier and a purchase price.
  app.post('/api/stock', async (req, res) => {
    const b = stockSchema.parse(req.body);
    if (!b.transfer) throw new ApiError(400, 'รับสินค้าเข้าต้องบันทึกเป็นใบรับสินค้า ระบุผู้ขายและราคาซื้อ');
    res.json(
      await mutate(req, async c => {
        const r = await transferStock(c, req, [{ id: b.id, quantity: b.quantity }], b.location);
        return { ok: true, number: r.number };
      }),
    );
  });
  app.post('/api/stock/receipts', async (req, res) => {
    const b = z
      .object({
        supplier_id: z.uuid(),
        // The number on the supplier's own bill, when there is one.
        supplier_invoice_no: z.string().trim().max(80).default(''),
        items: z
          .array(
            z
              .object({
                id: sku,
                location,
                quantity,
                // What one piece was bought for, in satang. 0 only for goods given free, and
                // then said so: a forgotten price would make the profit look higher than it is.
                unit_cost: z.number().int().min(0).max(100000000),
                free: z.boolean().optional(),
              })
              .strict(),
          )
          .min(1)
          .max(100),
      })
      .strict()
      .parse(req.body);
    if (new Set(b.items.map(i => `${i.id}:${i.location}`)).size !== b.items.length)
      throw new ApiError(400, 'สินค้าและตำแหน่งซ้ำในใบรับสินค้า');
    for (const i of b.items) {
      if (i.unit_cost === 0 && i.free !== true)
        throw new ApiError(400, `${i.id} ราคาซื้อเป็น 0 ใส่ราคาซื้อ หรือยืนยันว่าเป็นของแถม`);
      if (i.unit_cost > 0 && i.free) throw new ApiError(400, `${i.id} ของแถมต้องมีราคาซื้อเป็น 0`);
    }
    res
      .status(201)
      .json(await mutate(req, c => receiveStock(c, req, b.items, b.supplier_id, b.supplier_invoice_no)));
  });
  // What the last receipt from a supplier held: the next one can start from its products and
  // purchase prices. The quantities are given only as a reminder; what arrives is counted anew.
  app.get('/api/stock/receipts/last', async (req, res) => {
    const supplier = z.uuid().parse(req.query.supplier);
    const g = (
      await pool.query(
        "SELECT id,'GR-'||lpad(number::text,5,'0') AS number,received_at FROM goods_receipts WHERE supplier_id=$1 AND cancelled_at IS NULL ORDER BY number DESC LIMIT 1",
        [supplier],
      )
    ).rows[0];
    if (!g) return res.json({ receipt: null, items: [] });
    const items = (
      await pool.query(
        'SELECT i.product_id AS id,i.location,i.quantity,i.unit_cost FROM goods_receipt_items i JOIN products p ON p.id=i.product_id WHERE i.receipt_id=$1 AND p.deleted_at IS NULL ORDER BY i.product_id,i.location',
        [g.id],
      )
    ).rows;
    res.json({ receipt: g, items });
  });
  mountCatalog({ app, pool, manager, mutate, ApiError, productSQL, saleSQL, sockets });
  app.post('/api/stock/transfers', async (req, res) => {
    const b = z
      .object({
        location,
        items: z
          .array(z.object({ id: sku, quantity }).strict())
          .min(1)
          .max(100),
      })
      .strict()
      .parse(req.body);
    if (new Set(b.items.map(i => i.id)).size !== b.items.length)
      throw new ApiError(400, 'สินค้าซ้ำในรายการย้าย');
    res.json(await mutate(req, c => transferStock(c, req, b.items, b.location)));
  });
  const context = {
    sellFromBox,
    shelfOnly: SHELF_ONLY,
    app,
    pool,
    manager,
    mutate,
    ApiError,
    saleSQL,
    assertFree,
    insertSale,
    currentDay,
    bookingDay,
    closesAt,
    clock,
    manualQr,
    gateway: gw,
    hook,
    broadcast,
    // Filled by the exchange module: what a QR for an exchange asks for, and finishing it.
    exchange: {},
  };
  Object.assign(drawer, mountOperations(context));
  mountExchanges({ ...context, drawer });
  mountLabels(context);
  mountPayments(context);
  mountSuppliers({ ...context, drawer });
  mountClaims({ ...context, drawer });
  mountGateway(context);
  mountWeekly({ ...context, drawer });
  app.get('/api/requests/:key', async (req, res) => {
    const key = z.uuid().parse(req.params.key);
    const row = (
      await pool.query('SELECT response FROM requests WHERE key=$1 AND user_id=$2', [key, req.user.id])
    ).rows[0];
    if (!row) throw new ApiError(404, 'ยังไม่พบรายการที่บันทึกด้วยคำขอนี้');
    res.json(row.response);
  });
  // The web pages. A browser asks again before using a stored copy (no-cache), so a new version
  // reaches everyone at the next load.
  if (webDir) {
    if (!fs.existsSync(path.join(webDir, 'index.html')))
      throw Error(`No index.html in the web folder ${webDir}`);
    app.use(express.static(webDir, { setHeaders: res => res.setHeader('Cache-Control', 'no-cache') }));
  }
  app.use((req, res) => res.status(404).json({ error: 'ไม่พบ API' }));
  app.use((e, req, res, next) => {
    if (e instanceof z.ZodError)
      return res.status(400).json({
        error: 'ข้อมูลที่กรอกไม่ถูกต้อง กรุณาตรวจแล้วลองใหม่',
        fields: e.issues.map(i => i.path.join('.')),
      });
    if (e.code === '23505') return res.status(409).json({ error: 'รหัสสินค้าหรือรหัสพนักงานซ้ำ' });
    // The database refused to take goods that are kept aside for an exchange (FR-17).
    if (e.constraint === 'stock_reserved')
      return res.status(409).json({
        error:
          'สินค้าบนเชลฟ์ส่วนนี้กันไว้สำหรับการเปลี่ยนสินค้า จึงนำออกไม่ได้ ให้ทำรายการเปลี่ยนให้เสร็จหรือยกเลิกก่อน',
      });
    if (e.code === '55P03')
      return res.status(409).json({ error: 'มีรายการอื่นกำลังใช้งานสินค้า กรุณาลองใหม่' });
    if (e instanceof SyntaxError && 'body' in e) return res.status(400).json({ error: 'JSON ไม่ถูกต้อง' });
    if (e.type === 'entity.too.large') return res.status(413).json({ error: 'ไฟล์ใหญ่เกินไป' });
    if (!e.status) console.error('API error:', e.code ?? e.name);
    res.status(e.status ?? 500).json({ error: e.status ? e.message : 'บันทึกไม่สำเร็จ กรุณาลองใหม่' });
  });
  function attachWebSocket(server) {
    const wss = new WebSocketServer({ server, path: '/ws', maxPayload: 4096 });
    wss.on('connection', socket => {
      const deadline = setTimeout(() => socket.close(1008, 'Authentication required'), 5000);
      socket.once('message', async message => {
        try {
          const b = JSON.parse(message.toString());
          socket.user = await authenticate(b.token);
          clearTimeout(deadline);
          sockets.add(socket);
          socket.send(JSON.stringify({ type: 'connected' }));
        } catch {
          socket.close(1008, 'Unauthorized');
        }
      });
      socket.on('close', () => {
        clearTimeout(deadline);
        sockets.delete(socket);
      });
      socket.on('error', () => {});
    });
    const timer = setInterval(async () => {
      for (const socket of sockets) {
        const r = await pool
          .query('SELECT 1 FROM sessions WHERE id=$1 AND expires_at>now()', [socket.user.session])
          .catch(() => ({ rowCount: 0 }));
        if (!r.rowCount) socket.close(1008, 'Session expired');
      }
    }, 60000);
    timer.unref();
    wss.on('close', () => clearInterval(timer));
    return wss;
  }
  return { app, attachWebSocket };
}
