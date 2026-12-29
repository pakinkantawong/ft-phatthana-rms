// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   หัวเรื่องของทุกบิล: ใบเสร็จรับเงิน จนกว่าร้านได้อนุมัติ ภ.พ.06 จึงเป็น ใบเสร็จรับเงิน/ใบกำกับภาษีอย่างย่อ (มาตรา 86/6)
// │   และการถอด VAT 7% ออกจากราคาที่รวม VAT แล้ว (คิดแบบเดียวกับ vatOf ใน backend/app.mjs)
// └────────────────────────────────────────────────────────────

/// Whether the shop may issue abbreviated tax invoices: it needs the Revenue
/// Department's approval (ภ.พ.06) first. Kept the same as ISSUER.taxInvoice in
/// backend/app.mjs.
const taxInvoiceApproved = false;

/// The heading of every bill: a receipt, and an abbreviated tax invoice once
/// approved.
const receiptTitle = taxInvoiceApproved
    ? 'ใบเสร็จรับเงิน/ใบกำกับภาษีอย่างย่อ'
    : 'ใบเสร็จรับเงิน';

/// The VAT inside a price that already holds it, at 7%, to the satang:
/// 62000 → 4056. Kept the same as vatOf in backend/app.mjs.
int vatOf(int satang) => (satang * 7 / 107).round();
