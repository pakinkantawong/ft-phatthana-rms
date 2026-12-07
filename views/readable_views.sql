-- Read-only views for people, not for the API. They store nothing: this file drops and
-- rebuilds both schemas every time it is applied (migrate.mjs does that after every
-- migration), so the working tables in "public" can keep changing underneath them.
--   report : everyday questions with Thai column headings (open in the Neon console).
--   se02   : the same data under the entity and attribute names of the SE02 ER diagrams.
-- Money is stored in satang; the report views show baht.

DROP SCHEMA IF EXISTS report CASCADE;
DROP SCHEMA IF EXISTS se02 CASCADE;
CREATE SCHEMA report;
CREATE SCHEMA se02;

-- ------------------------------------------------------------------ report (Thai headings)
CREATE VIEW report."สินค้าคงเหลือ" AS
SELECT coalesce(k.name,'') AS "หมวดหมู่", p.name AS "ชื่อสินค้า", p.color AS "สี", p.size AS "ไซซ์",
  p.id AS "รหัสสินค้า", (p.price/100.0)::numeric(12,2) AS "ราคาขาย (บาท)",
  s.quantity AS "เชลฟ์", b.quantity AS "กล่อง", s.quantity+b.quantity AS "รวม",
  p.threshold AS "จุดเตือนเชลฟ์", p.box_threshold AS "จุดเตือนกล่อง",
  CASE WHEN s.quantity=0 THEN 'หมด' WHEN s.quantity<=p.threshold THEN 'ใกล้หมด' ELSE 'ปกติ' END AS "สถานะเชลฟ์",
  CASE WHEN b.quantity=0 THEN 'หมด' WHEN b.quantity<=p.box_threshold THEN 'ใกล้หมด' ELSE 'ปกติ' END AS "สถานะกล่อง"
FROM products p
JOIN stock b ON b.product_id=p.id AND b.location='box'
JOIN stock s ON s.product_id=p.id AND s.location='shelf'
JOIN product_models m ON m.id=p.model_id
LEFT JOIN product_categories k ON k.id=m.category_id
WHERE p.deleted_at IS NULL
ORDER BY 1,2,3,4;

