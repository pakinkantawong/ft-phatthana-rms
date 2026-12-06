# ผล automated verification วันที่ 6 ธันวาคม 2569

ฐาน commit `505f09e812092a90c8364ec8bcd2176ae08ab3d5` รุ่น API 2.16.12 ตรวจจาก GitHub Actions ที่เสร็จจริง ไม่ใช่ผลที่คาดว่าจะผ่าน

## 1. แหล่งหลักฐานและ environment

[Quality and V&V run 47617532969](https://github.com/pakinkantawong/ft-phatthana-rms/actions/runs/47617532969) ผล success ทั้ง backend job `145980974598` และ Flutter job `145980974367` ช่วง 13:21–13:24 น. Asia/Bangkok ใช้ Ubuntu runner, Node 24 และ Flutter 3.47.7 ตาม workflow

Codex อ่าน job logs และ LCOV artifacts เพื่อสรุปข้อมูลนี้ ไม่ได้อ้างว่ารันทดสอบบนเครื่องผู้ใช้ใหม่ หลักฐาน raw ดาวน์โหลดได้จาก run ข้างต้น: backend-coverage artifact `15973878771` และ flutter-coverage `15974117715` เก็บ counts และ SHA-256 ของ ZIP ใน [coverage-summary-2026-12-06.json](coverage-summary-2026-12-06.json)

## 2. ผลการรัน

| การตรวจ | จำนวนผ่าน | จำนวน fail | ผล |
|---|---|---|---|
| Syntax check | log แสดงคำสั่ง npm run check สำเร็จ | 0 ขั้นตอนล้มเหลว | PASS |
| Node unit | 19 | 0 | PASS |
| Node integration/API | 111 | 0 | PASS |
| Flutter analyze | คำสั่งสำเร็จ | 0 ขั้นตอนล้มเหลว | PASS |
| Flutter unit/widget | 274 | 0 | PASS |

## 3. Coverage ที่วัดได้

| Artifact/suite | Line hit/found | Line % | Branch hit/found | Branch % |
|---|---|---|---|---|
| backend-unit.lcov | 385/1130 | 34.07 | 178/219 | 81.28 |
| backend-integration.lcov | 7665/8296 | 92.39 | 1955/2215 | 88.26 |
| Flutter lcov.info | 8608/10074 | 85.45 | ไม่ได้ส่ง BRDA ใน artifact | ไม่รายงาน |

ตัวเลข unit ต่ำเป็นรายงานของไฟล์ที่โหลดใน suite นั้น ไม่เฉลี่ยกับ integration เพื่ออ้างเปอร์เซ็นต์รวม Flutter LCOV ชุดนี้ไม่มี branch records จึงไม่กรอก 0% หรือสมมุติว่า branch ผ่าน เป้าหมายรายโมดูลดู MTP และ LCOV รายไฟล์: app/auth/operations branch อยู่เหนือ 90% ใน integration แต่ gateway/Omise บางส่วนยังต่ำกว่า 90% ไม่สรุปว่าบรรลุทุก exit criterion

## 4. ขอบเขตและข้อจำกัด

ผลนี้ยืนยันเฉพาะ assertions ของ implementation เดิม ใช้ temporary PostgreSQL/ข้อมูลสังเคราะห์/จำลอง gateway ไม่เชื่อม Omise Live ผล NFR-17/18 และหลักฐานทั่วไป NFR-21 สนับสนุน security verification บางส่วน แต่ยังไม่ยืนยันสิทธิ์/ไฟล์ทุกแบบหรือ flow ตรวจสลิปด้วยคนตาม SRS 1.1

[กรณี D10 ใหม่](../test-cases/requirements-cases.md) และ [D11](../test-cases/acceptance-state-cases.md) มีสถานะ NOT RUN ส่วนผล peer CP1/UAT ข้ามในรอบนี้ตามคำขอเจ้าของ การสรุป release อยู่ใน [completion report](../cp5/test-completion-report.md)

## 5. Retest หลังเพิ่ม submission guard และ integration entry

Commit `c211e97230f059ac3a941ae83e3d2fdb99a7fc37` ใช้ [run 47618820659](https://github.com/pakinkantawong/ft-phatthana-rms/actions/runs/47618820659) backend job `145985010691` ผ่าน syntax 39 modules, submission structure 11 artifacts, unit 19 และ integration/API 111 กรณี (0 fail) โดย CI เรียก `node tests/integration/run.mjs --coverage` จริง จึงยืนยัน runner ใหม่ได้ ไม่ใช้ผล baseline เก่าแทนการ retest entry นี้

Flutter job `145985010446` ใน run เดียวกันผ่าน analyze และ 274 tests; workflow ทั้งชุดจบ success จึงมีผล retest ของ c211e97 ทั้ง backend และ Flutter แล้ว
