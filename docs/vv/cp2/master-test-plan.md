# Master Test Plan — T02

ฉบับ 1.0 วันที่ 6 ธันวาคม 2569 ตามโครง ISO/IEC/IEEE 29119-3 และงาน CP2 ของ ENGSE601 เป็นแผนการทดสอบ ไม่ใช่ผลรับรองระบบ

## 1. เอกสารอ้างอิงและ baseline

[SRS 1.1](../../srs/SRS-T02.docx), [RTM 139 รายการ](../rtm-srs-v1.1.md), [V&V Profile](../00-vv-profile.md), [Strategy](../02-vv-strategy.md) และ [หน้าที่สมาชิก](../../../README.md#2-ทีมและหน้าที่) โค้ดฐานอ้าง commit `505f09e812092a90c8364ec8bcd2176ae08ab3d5` รุ่น API 2.16.12 ข้อกำหนด QR/สลิปใหม่ต้องตรวจความสอดคล้องกับโค้ดเดิมก่อนเข้า acceptance

## 2. วัตถุประสงค์และขอบเขต

ทวนสอบความถูกต้องของการขาย/สต็อก/เงิน สิทธิ์และไฟล์หลักฐาน และความสามารถใช้งานตาม SRS ครอบคลุม FR 8 กลุ่ม, NFR 25 ข้อ และข้อกำหนดข้อมูล/ส่วนติดต่อ/ระบบภายนอก ตาม RTM

ขอบเขตภายใน: unit, integration/API, system, regression, security, performance/reliability และ UAT ขอบเขตภายนอก: native app, ธนาคารยืนยันอัตโนมัติ/Omise acceptance, LINE AI และการคืนเงินอัตโนมัติ การทดสอบ Omise ที่มีอยู่ใช้ regression โค้ดเดิมโดยไม่เรียก Live

## 3. ทะเบียนความเสี่ยงและลำดับ

ให้คะแนน likelihood L และ impact I ระดับ 1–5 โดยเป็นการประเมินเพื่อจัดลำดับ ไม่ใช่อัตราเกิดจากสถิติ: 1 ต่ำสุด, 5 สูงสุด คะแนน 15–25 สูง, 8–14 กลาง, 1–7 ต่ำ

| ID | ความเสี่ยง/ความต้องการ | L | I | L×I | เหตุผล | วิธีลดความเสี่ยง/เจ้าของ |
|---|---|---|---|---|---|---|
| R1 | ขายเกินเชลฟ์หรือคำขอซ้ำ FR-04.03/04, FR-08.08, NFR-07/08 | 4 | 5 | 20 สูง | หลายเครื่องขาย/ยืนยันรายการเดียวกัน กระทบเงินและ stock | concurrency/rollback/replay ก่อน flow อื่น; ภาคิน |
| R2 | ผิดสิทธิ์หรือหลักฐานรั่ว DR-01, NFR-05/17/18/21 | 3 | 5 | 15 สูง | หลักฐานส่วนตัวและคำสั่ง manager | role matrix, session/CSRF, MIME/ขนาด/สิทธิ์ไฟล์; ภาคิน |
| R3 | ยืนยันสลิปผิดหรือซ้ำ FR-08.03–12, NFR-12/14/15 | 4 | 5 | 20 สูง | SRS ใช้คนตรวจ แต่โค้ดเดิมมี gateway ต้องเทียบ flow | decision table ตรวจผู้รับ/ยอด/เวลา/ยอดเข้าและ state transitions; ธวัชชัย+ภาคิน |
| R4 | ปิดรอบเงินผิดเวลา FR-06, NFR-08 | 3 | 4 | 12 กลาง | boundary 17:00 และรายการค้าง | BVA 16:59:59/17:00:00/17:00:01 Asia/Bangkok; ภาคิน |
| R5 | ค้นหา/ใบเสร็จ/รายงานช้า NFR-01/02/22/23 | 3 | 3 | 9 กลาง | ภาระพร้อมกันและอุปกรณ์หลายประเภท | วัดตาม P-01/P-02 หลัง warm-up; ธวัชชัย |
| R6 | ใช้งานยาก/พร้อมใช้ไม่ถึงเป้า NFR-03/24/25 | 3 | 3 | 9 กลาง | ต้องใช้ผู้ใช้และช่วงสังเกตจริง | ภารกิจผู้ใช้ 5 คน, SUS, ความพึงพอใจ และวัด 10 วัน; ธวัชชัย |

ทำ R1/R3/R2 ก่อน R4 และ R5/R6; ความเสี่ยงที่คะแนนเท่ากันให้ทำข้อที่ขวางการยืนยันธุรกรรมก่อน

## 4. กลยุทธ์และสภาพแวดล้อม

| ระดับ | วิธี/ข้อมูล | เครื่องมือ | ช่วงงาน | ผู้รับผิดชอบ |
|---|---|---|---|---|
| Static | inspection SRS, walkthrough design, PR review | checklist รายวิชา, GitHub | ก่อนออก baseline และทุก PR | สมาชิกสองคนตามส่วนงาน; peer inspection แยกกิจกรรม |
| Unit/component | กฎแยกส่วน, EP/BVA, stub/mock | node:test, flutter test | ทุก PR/CP3 | ภาคิน backend; ธวัชชัย Flutter |
| Integration/API | PostgreSQL transaction, สิทธิ์, rollback, concurrency และ HTTP forwarding | embedded-postgres, node:test | ทุก PR/CP4 | ภาคิน |
| System | flow ผู้จัดการ/พนักงานและ browser matrix | browser/อุปกรณ์จริง, แบบบันทึก | หลังตรวจความตรง SRS/CP4 | ธวัชชัย |
| Acceptance/NFR | P-01–P-03, ภารกิจ 5 คนและเวลา/SUS/แบบประเมิน | แบบวัดใน SRS | หลัง system test | ธวัชชัยประสานผู้ใช้; ภาคินเก็บ log |

CI ใช้ Ubuntu, Node 24 และ Flutter 3.47.7 ตาม workflow ฐานทดลองและ stub ต้องแยกจาก Render/Neon ของร้าน ไม่ใช้ข้อมูลส่วนบุคคล/รหัสร้าน/Omise Live ค่าเงิน API ใช้สตางค์ เวลาธุรกิจใช้ Asia/Bangkok

## 5. Entry, exit, suspension และ resumption

Entry: ระบุ SRS/tag/commit ที่ใช้; เลือก TC และข้อมูลสังเคราะห์; environment ผ่าน smoke health/login; source/dependencies ติดตั้งได้; ขอบเขต endpoint/role ตรงกรณีที่จะทดสอบ

Exit สำหรับ automated baseline: syntax/analyzer ผ่าน; unit/integration/widget ไม่มี fail; RTM ของ requirement ที่อ้างผ่านเชื่อมผลจริงครบ; line และ branch coverage ของโมดูลทั่วไปอย่างน้อย 80% และโมดูล R1/R2/R3 อย่างน้อย 90% รายโมดูลโดยบอก denominator; ไม่มี critical ค้าง และ major ที่กระทบเงิน/stock/สิทธิ์ต้องแก้และ retest ก่อนเสนอ release

Exit สำหรับยอมรับ SRS: ทุก requirement ที่อยู่ในขอบเขตส่งมีผลพร้อมหลักฐาน; NFR ใช้เกณฑ์ตัวเลขและโปรไฟล์จาก SRS; ผล system/UAT และผู้ตัดสินจริงครบ การ skip CP1/UAT ในรอบเตรียม repository นี้ไม่ใช่ waiver ของเกณฑ์ยอมรับ

ระงับเมื่อพบการเชื่อมฐานจริงผิด environment, ข้อมูลทดลองปนจริง, เงิน/stock ไม่สอดคล้อง หรือ setup ล้มเหลว กลับมารันเมื่อแยก environment/คืนข้อมูลทดลองและตรวจ smoke ผ่านแล้ว บันทึกสาเหตุและผล retest

## 6. ชิ้นงานและการติดตาม

[กรณีทดสอบ](../test-cases/requirements-cases.md), [Test Design Specification](../cp3/test-design-specification.md), [CI report](../cp3/verification-2026-12-06.md), [รายงาน execution](../cp4/test-execution-report.md), [dashboard/RCA](../rca.md) และ [completion report](../cp5/test-completion-report.md) ใช้ status DESIGNED, NOT RUN, PASS, FAIL, BLOCKED พร้อม commit/ผู้ตรวจ/หลักฐาน ไม่ใช้ coverage แทนผลยอมรับ requirement

## 7. ประมาณการและกำหนดการ

ใช้ three-point PERT: E=(O+4M+P)/6 หน่วย person-hours ตัวเลขเป็นประมาณการเชิงวิศวกรรมของแผนฉบับนี้จากจำนวนกลุ่มงาน/กรณีที่เลือก ไม่ใช่เวลาที่สมาชิกลงงานจริง ทีมสองคนต้องบันทึก actual เพื่อปรับประมาณการรอบถัดไป

| งาน | O | M | P | E |
|---|---|---|---|---|
| ทบทวนและ map requirement 139 รายการ | 4 | 8 | 14 | 8.33 |
| ออกแบบกรณีหลัก 5 requirement/20 subcases | 4 | 6 | 10 | 6.33 |
| automation/integration และข้อมูลทดสอบ | 6 | 10 | 18 | 10.67 |
| system/NFR และเก็บผลผู้ใช้ | 6 | 10 | 16 | 10.33 |
| retest, RCA และรายงานสรุป | 3 | 6 | 12 | 6.50 |
| รวม | 23 | 40 | 70 | 42.17 |

รวมค่าจากตัวเลขก่อนปัดได้ 42.17 person-hours (ผลรวม E ที่ปัดรายแถวอาจต่าง 0.01 ชั่วโมง); แบ่งเท่า ๆ กันสองคนประมาณ 21.08 ชั่วโมง/คนก่อนเผื่อทรัพยากร ไม่รวมช่วงสังเกต availability 10 วัน กำหนด CP2 27 ธ.ค. 2569, CP3 17 ม.ค. 2570, CP4 21 ก.พ. 2570 และ CP5 14 มี.ค. 2570 ตามหน้าส่งงานที่อ่าน 6 ธ.ค. 2569

## 8. ข้อจำกัดและการอนุมัติ

แผนฉบับนี้จัดทำด้วย Codex จากหลักฐาน repository การยอมรับแผน/ผลโดยสมาชิกและผู้ใช้ต้องบันทึกแยก เอกสารที่ข้ามตามคำขอเจ้าของในรอบนี้คือผล CP1 จากทีมคู่และ UAT จริง ส่วนความต่าง QR/สลิปกับ Omise เป็นความเสี่ยงเปิด ไม่อ้างว่าเปลี่ยนโค้ดครบแล้ว
