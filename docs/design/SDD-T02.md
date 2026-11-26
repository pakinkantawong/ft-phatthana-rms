# การออกแบบระบบ F T พัฒนา

สถานะ: ร่างเพื่อทบทวน | ทีม T02 | วันที่ 26 พฤศจิกายน 2026 | baseline 2.16.12

ฐานข้อกำหนด: docs/srs/proposal.pdf ฉบับสมบูรณ์ 57 หน้า ส่วนที่ 3–5
เอกสารนี้อธิบายโค้ดปัจจุบัน การสอดคล้องกับข้อกำหนดต้องยืนยันผ่าน RTM และผลทดสอบแยกกัน

## สถาปัตยกรรม

Flutter Web ติดต่อ Node.js Express ผ่าน HTTPS API และ WebSocket
บริการ backend เดียวเสิร์ฟเว็บและใบเสร็จลูกค้า ฐานข้อมูล PostgreSQL เก็บข้อมูลธุรกิจและ session
Render รัน Docker ส่วน PostgreSQL บน Neon ตาม README ไม่เก็บ connection string ในเอกสาร
ดูภาพ `figures/architecture.mmd` และ API เริ่มต้น `openapi.yaml`

## โมดูลและข้อมูล

- app.mjs: ประกอบ API, ตรวจรุ่น client, ขายสินค้า, state และ WebSocket
- auth.mjs: session, CSRF, สิทธิ์ และการจำกัด login ผิด
- catalog.mjs, suppliers.mjs: สินค้าและผู้ขาย
- operations.mjs, exchanges.mjs, claims.mjs, weekly.mjs: รอบเงิน ตรวจนับ เปลี่ยน เคลม และรายสัปดาห์
- gateway.mjs, omise.mjs, payments.mjs: ยืนยันเงินและ webhook
- omise-transfers.mjs: อ่านค่าธรรมเนียมและ transfer มารายงาน ไม่มีคำสั่งโอนเงินจริง
- schema.sql และ migrations/: โครงสร้างข้อมูล ใช้ migration-runner.mjs ควบคุมประวัติ migration

## ความถูกต้องของธุรกรรม

การขายต้องเขียน sale, lines, stock, audit และ idempotency ใน transaction เดียว
คำขอซ้ำใช้ Idempotency-Key และกรณี stock ไม่พอต้อง rollback ทั้งรายการ
ชุดทดสอบ API มีกรณีขายชิ้นสุดท้ายพร้อมกัน การ rollback และการ replay
เวลาในการปิดรอบใช้ Asia/Bangkok โดยตัดรอบที่ 17:00
FR-32 กำหนดให้เก็บต้นทุน ณ วันขายและไม่เปลี่ยนย้อนหลัง; ต้องตรวจทั้งการรับเข้าใหม่และการเปลี่ยนสินค้า

## ความปลอดภัย

API ต้องส่ง X-App-Version; session ใช้ cookie ft_session และ mutation ต้องส่ง X-CSRF-Token
สิทธิ์ manager ตรวจฝั่ง server การซ่อนปุ่มเพียงอย่างเดียวไม่ใช่การบังคับสิทธิ์
หลักฐานต้องผ่าน authentication และตรวจสิทธิ์ ลูกค้าเข้าถึงเฉพาะ receipt token ที่มี
ไม่เก็บ .env, database dump, signing keys หรือข้อมูลลูกค้าลง git หรือ CI artifact

## การติดตั้งและตรวจสอบ

ใช้ npm ci และ npm run check ที่ราก repository; Flutter ใช้ pub get, analyze และ test
workflow quality.yml แยก backend กับ Flutter เก็บ LCOV เป็น artifact
การขึ้นคลาวด์ใช้กระบวนการ backup, restore verification และ reconciliation ตาม docs/OPERATIONS.md
งานเอกสารครั้งนี้ไม่รัน migration หรือคำสั่งแก้ข้อมูลร้าน; push main อาจกระตุ้น Render ตามการตั้งค่าเดิม

## สิ่งที่ต้องทบทวน

SDD นี้เป็นภาพรวม ต้องเพิ่ม ER diagram และ API ทั้งหมด พร้อมตรวจ mapping กับ FR/NFR 62 ข้อใน RTM
openapi.yaml เป็นสัญญาบางส่วนสำหรับ health และ login เท่านั้น ไม่ใช้แทน API ครบระบบ
