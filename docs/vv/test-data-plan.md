# แผนข้อมูลทดสอบ — D12

ใช้ข้อมูลสังเคราะห์เท่านั้น ไม่ใช้ชื่อ เบอร์โทร รูปหลักฐาน บัญชีธนาคาร หรือข้อมูลลูกค้าจริง
ไม่คัดลอก backups, signing, .env หรือ credentials ของร้านเข้า tests/CI

| กลุ่ม | ชุดข้อมูล | จุดตรวจ |
|---|---|---|
| ผู้ใช้ | บัญชีชั่วคราว manager/staff/disabled | สิทธิ์ session และ login ผิด |
| สินค้า | SKU จำลอง stock 0/1/หลายชิ้น แยก box/shelf | boundary, ย้าย, ขายพร้อมกัน |
| เงิน | เงินพอดี ขาด เกิน และคำขอ key ซ้ำ | ทอนเงิน atomicity และ idempotency |
| เวลา | ก่อน/ตรง/หลัง 17:00 Bangkok, idle 30 นาที, อายุ 8 ชม. | รอบวันและ session |
| หลักฐาน | JPEG PNG PDF สังเคราะห์ รวม spoofed และเกิน 5 MB | MIME, ขนาด, สิทธิ์ |
| Gateway | HTTP stub, pending/success/failure/timeout/replay | ห้ามยืนยันเงินก่อน provider ยืนยัน |

Node API suites สร้าง cluster ชั่วคราวด้วย embedded-postgres ใช้ loopback และสุ่ม port
Flutter ใช้ fakes ใน app/test/helpers ไม่เชื่อมฐานจริง
ก่อน UAT ให้สร้าง environment และบัญชีทดลองของตนเอง ไม่เรียก scripts ล้างข้อมูลกับฐานร้าน
หลังจบ ลบเฉพาะข้อมูลทดลองของ environment นั้นตามสิทธิ์ที่ได้รับ
ก่อนแชร์ log ให้ตรวจว่าไม่มี cookie, CSRF token, connection string หรือ secret key
