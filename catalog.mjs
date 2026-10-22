// Products and what belongs to them: models, sizes and colours, prices, pictures, barcodes,
// the list of bills, and the staff accounts (employee code and 6-digit secret) the manager looks after.
//
// Routes:
//   POST /api/products
//   POST /api/products/:id/update
//   POST /api/products/batch
//   POST /api/models/:id/update
//   POST /api/products/:id/delete
//   POST /api/models/:id/delete
//   POST /api/models/:id/image
//   GET  /api/models/:id/image
//   POST /api/models/:id/image/delete
//   GET  /api/products/:id/prices
//   GET  /api/users
//   POST /api/users
//   POST /api/users/:id/update
//   GET  /api/sales
import { z } from 'zod';
import argon2 from 'argon2';
import { createHash, randomUUID } from 'node:crypto';
import express from 'express';

const id = z.string().regex(/^[A-Za-z0-9_-]{1,40}$/);
const text = max => z.string().trim().min(1).max(max);
// Colour and size may be empty: sports gear and accessories have neither.
const blank = max => z.string().trim().max(max);
const product = z
  .object({
    id,
    name: text(120),
    color: blank(40),
    size: blank(20),
    model_id: id.optional(),
    unit: text(20).default('ชิ้น'),
    barcode: z.string().trim().max(80).nullable().optional(),
    barcodes: z.array(text(80)).max(30).optional(),
    price: z.number().int().min(1).max(10000000),
    threshold: z.number().int().min(0).max(9999),
    // The box has its own alert point; when it is left out the product keeps the one it has.
    box_threshold: z.number().int().min(0).max(9999).optional(),
    version: z.number().int().positive().optional(),
    reason: text(300).optional(),
  })
  .strict();
const userFields = z
  .object({
    username: text(80),
    name: text(120),
    role: z.enum(['staff', 'manager']),
    active: z.boolean(),
    password: z.string().min(1).max(128).optional(),
    version: z.number().int().positive().optional(),
  })
  .strict();
// People sign in with their employee number and a 6-digit password, both digits only: the shop's
// people are 40-70 and type them on the number pad. In the ERD of SE02 v.3 these are
// User.Username and User.PasswordHash.
export const usernameRule = /^\d{2,6}$/;
export const cleanUsername = name => `${name}`.trim();
export const usernameText = 'รหัสพนักงานต้องเป็นตัวเลข 2–6 หลัก';
export const PASSWORD_DIGITS = 6;
const easyPasswords = new Set(['123456', '654321', '012345', '543210', '123123', '112233']);
/** Why a new password is refused, or null when it may be used. */
export function passwordProblem(password, username = '') {
  if (typeof password !== 'string' || !/^\d{6}$/.test(password))
    return `รหัสผ่านต้องเป็นตัวเลข ${PASSWORD_DIGITS} หลัก`;
  if (/^(\d)\1{5}$/.test(password) || easyPasswords.has(password))
    return 'รหัสผ่านนี้เดาง่ายเกินไป เลือกเลขชุดอื่น';
  if (username && password === cleanUsername(username)) return 'รหัสผ่านต้องไม่เหมือนรหัสพนักงาน';
  return null;
}

