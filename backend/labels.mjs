// Labels the shop prints and sticks itself: a line barcode for a product on the shelf, and a QR
// code for its box in the stock room.
//
// Each label names the company the product comes from, when it is known (owner, 2026-10-22).
//
// A piece on the shelf gets a line barcode (Code 128) of the shop's product code: scanned at the
// till, it puts that product in the bill. A box gets a QR code of the same code with "BOX:"
// before it: it is for stock work (receiving, moving to the shelf, counting). The shop sells from
// the shelf only, so the till does not sell from a box label; it says the goods are in the box.
//
// Routes:
//   POST /api/labels
import PDFDocument from 'pdfkit';
import bwipjs from 'bwip-js';
import { fileURLToPath } from 'node:url';
import { z } from 'zod';

const labelFont = fileURLToPath(new URL('./assets/fonts/Sarabun-Regular.ttf', import.meta.url));
export const BOX_LABEL = 'BOX:';
/** What is drawn for a product, by where its label will be stuck. */
export const labelCode = (id, place) =>
  place === 'box'
    ? {
        bcid: 'qrcode',
        text: BOX_LABEL + id,
        scale: 6,
        eclevel: 'M',
        paddingwidth: 4,
        paddingheight: 4,
        backgroundcolor: 'FFFFFF',
      }
    : {
        bcid: 'code128',
        text: id,
        scale: 3,
        height: 12,
        paddingwidth: 10,
        paddingheight: 3,
        backgroundcolor: 'FFFFFF',
      };
const id = z.string().regex(/^[A-Za-z0-9_-]{1,40}$/);

