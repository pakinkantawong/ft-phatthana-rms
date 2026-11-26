// The shop's opening stock: a form to count on, and the count brought into the system.
//
//   node scripts/opening-stock.mjs form <folder>                              writes the count forms
//   node scripts/opening-stock.mjs import <file or folder>                    reads and reports only
//   node --env-file=.env.cloud scripts/opening-stock.mjs import <...> --apply   writes
//
// form: one CSV for every supplier (the first part of the product code), every product on a line
// with two empty columns, "นับได้บนเชลฟ์" and "นับได้ในกล่อง". Opened and filled in Excel, saved as
// CSV again. It only reads the database.
// import: for every number filled in, the place gets that quantity and one line "ยอดยกมา" in the
// stock ledger, in one transaction with a line in the activity record. An empty cell means "not
// counted yet" and is left alone. A place that already holds stock or has any line in the ledger
// is left exactly as it is and reported, so running it again adds only what is missing. Nothing
// is written while a line of the file cannot be used. Opening stock has no purchase cost.
// Prints numbers and names, never an address or a password.
import { mkdir, readFile, readdir, stat, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createPool } from '../database.mjs';
import { parseCsv } from './import-products.mjs';

const HEAD = ['รหัสสินค้า', 'ชื่อสินค้า', 'สี', 'ไซซ์', 'ราคาขาย (บาท)', 'นับได้บนเชลฟ์', 'นับได้ในกล่อง'];
const PLACES = { shelf: 'นับได้บนเชลฟ์', box: 'นับได้ในกล่อง' };
const OPENING = 'ยอดยกมา';
const cell = v => (/[",\r\n]/.test(v) ? `"${v.replaceAll('"', '""')}"` : v);
const csv = rows => '﻿' + rows.map(r => r.map(v => cell(String(v ?? ''))).join(',')).join('\r\n') + '\r\n';

/** The count forms: one for every supplier code that products begin with, and one for the rest. */
export async function stockForms(pool) {
  const products = (
    await pool.query('SELECT id,name,color,size,price FROM products WHERE deleted_at IS NULL ORDER BY id')
  ).rows;
  const suppliers = new Map(
    (await pool.query('SELECT code,name FROM suppliers')).rows.map(s => [s.code, s.name]),
  );
  const groups = new Map();
  for (const p of products) {
    const code = p.id.split('-')[0];
    const key = suppliers.has(code) ? code : '';
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push([p.id, p.name, p.color, p.size, (p.price / 100).toFixed(2), '', '']);
  }
  return [...groups.entries()]
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([code, rows]) => ({
      name: `${code ? `${code}-${suppliers.get(code)}` : 'อื่นๆ'}.csv`.replace(/[\\/:*?"<>|]/g, '_'),
      products: rows.length,
      text: csv([HEAD, ...rows]),
    }));
}

/** A filled form as counts, and what is wrong with it. An empty cell is "not counted". */
export function readCounts(text, file = '') {
  const [head, ...lines] = parseCsv(text);
  const at = name => {
    const i = (head ?? []).findIndex(h => h.trim() === name);
    if (i < 0) throw Error(`${file || 'ไฟล์'}: ไม่มีคอลัมน์ "${name}"`);
    return i;
  };
  const id = at(HEAD[0]),
    cols = { shelf: at(PLACES.shelf), box: at(PLACES.box) };
  const rows = [],
    problems = [];
  for (const [n, l] of lines.entries()) {
    const row = { id: (l[id] ?? '').trim(), where: `${file ? file + ' ' : ''}บรรทัด ${n + 2}` };
    if (!row.id) {
      problems.push(`${row.where}: ไม่มีรหัสสินค้า`);
      continue;
    }
    for (const [place, c] of Object.entries(cols)) {
      const typed = (l[c] ?? '').trim().replace(/,/g, '');
      if (typed === '') row[place] = null;
      else if (/^\d{1,4}$/.test(typed)) row[place] = Number(typed);
      else {
        row[place] = null;
        problems.push(`${row.where} (${row.id}) ${PLACES[place]}: "${typed}" ต้องเป็นจำนวนเต็ม 0–9999`);
      }
    }
    rows.push(row);
  }
  return { rows, problems };
}

/** Brings the counts in. Reports only unless [apply]; nothing is written while there is a problem. */
export async function importOpening(pool, rows, { apply = false, file = '' } = {}) {
  const c = await pool.connect();
  try {
    await c.query('BEGIN');
    await c.query("SET LOCAL lock_timeout='10s'");
    await c.query('LOCK TABLE public.stock IN SHARE ROW EXCLUSIVE MODE');
    const actor = (
      await c.query("SELECT id FROM users WHERE role='manager' AND active ORDER BY username LIMIT 1")
    ).rows[0];
    if (!actor) throw Error('No active manager account to record the entries under');
    const ids = rows.map(r => r.id);
    const now = new Map(
      (
        await c.query(
          `SELECT k.product_id,k.location,k.quantity,
          EXISTS(SELECT 1 FROM movements m WHERE m.product_id=k.product_id AND m.location=k.location) AS used
          FROM stock k JOIN products p ON p.id=k.product_id WHERE p.deleted_at IS NULL AND k.product_id=ANY($1::text[])`,
          [ids],
        )
      ).rows.map(k => [`${k.product_id}:${k.location}`, k]),
    );
    const problems = [],
      write = [],
      seen = new Set();
    let blank = 0,
      zero = 0,
      already = 0;
    for (const r of rows) {
      if (seen.has(r.id)) {
        problems.push(`${r.where} (${r.id}): รหัสสินค้าซ้ำในไฟล์ที่นำเข้า`);
        continue;
      }
      seen.add(r.id);
      if (!now.has(`${r.id}:shelf`) || !now.has(`${r.id}:box`)) {
        problems.push(`${r.where} (${r.id}): ไม่พบสินค้านี้ในระบบ`);
        continue;
      }
      for (const place of ['shelf', 'box']) {
        const counted = r[place],
          k = now.get(`${r.id}:${place}`);
        if (counted === null) blank++;
        // Stock that has a history is the system's own figure: a count of it goes by the app.
        else if (k.used || k.quantity !== 0) already++;
        else if (counted === 0) zero++;
        else write.push({ id: r.id, location: place, quantity: counted });
      }
    }
    const report = {
      file,
      products_in_file: rows.length,
      places_to_write: write.length,
      pieces: write.reduce((a, w) => a + w.quantity, 0),
      counted_zero: zero,
      not_counted: blank,
      left_as_they_are: already,
      problems,
      applied: false,
    };
    if (problems.length || !apply || !write.length) {
      await c.query('ROLLBACK');
      return report;
    }
    const col = k => write.map(w => w[k]);
    await c.query(
      `UPDATE stock k SET quantity=t.quantity FROM unnest($1::text[],$2::text[],$3::integer[]) AS t(id,location,quantity)
      WHERE k.product_id=t.id AND k.location=t.location`,
      [col('id'), col('location'), col('quantity')],
    );
    await c.query(
      `INSERT INTO movements(product_id,type,quantity,location,actor,reference)
      SELECT id,$4,quantity,location,$5,$4 FROM unnest($1::text[],$2::text[],$3::integer[]) AS t(id,location,quantity)`,
      [col('id'), col('location'), col('quantity'), OPENING, actor.id],
    );
    await c.query(
      "INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,'stock.opening_count',$2,$3)",
      [
        actor.id,
        file || 'opening stock',
        JSON.stringify({ places: write.length, pieces: report.pieces, counted_zero: zero }),
      ],
    );
    // Every place written holds what was counted, and its ledger says the same.
    const bad = (
      await c.query(
        `SELECT count(*)::int n FROM unnest($1::text[],$2::text[],$3::integer[]) AS t(id,location,quantity)
        JOIN stock k ON k.product_id=t.id AND k.location=t.location
        WHERE k.quantity<>t.quantity OR (SELECT coalesce(sum(m.quantity),0) FROM movements m WHERE m.product_id=t.id AND m.location=t.location)<>t.quantity`,
        [col('id'), col('location'), col('quantity')],
      )
    ).rows[0].n;
    if (bad) throw Error(`The import left ${bad} places that do not agree with the ledger`);
    await c.query('COMMIT');
    return { ...report, applied: true };
  } catch (e) {
    await c.query('ROLLBACK').catch(() => {});
    throw e;
  } finally {
    c.release();
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const [mode, target, ...flags] = process.argv.slice(2);
  if (!['form', 'import'].includes(mode) || !target) {
    console.error('usage: node scripts/opening-stock.mjs form <folder> | import <file or folder> [--apply]');
    process.exit(1);
  }
  const pool = createPool();
  try {
    if (mode === 'form') {
      const forms = await stockForms(pool);
      await mkdir(target, { recursive: true });
      for (const f of forms) await writeFile(path.join(target, f.name), f.text);
      for (const f of forms) console.log(`${String(f.products).padStart(5)} รายการ  ${f.name}`);
      console.log(
        `สร้างแบบฟอร์มนับ ${forms.length} ไฟล์ สินค้า ${forms.reduce((a, f) => a + f.products, 0)} รายการ ที่ ${path.resolve(target)}`,
      );
    } else {
      const files = (await stat(target)).isDirectory()
        ? (await readdir(target))
            .filter(n => n.toLowerCase().endsWith('.csv'))
            .sort()
            .map(n => path.join(target, n))
        : [target];
      const rows = [],
        problems = [];
      for (const f of files) {
        const read = readCounts(await readFile(f, 'utf8'), path.basename(f));
        rows.push(...read.rows);
        problems.push(...read.problems);
      }
      const r = problems.length
        ? { problems }
        : await importOpening(pool, rows, {
            apply: flags.includes('--apply'),
            file: path.basename(path.resolve(target)),
          });
      if (r.problems.length) {
        console.error(`มี ${r.problems.length} จุดที่ใช้ไม่ได้ ยังไม่ได้เขียนอะไร:`);
        for (const p of r.problems.slice(0, 40)) console.error('  ' + p);
        process.exitCode = 2;
      } else {
        console.log(JSON.stringify({ ...r, problems: undefined }, null, 1));
        console.log(
          r.applied
            ? `นำเข้าแล้ว: ${r.places_to_write} ตำแหน่ง รวม ${r.pieces} ชิ้น`
            : flags.includes('--apply')
              ? 'ไม่มีอะไรต้องนำเข้าเพิ่ม'
              : `ยังไม่ได้เขียนอะไร: ถ้านำเข้าจะตั้งยอด ${r.places_to_write} ตำแหน่ง รวม ${r.pieces} ชิ้น (ใส่ --apply เพื่อนำเข้าจริง)`,
        );
      }
    }
  } catch (e) {
    console.error('ไม่สำเร็จ ไม่มีอะไรถูกเขียน:', e.message);
    process.exitCode = 1;
  } finally {
    await pool.end();
  }
}
