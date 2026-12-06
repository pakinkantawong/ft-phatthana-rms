# V&V Showcase ของ F T พัฒนา

> ร่างเนื้อหาฐานเดิม; slides.pdf ยังเป็นฉบับเก่า ต้องปรับตาม [SRS 1.1](../../srs/SRS-T02-v1.1.docx), [RTM](../rtm-srs-v1.1.md) และผลจริงก่อนนำเสนอ


สถานะ: ร่าง SHOW | ทีม T02 | baseline 2.16.12
สมาชิกตาม proposal.pdf: นายภาคิน กันทะวงค์ และนายธวัชชัย สุหงษา
ยังไม่ใช่รายงานจบโครงงาน ทีม T02 ต้องแนบผลตรวจจริงก่อนนำเสนอ

## ระบบและเป้าหมาย

Flutter Web และ Express/PostgreSQL สำหรับขาย stock และเงินของร้าน
เป้าหมาย V&V คือบิลถูกต้อง stock ไม่ติดลบ และบังคับสิทธิ์ฝั่ง server

## ความเสี่ยงและวิธีตรวจ

ขายพร้อมกันและคำขอซ้ำ ใช้ concurrency กับ idempotency tests
เขียนข้อมูลล้มเหลว ใช้ rollback test ส่วน session และไฟล์หลักฐานใช้ security tests
การใช้งานจริงและความเร็วต้องทำ UAT แยกจาก automated tests

## หลักฐานที่ตรวจย้อนกลับได้

Test Case ID ใน test-cases/README.md เชื่อม RTM และชื่อ test จริง
CI รัน syntax/analyzer, backend unit/integration และ Flutter tests
Coverage เป็น LCOV artifact ไม่ใช้เปอร์เซ็นต์แทนการผ่าน requirement

## สิ่งที่ต้องทำก่อนรับรอง

แนบ proposal ฉบับสมบูรณ์แล้ว ตรวจ SRS/SDD และกรณีทดสอบให้ครบ FR/NFR 62 ข้อ
ยืนยันผู้รับผิดชอบ V&V ในแต่ละ CP จากสมาชิกตาม proposal
ทำ UAT คนจริง 5 คน บันทึกเวลาและ SUS ตามแผน
เลือก defect จริง 3 รายการสำหรับ RCA และแนบ commit/log ที่ทดสอบแล้ว
