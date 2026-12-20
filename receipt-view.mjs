import { z } from 'zod';

// Data inserted into HTML, including customer-supplied text, must be escaped.
const escapeHtml = v =>
  String(v ?? '').replace(
    /[&<>"']/g,
    c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c],
  );
// Who issues the receipts, as the Revenue Code asks of a receipt (มาตรา 105 ทวิ).
export const ISSUER = {
  name: 'ห้างหุ้นส่วนจำกัด เอฟ.ที.พัฒนา 2556',
  address: '20/1 ถ.วิชยานนท์ ต.ช้างม่อย อ.เมือง จ.เชียงใหม่ 50300',
  taxId: '0503556006443',
  phone: '083-152-1326',
  // An abbreviated tax invoice (มาตรา 86/6) needs the Revenue Department's approval (ภ.พ.06).
  // Until the shop has it, bills are headed as receipts only; set true once approved.
  taxInvoice: false,
};
export const RECEIPT_TITLE = ISSUER.taxInvoice ? 'ใบเสร็จรับเงิน/ใบกำกับภาษีอย่างย่อ' : 'ใบเสร็จรับเงิน';
// The VAT inside a price that already holds it, at 7%, to the satang: 62000 → 4056.
// Kept the same as vatOf in app/lib/receipt_tax.dart.
export const vatOf = satang => Math.round((satang * 7) / 107);
// Nothing is loaded from elsewhere.
// A4 receipt with the issuer and tax number above the item table.
const RECEIPT_STYLE = `
@font-face{font-family:ReceiptThai;src:url(/assets/assets/fonts/THSarabunNew-Regular.ttf);font-weight:400}
@font-face{font-family:ReceiptThai;src:url(/assets/assets/fonts/THSarabunNew-Bold.ttf);font-weight:700}
*{box-sizing:border-box}
body{margin:0;background:#E9ECEF;color:#111;font:16pt/1.1 ReceiptThai,system-ui,sans-serif;-webkit-text-size-adjust:100%}
main{max-width:210mm;margin:auto}
.slip{width:180mm;margin:0 auto 16px;background:white;overflow-wrap:anywhere;font-variant-numeric:tabular-nums}
.c{text-align:center}
h1{font-size:24pt;line-height:1.3;margin:0 0 8px;text-align:center;border-bottom:1px solid #a1aaa0}
h1,.buyer b,.facts>span:nth-child(odd),.totals span:first-child,.payment b,.note b{color:#39762e;font-weight:700;print-color-adjust:exact;-webkit-print-color-adjust:exact}
.status{text-align:center;font-weight:700;font-size:19pt}
.details,.seller{display:grid;grid-template-columns:55% 41%;justify-content:space-between;gap:10px}
.details{margin-bottom:15px}
.seller{margin-bottom:22px}
.seller .facts{border-top:1px solid #a1aaa0;padding-top:8px}
.facts{display:grid;grid-template-columns:auto minmax(0,1fr);align-content:start;gap:5px 13px}
.legal{font-weight:bold;font-size:20pt;margin-bottom:6px}
.buyer b{display:block;font-size:17pt}
.buyer div:first-of-type{font-weight:bold}
.items{width:100%;border-collapse:collapse;table-layout:fixed;font-size:15pt}
.items tr{break-inside:avoid}
.items :is(th,td){padding:7px 5px;text-align:center}
.items th{border-block:1px solid #a1aaa0}
.items th:first-child{width:9%}.items th:nth-child(3){width:10%}.items th:nth-child(4){width:11%}
.items th:nth-child(5){width:15%}.items th:last-child{width:17%}
.items td{vertical-align:top}
.items td:nth-child(2){text-align:left;padding-left:10px}
.items td:nth-child(n+5){text-align:right;padding-right:8px}
.sub:before{content:" · "}
.summary{break-inside:avoid}
.balance{display:grid;grid-template-columns:56% 44%;border-top:1px solid #a1aaa0}
.note{font-size:15pt;padding:8px 8px 8px 0}
.row,.grand{display:grid;grid-template-columns:61.36% 38.64%;text-align:right}
.totals :is(span,strong){padding:6px 7px;align-content:center}
.grand{border-top:1px solid #a1aaa0}
.grand{font-weight:bold}.grand strong{font-size:18pt}
.sign{display:grid;grid-template-columns:42% 42%;justify-content:space-between;margin-top:22px;break-inside:avoid}
.payment{grid-column:1/3;display:flex;flex-wrap:wrap;gap:8px 20px;line-height:1.3;border-block:1px solid #a1aaa0;padding:10px 0}
.box{display:inline-block;vertical-align:middle;width:15px;height:15px;border:1.5px solid;margin-right:8px;position:relative}
.checked:after{content:"";position:absolute;left:4px;bottom:2px;width:5px;height:12px;border:solid;border-width:0 3px 3px 0;transform:rotate(40deg)}
.sign>div:not(.payment){display:grid;grid-template-columns:60% 33%;justify-content:space-between;margin-top:62px}
.signature,.date{text-align:center;border-top:1px solid #a1aaa0;padding-top:5px}
@media screen{main{overflow:auto}.bar{position:sticky;left:0}.slip{box-sizing:content-box;padding:15mm}}
.bar{display:flex;align-items:center;justify-content:center;gap:12px;flex-wrap:wrap;padding:16px;font-size:17px}
.bar p{margin:0}
.bar button{font:inherit;font-size:17pt;font-weight:700;min-height:52px;padding:0 12px;border-radius:12px;border:2px solid #17324D;background:#fff;color:#17324D;cursor:pointer}
.bar button#again{background:#17324D;color:#fff}
@media screen and (max-width:800px){
 main{overflow:visible}
 .bar{position:sticky;top:0;background:#e9ecef;z-index:1;gap:8px;padding:8px}
 .bar p{width:100%;text-align:center}
 .bar button{flex:1;padding:0 5px;min-height:48px}
 .slip{width:auto;padding:16px;line-height:1.2}
 h1{font-size:22pt;margin-bottom:12px}
 .details,.seller,.balance,.sign{display:flex;flex-direction:column;gap:14px}
 .details .facts{order:-1}
 .seller{margin:12px 0}
 .items,.items tbody,.items tr{display:block;width:100%}
 .items thead{display:none}
 .items tbody tr{display:grid;grid-template-columns:auto 1fr 1fr;gap:4px 8px;padding:10px 0;border-bottom:1px solid #bbb}
 .items tbody tr td{padding:0;text-align:left;border:0;font-size:16pt}
 .items td:first-child:after{content:"."}
 .items td:nth-child(2){grid-column:2/4;font-weight:700}
 .items td:nth-child(3){grid-column:2/4}
 .items td:nth-child(3):before{content:"ไซซ์ "}
 .items td:nth-child(4){grid-column:2}
 .items td:nth-child(4):before{content:"จำนวน "}
 .items td:nth-child(5):before{content:"หน่วยละ "}
 .items tbody tr td:last-child{grid-column:2/4;text-align:right;font-weight:700}
 .items td:last-child:before{content:"รวม "}
 .totals{order:-1}.sign{display:grid;grid-template-columns:1fr 1fr}
 .payment{grid-column:1/3}.sign>div:not(.payment){grid-template-columns:56% 40%}
}
@page{size:A4 portrait;margin:15mm}
@media print{
 body{background:#fff}.slip{margin:0;width:100%}.bar{display:none}
 .slip{display:flex;flex-direction:column;min-height:262mm}.summary{flex:1;display:flex;flex-direction:column}.balance{margin-bottom:auto}
 .facts{break-inside:avoid}.items thead{display:table-header-group}
}`;
// Wait for Thai fonts before opening the dialog. Keep the page available for retries.
export const PRINT_SCRIPT = `const go=async()=>{
  await document.fonts.ready;
  print();
};
document.getElementById('again').addEventListener('click',go);
document.getElementById('close').addEventListener('click',()=>close());
if(document.readyState==='complete')go();else addEventListener('load',go);
`;
// Optional details for a single rendering. Never attach buyer data to the sale or URL.
export const receiptBuyer = z.object({
  name: z.string().trim().min(1).max(120).regex(/^[^\p{Cc}\p{Bidi_Control}]+$/u),
  branch: z.string().trim().regex(/^(?:[0-9]{5})?$/).default(''),
  address: z.string().trim().max(240).regex(/^[^\x00-\x08\x0b\x0c\x0e-\x1f\p{Bidi_Control}]*$/u).default(''),
  taxId: z.string().trim().regex(/^(?:[0-9]{13})?$/).default(''),
}).transform(({ name, branch, address, taxId }) => ({
  name: name.replace(/\s+/g, ' ') + (branch === '00000' ? ' (สำนักงานใหญ่ 00000)' : branch ? ' (สาขา ' + branch + ')' : ''),
  address: address.replace(/\s+/g, ' '),
  tax: taxId ? 'เลขประจำตัวผู้เสียภาษี ' + taxId : '',
}));

