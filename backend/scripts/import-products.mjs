// Brings the shop's products into the system from the table that tools/import/preview_products.py
// made out of the shop's monthly Excel file (data-import/<month>/สินค้า-เสนอรหัส.csv).
//
//   node scripts/import-products.mjs <csv>                               reads and reports only
//   node --env-file=.env.cloud scripts/import-products.mjs <csv> --apply   writes
//
// What it writes, in one transaction: the suppliers of the file's sheets (those not there yet), one
// product for every line of the table with the proposed code, name, colour, size and the file's
// price as the selling price, both stock places at 0 (the shop counts its opening stock), the
// first line of each product's price history, and one line in the activity record.
// What it does not write: quantities, purchase costs (the file has none), categories.
// A product code that exists already is left exactly as it is, so running it again adds only
// what is missing. Prints numbers and names, never an address or a password.
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createPool } from '../database.mjs';

// Supplier code -> the name of its sheet in the shop's file, exactly as the sheet is called (the
// shop can correct a name in the app; the code stays). Codes as accepted by the owner, 2026-10-09.
const SUPPLIERS = {
  VK: 'V.K',
  LG: 'ลีก้า',
  PT: 'พัทธนันท์',
  JR: 'JRT.',
  BC: 'BCS',
  NT: 'เนคไท69',
  NP: 'NPB',
  RS: 'โรส',
  GS: 'แกรน์ด',
  GG: 'G',
  AN: 'แอนนากิฟ1 (2)',
  CS: 'CSB',
  UN: 'อั๋น',
  PY: 'พี่ยา',
  FB: 'F.B.T เสื้อผ้า',
  MS: 'มารุตรองเท้า',
  MR: 'มารุต',
};
// Alert points of an imported product: warn when 3 pieces are left, shelf and box each (the
// owner's rule, 2026-10-10). The shop sets a product's own later.
const ALERT_AT = 3;

/** A CSV text as rows of fields; quoted fields may hold commas, quotes and line breaks. */
export function parseCsv(text) {
  const rows = [];
  let row = [],
    field = '',
    quoted = false;
  const src = text.replace(/^﻿/, '');
  for (let i = 0; i < src.length; i++) {
    const ch = src[i];
    if (quoted) {
      if (ch === '"' && src[i + 1] === '"') {
        field += '"';
        i++;
      } else if (ch === '"') quoted = false;
      else field += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === ',') {
      row.push(field);
      field = '';
    } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && src[i + 1] === '\n') i++;
      row.push(field);
      field = '';
      if (row.some(v => v !== '')) rows.push(row);
      row = [];
    } else field += ch;
  }
  row.push(field);
  if (row.some(v => v !== '')) rows.push(row);
  return rows;
}

/** The table as products to create, and what is wrong with it (nothing is created while any is). */
export function readProposal(text) {
  const [head, ...lines] = parseCsv(text);
  const at = name => {
    const i = head.indexOf(name);
    if (i < 0) throw Error(`The table has no column "${name}"`);
    return i;
  };
  const col = {
    supplier: at('รหัสผู้ขาย'),
    row: at('แถวในไฟล์'),
    model: at('รหัสรุ่น (เสนอ)'),
    name: at('ชื่อสินค้า'),
    color: at('สี'),
    size: at('ไซซ์'),
    id: at('รหัสสินค้า (เสนอ)'),
    price: at('ราคาขาย (ราคาในไฟล์)'),
  };
  const items = [],
    problems = [],
    seen = new Set();
  for (const [n, l] of lines.entries()) {
    const where = `บรรทัด ${n + 2} (${l[col.id]})`;
    const item = {
      id: (l[col.id] ?? '').trim(),
      supplier: (l[col.supplier] ?? '').trim(),
      model: `${(l[col.supplier] ?? '').trim()}-${(l[col.model] ?? '').trim()}`,
      name: (l[col.name] ?? '').trim(),
      color: (l[col.color] ?? '').trim(),
      size: (l[col.size] ?? '').trim(),
      // The file's price is in baht; the system keeps satang.
      price: Math.round(Number((l[col.price] ?? '').replace(/,/g, '')) * 100),
    };
    if (!/^[A-Za-z0-9_-]{1,40}$/.test(item.id)) problems.push(`${where}: รหัสสินค้าใช้ไม่ได้`);
    else if (seen.has(item.id)) problems.push(`${where}: รหัสสินค้าซ้ำในตาราง`);
    seen.add(item.id);
    if (!/^[A-Za-z0-9_-]{1,40}$/.test(item.model))
      problems.push(`${where}: รหัสรุ่นใช้ไม่ได้ (${item.model})`);
    if (!SUPPLIERS[item.supplier]) problems.push(`${where}: ไม่รู้จักรหัสผู้ขาย ${item.supplier}`);
    if (!item.name || item.name.length > 120) problems.push(`${where}: ชื่อสินค้าว่างหรือยาวเกิน`);
    if (item.color.length > 40 || item.size.length > 20) problems.push(`${where}: สีหรือไซซ์ยาวเกิน`);
    if (!Number.isInteger(item.price) || item.price < 1 || item.price > 10000000)
      problems.push(`${where}: ราคาใช้ไม่ได้ (${l[col.price]})`);
    items.push(item);
  }
  return { items, problems };
}