CREATE VIEW report."บิลขาย" AS
SELECT 'FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0') AS "เลขบิล",
  to_char(s.created_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลาขาย",
  s.actor_name AS "ผู้ขาย", s.method AS "ช่องทางชำระ",
  (s.total/100.0)::numeric(12,2) AS "ยอดรวม (บาท)", (s.received/100.0)::numeric(12,2) AS "รับเงิน (บาท)",
  (s.change/100.0)::numeric(12,2) AS "เงินทอน (บาท)",
  CASE s.status WHEN 'cancelled' THEN 'ยกเลิกแล้ว' ELSE 'ปกติ' END AS "สถานะ"
FROM sales s ORDER BY s.number DESC;

CREATE VIEW report."รายการในบิล" AS
SELECT 'FT-'||lpad(s.number::text,greatest(5,length(s.number::text)),'0') AS "เลขบิล",
  i.name AS "ชื่อสินค้า", i.color AS "สี", i.size AS "ไซซ์", i.product_id AS "รหัสสินค้า",
  i.quantity AS "จำนวน", (i.price/100.0)::numeric(12,2) AS "ราคาต่อชิ้น (บาท)", (i.net/100.0)::numeric(12,2) AS "ยอดสุทธิ (บาท)",
  CASE i.location WHEN 'box' THEN 'กล่อง' ELSE 'เชลฟ์' END AS "หยิบจาก"
FROM sale_items i JOIN sales s ON s.id=i.sale_id ORDER BY s.number DESC, i.product_id;

CREATE VIEW report."ยอดขายรายวัน" AS
SELECT (s.created_at AT TIME ZONE 'Asia/Bangkok')::date AS "วันที่", s.method AS "ช่องทางชำระ",
  count(*)::integer AS "จำนวนบิล", (sum(s.total)/100.0)::numeric(14,2) AS "ยอดขาย (บาท)"
FROM sales s WHERE s.status='active' GROUP BY 1,2 ORDER BY 1 DESC, 2;

CREATE VIEW report."ความเคลื่อนไหวสต็อก" AS
SELECT to_char(m.created_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลา", m.type AS "ประเภท",
  p.name AS "ชื่อสินค้า", p.color AS "สี", p.size AS "ไซซ์", m.product_id AS "รหัสสินค้า", m.quantity AS "จำนวน",
  CASE m.location WHEN 'box' THEN 'กล่อง' ELSE 'เชลฟ์' END AS "ตำแหน่ง", m.balance AS "คงเหลือหลังรายการ", m.reference AS "เอกสารอ้างอิง", u.name AS "ผู้ทำรายการ"
FROM movements m JOIN products p ON p.id=m.product_id JOIN users u ON u.id=m.actor ORDER BY m.id DESC;

CREATE VIEW report."ใบรับสินค้าเข้า" AS
SELECT 'GR-'||lpad(g.number::text,5,'0') AS "เลขที่ใบรับ",
  to_char(g.received_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลารับ", u.name AS "ผู้รับ",
  s.name AS "ผู้ขาย", g.supplier_invoice_no AS "เลขที่บิลผู้ขาย", p.name AS "ชื่อสินค้า", p.color AS "สี", p.size AS "ไซซ์", i.product_id AS "รหัสสินค้า",
  CASE i.location WHEN 'box' THEN 'กล่อง' ELSE 'เชลฟ์' END AS "เก็บที่", i.quantity AS "จำนวน",
  (i.unit_cost/100.0)::numeric(12,2) AS "ราคาซื้อต่อชิ้น (บาท)", (i.unit_cost*i.quantity/100.0)::numeric(12,2) AS "รวม (บาท)",
  (g.total_cost/100.0)::numeric(12,2) AS "ยอดทั้งใบ (บาท)", CASE WHEN ((SELECT coalesce(sum(x.amount),0) FROM supplier_payments x WHERE x.receipt_id=g.id AND x.cancelled_at IS NULL)+(SELECT coalesce(sum(x.amount),0) FROM claim_settlements x WHERE x.deduct_receipt_id=g.id AND x.cancelled_at IS NULL))<=0 THEN 'ยังไม่จ่าย' WHEN ((SELECT coalesce(sum(x.amount),0) FROM supplier_payments x WHERE x.receipt_id=g.id AND x.cancelled_at IS NULL)+(SELECT coalesce(sum(x.amount),0) FROM claim_settlements x WHERE x.deduct_receipt_id=g.id AND x.cancelled_at IS NULL))<g.total_cost THEN 'จ่ายบางส่วน' ELSE 'จ่ายครบ' END AS "การจ่ายเงิน",
  CASE WHEN g.cancelled_at IS NULL THEN 'ปกติ' ELSE 'ยกเลิกแล้ว' END AS "สถานะ"
FROM goods_receipt_items i JOIN goods_receipts g ON g.id=i.receipt_id LEFT JOIN suppliers s ON s.id=g.supplier_id
JOIN products p ON p.id=i.product_id JOIN users u ON u.id=g.received_by ORDER BY g.number DESC, i.product_id;

CREATE VIEW report."ผู้ขาย" AS
SELECT s.code AS "รหัสผู้ขาย", s.name AS "ชื่อผู้ขาย", s.contact_name AS "ผู้ติดต่อ", s.phone AS "โทรศัพท์", s.address AS "ที่อยู่",
  CASE WHEN s.active THEN 'ใช้งาน' ELSE 'ปิดใช้งาน' END AS "สถานะ",
  (SELECT (coalesce(sum(g.total_cost),0)/100.0)::numeric(12,2) FROM goods_receipts g WHERE g.supplier_id=s.id AND g.cancelled_at IS NULL) AS "ยอดรับสินค้า (บาท)",
  (SELECT (coalesce(sum(x.amount),0)/100.0)::numeric(12,2) FROM supplier_payments x WHERE x.supplier_id=s.id AND x.cancelled_at IS NULL) AS "จ่ายแล้ว (บาท)",
  (SELECT (coalesce(sum(x.amount),0)/100.0)::numeric(12,2) FROM claim_settlements x JOIN goods_receipts g ON g.id=x.deduct_receipt_id
    WHERE g.supplier_id=s.id AND x.cancelled_at IS NULL) AS "หักบิลจากเคลม (บาท)"
FROM suppliers s ORDER BY s.code;

-- The week's handover of money to the manager, with what became of it.
CREATE VIEW report."ส่งมอบเงินรายสัปดาห์" AS
SELECT 'WK-'||lpad(w.number::text,5,'0') AS "เลขที่ส่งมอบ", w.week_start AS "สัปดาห์เริ่ม (อาทิตย์)", w.week_end AS "สิ้นสุด (เสาร์)",
  (w.total_sales/100.0)::numeric(12,2) AS "ยอดขาย (บาท)", (w.total_cost/100.0)::numeric(12,2) AS "ต้นทุนขาย (บาท)", (w.gross_profit/100.0)::numeric(12,2) AS "กำไรขั้นต้น (บาท)",
  (w.drawer_cash/100.0)::numeric(12,2) AS "เงินในลิ้นชักตอนส่งมอบ (บาท)", (w.expected_handover/100.0)::numeric(12,2) AS "ควรส่งมอบ (บาท)",
  (w.handed_amount/100.0)::numeric(12,2) AS "ส่งมอบจริง (บาท)", w.receiver_name AS "ผู้รับเงิน", h.name AS "ผู้ส่งมอบ",
  to_char(w.handed_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลาส่งมอบ", k.name AS "ผู้จัดการที่ยืนยัน",
  ((SELECT coalesce(sum(m.amount),0) FROM manager_settlements m WHERE m.weekly_summary_id=w.id)/100.0)::numeric(12,2) AS "หักชดเชยผู้จัดการ (บาท)",
  ((SELECT coalesce(sum(d.amount),0) FROM bank_deposits d WHERE d.weekly_summary_id=w.id AND d.cancelled_at IS NULL)/100.0)::numeric(12,2) AS "นำฝากแล้ว (บาท)",
  CASE WHEN w.cancelled_at IS NOT NULL THEN 'ยกเลิกแล้ว' WHEN w.confirmed_at IS NOT NULL THEN 'ผู้จัดการยืนยันแล้ว' ELSE 'รอผู้จัดการยืนยัน' END AS "สถานะ"
FROM weekly_summaries w JOIN users h ON h.id=w.handed_by LEFT JOIN users k ON k.id=w.confirmed_by ORDER BY w.week_start DESC, w.number DESC;

-- Transfers through the shop's QR (SRS T02 F-08), with the slip a person checked and the result.
CREATE VIEW report."รายการโอนและสลิป" AS
SELECT t.reference AS "เลขอ้างอิง", to_char(t.created_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลาเริ่ม", u.name AS "ผู้เริ่ม",
  (t.amount/100.0)::numeric(12,2) AS "ยอดที่ต้องโอน (บาท)",
  CASE t.status WHEN 'AWAITING_SLIP' THEN 'รอหลักฐาน' WHEN 'TO_REVIEW' THEN 'รอตรวจ' WHEN 'NEEDS_FIX' THEN 'ต้องแก้ไข'
    WHEN 'CONFIRMED' THEN 'ยืนยันแล้ว (ตรวจด้วยคน)' ELSE 'ยกเลิก' END AS "สถานะ",
  to_char(x.transferred_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลาโอนตามสลิป", x.reference_no AS "เลขอ้างอิงในสลิป",
  to_char(t.confirmed_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลายืนยัน", cu.name AS "ผู้ยืนยัน",
  (SELECT 'FT-'||lpad(s.number::text,5,'0') FROM sales s WHERE s.id=t.sale_id) AS "บิล",
  (SELECT 'EX-'||lpad(e.number::text,5,'0') FROM exchanges e WHERE e.id=t.exchange_id) AS "การเปลี่ยนสินค้า",
  (coalesce((SELECT sum(a.amount) FROM payment_allocations a WHERE a.payment_id=t.payment_record_id AND a.account='unallocated'),0)/100.0)::numeric(12,2) AS "เงินที่ยังไม่ได้ออกบิลหรือคืน (บาท)"
FROM transfer_payments t JOIN users u ON u.id=t.created_by LEFT JOIN users cu ON cu.id=t.confirmed_by
LEFT JOIN transfer_slips x ON x.transfer_id=t.id AND x.result='PASS' ORDER BY t.number DESC;

-- Payments asked of the payment gateway before 2.17.0 (history; no gateway is used since).
CREATE VIEW report."ชำระผ่าน QR" AS
SELECT g.internal_ref AS "เลขอ้างอิง", to_char(g.created_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลาสร้าง", u.name AS "ผู้สร้าง",
  (g.amount/100.0)::numeric(12,2) AS "ยอดที่ต้องรับ (บาท)",
  CASE g.status WHEN 'PENDING' THEN 'รอชำระ' WHEN 'SUCCEEDED' THEN 'ชำระสำเร็จ' WHEN 'FAILED' THEN 'ชำระไม่สำเร็จ' WHEN 'EXPIRED' THEN 'หมดอายุ'
    WHEN 'CANCELLED' THEN 'ยกเลิก' ELSE 'ยังไม่ทราบผล' END AS "สถานะการชำระ",
  to_char(g.paid_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "ชำระเมื่อ",
  (SELECT 'FT-'||lpad(s.number::text,5,'0') FROM sales s WHERE s.id=g.sale_id) AS "บิล",
  (coalesce((SELECT sum(a.amount) FROM payment_allocations a WHERE a.payment_id=g.payment_record_id AND a.account='unallocated'),0)/100.0)::numeric(12,2) AS "เงินที่ยังไม่ได้ออกบิลหรือคืน (บาท)",
  g.provider AS "ผู้ให้บริการ"
FROM gateway_payments g JOIN users u ON u.id=g.created_by ORDER BY g.number DESC;

-- Claims sent to suppliers, one line per item, with where the claim stands.
CREATE VIEW report."เคลมผู้ขาย" AS
SELECT 'CL-'||lpad(k.number::text,5,'0') AS "เลขที่เคลม", to_char(k.requested_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลาขอเคลม",
  s.name AS "ผู้ขาย", coalesce('GR-'||lpad(g.number::text,5,'0'),'ไม่มีใบรับ') AS "บิลซื้อเดิม (ใบรับ)", k.reason AS "เหตุผล",
  p.name AS "ชื่อสินค้า", p.color AS "สี", p.size AS "ไซซ์", i.product_id AS "รหัสสินค้า",
  CASE i.location WHEN 'box' THEN 'กล่อง' ELSE 'เชลฟ์' END AS "หยิบจาก", i.quantity AS "จำนวน",
  (i.unit_cost/100.0)::numeric(12,2) AS "ราคาซื้อต่อชิ้น (บาท)", (k.total_cost/100.0)::numeric(12,2) AS "มูลค่าเคลมทั้งใบ (บาท)",
  ((SELECT coalesce(sum(x.amount),0) FROM claim_settlements x WHERE x.claim_id=k.id AND x.cancelled_at IS NULL)/100.0)::numeric(12,2) AS "ได้คืนแล้ว (บาท)",
  CASE k.status WHEN 'REQUESTED' THEN 'รออนุมัติ' WHEN 'APPROVED' THEN 'อนุมัติแล้ว รอส่งคืน' WHEN 'REJECTED' THEN 'ไม่อนุมัติ'
    WHEN 'SHIPPED' THEN 'ส่งคืนแล้ว รอผลเคลม' ELSE 'ปิดเคลมแล้ว' END AS "สถานะ",
  r.name AS "ผู้ขอ", d.name AS "ผู้ตัดสิน", CASE WHEN k.evidence_id IS NULL THEN 'ไม่มี' ELSE 'มี' END AS "รูปของที่เสีย"
FROM supplier_claim_items i JOIN supplier_claims k ON k.id=i.claim_id JOIN suppliers s ON s.id=k.supplier_id
LEFT JOIN goods_receipts g ON g.id=i.receipt_id JOIN products p ON p.id=i.product_id JOIN users r ON r.id=k.requested_by
LEFT JOIN users d ON d.id=k.decided_by ORDER BY k.number DESC, i.product_id;

CREATE VIEW report."จ่ายเงินผู้ขาย" AS
SELECT 'SP-'||lpad(x.number::text,5,'0') AS "เลขที่จ่าย", to_char(x.paid_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลาจ่าย",
  s.name AS "ผู้ขาย", 'GR-'||lpad(g.number::text,5,'0') AS "จ่ายสำหรับใบรับ", (x.amount/100.0)::numeric(12,2) AS "จำนวนเงิน (บาท)",
  CASE x.channel WHEN 'drawer' THEN 'เงินสดจากลิ้นชัก' WHEN 'transfer' THEN 'โอนจากบัญชีร้าน' ELSE 'ช่องทางอื่น' END AS "ช่องทาง",
  x.reference_no AS "เลขอ้างอิง", u.name AS "ผู้บันทึก", CASE WHEN x.cancelled_at IS NULL THEN 'ปกติ' ELSE 'ยกเลิกแล้ว' END AS "สถานะ"
FROM supplier_payments x JOIN suppliers s ON s.id=x.supplier_id JOIN goods_receipts g ON g.id=x.receipt_id JOIN users u ON u.id=x.recorded_by
ORDER BY x.number DESC;

-- The rounds that have been counted: the latest count of each day (the system closes a round at 17:00).
CREATE VIEW report."รอบวัน" AS
SELECT to_char(k.business_date,'YYYY-MM-DD') AS "รอบวัน",
  to_char(k.business_date,'YYYY-MM-DD')||' 17:00' AS "ระบบปิดรอบเมื่อ",
  (k.expected_cash/100.0)::numeric(12,2) AS "เงินสดตามบันทึก (บาท)", (k.counted_cash/100.0)::numeric(12,2) AS "เงินสดที่นับได้ (บาท)",
  (k.difference/100.0)::numeric(12,2) AS "ผลต่าง (บาท)",
  to_char(k.created_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "นับเมื่อ", n.name AS "ผู้นับ",
  to_char(k.confirmed_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "ผู้จัดการยืนยันเมื่อ", f.name AS "ผู้ยืนยัน",
  CASE WHEN k.confirmed_at IS NULL THEN 'นับแล้ว รอผู้จัดการยืนยัน' ELSE 'ยืนยันแล้ว' END AS "สถานะ", k.revision AS "นับกี่ครั้ง"
FROM daily_closes k JOIN users n ON n.id=k.actor LEFT JOIN users f ON f.id=k.confirmed_by
WHERE k.revision=(SELECT max(x.revision) FROM daily_closes x WHERE x.business_date=k.business_date) ORDER BY k.business_date DESC;

CREATE VIEW report."เงินเข้าออกลิ้นชัก" AS
SELECT to_char(m.business_date,'YYYY-MM-DD') AS "วันขาย",
  to_char(m.created_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลา",
  CASE m.type WHEN 'opening' THEN 'เงินต้น (นับ)' WHEN 'in' THEN 'เงินเข้า' ELSE 'เงินออก' END AS "ประเภท",
  (CASE m.type WHEN 'out' THEN -m.amount ELSE m.amount END/100.0)::numeric(12,2) AS "จำนวน (บาท)",
  m.reason AS "เหตุผล", m.reference AS "เอกสารอ้างอิง", u.name AS "ผู้ทำรายการ",
  CASE WHEN m.adjustment THEN 'ปรับยอดให้ตรงเงินจริง' ELSE '' END AS "ปรับยอด",
  CASE WHEN m.reverses IS NOT NULL THEN 'เป็นรายการยกเลิก'
       WHEN EXISTS(SELECT 1 FROM cash_movements x WHERE x.reverses=m.id) THEN 'ถูกยกเลิกแล้ว' ELSE 'ปกติ' END AS "สถานะ"
FROM cash_movements m JOIN users u ON u.id=m.actor ORDER BY m.id DESC;

CREATE VIEW report."ประวัติราคา" AS
SELECT to_char(h.created_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลา",
  p.name AS "ชื่อสินค้า", p.color AS "สี", p.size AS "ไซซ์", h.product_id AS "รหัสสินค้า",
  (h.old_price/100.0)::numeric(12,2) AS "ราคาเดิม (บาท)", (h.price/100.0)::numeric(12,2) AS "ราคาใหม่ (บาท)",
  coalesce(u.name,'ข้อมูลเริ่มต้น') AS "ผู้แก้", h.reason AS "เหตุผล"
FROM price_history h JOIN products p ON p.id=h.product_id LEFT JOIN users u ON u.id=h.actor ORDER BY h.id DESC;

CREATE VIEW report."ผู้ใช้งาน" AS
SELECT u.username AS "รหัสพนักงาน", u.name AS "ชื่อที่แสดง",
  CASE u.role WHEN 'manager' THEN 'ผู้จัดการ' ELSE 'พนักงาน' END AS "สิทธิ์",
  CASE WHEN NOT u.active THEN 'ปิดบัญชี' WHEN u.locked_until>now() THEN 'พักชั่วคราว' ELSE 'ใช้งาน' END AS "สถานะ"
FROM users u ORDER BY u.username;

CREATE VIEW report."ประวัติการทำรายการ" AS
SELECT to_char(a.created_at AT TIME ZONE 'Asia/Bangkok','YYYY-MM-DD HH24:MI') AS "วันเวลา", CASE a.actor_type WHEN 'GATEWAY' THEN 'Payment Gateway' WHEN 'SYSTEM' THEN 'ระบบ' ELSE u.name END AS "ผู้ทำรายการ",
  a.action AS "รายการ", a.reference AS "เอกสารอ้างอิง", a.details AS "รายละเอียด"
FROM audit_logs a LEFT JOIN users u ON u.id=a.actor ORDER BY a.id DESC;

-- ------------------------------------------------------------------ se02 (names of the ER diagrams)
-- Attributes the system does not store are left out; docs/DATABASE.md lists every difference.
-- Password hashes and evidence image bytes are deliberately not exposed in any view.

-- ERD 1
CREATE VIEW se02."Role" AS
SELECT * FROM (VALUES ('staff','พนักงาน','ขาย รับสินค้า ย้ายสินค้า ขอเปลี่ยนสินค้า ตรวจนับ'),
  ('manager','ผู้จัดการ','ทำงานแทนพนักงานได้ทั้งหมด และอนุมัติ จัดการสินค้า บัญชี ปิดวัน')) AS r("ID","RoleName","Description");
CREATE VIEW se02."User" AS
SELECT id AS "ID", role AS "Role_ID", username AS "Username", name AS "FullName", active AS "IsActive" FROM users;
CREATE VIEW se02."AuditLog" AS
SELECT id AS "ID", actor AS "User_ID", action AS "ActionType", reference AS "ReferenceNo", created_at AS "ActionDateTime",
  actor_type AS "ActorType", source_event AS "SourceEventRef", details AS "Details" FROM audit_logs;
CREATE VIEW se02."RequestLog" AS
SELECT key AS "ID", user_id AS "CreatedBy", key AS "RequestKey", fingerprint AS "RequestHash",
  'completed'::text AS "Status", response->>'id' AS "ResultRef", created_at AS "CreatedDateTime" FROM requests;
CREATE VIEW se02."CashMovement" AS
SELECT id AS "ID", business_date AS "BusinessDate", actor AS "CreatedBy", type AS "MovementType", amount AS "Amount",
  reason AS "Reason", created_at AS "MovementDateTime", reference AS "ReferenceDoc", adjustment AS "IsAdjustment",
  reverses AS "ReversesMovement_ID", kind AS "MovementKind",
  (SELECT w.id FROM weekly_summaries w WHERE 'WK-'||lpad(w.number::text,5,'0')=cash_movements.reference) AS "WeeklySummary_ID" FROM cash_movements;
-- ERD 1 of SE02 v.3. A week whose money has not been handed over yet has no row here.
CREATE VIEW se02."WeeklySummary" AS
SELECT id AS "ID", handed_by AS "HandedBy", confirmed_by AS "ConfirmedBy", week_start AS "WeekStartDate", week_end AS "WeekEndDate",
  total_sales AS "TotalSales", total_cost AS "TotalCost", gross_profit AS "GrossProfit", expected_handover AS "ExpectedHandover",
  handed_amount AS "HandedAmount", receiver_name AS "ReceiverName", handed_at AS "HandoverDateTime",
  CASE WHEN cancelled_at IS NOT NULL THEN 'CANCELLED' WHEN confirmed_at IS NOT NULL THEN 'CONFIRMED' ELSE 'HANDED' END AS "Status",
  confirmed_at AS "ConfirmedDateTime", 'WK-'||lpad(number::text,5,'0') AS "HandoverNo" FROM weekly_summaries;
CREATE VIEW se02."BankDeposit" AS
SELECT id AS "ID", weekly_summary_id AS "WeeklySummary_ID", recorded_by AS "RecordedBy", amount AS "Amount", deposited_on AS "DepositDate",
  nullif(reference_no,'') AS "ReferenceNo", evidence_id AS "EvidenceRef", cancelled_at AS "CancelledDateTime" FROM bank_deposits;
-- ERD 1 of SE02 v.3. A day that nobody has counted yet has no row here: it is AUTO_CLOSED by rule.
CREATE VIEW se02."DailyClose" AS
SELECT id AS "ID", actor AS "CountedBy", confirmed_by AS "ConfirmedBy", business_date AS "BusinessDate",
  (business_date + time '17:00') AT TIME ZONE 'Asia/Bangkok' AS "AutoClosedDateTime", expected_cash AS "ExpectedCash",
  counted_cash AS "CountedCash", created_at AS "CountedDateTime", difference AS "Difference", confirmed_at AS "ConfirmedDateTime",
  CASE WHEN confirmed_at IS NULL THEN 'COUNTED' ELSE 'CONFIRMED' END AS "Status", revision AS "RevisionNo" FROM daily_closes;
CREATE VIEW se02."DailyCloseItem" AS
SELECT close_id AS "DailyClose_ID", category AS "ItemType", method AS "PaymentChannelSnapshot", count AS "Count", amount AS "AmountSnapshot" FROM daily_close_items;

-- ERD 2
CREATE VIEW se02."Sale" AS
SELECT id AS "ID", actor AS "SoldBy", 'FT-'||lpad(number::text,greatest(5,length(number::text)),'0') AS "BillNo",
  created_at AS "SaleDateTime", recorded_at AS "RecordedDateTime", method AS "PaymentChannel",
  subtotal AS "GrossAmount", total AS "NetAmount", status AS "Status",
  coalesce(business_date,(created_at AT TIME ZONE 'Asia/Bangkok')::date) AS "BusinessDate" FROM sales;
CREATE VIEW se02."SaleItem" AS
SELECT i.sale_id AS "Sale_ID", i.product_id AS "SKU_ID", i.location AS "Location_ID", i.quantity AS "Quantity",
  h.quantity AS "HeldQuantity", i.price AS "ListPrice", i.price*i.quantity-i.net AS "DiscountAmount",
  concat_ws(' ',i.name,nullif(i.color,''),nullif(i.size,'')) AS "ItemSnapshot", i.net AS "LineNetAmount", h.net AS "RemainingNetAmount"
FROM sale_items i LEFT JOIN holdings h ON h.sale_id=i.sale_id AND h.product_id=i.product_id;
CREATE VIEW se02."SaleCancellation" AS
SELECT id AS "ID", sale_id AS "Sale_ID", actor AS "ApprovedBy", reason AS "Reason", created_at AS "CancelledDateTime" FROM sale_cancellations;
CREATE VIEW se02."SaleCancellationItem" AS
SELECT cancellation_id AS "SaleCancellation_ID", product_id AS "SKU_ID", location AS "ReturnLocation_ID", quantity AS "Quantity" FROM sale_cancellation_items;

-- ERD 3
CREATE VIEW se02."PaymentAttempt" AS
SELECT a.id AS "ID", s.id AS "Sale_ID", a.actor AS "CreatedBy", a.request_key AS "RequestKey", a.created_at AS "CreatedDateTime"
FROM payment_attempts a LEFT JOIN payment_records r ON r.attempt_id=a.id LEFT JOIN sales s ON s.payment_record_id=r.id;
CREATE VIEW se02."PaymentRecord" AS
SELECT r.id AS "ID", r.attempt_id AS "PaymentAttempt_ID", (SELECT g.id FROM gateway_payments g WHERE g.payment_record_id=r.id) AS "GatewayPayment_ID",
  CASE WHEN r.source='gateway' THEN 'GATEWAY_QR' WHEN r.method='เงินสด' THEN 'CASH' ELSE 'TRANSFER' END AS "Channel",
  (SELECT t.id FROM transfer_payments t WHERE t.payment_record_id=r.id) AS "TransferPayment_ID",
  r.amount AS "Amount", r.evidence_id AS "EvidenceRef", r.created_at AS "ReceivedDateTime",
  coalesce(r.business_date,(r.created_at AT TIME ZONE 'Asia/Bangkok')::date) AS "BusinessDate" FROM payment_records r;
CREATE VIEW se02."GatewayPayment" AS
SELECT id AS "ID", payment_record_id AS "PaymentRecord_ID", sale_id AS "Sale_ID", created_by AS "CreatedBy", provider AS "Provider",
  internal_ref AS "InternalRef", provider_ref AS "ProviderRef", amount AS "RequestedAmount", currency AS "Currency", qr_payload AS "QrPayload",
  status AS "Status", created_at AS "CreatedDateTime", expires_at AS "ExpiresDateTime", paid_at AS "PaidDateTime",
  last_checked_at AS "LastCheckedDateTime", closed_at AS "ClosedDateTime" FROM gateway_payments;
-- SRS T02 F-08: the shop's QR, transfers, their slips, and adjustments of closed rounds.
CREATE VIEW se02."StoreQr" AS
SELECT id AS "ID", image_id AS "QrImageRef", receiver_name AS "ReceiverName", account_text AS "AccountText",
  CASE WHEN active THEN 'ACTIVE' ELSE 'RETIRED' END AS "Status", created_by AS "SetBy", created_at AS "SetDateTime",
  retired_by AS "RetiredBy", retired_at AS "RetiredDateTime" FROM store_qrs;
CREATE VIEW se02."TransferPayment" AS
SELECT id AS "ID", reference AS "Reference", store_qr_id AS "StoreQr_ID", amount AS "Amount", status AS "Status",
  sale_id AS "Sale_ID", exchange_id AS "Exchange_ID", payment_record_id AS "PaymentRecord_ID", business_date AS "BusinessDate",
  created_by AS "CreatedBy", created_at AS "CreatedDateTime", confirmed_by AS "ConfirmedBy", confirmed_at AS "ConfirmedDateTime",
  cancelled_by AS "CancelledBy", cancelled_at AS "CancelledDateTime" FROM transfer_payments;
CREATE VIEW se02."TransferSlip" AS
SELECT id AS "ID", transfer_id AS "TransferPayment_ID", evidence_id AS "FileRef", sha256 AS "FileSHA256", amount AS "SlipAmount",
  transferred_at AS "TransferredDateTime", nullif(reference_no,'') AS "SlipReference", uploaded_by AS "UploadedBy",
  uploaded_at AS "UploadedDateTime", result AS "CheckResult", checked_by AS "CheckedBy", checked_at AS "CheckedDateTime",
  reason AS "Reason" FROM transfer_slips;
CREATE VIEW se02."CloseAdjustment" AS
SELECT id AS "ID", business_date AS "DailyClose_BusinessDate", source_type AS "SourceType", source_id AS "Source_ID",
  amount AS "Amount", method AS "Channel", status AS "Status", created_by AS "CreatedBy", created_at AS "CreatedDateTime",
  decided_by AS "ApprovedBy", decided_at AS "ApprovedDateTime" FROM close_adjustments;
CREATE VIEW se02."PaymentEvent" AS
SELECT id AS "ID", gateway_payment_id AS "GatewayPayment_ID", provider_event_id AS "ProviderEventId", source||':'||event_type AS "EventType",
  received_at AS "ReceivedDateTime", verification AS "VerificationResult", processing AS "ProcessingStatus" FROM payment_events;
CREATE VIEW se02."PaymentAllocation" AS
SELECT id AS "ID", payment_id AS "PaymentRecord_ID", sale_id AS "Sale_ID", refund_id AS "Refund_ID",
  upper(account) AS "AllocationType", amount AS "Amount", created_at AS "CreatedDateTime" FROM payment_allocations;
CREATE VIEW se02."RefundRecord" AS
SELECT id AS "ID", cancellation_id AS "SaleCancellation_ID", payment_record_id AS "PaymentRecord_ID", actor AS "RefundedBy",
  amount AS "Amount", paid_from AS "FundSource", evidence_id AS "EvidenceRef", created_at AS "RefundedDateTime", reason AS "RefundReason" FROM refunds;
CREATE VIEW se02."ManagerSettlement" AS
SELECT id AS "ID", refund_id AS "Refund_ID", top_up_id AS "CashTopUp_ID", actor AS "RecordedBy", amount AS "Amount", business_date AS "SettledDate", note AS "Note",
  upper(paid_from) AS "Source", weekly_summary_id AS "WeeklySummary_ID" FROM manager_settlements;

-- ERD 4
CREATE VIEW se02."Exchange" AS
SELECT e.id AS "ID", e.original_sale_id AS "OriginalSale_ID", e.previous_exchange_id AS "PreviousExchange_ID",
  e.requested_by AS "RequestedBy", e.decided_by AS "DecidedBy", 'EX-'||lpad(e.number::text,5,'0') AS "ExchangeNo", upper(e.status) AS "Status",
  e.requested_at AS "RequestedDateTime", e.decided_at AS "DecidedDateTime", e.completed_at AS "CompletedDateTime", e.decision_reason AS "RejectReason",
  e.return_value_total AS "ReturnValueTotal", e.new_value_total AS "NewValueTotal", e.difference AS "DifferenceAmount"
FROM exchanges e;
CREATE VIEW se02."ExchangeReturnItem" AS
SELECT r.id AS "ID", r.exchange_id AS "Exchange_ID",
  CASE WHEN h.sale_id IS NOT NULL THEN h.id END AS "SourceSaleItem_ID", CASE WHEN h.exchange_id IS NOT NULL THEN h.id END AS "SourceNewItem_ID",
  r.product_id AS "SKU_ID", 'shelf' AS "ReturnLocation_ID", r.inspected_by AS "InspectedBy", r.quantity AS "Quantity", r.return_value AS "ReturnValue",
  r.unit_cost AS "UnitCost", r.condition_result AS "ConditionResult", nullif(r.condition_note,'') AS "ConditionNote"
FROM exchange_return_items r JOIN holdings h ON h.id=r.holding_id;
CREATE VIEW se02."ExchangeNewItem" AS
SELECT n.id AS "ID", n.exchange_id AS "Exchange_ID", n.product_id AS "SKU_ID", 'shelf' AS "PickLocation_ID", n.quantity AS "Quantity",
  n.unit_price AS "UnitPrice", n.unit_cost AS "UnitCost", n.line_amount AS "LineAmount", h.quantity AS "ExchangeableQty", h.net AS "RemainingValue"
FROM exchange_new_items n LEFT JOIN holdings h ON h.exchange_id=n.exchange_id AND h.product_id=n.product_id WHERE n.removed_at IS NULL;
CREATE VIEW se02."StockReservation" AS
SELECT id AS "ID", new_item_id AS "ExchangeNewItem_ID", product_id AS "SKU_ID", location AS "Location_ID", quantity AS "Quantity",
  status AS "Status", reserved_at AS "ReservedDateTime", released_at AS "ReleasedDateTime" FROM stock_reservations;

-- ERD 5
CREATE VIEW se02."Product" AS
SELECT m.id AS "ID", m.name AS "ProductName", k.name AS "Category",
  EXISTS(SELECT 1 FROM products p WHERE p.model_id=m.id AND p.deleted_at IS NULL) AS "IsActive"
FROM product_models m LEFT JOIN product_categories k ON k.id=m.category_id;
CREATE VIEW se02."SKU" AS
SELECT id AS "ID", model_id AS "Product_ID", id AS "SkuCode", color AS "Color", size AS "Size", unit AS "UnitOfSale",
  threshold AS "ReorderPoint", box_threshold AS "BoxReorderPoint", CASE WHEN deleted_at IS NULL THEN 'active' ELSE 'removed' END AS "Status" FROM products;
CREATE VIEW se02."StockLocation" AS
SELECT * FROM (VALUES ('box','BOX','กล่อง (ของสำรอง)','box'),('shelf','SHELF','เชลฟ์ (หน้าร้าน)','shelf')) AS l("ID","LocationCode","Description","LocationType");
CREATE VIEW se02."PriceHistory" AS
SELECT id AS "ID", product_id AS "SKU_ID", actor AS "CreatedBy", price AS "ListPrice", created_at AS "EffectiveFrom",
  lead(created_at) OVER (PARTITION BY product_id ORDER BY id) AS "EffectiveTo" FROM price_history;
CREATE VIEW se02."StockBalance" AS
SELECT product_id AS "SKU_ID", location AS "Location_ID", quantity AS "Quantity" FROM stock;
CREATE VIEW se02."StockMovement" AS
SELECT id AS "ID", product_id AS "SKU_ID", location AS "Location_ID", actor AS "CreatedBy", quantity AS "Quantity",
  type AS "MovementType", reference AS "RefDoc_ID", created_at AS "CreatedDateTime" FROM movements;

-- ERD 6
CREATE VIEW se02."GoodsReceipt" AS
SELECT g.id AS "ID", g.supplier_id AS "Supplier_ID", g.received_by AS "ReceivedBy", 'GR-'||lpad(g.number::text,5,'0') AS "ReceiptNo",
  g.supplier_invoice_no AS "SupplierInvoiceNo", g.received_at AS "ReceivedDate", g.total_cost AS "TotalCost",
  CASE WHEN ((SELECT coalesce(sum(x.amount),0) FROM supplier_payments x WHERE x.receipt_id=g.id AND x.cancelled_at IS NULL)+(SELECT coalesce(sum(x.amount),0) FROM claim_settlements x WHERE x.deduct_receipt_id=g.id AND x.cancelled_at IS NULL))<=0 THEN 'UNPAID' WHEN ((SELECT coalesce(sum(x.amount),0) FROM supplier_payments x WHERE x.receipt_id=g.id AND x.cancelled_at IS NULL)+(SELECT coalesce(sum(x.amount),0) FROM claim_settlements x WHERE x.deduct_receipt_id=g.id AND x.cancelled_at IS NULL))<g.total_cost THEN 'PARTIAL' ELSE 'PAID' END AS "PaymentStatus", g.request_key AS "RequestKey",
  coalesce(g.business_date,(g.received_at AT TIME ZONE 'Asia/Bangkok')::date) AS "BusinessDate",
  g.cancelled_at AS "CancelledDateTime", g.cancelled_by AS "CancelledBy", g.cancel_reason AS "CancelReason" FROM goods_receipts g;
CREATE VIEW se02."ReceiptItem" AS
SELECT receipt_id AS "GoodsReceipt_ID", product_id AS "SKU_ID", location AS "Location_ID", quantity AS "Quantity",
  unit_cost AS "UnitCost", unit_cost*quantity AS "LineCost" FROM goods_receipt_items;
CREATE VIEW se02."Supplier" AS
SELECT id AS "ID", code AS "SupplierCode", name AS "SupplierName", nullif(contact_name,'') AS "ContactName", nullif(phone,'') AS "Phone",
  nullif(address,'') AS "Address", active AS "IsActive" FROM suppliers;
CREATE VIEW se02."SupplierPayment" AS
SELECT id AS "ID", supplier_id AS "Supplier_ID", receipt_id AS "GoodsReceipt_ID", recorded_by AS "RecordedBy", amount AS "Amount",
  channel AS "Channel", nullif(reference_no,'') AS "ReferenceNo", evidence_id AS "EvidenceRef", paid_at AS "PaidDateTime",
  cancelled_at AS "CancelledDateTime" FROM supplier_payments;
CREATE VIEW se02."StockTransfer" AS
SELECT id AS "ID", created_by AS "CreatedBy", 'TR-'||lpad(number::text,5,'0') AS "TransferNo", request_key AS "RequestKey", created_at AS "CreatedDateTime" FROM stock_transfers;
CREATE VIEW se02."StockTransferItem" AS
SELECT transfer_id AS "StockTransfer_ID", product_id AS "SKU_ID", from_location AS "FromLocation_ID", to_location AS "ToLocation_ID", quantity AS "Quantity" FROM stock_transfer_items;

-- ERD 7
CREATE VIEW se02."StockCount" AS
SELECT id AS "ID", created_by AS "CreatedBy", 'SC-'||lpad(number::text,5,'0') AS "CountNo", created_at AS "CutoffDateTime",
  location AS "Scope", status AS "Status" FROM stock_counts;
CREATE VIEW se02."StockCountItem" AS
SELECT i.count_id AS "StockCount_ID", i.product_id AS "SKU_ID", k.location AS "Location_ID", i.system_quantity AS "SystemQty",
  i.counted AS "CountedQty", i.counted-i.system_quantity AS "Difference", k.submitted_at AS "CountedDateTime"
FROM stock_count_items i JOIN stock_counts k ON k.id=i.count_id;
CREATE VIEW se02."StockAdjustment" AS
SELECT id AS "ID", count_id AS "StockCount_ID", approved_by AS "ApprovedBy", delta AS "Quantity", before AS "BeforeQty", after AS "AfterQty",
  reason AS "Reason", created_at AS "ApprovedDateTime", product_id AS "SKU_ID", location AS "Location_ID" FROM stock_adjustments;

-- ERD 8 of SE02 v.3: claims sent to suppliers
CREATE VIEW se02."SupplierClaim" AS
SELECT id AS "ID", supplier_id AS "Supplier_ID", requested_by AS "RequestedBy", decided_by AS "ApprovedBy",
  'CL-'||lpad(number::text,5,'0') AS "ClaimNo", reason AS "Reason", status AS "Status", requested_at AS "RequestedDateTime",
  CASE WHEN status<>'REJECTED' THEN decided_at END AS "ApprovedDateTime", shipped_at AS "ShippedDateTime", closed_at AS "ClosedDateTime",
  total_cost AS "TotalCost", decision_reason AS "RejectReason", evidence_id AS "EvidenceRef" FROM supplier_claims;
CREATE VIEW se02."SupplierClaimItem" AS
SELECT i.claim_id AS "SupplierClaim_ID", i.receipt_id AS "GoodsReceipt_ID", i.product_id AS "SKU_ID", i.location AS "Location_ID",
  i.quantity AS "Quantity", i.unit_cost AS "UnitCost", nullif(i.reason,'') AS "Reason"
FROM supplier_claim_items i JOIN supplier_claims k ON k.id=i.claim_id;
CREATE VIEW se02."ClaimSettlement" AS
SELECT id AS "ID", claim_id AS "SupplierClaim_ID", recorded_by AS "RecordedBy", type AS "SettlementType", amount AS "Amount",
  settled_on AS "SettledDate", nullif(ref_doc_no,'') AS "RefDocNo", evidence_id AS "EvidenceRef",
  deduct_receipt_id AS "DeductedReceipt_ID", channel AS "Channel", cancelled_at AS "CancelledDateTime" FROM claim_settlements;