export function receiptCustomerForm(number, id, csrf) {
  return `<!doctype html><html lang="th"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ข้อมูลลูกค้า ${escapeHtml(number)}</title>
<style>
*{box-sizing:border-box}body{background:#f0f4f8;color:#17222e;font:17px/1.5 system-ui,sans-serif;margin:0}
form{background:white;max-width:540px;padding:22px 18px;margin:auto}
h1{font-size:23px;margin:0}p{color:#45586a;margin:8px 0;font-size:16px}
label{display:block;font-weight:600;margin-top:16px}
input,textarea,button{display:block;font:inherit;font-weight:400;border:1px solid #65788d;border-radius:10px;width:100%;padding:11px;margin-top:5px}
button{background:#11569a;color:white;font-weight:600;cursor:pointer;margin-top:16px}
button+button{color:#11569a;background:white;margin-top:10px}
</style></head><body><form method="post" action="/print/${id}/pdf" target="_blank" rel="noopener" autocomplete="off">
<h1>ข้อมูลลูกค้า · ${escapeHtml(number)}</h1>
<p>ข้อมูลนี้ใช้เฉพาะการพิมพ์หรือสร้าง PDF ครั้งนี้ ระบบจะไม่บันทึกไว้ในบิล</p>
<input type="hidden" name="csrf" value="${escapeHtml(csrf)}">
<label>ชื่อลูกค้าหรือบริษัท<input name="name" maxlength="120" required></label>
<label>รหัสสาขา (ถ้ามี)<input name="branch" inputmode="numeric" pattern="[0-9]{5}" maxlength="5" title="กรอกรหัสสาขา 5 หลัก" placeholder="สำนักงานใหญ่ กรอก 00000"></label>
<label>ที่อยู่ (ถ้ามี)<textarea name="address" rows="3" maxlength="240"></textarea></label>
<label>เลขประจำตัวผู้เสียภาษี (ถ้ามี)<input name="taxId" inputmode="numeric" pattern="[0-9]{13}" maxlength="13" title="กรอกตัวเลข 13 หลัก" placeholder="ตัวเลข 13 หลัก"></label>
<button type="submit">สร้าง PDF</button><button type="submit" formaction="/print/${id}">พิมพ์ใบเสร็จ</button>
</form></body></html>`;
}