export function mountLabels({ app, pool, ApiError }) {
  // Anyone signed in may make a label file: it moves no stock and no money. It is put on record.
  app.post('/api/labels', async (req, res) => {
    const b = z
      .object({
        items: z
          .array(z.object({ id, count: z.number().int().min(1).max(1000) }).strict())
          .min(1)
          .max(1000),
        // Where the labels will be stuck: one file holds one kind.
        place: z.enum(['shelf', 'box']).default('shelf'),
        // The price on the label (owner, 2026-10-23: the person chooses). A label stays on the
        // goods, so a price not yet confirmed is never printed: it would stay wrong.
        price: z.boolean().default(true),
      })
      .strict()
      .parse(req.body);
    if (new Set(b.items.map(i => i.id)).size !== b.items.length)
      throw new ApiError(400, 'สินค้าซ้ำในรายการป้าย');
    if (b.items.reduce((a, i) => a + i.count, 0) > 1000)
      throw new ApiError(400, 'ทำได้ครั้งละไม่เกิน 1,000 ป้าย');
    const rows = (
      await pool.query(
        'SELECT p.id,p.name,p.color,p.size,p.price,p.price_confirmed,v.name AS supplier FROM products p LEFT JOIN product_models m ON m.id=p.model_id LEFT JOIN suppliers v ON v.id=m.supplier_id WHERE p.id=ANY($1::text[]) AND p.deleted_at IS NULL',
        [b.items.map(i => i.id)],
      )
    ).rows;
    if (b.items.some(i => !rows.some(p => p.id === i.id))) throw new ApiError(404, 'ไม่พบสินค้า');
    const unpriced = rows.filter(p => p.price == null || !p.price_confirmed);
    if (b.price && unpriced.length)
      throw new ApiError(
        409,
        `ยังไม่ได้ยืนยันราคา ${unpriced.length} รายการ เช่น ${[unpriced[0].name, unpriced[0].color, unpriced[0].size]
          .filter(v => v && v !== '-')
          .join(' ')} ให้ผู้จัดการยืนยันราคาก่อน หรือพิมพ์แบบไม่มีราคา`,
      );
    const doc = new PDFDocument({ size: 'A4', margin: 30, autoFirstPage: false });
    doc.font(labelFont);
    const chunks = [];
    const finished = new Promise((resolve, reject) => {
      doc.on('data', c => chunks.push(c));
      doc.on('end', () => resolve(Buffer.concat(chunks)));
      doc.on('error', reject);
    });
    // Twelve labels on an A4 page, two across. The two kinds must not be mistaken for each other
    // on the sheet or on the goods: a shelf label is words above a line barcode; a box label is a
    // QR code beside the words, under a black strip that says it is the box's.
    const COLS = 2,
      ROWS = 6,
      W = 265,
      H = 125;
    const box = b.place === 'box';
    let n = 0;
    for (const item of b.items) {
      const p = rows.find(p => p.id === item.id);
      const code = await bwipjs.toBuffer(labelCode(p.id, b.place));
      const variant = [
        p.color && p.color !== '-' && `สี ${p.color}`,
        p.size && p.size !== '-' && `ไซซ์ ${p.size}`,
      ]
        .filter(Boolean)
        .join(' | ');
      const price = b.price ? `${(p.price / 100).toFixed(2)} บาท` : '';
      for (let i = 0; i < item.count; i++, n++) {
        const k = n % (COLS * ROWS);
        if (k === 0) doc.addPage();
        const x = 30 + (k % COLS) * (W + 5),
          y = 30 + Math.floor(k / COLS) * (H + 5);
        doc.rect(x, y, W, H).strokeColor('#cccccc').stroke();
        doc.fillColor('black');
        if (box) {
          const tx = x + 112,
            tw = W - 120;
          doc.image(code, x + 8, y + 14, { fit: [98, 98] });
          doc.rect(tx, y + 8, tw, 18).fill('black');
          doc
            .fillColor('white')
            .fontSize(10)
            .text('ป้ายกล่อง · สต็อก', tx + 4, y + 10, { width: tw - 8, height: 14, lineBreak: false });
          doc.fillColor('black');
          // The company first: the product's name is often only the company's model code.
          if (p.supplier)
            doc
              .fontSize(12)
              .text(p.supplier, tx, y + 28, { width: tw, height: 17, ellipsis: true, lineBreak: false });
          // Two lines for a long name.
          doc.fontSize(10).text(p.name, tx, y + 45, { width: tw, height: 32, ellipsis: true });
          if (variant)
            doc
              .fontSize(10)
              .text(variant, tx, y + 77, { width: tw, height: 14, ellipsis: true, lineBreak: false });
          doc
            .fontSize(9)
            .text(`รหัส: ${p.id}`, tx, y + 91, { width: tw, height: 12, ellipsis: true, lineBreak: false });
          if (price) doc.fontSize(12).text(price, tx, y + 103, { width: tw, lineBreak: false });
        } else {
          if (p.supplier)
            doc.fontSize(10).text(p.supplier, x + 10, y + 5, {
              width: W - 20,
              height: 13,
              ellipsis: true,
              lineBreak: false,
            });
          doc
            .fontSize(12)
            .text(p.name, x + 10, y + 17, { width: W - 20, height: 17, ellipsis: true, lineBreak: false });
          doc.fontSize(11).text(variant || ' ', x + 10, y + 35, {
            width: price ? W - 115 : W - 20,
            height: 15,
            ellipsis: true,
            lineBreak: false,
          });
          if (price)
            doc.fontSize(13).text(price, x + W - 105, y + 33, { width: 95, align: 'right', lineBreak: false });
          doc.image(code, x + 12, y + 53, { fit: [W - 24, 47], align: 'center' });
          doc.fontSize(10).text(`รหัส: ${p.id}`, x + 10, y + 104, {
            width: W - 20,
            height: 14,
            align: 'center',
            lineBreak: false,
          });
        }
      }
    }
    doc.end();
    const pdf = await finished;
    await pool.query('INSERT INTO audit_logs(actor,action,reference,details) VALUES($1,$2,$3,$4)', [
      req.user.id,
      'labels.exported',
      'PDF',
      JSON.stringify({ items: b.items, place: b.place, price: b.price }),
    ]);
    res
      .type('application/pdf')
      .attachment(box ? 'labels-box-qr.pdf' : 'labels-shelf-barcode.pdf')
      .send(pdf);
  });
}
