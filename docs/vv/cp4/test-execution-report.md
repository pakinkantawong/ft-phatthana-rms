# Test Execution Report — T02

ฉบับ 1.0 วันที่ 6 ธันวาคม 2569 ขอบเขตรายงานคือ automated integration/API และ security ของ baseline `505f09e812092a90c8364ec8bcd2176ae08ab3d5` ไม่ใช่รายงานจบ system/UAT ทั้งหมด ผล peer CP1 และ UAT ถูกข้ามในรอบนี้ตามคำขอเจ้าของ

## 1. รายการและหลักฐานผล

| ระดับ/คุณลักษณะ | วิธีและเกณฑ์ | ผลจริง | หลักฐาน | ขอบเขตที่ยืนยัน |
|---|---|---|---|---|
| Integration/API | node tests/run.mjs integration --coverage; ไม่มี fail | 111 ผ่าน 0 fail | [CI run](https://github.com/pakinkantawong/ft-phatthana-rms/actions/runs/47617532969), backend job | Assertions ของโค้ดเดิม |
| Component/frontend | Node unit + Flutter widget tests ไม่มี fail | 19 และ 274 ผ่าน | [รายงาน CP3](../cp3/verification-2026-12-06.md) | ไม่ใช่ browser E2E/UAT |
| Security: session/CSRF | NFR-17 test ตรวจ flags, cross-origin, CSRF, timeout/logout; assertion ทั้งหมดผ่าน | test ผ่านใน suite 111 | tests/integration/api.test.mjs test `NFR-17 HttpOnly cookies, CSRF, idle timeout, absolute expiry, logout and revoked accounts` | กรณีที่ assertion ครอบคลุม; ไม่ยืนยัน role matrix ทั้ง SRS |
| Security: login limit | NFR-18 ผิด 5 ครั้ง/บัญชี/IP ภายใน 5 นาทีและ parallel requests | สอง named tests ผ่านใน suite 111 | tests/integration/api.test.mjs NFR-18 tests | HTTP 429/การแยก IP ตาม assertions |
| Security: evidence | NFR-21 รับ PDF 4 MiB, ปฏิเสธ spoofed/เกิน 5 MiB และ unauthenticated read | named test ผ่าน | tests/integration/api.test.mjs NFR-21 test | หลักฐานทั่วไป; ไม่รับรอง PDF ในช่องสลิปหรือไฟล์ทุก boundary ใหม่ |
| Reliability: transaction | concurrency, replay และ injected database failure | named tests ผ่านใน suite 111 | `concurrent sales cannot oversell the last item`, `replaying a sale key concurrently creates only one receipt`, `database failure after writes rolls back sale, stock, audit and request` | invariant ที่ assertions ทดสอบใน implementation เดิม |

Security และ Reliability เป็นสองคุณลักษณะที่มีหลักฐาน automated จริง แต่รายการเหล่านี้ไม่แทนผล NFR ครบทุกข้อของ SRS การนับ named test ว่าผ่านหมายถึง assertions ใน test นั้นผ่านทั้งหมด ไม่ใช่คะแนนความปลอดภัยระบบ 100%

## 2. รายการที่ยังไม่ execute ในขอบเขต SRS ใหม่

| กลุ่ม | สถานะ | เหตุผล/การดำเนินการ |
|---|---|---|
| QR ร้านและสลิปแบบคนตรวจ FR-08 | NOT RUN | ต้องทำ implementation/spec mapping และรัน cases ใหม่ |
| System/browser/device matrix | NOT RUN | automated widget tests ไม่ยืนยัน browser/อุปกรณ์ร้านจริง |
| Performance NFR-01/02/22/23 | NOT RUN | ไม่มีข้อมูล P-01/P-02 จากการทดลองจริงในรอบนี้ |
| Availability NFR-25 | NOT RUN | ต้องวัด 10 วันเปิดทำการตาม P-03 |
| UAT/SUS/ความพึงพอใจ | SKIPPED BY OWNER | ผู้ใช้ข้ามส่วนนี้ก่อน ไม่กรอกผลแทนผู้ใช้จริง |

## 3. ข้อบกพร่องและข้อสรุป

[Dashboard/RCA](../rca.md) บันทึกข้อบกพร่องของชุดส่งงานที่ตรวจซ้ำได้ และ [alignment](../srs-v1.1-alignment.md) ระบุช่องว่างขอบเขต QR/สลิป ระบบผ่าน automated baseline ตามรายงาน แต่ยังไม่มีหลักฐานให้รับรอง SRS 1.1 ทั้งระบบ ต้องเก็บ actual ของ cases และ retest หลังแก้ก่อนเปลี่ยนเป็น release accepted