// The page to print a bill on (owner, 2026-12-18: the shop prints the bill instead of showing a
// QR code). Without a bill [missing] says why; that page has no buttons and prints nothing.
export function receiptPage(s, { missing = 'ไม่มีบิลนี้ในระบบ' } = {}) {
  const page = inner =>
    '<!doctype html><html lang="th"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">' +
    `<meta name="robots" content="noindex"><title>ใบเสร็จ F.T. พัฒนา${s ? ' ' + escapeHtml(s.number) : ''}</title><style>${RECEIPT_STYLE}</style>` +
    (s ? '<script src="/print.js" defer></script>' : '') +
    '</head><body><main>' +
    (s ? '<div class="bar"><p>เลือกกระดาษ A4 แนวตั้ง</p><button id="again" type="button">พิมพ์อีกครั้ง</button><button id="close" type="button">ปิดหน้านี้</button></div>' : '') +
    `<div class="slip">${inner}</div></main></body></html>`;
  const issuer =
    `<div class="issuer"><div class="legal">${escapeHtml(ISSUER.name)}</div>` +
    `<div class="addr">${ISSUER.address.split(' อ.').map(escapeHtml).join('<br>อ.')}<br>` +
    `เลขประจำตัวผู้เสียภาษี ${ISSUER.taxId}<br>โทร ${ISSUER.phone}</div></div>`;
  if (!s)
    return page(`${issuer}<h1>ไม่พบใบเสร็จ</h1><p class="c">${escapeHtml(missing)}</p>`);
  const money = v => (v / 100).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const when = new Date(s.created_at).toLocaleString('th-TH', {
    timeZone: 'Asia/Bangkok',
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  });
  const lines = s.lines ?? [];
  const slipDate = d =>
    new Date(d).toLocaleString('th-TH', { timeZone: 'Asia/Bangkok', day: '2-digit', month: '2-digit', year: 'numeric' });
  // An exchange made from this bill is one more line of the facts, in the same type.
  const swaps = (s.exchanges ?? [])
    .map(e => `<span>เปลี่ยนสินค้า:</span><span>${escapeHtml(e.number)} · ${escapeHtml(slipDate(e.date))}</span>`)
    .join('');
  const pieces = lines.reduce((a, l) => a + l.qty, 0);
  const items = lines
    .map((l, i) => {
      const sub = [
        l.id,
        l.color && l.color !== '-' && `สี${l.color}`,
      ]
        .filter(Boolean)
        .join(' · ');
      return (
        `<tr><td>${i + 1}</td><td>${escapeHtml(l.name)}` +
        (sub ? `<span class="sub">${escapeHtml(sub)}</span>` : '') +
        `</td><td>${escapeHtml(l.size || '-')}</td><td>${l.qty}</td><td>${money(l.price)}</td><td>${money(l.net ?? l.price * l.qty)}</td></tr>`
      );
    })
    .join('');
  const cancelled = s.status === 'cancelled';
  const buyer = s.buyer
    ? '<div class="buyer"><b>ลูกค้า</b>' +
      [s.buyer.name, s.buyer.address, s.buyer.tax].filter(Boolean).map(line => `<div>${escapeHtml(line)}</div>`).join('') +
      '</div>'
    : '<div class="buyer"><b>ลูกค้า</b><div>ลูกค้าทั่วไป</div></div>';
  const paymentBox = (method, label) =>
    `<div><span class="box${s.method === method ? ' checked' : ''}"></span>${label}` +
    (s.method === method ? ` &nbsp; ${money(s.received)} บาท` : '') + '</div>';
  const signature = role => `<div><div class="signature">${role}</div><div class="date">วันที่</div></div>`;
  return page(
    `<div class="details">${issuer}<div><h1>${RECEIPT_TITLE}</h1><div class="facts">` +
      `<span>เลขที่ใบเสร็จ:</span><b>${escapeHtml(s.number)}</b>` +
      `<span>วันที่ขาย:</span><span>${escapeHtml(when)}</span>` +
      `<span>พนักงานขาย:</span><span>${escapeHtml(s.seller ?? '')}</span>${swaps}</div></div></div>` +
      (cancelled ? '<div class="status"><span class="void">บิลนี้ยกเลิกแล้ว</span></div>' : '') +
      `<div class="seller">${buyer}<div class="facts"><span>ชำระโดย:</span><span>${escapeHtml(s.method === 'พร้อมเพย์' ? 'เงินโอน / QR' : s.method)}</span>` +
      '<span>หน่วยเงิน:</span><span>บาท</span></div></div>' +
      '<div class="lines"><table class="items"><thead><tr><th>ลำดับ</th><th>รายละเอียดสินค้า</th>' +
      '<th>ไซซ์</th><th>จำนวน</th><th>ราคา<br>ต่อหน่วย</th>' +
      `<th>รวมเป็นเงิน</th></tr></thead><tbody>${items}` +
      '</tbody></table></div>' +
      '<div class="summary"><div class="balance"><div class="note"><b>หมายเหตุ</b>' +
      (cancelled || !s.exchange_until
        ? ''
        : `<br>เปลี่ยนไซซ์หรือสีได้ถึงวันที่ ${escapeHtml(slipDate(`${s.exchange_until}T12:00:00+07:00`))}`) +
      (cancelled ? '' : '<br>เก็บใบเสร็จเพื่อทำการแลกเปลี่ยนสินค้า') +
      '</div><div class="totals">' +
      `<div class="row"><span>จำนวนสินค้า</span><span>${pieces} ชิ้น</span></div>` +
      `<div class="row"><span>รวมมูลค่าสินค้า</span><span>${money(s.total)}</span></div>` +
      `<div class="grand"><span>รวมทั้งสิ้น (บาท)</span><strong>${money(s.total)}</strong></div></div></div>` +
      (cancelled ? '' :
        '<div class="sign"><div class="payment"><b>ข้อมูลการชำระเงิน</b>' +
        paymentBox('เงินสด', 'เงินสด') + paymentBox('พร้อมเพย์', 'เงินโอน / QR') +
        `<div>เงินทอน ${money(s.change ?? 0)} บาท</div>ขอบคุณที่ใช้บริการ</div>` +
        signature('ผู้จ่ายเงิน') + signature('ผู้รับเงิน') + '</div>') +
      '</div>',
  );
}
