# V&V Strategy — D06

ตรวจระบบขายและ stock โดยให้ความถูกต้องของเงิน ธุรกรรม และสิทธิ์มาก่อนความสวยงาม
baseline ปัจจุบัน 2.16.12; ใช้ proposal.pdf ฉบับสมบูรณ์ที่ผู้ใช้ยืนยัน 26 พฤศจิกายน 2026 เป็นฐานข้อกำหนด
FR-01–41 และ NFR-01–21 ถูกขึ้นทะเบียนใน RTM แล้ว มีกรณีระดับข้อกำหนด 62 ข้อใน test-cases/requirements-cases.md รอทีมทบทวนและรัน

| ระดับ | วิธี | หลักฐาน |
|---|---|---|
| Static | ทบทวน SRS/SDD/RTM, npm run check, flutter analyze | review, log |
| Unit | database config และ Omise adapter จำลอง HTTP | Node test log และ LCOV |
| Integration | API + PostgreSQL ชั่วคราว, replay, rollback, race, webhook | integration log และ LCOV |
| UI | Flutter unit/widget และหน้าที่เกี่ยวกับ session/ชำระ/stock | Flutter log และ LCOV |
| Acceptance | ผู้ใช้จริง 5 คน อุปกรณ์จริง ความเร็วและ SUS | UAT แบบไม่ระบุตัวตน |

ออกแบบกรณีด้วย equivalence partition, boundary value, role matrix, fault injection และ concurrency
เริ่มจาก stock ชิ้นสุดท้าย เงินซ้ำ session หมดอายุ เวลา 17:00 และหลักฐานขนาด 5 MB
ใช้ Test Case ID เดียวกันใน test-cases และ RTM; ชื่อในโค้ดเดิมที่เป็น TC-xx คงไว้และ map ผ่าน RTM

Entry: มี baseline, requirement ที่อ้างได้, ข้อมูลจำลอง และ environment แยกฐานร้าน
Exit ที่เสนอให้ทีมทบทวน: static/tests ผ่าน ไม่มี defect เงิน/stock/สิทธิ์ระดับร้ายแรงค้าง
และ UAT/เกณฑ์ NFR ที่อยู่ใน scope มีหลักฐานจริงครบ ห้ามใช้ coverage แทนผล acceptance
ยังไม่กำหนด coverage threshold จนกว่าจะมีเกณฑ์รายวิชาหรือทีมยืนยัน

ทุกผลตรวจบันทึก commit, environment, command, วันเวลา และผู้ตรวจ ถ้าแก้ให้รันซ้ำส่วนที่กระทบ
ผลทดสอบที่ยังไม่รันใช้ NOT RUN; เอกสารร่างใช้ DRAFT ไม่กรอก PASS ล่วงหน้า
