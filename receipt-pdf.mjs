import PDFDocument from 'pdfkit';
import { fileURLToPath } from 'node:url';
import { buffer } from 'node:stream/consumers';

const font = weight => fileURLToPath(new URL('./assets/fonts/THSarabunNew-' + weight + '.ttf', import.meta.url));
const baht = satang => (satang / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const date = value => new Date(value).toLocaleDateString('th-TH', {
  timeZone: 'Asia/Bangkok', day: '2-digit', month: '2-digit', year: 'numeric',
});

// Render in memory. Each page bears the bill number, including continuation pages.
export async function receiptPdf(sale, issuer, title) {
  const doc = new PDFDocument({ size: 'A4', margin: 0, bufferPages: true, info: { Title: title + ' ' + sale.number } });
  doc.registerFont('regular', font('Regular')).registerFont('bold', font('Bold'));
  const left = 42, right = 553, bottom = 781;
  const columns = [left, 80, 283, 333, 381, 461, right];
  const cancelled = sale.status === 'cancelled';
  const lines = sale.lines ?? [];
  const rule = (x, y, end, y2 = y, width = 0.65) =>
    doc.lineWidth(width).moveTo(x, y).lineTo(end, y2).stroke();
  const style = (bold, size) => doc.font(bold ? 'bold' : 'regular').fontSize(size);
  const text = (value, x, y, width, bold = false, size = 16, align = 'left') =>
    style(bold, size).text(String(value), x, y, { width, align });
  const green = '#39762e';
  const label = (...args) => {
    doc.fillColor(green);
    text(...args);
    doc.fillColor('#171d18');
  };
  doc.strokeColor('#a1aaa0').fillColor('#171d18');
  const when = date(sale.created_at) + '  ' + new Date(sale.created_at).toLocaleTimeString('th-TH', { timeZone: 'Asia/Bangkok' });
  const notes = [];
  if (!cancelled && sale.exchange_until) notes.push('เปลี่ยนไซซ์หรือสีได้ถึงวันที่ ' + date(sale.exchange_until + 'T12:00:00+07:00'));
  if (!cancelled) notes.push('เก็บใบเสร็จเพื่อทำการแลกเปลี่ยนสินค้า');
  let y;
  function header(first) {
    if (!first) doc.addPage();
    label(title, 340, 33, 213, true, 24, 'center');
    rule(340, 67, right);
    const fact = (key, value, top) => {
      label(key, 340, top, 70, true, 15);
      text(value, 411, top, 142, false, 15);
      return doc.y;
    };
    fact('เลขที่', sale.number, 73);
    fact('วันที่', when, 94);
    text(issuer.name, left, 32, 282, true, 21);
    if (first) {
      text(issuer.address, left, doc.y + 3, 275, false, 15);
      text('เลขประจำตัวผู้เสียภาษี ' + issuer.taxId, left, doc.y, 285, false, 15);
      text('โทร ' + issuer.phone, left, doc.y, 280, false, 15);
      y = Math.max(doc.y, fact('ผู้ขาย', sale.seller ?? '-', 115)) + 12;
      rule(340, y, right);
      label('ลูกค้า', left, y + 3, 275, true, 17);
      const buyer = sale.buyer;
      if (buyer) {
        for (const value of [buyer.name, buyer.address, buyer.tax]) {
          if (value) text(value, left, doc.y, 280, value === buyer.name, 15);
        }
      } else {
        text('ลูกค้าทั่วไป', left, doc.y, 280, false, 15);
      }
      const customerEnd = doc.y;
      fact('ชำระโดย', sale.method === 'พร้อมเพย์' ? 'เงินโอน / QR' : sale.method, y + 8);
      fact('หน่วยเงิน', 'บาท', y + 29);
      y = Math.max(customerEnd, doc.y) + 14;
    } else {
      y = 130;
    }
    if (cancelled) {
      text('บิลนี้ยกเลิกแล้ว', left, y, 300, true, 19);
      y += 29;
    }
  }
  function cells(values, top, heading) {
    let end = top;
    values.forEach((value, i) => {
      const width = columns[i + 1] - columns[i] - 8;
      const align = heading ? 'center' : i === 1 ? 'left' : i >= 4 ? 'right' : 'center';
      text(value, columns[i] + 4, top + 3, width, heading, 15, align);
      end = Math.max(end, doc.y + 3);
    });
    return end;
  }
  function table() {
    rule(left, y, right);
    cells(['ลำดับ', 'รายละเอียดสินค้า', 'ไซซ์', 'จำนวน', 'ราคาต่อหน่วย', 'รวมเป็นเงิน'], y, true);
    y += 28;
    rule(left, y, right);
  }
  header(true);
  table();
  const summaryHeight = (cancelled ? 88 : 220) + 22 * Math.min(3, sale.exchanges?.length ?? 0);
  lines.forEach((item, i) => {
    const name = [item.name, item.id, item.color && item.color !== '-' && 'สี' + item.color].filter(Boolean).join(' · ');
    const values = [i + 1, name, item.size || '-', item.qty, baht(item.price), baht(item.net ?? item.price * item.qty)];
    const height = Math.max(...values.map((value, j) =>
      style(false, 15).heightOfString(String(value), { width: columns[j + 1] - columns[j] - 8 }))) + 6;
    if (y + height + (i === lines.length - 1 ? summaryHeight : 0) > bottom) {
      rule(left, y, right);
      header(false);
      table();
    }
    y = cells(values, y, false);
  });
  rule(left, y, right);
  const summaryStart = y + 8;
  label('หมายเหตุ', left, summaryStart, 255, true, 15);
  text(notes.join('\n'), left, summaryStart + 20, 275, false, 14);
  y = summaryStart;
  const totals = [
    ['จำนวนสินค้า', lines.reduce((n, item) => n + item.qty, 0) + ' ชิ้น'],
    ['รวมมูลค่าสินค้า', baht(sale.total)],
    ['รวมทั้งสิ้น (บาท)', baht(sale.total)],
  ];
  totals.forEach(([key, value], i) => {
    if (i === 2) rule(332, y, right);
    label(key, 332, y + 2, 120, true, i === 2 ? 17 : 15, 'right');
    text(value, 457, y + 2, 96, i === 2, i === 2 ? 18 : 15, 'right');
    y += 23;
  });
  y += 7;
  const footer = () => {
    y = 656;
    rule(left, y, right);
    label('ข้อมูลการชำระเงิน', left, y + 8, 130, true);
    for (const [x, name, method] of [[186, 'เงินสด', 'เงินสด'], [280, 'เงินโอน / QR', 'พร้อมเพย์']]) {
      doc.lineWidth(0.8).rect(x, y + 13, 10, 10).stroke();
      if (sale.method === method) {
        doc.save().strokeColor(green).lineWidth(1.6).moveTo(x + 2, y + 17)
          .lineTo(x + 5, y + 21).lineTo(x + 11, y + 11).stroke().restore();
      }
      text(name, x + 16, y + 8, 115, false, 15);
    }
    text('รับเงิน  ' + baht(sale.received) + ' บาท', left, y + 32, 220, false, 15);
    text('เงินทอน  ' + baht(sale.change ?? 0) + ' บาท', 245, y + 32, 175, false, 15);
    text('ขอบคุณที่ใช้บริการ', 415, y + 32, 138, false, 15, 'right');
    rule(left, y + 56, right);
    for (const [x, role] of [[left, 'ผู้จ่ายเงิน'], [337, 'ผู้รับเงิน']]) {
      for (const [offset, w, caption] of [[0, 127, role], [142, 74, 'วันที่']]) {
        rule(x + offset, y + 104, x + offset + w);
        text(caption, x + offset, y + 107, w, false, 14, 'center');
      }
    }
  };
  for (const swap of sale.exchanges ?? []) {
    if (y + 22 > (cancelled ? bottom : 650)) header(false);
    text('เปลี่ยนสินค้า  ' + swap.number + '  ' + date(swap.date), left, y, 500);
    y += 22;
  }
  if (!cancelled) {
    if (y > 650) header(false);
    footer();
  }
  const count = doc.bufferedPageRange().count;
  for (let i = 0; i < count; i++) {
    doc.switchToPage(i);
    text(sale.number + '    หน้า ' + (i + 1) + ' / ' + count, left, 795, right - left, false, 13, 'right');
  }
  doc.end();
  return buffer(doc);
}
