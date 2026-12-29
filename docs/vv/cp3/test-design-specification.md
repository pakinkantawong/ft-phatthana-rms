# Test Design Specification — T02

ฉบับ 1.0 วันที่ 6 ธันวาคม 2569 ตามโครง ISO/IEC/IEEE 29119-3 ฐาน SRS 1.1; ขอบเขตการออกแบบครั้งนี้เลือก 5 FR เสี่ยงสูง ไม่อ้างว่ามีขั้นตอนครบทุก requirement ในทะเบียน 139 รายการ

## 1. Test items และกลยุทธ์

| Requirement | Test condition | เทคนิคและเหตุผล | Case ID ใน RTM | เกณฑ์ผ่าน |
|---|---|---|---|---|
| FR-04.03 | stock พร้อมขาย = เชลฟ์ − กันไว้ | EP/BVA ตรงขอบพร้อมขายและเกิน 1 | TC-04.03 A–D | ไม่ใช้ของกันไว้; ปฏิเสธไม่เปลี่ยนเงิน/stock |
| FR-04.04 | เชลฟ์ไม่พอและลำดับย้ายก่อนขาย | EP/state-dependent | TC-04.04 A–D | ขายไม่ได้ก่อนย้าย; transaction ย้ายครบชุด |
| FR-08.03 | ชนิด/ขนาดไฟล์และสถานะหลังแนบ | EP/BVA/spoofing | TC-08.03 A–D | รับเฉพาะรูปที่ผ่านเงื่อนไขและยังไม่รับเงิน |
| FR-08.05 | ผลตรวจผู้รับ/ยอด/เวลา/เงินเข้าและสิทธิ์ | Decision table ป้องกันการข้ามเงื่อนไข | TC-08.05 A–D | ครบทุกเงื่อนไขจึงยืนยัน; ข้อมูลปลอม/ไม่ครบถูกปฏิเสธ |
| FR-08.08 | คำขอซ้ำ/พร้อมกัน/timeout หลัง commit | Concurrency/idempotency | TC-08.08 A–D | ผลธุรกิจครั้งเดียว; อ้างอิงเดิม |

[ขั้นตอน ข้อมูล และผลคาดหวัง 20 subcases](../test-cases/requirements-cases.md) และ [GWT/state 11 cases](../test-cases/acceptance-state-cases.md) โดย ST-07 มี 3 subcases สมมติฐานนิยาม 5 MB บันทึกใน D10 และต้องตกลงก่อนใช้ boundary รับรอง

## 2. Automated tests ที่มีและขอบเขตการอ้างผล

Node tests อยู่ `tests/unit/` และ `tests/integration/`; Flutter tests อยู่ `app/test/` มี stub gateway/temporary PostgreSQL ข้อกำหนด QR/ตรวจสลิปใหม่ไม่มีสิทธิ์ได้ PASS จากชื่อ test PromptPay/Omise เดิม การ map ผลแต่ละ requirement จึงต้องดู assertion/ข้อมูลและผลจริง

Mapping ที่ใช้ตรวจ implementation เดิมได้: concurrency/rollback → tests/integration/api.test.mjs; session/CSRF/login limit/evidence → NFR-17/18/21 tests; round boundary → tests/integration/operations.test.mjs ข้อมูลชุดนี้สนับสนุน partial verification ไม่ใช่ acceptance ของ 139 รายการ

## 3. Coverage และผลตรวจที่มี

[รายงาน CI วันที่ 6 ธ.ค.](verification-2026-12-06.md) ระบุ commit, run/jobs, จำนวนผ่านและ line/branch denominator แยก suite ไม่เฉลี่ยเปอร์เซ็นต์ข้าม suiteและไม่ใช้ code coverage แทน requirement coverage เป้าหมายใช้ [MTP](../cp2/master-test-plan.md) โดยยังมีโมดูลเสี่ยงต่ำกว่า branch 90%

## 4. การดำเนินการและ pass/fail

ผล actual ของ cases ใหม่เป็น NOT RUN เนื่องจากยังไม่ได้ execute flow ตาม SRS ใหม่ การอ้างผ่านต้องมี baseline, fixture, ขั้นตอน, ผลจริง และ log เชื่อม case; FAIL เปิด defect พร้อมวิธีทำซ้ำ; BLOCKED ระบุ environment/implementation ที่ขวาง ก่อน release ต้องผ่านเกณฑ์ exit ใน MTP ส่วนผล CP1/UAT ข้ามในรอบนี้ตามคำขอเจ้าของ