/** Writes what is missing. Returns what it did; with `apply` false nothing is written. */
export async function importProducts(pool, items, { apply = false, file = '' } = {}) {
  const c = await pool.connect();
  try {
    await c.query('BEGIN');
    await c.query("SET LOCAL lock_timeout='10s'");
    await c.query("SELECT pg_advisory_xact_lock(hashtextextended('catalog',0))");
    const actor = (
      await c.query("SELECT id,name FROM users WHERE role='manager' AND active ORDER BY username LIMIT 1")
    ).rows[0];
    if (!actor) throw Error('No active manager account: the import needs one to be recorded under');
    const ids = items.map(i => i.id);
    const there = new Set(
      (await c.query('SELECT id FROM products WHERE id=ANY($1::text[])', [ids])).rows.map(r => r.id),
    );
    const fresh = items.filter(i => !there.has(i.id));
    const used = [...new Set(items.map(i => i.supplier))];
    const haveSuppliers = new Set(
      (
        await c.query('SELECT code FROM suppliers WHERE code=ANY($1::text[])', [Object.keys(SUPPLIERS)])
      ).rows.map(r => r.code),
    );
    const newSuppliers = Object.keys(SUPPLIERS).filter(code => !haveSuppliers.has(code));
    const models = new Map(fresh.map(i => [i.model, i.name]));
    const report = {
      file,
      in_table: items.length,
      already_there: there.size,
      products_added: fresh.length,
      models: models.size,
      suppliers_added: newSuppliers.length,
      by_supplier: Object.fromEntries(
        used.map(code => [code, fresh.filter(i => i.supplier === code).length]),
      ),
      applied: apply,
    };
    if (!apply || (!fresh.length && !newSuppliers.length)) {
      await c.query('ROLLBACK');
      return { ...report, applied: false };
    }
    for (const code of newSuppliers)
      await c.query(
        'INSERT INTO suppliers(id,code,name,created_by) VALUES(gen_random_uuid(),$1,$2,$3) ON CONFLICT(code) DO NOTHING',
        [code, SUPPLIERS[code], actor.id],
      );
    await c.query(
      'INSERT INTO product_models(id,name) SELECT * FROM unnest($1::text[],$2::text[]) ON CONFLICT DO NOTHING',
      [[...models.keys()], [...models.values()]],
    );
    const cols = k => fresh.map(i => i[k]);
    await c.query(
      `INSERT INTO products(id,name,color,size,price,threshold,model_id,unit,box_threshold)
      SELECT id,name,color,size,price,$7,model,'ชิ้น',$7 FROM unnest($1::text[],$2::text[],$3::text[],$4::text[],$5::integer[],$6::text[])
        AS t(id,name,color,size,price,model)`,
      [cols('id'), cols('name'), cols('color'), cols('size'), cols('price'), cols('model'), ALERT_AT],
    );
    await c.query(
      "INSERT INTO stock(product_id,location,quantity) SELECT id,place,0 FROM unnest($1::text[]) AS t(id) CROSS JOIN (VALUES('box'),('shelf')) AS p(place)",
      [cols('id')],
    );
    await c.query(
      'INSERT INTO price_history(product_id,old_price,price,actor,reason) SELECT id,NULL,price,$3,$4 FROM unnest($1::text[],$2::integer[]) AS t(id,price)',
      [cols('id'), cols('price'), actor.id, `นำเข้าจากไฟล์ของร้าน ${file}`.trim()],
    );
    await c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      actor.id,
      'products.imported',
      file || 'import',
      JSON.stringify({ ...report, applied: undefined }),
    ]);
    // The records must still agree before anything is kept.
    const bad = (
      await c.query(
        `SELECT (SELECT count(*) FROM products p WHERE p.deleted_at IS NULL AND (SELECT count(*) FROM stock s WHERE s.product_id=p.id)<>2)::int AS without_stock,
        (SELECT count(*) FROM products p WHERE NOT EXISTS(SELECT 1 FROM product_models m WHERE m.id=p.model_id))::int AS without_model`,
      )
    ).rows[0];
    if (bad.without_stock || bad.without_model)
      throw Error(`The import left records that do not agree: ${JSON.stringify(bad)}`);
    await c.query('COMMIT');
    return report;
  } catch (e) {
    await c.query('ROLLBACK').catch(() => {});
    throw e;
  } finally {
    c.release();
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const [file, ...flags] = process.argv.slice(2);
  if (!file) {
    console.error('usage: node scripts/import-products.mjs <csv> [--apply]');
    process.exit(1);
  }
  const { items, problems } = readProposal(await readFile(file, 'utf8'));
  if (problems.length) {
    console.error(`ตารางมี ${problems.length} จุดที่ใช้ไม่ได้ ยังไม่ได้นำเข้าอะไร:`);
    for (const p of problems.slice(0, 30)) console.error('  ' + p);
    process.exit(2);
  }
  const pool = createPool();
  try {
    const r = await importProducts(pool, items, {
      apply: flags.includes('--apply'),
      file: path.basename(path.dirname(path.resolve(file))) + '/' + path.basename(file),
    });
    console.log(JSON.stringify(r, null, 1));
    console.log(
      r.applied
        ? `นำเข้าแล้ว: สินค้า ${r.products_added} รายการ (${r.models} รุ่น) ผู้ขายเพิ่ม ${r.suppliers_added} ราย`
        : flags.includes('--apply')
          ? 'ไม่มีอะไรต้องนำเข้าเพิ่ม'
          : `ยังไม่ได้เขียนอะไร: ถ้านำเข้าจะเพิ่มสินค้า ${r.products_added} รายการ (${r.models} รุ่น) ผู้ขาย ${r.suppliers_added} ราย (ใส่ --apply เพื่อนำเข้าจริง)`,
    );
  } catch (e) {
    console.error('นำเข้าไม่สำเร็จ ไม่มีอะไรถูกเขียน:', e.message);
    process.exitCode = 1;
  } finally {
    await pool.end();
  }
}