export function mountCatalog({ app, pool, manager, mutate, ApiError, productSQL, saleSQL, sockets }) {
  const audit = (c, req, action, reference, details = {}) =>
    c.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      req.user.id,
      action,
      reference,
      JSON.stringify(details),
    ]);
  async function saveProduct(c, req, p, update) {
    // Catalog lock also serializes cross-SKU barcode/identifier validation.
    await c.query("SELECT pg_advisory_xact_lock(hashtextextended('catalog',0))");
    const old = (await c.query('SELECT * FROM products WHERE id=$1 FOR UPDATE', [p.id])).rows[0];
    if (update && (!old || old.deleted_at)) throw new ApiError(404, 'ไม่พบสินค้า');
    if (!update && old) throw new ApiError(409, 'รหัสสินค้าซ้ำ');
    if (update && p.version !== old.version)
      throw new ApiError(409, 'สินค้านี้ถูกแก้จากเครื่องอื่น กรุณาเปิดหน้านี้ใหม่');
    if (
      update &&
      (old.color !== p.color || old.size !== p.size) &&
      (
        await c.query(
          'SELECT 1 FROM products WHERE model_id=$1 AND id<>$2 AND deleted_at IS NULL AND lower(color)=lower($3) AND lower(size)=lower($4)',
          [old.model_id, p.id, p.color, p.size],
        )
      ).rowCount
    )
      throw new ApiError(409, 'มีสีและไซซ์นี้อยู่แล้ว');
    const codes = [...new Set(p.barcodes ?? (p.barcode ? [p.barcode] : []))];
    if (
      (await c.query('SELECT 1 FROM products WHERE id=ANY($1::text[]) AND id<>$2', [codes, p.id])).rowCount ||
      (await c.query('SELECT 1 FROM barcode_refs WHERE code=$1 AND product_id<>$1', [p.id])).rowCount
    )
      throw new ApiError(409, 'บาร์โค้ดนี้ซ้ำกับรหัสของสินค้าอื่น');
    const model = p.model_id ?? old?.model_id ?? p.id;
    await c.query('INSERT INTO product_models(id,name) VALUES($1,$2) ON CONFLICT DO NOTHING', [
      model,
      p.name,
    ]);
    if (update)
      await c.query(
        `UPDATE products SET name=$2,color=$3,size=$4,barcode=$5,price=$6,threshold=$7,
      model_id=$8,unit=$9,box_threshold=coalesce($10,box_threshold),version=version+1,price_confirmed=CASE WHEN $11 THEN true ELSE price_confirmed END WHERE id=$1`,
        [
          p.id,
          p.name,
          p.color,
          p.size,
          codes[0] ?? null,
          p.price,
          p.threshold,
          model,
          p.unit,
          p.box_threshold ?? null,
          req.user.role === 'manager' && p.price != null,
        ],
      );
    else {
      await c.query(
        'INSERT INTO products(id,name,color,size,barcode,price,threshold,model_id,unit,box_threshold,price_confirmed) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,coalesce($10,3),$11)',
        [
          p.id,
          p.name,
          p.color,
          p.size,
          codes[0] ?? null,
          p.price,
          p.threshold,
          model,
          p.unit,
          p.box_threshold ?? null,
          p.price_confirmed ?? req.user.role === 'manager',
        ],
      );
      await c.query("INSERT INTO stock(product_id,location,quantity) VALUES($1,'box',0),($1,'shelf',0)", [
        p.id,
      ]);
    }
    await c.query('DELETE FROM barcode_refs WHERE product_id=$1', [p.id]);
    for (const code of codes)
      await c.query('INSERT INTO barcode_refs(product_id,code) VALUES($1,$2)', [p.id, code]);
    if (p.price != null && (!old || old.price !== p.price))
      await c.query(
        'INSERT INTO price_history(product_id,old_price,price,actor,reason) VALUES($1,$2,$3,$4,$5)',
        [
          p.id,
          old?.price ?? null,
          p.price,
          req.user.id,
          p.reason ?? (update ? 'แก้ราคาสินค้า' : 'เพิ่มสินค้า'),
        ],
      );
    await audit(c, req, update ? 'product.updated' : 'product.created', p.id, {
      before: old ?? null,
      after: { ...p, barcodes: codes },
    });
    return (await c.query(`SELECT * FROM (${productSQL}) catalog WHERE id=$1`, [p.id])).rows[0];
  }
  app.post('/api/products', manager, async (req, res) =>
    res.status(201).json(await mutate(req, c => saveProduct(c, req, product.parse(req.body), false))),
  );
  app.post('/api/products/:id/update', async (req, res) => {
    if (req.user.role === 'manager') {
      req.requiresManager = true;
      const p = product.parse(req.body);
      if (p.id !== req.params.id) throw new ApiError(400, 'รหัสสินค้าไม่ตรงกัน');
      return res.json(await mutate(req, c => saveProduct(c, req, p, true)));
    }
    const allowed = ['id', 'version', 'color', 'size', 'barcodes', 'price'];
    if (Object.keys(req.body).some(k => !allowed.includes(k)))
      throw new ApiError(403, 'พนักงานแก้ได้เฉพาะราคา สี ไซซ์ และบาร์โค้ด');
    const b = z
      .object({
        id,
        version: z.number().int().positive(),
        color: blank(40),
        size: blank(20),
        barcodes: z.array(text(80)).max(30),
        price: z.number().int().min(1).max(10000000).optional(),
      })
      .strict()
      .parse(req.body);
    if (b.id !== req.params.id) throw new ApiError(400, 'รหัสสินค้าไม่ตรงกัน');
    res.json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('catalog',0))");
        const old = (
          await c.query('SELECT * FROM products WHERE id=$1 AND deleted_at IS NULL FOR UPDATE', [b.id])
        ).rows[0];
        if (!old) throw new ApiError(404, 'ไม่พบสินค้า');
        return saveProduct(c, req, { ...old, ...b }, true);
      }),
    );
  });
  // ---- Factory barcodes, one at a time (owner, 2026-10-22). The goods come with the factory's
  // barcode but the shop's file has none: each colour and size is scanned once and bound to its
  // product, so selling and counting can scan the factory's label instead of the shop sticking
  // its own on every piece. Anyone signed in may do it, as on the product's own page.
  const barcodeBody = z
    .object({
      code: text(80),
      // Some factories print one barcode for every size of a model: bound to another product
      // already, it is bound here too only when the person says so.
      shared: z.boolean().optional(),
    })
    .strict();
  async function barcodeProduct(c, productId) {
    await c.query("SELECT pg_advisory_xact_lock(hashtextextended('catalog',0))");
    const p = (
      await c.query('SELECT * FROM products WHERE id=$1 AND deleted_at IS NULL FOR UPDATE', [productId])
    ).rows[0];
    if (!p) throw new ApiError(404, 'ไม่พบสินค้า');
    return p;
  }
  const productRow = async (c, productId) =>
    (await c.query(`SELECT * FROM (${productSQL}) catalog WHERE id=$1`, [productId])).rows[0];
  app.post('/api/products/:id/barcodes', async (req, res) => {
    const productId = id.parse(req.params.id);
    const b = barcodeBody.parse(req.body);
    res.json(
      await mutate(req, async c => {
        const p = await barcodeProduct(c, productId);
        if ((await c.query('SELECT 1 FROM products WHERE id=$1', [b.code])).rowCount)
          throw new ApiError(409, `รหัส ${b.code} เป็นรหัสสินค้าของร้าน ไม่ใช่บาร์โค้ดโรงงาน`);
        const have = (await c.query('SELECT code FROM barcode_refs WHERE product_id=$1', [p.id])).rows;
        // Bound already: nothing to do, said as it is.
        if (have.some(r => r.code === b.code)) return { ...(await productRow(c, p.id)), added: false };
        if (have.length >= 30) throw new ApiError(400, 'สินค้าหนึ่งรายการมีบาร์โค้ดได้ไม่เกิน 30 รหัส');
        const others = (
          await c.query(
            'SELECT p.id,p.name,p.color,p.size FROM barcode_refs r JOIN products p ON p.id=r.product_id WHERE r.code=$1 AND p.deleted_at IS NULL ORDER BY p.id',
            [b.code],
          )
        ).rows;
        if (others.length && !b.shared)
          throw new ApiError(
            409,
            `บาร์โค้ดนี้ผูกกับ ${others.map(o => [o.name, o.color, o.size].filter(Boolean).join(' ')).join(', ')} อยู่แล้ว`,
          );
        await c.query('INSERT INTO barcode_refs(product_id,code) VALUES($1,$2)', [p.id, b.code]);
        await c.query('UPDATE products SET barcode=coalesce(barcode,$2),version=version+1 WHERE id=$1', [
          p.id,
          b.code,
        ]);
        await audit(c, req, 'product.barcode_added', p.id, {
          code: b.code,
          ...(others.length ? { shared_with: others.map(o => o.id) } : {}),
        });
        return { ...(await productRow(c, p.id)), added: true };
      }),
    );
  });
  // Taking back a barcode bound by mistake.
  app.post('/api/products/:id/barcodes/remove', async (req, res) => {
    const productId = id.parse(req.params.id);
    const b = z
      .object({ code: text(80) })
      .strict()
      .parse(req.body);
    res.json(
      await mutate(req, async c => {
        const p = await barcodeProduct(c, productId);
        const gone = await c.query('DELETE FROM barcode_refs WHERE product_id=$1 AND code=$2', [
          p.id,
          b.code,
        ]);
        if (!gone.rowCount) throw new ApiError(404, 'สินค้านี้ไม่มีบาร์โค้ดนี้');
        await c.query(
          'UPDATE products SET barcode=CASE WHEN barcode=$2 THEN (SELECT min(code) FROM barcode_refs WHERE product_id=$1) ELSE barcode END,version=version+1 WHERE id=$1',
          [p.id, b.code],
        );
        await audit(c, req, 'product.barcode_removed', p.id, { code: b.code });
        return await productRow(c, p.id);
      }),
    );
  });
  // ---- Catalogue made easy for the owner: several sizes at once with server-made codes,
  // model-wide edits, removal, and one photo per model. ----

  async function nextCode(c) {
    for (;;) {
      const code = `P${String((await c.query("SELECT nextval('product_code_seq') n")).rows[0].n).padStart(4, '0')}`;
      if (
        !(
          await c.query(
            'SELECT 1 FROM products WHERE id=$1 UNION ALL SELECT 1 FROM product_models WHERE id=$1 UNION ALL SELECT 1 FROM barcode_refs WHERE code=$1',
            [code],
          )
        ).rowCount
      )
        return code;
    }
  }
  const variant = z
    .object({ color: blank(40), size: blank(20), barcodes: z.array(text(80)).max(30).optional() })
    .strict();
  // How a product is named to people: colour and size only when it has them.
  const label = p => [p.name, p.color, p.size].filter(Boolean).join(' ');
  // SE02 ERD-5 Product.Category. A category exists once a product names it; '' means none.
  async function categoryId(c, name) {
    if (!name) return null;
    const found = (await c.query('SELECT id FROM product_categories WHERE lower(name)=lower($1)', [name]))
      .rows[0];
    return (
      found?.id ??
      (await c.query('INSERT INTO product_categories(name) VALUES($1) RETURNING id', [name])).rows[0].id
    );
  }
  // The company of a model; null takes it away.
  async function setSupplier(c, model, supplier) {
    if (supplier && !(await c.query('SELECT 1 FROM suppliers WHERE id=$1', [supplier])).rowCount)
      throw new ApiError(404, 'ไม่พบผู้ขาย');
    await c.query('UPDATE product_models SET supplier_id=$2 WHERE id=$1', [model, supplier]);
  }
  const dropUnusedCategories = c =>
    c.query(
      'DELETE FROM product_categories k WHERE NOT EXISTS(SELECT 1 FROM product_models m WHERE m.category_id=k.id)',
    );
  app.post('/api/products/batch', async (req, res) => {
    const staff = req.user.role !== 'manager';
    if (!staff) req.requiresManager = true;
    if (staff && Object.hasOwn(req.body, 'price'))
      throw new ApiError(403, 'ผู้จัดการเท่านั้นที่กำหนดราคาได้');
    const b = z
      .object({
        name: text(120),
        price: z.number().int().min(1).max(10000000).optional(),
        source_product_id: id.optional(),
        // Unless told otherwise a product warns when 3 pieces are left, shelf and box each
        // (the owner's rule, 2026-10-10).
        threshold: z.number().int().min(0).max(9999).default(3),
        box_threshold: z.number().int().min(0).max(9999).default(3),
        unit: text(20).default('ชิ้น'),
        model_id: id.optional(),
        category: blank(40).optional(),
        // The company the product comes from; null when nobody knows.
        supplier_id: z.uuid().nullable().optional(),
        variants: z.array(variant).min(1).max(60),
      })
      .strict()
      .parse(req.body);
    if (!staff && b.price == null) throw new ApiError(400, 'ใส่ราคาขาย');
    const key = v => `${v.color}\u0000${v.size}`.toLowerCase();
    if (new Set(b.variants.map(key)).size !== b.variants.length)
      throw new ApiError(400, 'สีและไซซ์ซ้ำกันในรายการที่เพิ่ม');
    res.status(201).json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('catalog',0))");
        let model = b.model_id;
        if (model) {
          const existing = (
            await c.query('SELECT color,size FROM products WHERE model_id=$1 AND deleted_at IS NULL', [model])
          ).rows;
          if (!existing.length) throw new ApiError(404, 'ไม่พบสินค้ารุ่นนี้');
          if (b.variants.some(v => existing.some(e => key(e) === key(v))))
            throw new ApiError(409, 'มีสีและไซซ์นี้อยู่แล้ว');
        }
        let price = staff ? null : b.price;
        let priceConfirmed = !staff;
        if (staff && model) {
          const source = (
            await c.query(
              'SELECT name,price,price_confirmed,unit,threshold,box_threshold FROM products WHERE id=$1 AND model_id=$2 AND deleted_at IS NULL FOR SHARE',
              [b.source_product_id, model],
            )
          ).rows[0];
          if (!source) throw new ApiError(400, 'เลือกสินค้าต้นแบบของสีหรือไซซ์ที่เพิ่ม');
          price = source.price;
          priceConfirmed = source.price_confirmed;
          Object.assign(b, {
            name: source.name,
            unit: source.unit,
            threshold: source.threshold,
            box_threshold: source.box_threshold,
          });
        }
        const rows = [];
        for (const v of b.variants) {
          const code = await nextCode(c);
          model ??= code;
          rows.push(
            await saveProduct(
              c,
              req,
              {
                id: code,
                name: b.name,
                color: v.color,
                size: v.size,
                model_id: model,
                unit: b.unit,
                price,
                price_confirmed: priceConfirmed,
                threshold: b.threshold,
                box_threshold: b.box_threshold,
                barcodes: v.barcodes ?? [],
              },
              false,
            ),
          );
        }
        // A new product takes the company it was given; sizes added later keep the product's own.
        if (!b.model_id && b.supplier_id) await setSupplier(c, model, b.supplier_id);
        // A new product takes the category it was given; sizes added later keep the product's own.
        if (b.category !== undefined && (!b.model_id || (!staff && b.category))) {
          await c.query('UPDATE product_models SET category_id=$2 WHERE id=$1', [
            model,
            await categoryId(c, b.category),
          ]);
          await dropUnusedCategories(c);
        }
        return {
          model_id: model,
          rows: (
            await c.query(`SELECT * FROM (${productSQL}) catalog WHERE id=ANY($1::text[])`, [
              rows.map(r => r.id),
            ])
          ).rows,
        };
      }),
    );
  });
  app.post('/api/models/:id/update', async (req, res) => {
    const model = id.parse(req.params.id);
    const staff = req.user.role !== 'manager';
    if (!staff) req.requiresManager = true;
    if (staff && Object.keys(req.body).some(k => k !== 'price'))
      throw new ApiError(403, 'พนักงานแก้ทั้งรุ่นได้เฉพาะราคา');
    const b = z
      .object({
        name: text(120).optional(),
        price: z.number().int().min(1).max(10000000).optional(),
        threshold: z.number().int().min(0).max(9999).optional(),
        box_threshold: z.number().int().min(0).max(9999).optional(),
        category: blank(40).optional(),
        supplier_id: z.uuid().nullable().optional(),
      })
      .strict()
      .parse(req.body);
    if (!Object.keys(b).length) throw new ApiError(400, 'ไม่มีข้อมูลที่แก้');
    res.json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('catalog',0))");
        const before = (
          await c.query(
            'SELECT id,name,price,threshold,box_threshold FROM products WHERE model_id=$1 AND deleted_at IS NULL ORDER BY id FOR UPDATE',
            [model],
          )
        ).rows;
        if (!before.length) throw new ApiError(404, 'ไม่พบสินค้ารุ่นนี้');
        // Kept with the record of the edit, so the activity page can show old → new.
        const categoryBefore =
          (
            await c.query(
              'SELECT k.name FROM product_models m JOIN product_categories k ON k.id=m.category_id WHERE m.id=$1',
              [model],
            )
          ).rows[0]?.name ?? '';
        await c.query(
          'UPDATE products SET name=coalesce($2,name),price=coalesce($3,price),threshold=coalesce($4,threshold),box_threshold=coalesce($5,box_threshold),version=version+1,price_confirmed=CASE WHEN $6 AND $3 IS NOT NULL THEN true ELSE price_confirmed END WHERE model_id=$1 AND deleted_at IS NULL',
          [model, b.name ?? null, b.price ?? null, b.threshold ?? null, b.box_threshold ?? null, !staff],
        );
        if (b.name) await c.query('UPDATE product_models SET name=$2 WHERE id=$1', [model, b.name]);
        const supplierBefore =
          b.supplier_id === undefined
            ? undefined
            : ((
                await c.query(
                  'SELECT v.name FROM product_models m JOIN suppliers v ON v.id=m.supplier_id WHERE m.id=$1',
                  [model],
                )
              ).rows[0]?.name ?? '');
        if (b.supplier_id !== undefined) await setSupplier(c, model, b.supplier_id);
        if (b.category !== undefined) {
          await c.query('UPDATE product_models SET category_id=$2 WHERE id=$1', [
            model,
            await categoryId(c, b.category),
          ]);
          await dropUnusedCategories(c);
        }
        // Bills already sold keep their own price and name; only the price list moves.
        for (const p of before)
          if (b.price && p.price !== b.price)
            await c.query(
              "INSERT INTO price_history(product_id,old_price,price,actor,reason) VALUES($1,$2,$3,$4,'แก้ราคาทั้งรุ่น')",
              [p.id, p.price, b.price, req.user.id],
            );
        await audit(c, req, 'model.updated', model, {
          changes: b,
          products: before.map(p => p.id),
          before,
          ...(b.category !== undefined ? { category_before: categoryBefore } : {}),
          ...(supplierBefore !== undefined ? { supplier_before: supplierBefore } : {}),
        });
        return {
          model_id: model,
          rows: (await c.query(`SELECT * FROM (${productSQL}) catalog WHERE model_id=$1`, [model])).rows,
        };
      }),
    );
  });
  // Removes a product from the shop. One that appears on a bill or in history keeps its row
  // for those documents; one that was never used disappears completely.
  async function removeProduct(c, req, pid) {
    const p = (await c.query('SELECT * FROM products WHERE id=$1 AND deleted_at IS NULL FOR UPDATE', [pid]))
      .rows[0];
    if (!p) throw new ApiError(404, 'ไม่พบสินค้า');
    const stock = Object.fromEntries(
      (
        await c.query(
          'SELECT location,quantity FROM stock WHERE product_id=$1 ORDER BY location FOR UPDATE',
          [pid],
        )
      ).rows.map(r => [r.location, r.quantity]),
    );
    if (
      (
        await c.query(
          "SELECT 1 FROM stock_count_items i JOIN stock_counts k ON k.id=i.count_id WHERE i.product_id=$1 AND k.status IN ('counting','submitted')",
          [pid],
        )
      ).rowCount
    )
      throw new ApiError(409, `${label(p)} อยู่ในรอบตรวจนับที่ยังไม่ปิด ลบไม่ได้`);
    if (
      (
        await c.query(
          `SELECT 1 FROM exchanges e WHERE e.status IN ('pending','approved') AND (
            EXISTS(SELECT 1 FROM exchange_return_items r WHERE r.exchange_id=e.id AND r.product_id=$1)
            OR EXISTS(SELECT 1 FROM exchange_new_items n WHERE n.exchange_id=e.id AND n.product_id=$1 AND n.removed_at IS NULL))`,
          [pid],
        )
      ).rowCount
    )
      throw new ApiError(409, `${label(p)} อยู่ในรายการเปลี่ยนสินค้าที่ยังไม่เสร็จ ลบไม่ได้`);
    // What was still in stock is written off in the stock ledger, so the ledger accounts for
    // every piece. (A product with a ledger line keeps its row: it is hidden, not erased.)
    for (const [at, quantity] of Object.entries(stock))
      if (quantity > 0) {
        await c.query('UPDATE stock SET quantity=0 WHERE product_id=$1 AND location=$2', [pid, at]);
        await c.query(
          'INSERT INTO movements(product_id,type,quantity,location,actor,reference) VALUES($1,$2,$3,$4,$5,$6)',
          [pid, 'ตัดออก (ลบสินค้า)', quantity, at, req.user.id, 'ลบสินค้า'],
        );
      }
    await c.query('SAVEPOINT remove_product');
    let kept = false;
    try {
      for (const table of ['barcode_refs', 'price_history', 'stock'])
        await c.query(`DELETE FROM ${table} WHERE product_id=$1`, [pid]);
      await c.query('DELETE FROM products WHERE id=$1', [pid]);
      await c.query('RELEASE SAVEPOINT remove_product');
    } catch (e) {
      if (e.code !== '23503') throw e;
      await c.query('ROLLBACK TO SAVEPOINT remove_product');
      kept = true;
      await c.query('UPDATE products SET deleted_at=now(),version=version+1 WHERE id=$1', [pid]);
      await c.query('DELETE FROM stock WHERE product_id=$1', [pid]);
      await c.query('DELETE FROM barcode_refs WHERE product_id=$1', [pid]);
    }
    if (!(await c.query('SELECT 1 FROM products WHERE model_id=$1', [p.model_id])).rowCount) {
      await c.query('DELETE FROM product_images WHERE model_id=$1', [p.model_id]);
      await c.query('DELETE FROM product_models WHERE id=$1', [p.model_id]);
      await dropUnusedCategories(c);
    }
    await audit(c, req, 'product.deleted', pid, {
      name: p.name,
      color: p.color,
      size: p.size,
      price: p.price,
      stock,
      kept_for_history: kept,
    });
    return pid;
  }
  app.post('/api/products/:id/delete', async (req, res) => {
    const pid = id.parse(req.params.id);
    res.json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('catalog',0))");
        return { ok: true, deleted: [await removeProduct(c, req, pid)] };
      }),
    );
  });
  app.post('/api/models/:id/delete', async (req, res) => {
    const model = id.parse(req.params.id);
    res.json(
      await mutate(req, async c => {
        await c.query("SELECT pg_advisory_xact_lock(hashtextextended('catalog',0))");
        const ids = (
          await c.query('SELECT id FROM products WHERE model_id=$1 AND deleted_at IS NULL ORDER BY id', [
            model,
          ])
        ).rows.map(r => r.id);
        if (!ids.length) throw new ApiError(404, 'ไม่พบสินค้ารุ่นนี้');
        const deleted = [];
        for (const pid of ids) deleted.push(await removeProduct(c, req, pid));
        return { ok: true, deleted };
      }),
    );
  });
  // One photo per model, kept small by the app before upload.
  app.post(
    '/api/models/:id/image',
    express.raw({ type: ['image/jpeg', 'image/png'], limit: '512kb' }),
    async (req, res) => {
      const model = id.parse(req.params.id),
        bytes = req.body;
      if (!Buffer.isBuffer(bytes) || !bytes.length)
        throw new ApiError(400, 'แนบรูป JPEG หรือ PNG ไม่เกิน 500 KB');
      const mime = bytes.subarray(0, 3).equals(Buffer.from([0xff, 0xd8, 0xff]))
        ? 'image/jpeg'
        : bytes.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))
          ? 'image/png'
          : null;
      if (!mime || mime !== req.headers['content-type'])
        throw new ApiError(400, 'ไฟล์ต้องเป็นรูป JPEG หรือ PNG');
      const sha = createHash('sha256').update(bytes).digest('hex');
      req.fingerprintBody = { model, sha, mime };
      res.status(201).json(
        await mutate(req, async c => {
          // ใช้ล็อกเดียวกับการลบสินค้า และบันทึกรูปพร้อมประวัติในธุรกรรมเดียว
          await c.query("SELECT pg_advisory_xact_lock(hashtextextended('catalog',0))");
          if (
            !(await c.query('SELECT 1 FROM products WHERE model_id=$1 AND deleted_at IS NULL', [model]))
              .rowCount
          )
            throw new ApiError(404, 'ไม่พบสินค้ารุ่นนี้');
          await c.query(
            `INSERT INTO product_images(model_id,sha256,mime,bytes,size,uploaded_by) VALUES($1,$2,$3,$4,$5,$6)
          ON CONFLICT(model_id) DO UPDATE SET sha256=excluded.sha256,mime=excluded.mime,bytes=excluded.bytes,size=excluded.size,uploaded_by=excluded.uploaded_by,updated_at=now()`,
            [model, sha, mime, bytes, bytes.length, req.user.id],
          );
          await audit(c, req, 'model.image', model, { size: bytes.length });
          return { image: sha.slice(0, 16) };
        }),
      );
    },
  );
  app.get('/api/models/:id/image', async (req, res) => {
    const row = (
      await pool.query('SELECT mime,bytes FROM product_images WHERE model_id=$1', [id.parse(req.params.id)])
    ).rows[0];
    if (!row) throw new ApiError(404, 'ไม่มีรูปสินค้า');
    res.set('Cache-Control', 'private, max-age=86400').type(row.mime).send(row.bytes);
  });
  app.post('/api/models/:id/image/delete', manager, async (req, res) => {
    const model = id.parse(req.params.id);
    res.json(
      await mutate(req, async c => {
        await c.query('DELETE FROM product_images WHERE model_id=$1', [model]);
        await audit(c, req, 'model.image.deleted', model);
        return { ok: true };
      }),
    );
  });
  app.get('/api/products/:id/prices', manager, async (req, res) =>
    res.json({
      rows: (
        await pool.query(
          'SELECT h.*,u.name AS actor_name FROM price_history h LEFT JOIN users u ON u.id=h.actor WHERE product_id=$1 ORDER BY h.id DESC LIMIT 100',
          [req.params.id],
        )
      ).rows,
    }),
  );
  app.get('/api/users', manager, async (req, res) =>
    res.json({
      rows: (
        await pool.query(
          'SELECT id,username,name,role,active,version,coalesce(locked_until>now(),false) AS locked FROM users ORDER BY username',
        )
      ).rows,
    }),
  );
  async function saveUser(req, update) {
    const b = userFields.parse(req.body);
    b.username = cleanUsername(b.username);
    if (!usernameRule.test(b.username)) throw new ApiError(400, usernameText);
    if (!update && !b.password) throw new ApiError(400, 'ตั้งรหัสผ่านเป็นตัวเลข 6 หลักให้บัญชีใหม่');
    if (b.password !== undefined && passwordProblem(b.password, b.username))
      throw new ApiError(400, passwordProblem(b.password, b.username));
    // The stored fingerprint of this request says only that a password was set, never which.
    req.fingerprintBody = { ...b, password: b.password === undefined ? undefined : 'set' };
    return mutate(req, async c => {
      await c.query("SELECT pg_advisory_xact_lock(hashtextextended('user-admin',0))");
      // Revalidate after serialization, including concurrent demotion of this manager.
      const admin = (await c.query('SELECT role,active FROM users WHERE id=$1', [req.user.id])).rows[0];
      if (!admin?.active || admin.role !== 'manager')
        throw new ApiError(403, 'บัญชีนี้ไม่ได้เป็นผู้จัดการแล้ว');
      const uid = update ? z.uuid().parse(req.params.id) : randomUUID();
      const old = update
        ? (await c.query('SELECT * FROM users WHERE id=$1 FOR UPDATE', [uid])).rows[0]
        : null;
      if (update && !old) throw new ApiError(404, 'ไม่พบบัญชี');
      if (update && b.version !== old.version)
        throw new ApiError(409, 'บัญชีนี้ถูกแก้จากเครื่องอื่น กรุณาเปิดหน้านี้ใหม่');
      if ((await c.query('SELECT 1 FROM users WHERE username=$1 AND id<>$2', [b.username, uid])).rowCount)
        throw new ApiError(409, 'รหัสพนักงานนี้มีคนใช้แล้ว');
      if (uid === req.user.id && (!b.active || b.role !== 'manager'))
        throw new ApiError(400, 'ปิดบัญชีหรือเปลี่ยนตำแหน่งของตัวเองไม่ได้');
      if (
        old?.active &&
        old.role === 'manager' &&
        (!b.active || b.role !== 'manager') &&
        Number((await c.query("SELECT count(*) FROM users WHERE active AND role='manager'")).rows[0].count) <=
          1
      )
        throw new ApiError(409, 'ร้านต้องมีผู้จัดการที่ใช้งานได้อย่างน้อยหนึ่งคน');
      const hash = b.password ? await argon2.hash(b.password, { type: argon2.argon2id }) : old.password_hash;
      let row;
      // A new password from the manager also ends a lock, which is how a locked-out person gets back in at once.
      if (update)
        row = (
          await c.query(
            `UPDATE users SET username=$2,name=$3,role=$4,active=$5,password_hash=$6,version=version+1,
        failed_logins=CASE WHEN $7 THEN 0 ELSE failed_logins END,locked_until=CASE WHEN $7 THEN NULL ELSE locked_until END
        WHERE id=$1 RETURNING id,username,name,role,active,version`,
            [uid, b.username, b.name, b.role, b.active, hash, !!b.password],
          )
        ).rows[0];
      else
        row = (
          await c.query(
            'INSERT INTO users(id,username,name,role,active,password_hash) VALUES($1,$2,$3,$4,$5,$6) RETURNING id,username,name,role,active,version',
            [uid, b.username, b.name, b.role, b.active, hash],
          )
        ).rows[0];
      if (update && (b.password || !b.active || b.role !== old.role))
        await c.query('DELETE FROM sessions WHERE user_id=$1', [uid]);
      await audit(c, req, update ? 'user.updated' : 'user.created', uid, {
        ...row,
        passwordChanged: !!b.password,
      });
      return row;
    });
  }
  app.post('/api/users', manager, async (req, res) => res.status(201).json(await saveUser(req, false)));
  app.post('/api/users/:id/update', manager, async (req, res) => {
    const result = await saveUser(req, true);
    for (const socket of sockets) if (socket.user?.id === result.id) socket.close(1008, 'Account updated');
    res.json(result);
  });
  app.get('/api/sales', async (req, res) => {
    const q = z
      .object({
        q: z.string().max(120).default(''),
        method: z.enum(['เงินสด', 'พร้อมเพย์']).optional(),
        before: z
          .string()
          .regex(/^\d{1,19}$/)
          .refine(v => /^\d{1,19}$/.test(v) && BigInt(v) <= 9223372036854775807n)
          .optional(),
        limit: z.coerce.number().int().min(1).max(100).default(50),
        // Only the bills booked to this business day (yyyy-mm-dd).
        day: z
          .string()
          .regex(/^\d{4}-\d{2}-\d{2}$/)
          .optional(),
      })
      .parse(req.query);
    const rows = (
      await pool.query(
        saleSQL +
          ` WHERE ($1='' OR s.actor_name ILIKE '%'||$1||'%' OR ('FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0')) ILIKE '%'||$1||'%') AND ($2::text IS NULL OR s.method=$2) AND ($3::bigint IS NULL OR s.number<$3) AND ($5::date IS NULL OR coalesce(s.business_date,(s.created_at AT TIME ZONE 'Asia/Bangkok')::date)=$5::date) ORDER BY s.number DESC LIMIT $4`,
        [q.q, q.method ?? null, q.before ?? null, q.limit + 1, q.day ?? null],
      )
    ).rows;
    const more = rows.length > q.limit;
    const page = rows.slice(0, q.limit);
    res.json({ rows: page, next: more ? page.at(-1).number : null });
  });
}
