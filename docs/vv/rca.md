# D16 — Dashboard และ Root Cause Analysis

วันที่ 6 ธันวาคม 2569 ขอบเขตคือข้อบกพร่องของเอกสาร/การจัดส่ง testware ที่ตรวจพบจริงใน baseline `505f09e812092a90c8364ec8bcd2176ae08ab3d5` ไม่ใช่การสร้างเหตุการณ์ล่ม/เงินสูญหายใน production ขึ้นมา การวิเคราะห์นี้เลือก 3 รายการ major ที่ยืนยันได้จาก tree, workflow และหน้าส่งงาน ไม่อ้างว่าเป็นสามปัญหาร้ายแรงที่สุดของระบบร้านทั้งหมด

## 1. Dashboard จากหลักฐานจริง

| ตัวชี้วัด | ค่า/ขอบเขต | หลักฐาน |
|---|---|---|
| Issue ที่คัดเลือกวิเคราะห์ | 3 รายการ type:defect, severity:major | [#1](https://github.com/pakinkantawong/ft-phatthana-rms/issues/1), [#2](https://github.com/pakinkantawong/ft-phatthana-rms/issues/2), [#3](https://github.com/pakinkantawong/ft-phatthana-rms/issues/3) |
| สถานะ issue ปัจจุบัน | ดูสถานะ live ใน tracker; ไม่ใช้ค่าคงที่แทนผล retest | [issue tracker](https://github.com/pakinkantawong/ft-phatthana-rms/issues?q=is%3Aissue+label%3Atype%3Adefect) |
| Automated tests baseline | unit 19, integration/API 111, Flutter 274 ผ่าน ไม่มี fail | [CI run 47617532969](https://github.com/pakinkantawong/ft-phatthana-rms/actions/runs/47617532969) |
| Coverage baseline | Node integration line 92.39%, branch 88.26%; Flutter line 85.45% | [CP3 report/denominator](cp3/verification-2026-12-06.md) |
| Test basis | RTM 139 รายการ; 5 FR มีขั้นตอน D10 จำนวน 20 subcases; D11 มี 11 state cases | [RTM](rtm-srs-v1.1.md), [D10](test-cases/requirements-cases.md), [D11](test-cases/acceptance-state-cases.md) |
| ผล cases ใหม่ | NOT RUN; ไม่ใช้ผลโค้ด Omise เดิมมาเป็น acceptance ใหม่ | [TDS](cp3/test-design-specification.md) |
| แนวโน้มรายสัปดาห์ | สัปดาห์ 30 พ.ย.–6 ธ.ค. พบ 3 defect ชุดส่งงาน; เป็นจุดเริ่มบันทึก ไม่มีข้อมูลสัปดาห์อื่นให้สรุปแนวโน้ม | วันที่ issue และ baseline snapshot |
| Peer CP1/UAT | ข้ามตามเจ้าของในรอบนี้ | ยังไม่ใช้รับรอง release |

## 2. RCA-01 — ชื่อไฟล์ SRS ไม่ตรงเส้นทาง D07

- Defect: [#1](https://github.com/pakinkantawong/ft-phatthana-rms/issues/1), major เพราะผู้ตรวจเปิดไฟล์ตาม contract การส่งไม่ได้
- Expected: `docs/srs/SRS-T02.docx` และ `SRS-T02.pdf` เปิดได้; Actual: มีเฉพาะ Word ชื่อมี suffix `-v1.1` ไม่มี PDF ปัจจุบัน
- Reproduce: ดู tree ของ baseline และผล D07 ใน submissions; source Word ที่มีอยู่ใช้เทียบ SHA-256 ได้
- Classification ตามแนว IEEE 1044: artifact=documentation, type=interface/naming omission, detection=static submission check, impact=deliverable inaccessible at required path (เป็นการจัดหมวดของทีม ไม่ใช่รหัสอนุมัติมาตรฐาน)
- 5 Whys จากหลักฐาน: (1) detector ไม่พบเพราะ path มาตรฐานไม่มี (2) ไฟล์ใช้ชื่อเวอร์ชันยาวและไม่ส่งออก PDF (3) README ลิงก์ไฟล์ยาวจึงอ่านผ่าน README ได้ แต่ไม่ผ่าน path contract (4) workflow ตรวจ syntax/tests ไม่ตรวจ deliverable paths (5) ไม่มี guard สำหรับ contract นี้ใน baseline จึงเพิ่ม guard ที่เชื่อมกับ CI แทนการพึ่งการเปิด README อย่างเดียว ไม่สรุปแรงจูงใจหรือความผิดของบุคคล
- Fix: ใช้สำเนา Word เดิมชื่อมาตรฐาน, export PDF ด้วย Microsoft Word และปรับลิงก์; เนื้อหา Word เท่าต้นฉบับ PDF 72 หน้า
- Retest: ตรวจชื่อไฟล์, PDF เปิดได้, เปรียบเทียบ hash Word และรัน `node tools/vv/check-submission.mjs`; สถานะ CI/การปิดงานอ้าง issue #1
- Prevention: guard ตรวจสอง path ทุก PR; tag เดิมไม่ถูก force เปลี่ยน

## 3. RCA-02 — integration folder มีแต่คำอธิบาย

- Defect: [#2](https://github.com/pakinkantawong/ft-phatthana-rms/issues/2), major ต่อการนำส่ง testware ที่กำหนด
- Expected: `tests/integration/` มีจุดเรียก tests จริง; Actual: มี README เท่านั้น ทั้งที่ tests อยู่ `test/` และ runner อยู่ `tests/run.mjs`
- Reproduce: list tree ของ baseline; CI เดิมเรียก `node tests/run.mjs integration --coverage` และผ่าน 111 tests
- Classification: artifact=testware, type=packaging/interface omission, detection=static repository structure, impact=test entry not available at required location
- 5 Whys: (1) detector เห็น README-only (2) source tests เก็บนอก folder นี้ (3) README บอกคำสั่งแต่ไม่มี executable ใน path ที่ rubric ใช้ (4) workflow เรียก runner ภายนอกจึงไม่ตรวจพบปัญหา folder (5) baseline ไม่มี submission guard; แก้ให้ CI ใช้ entry นี้โดยตรงและตรวจ syntax/ไฟล์จริง
- Fix: `tests/integration/run.mjs` เรียก runner/suites เดิมแบบ subprocess จึงไม่ทำสำเนา test cases และส่ง exit code กลับ; workflow เปลี่ยนมาเรียก entry ใหม่
- Retest: `--help` และ `node --check` ผ่าน; full integration retest ของ c211e97 ผ่าน 111 กรณีใน run 47618820659; issue #2 ปิดหลังตรวจผลจริง
- Prevention: เพิ่ม folder ใน syntax scanner และตรวจ runner ใน submission guard

## 4. RCA-03 — CP2 ไม่มี Master Test Plan ชิ้นงานจริง

- Defect: [#3](https://github.com/pakinkantawong/ft-phatthana-rms/issues/3), major เพราะไม่มีแผนหลักให้ใช้จัดลำดับและตัดสินจบการทดสอบ
- Expected: scope/risk/entry/exit/environment/estimate มีเนื้อหา; Actual: README เป็นรายการสิ่งที่จะทำ ไม่มีไฟล์แผน
- Reproduce: list `docs/vv/cp2/` ใน baseline และเทียบ CP2 deliverable
- Classification: artifact=planning documentation, type=omission/incomplete deliverable, detection=inspection, impact=missing test planning basis
- 5 Whys: (1) folder มีเฉพาะ README (2) README ระบุงานแต่ไม่มีแผนละเอียด (3) ไม่มี risk scoring/เกณฑ์จบ/วิธีประมาณการในชิ้นงานแยก (4) workflow ไม่ตรวจว่ามีเอกสารแผน (5) baseline ใช้การมี folder เป็นจุดเริ่มโดยไม่มี automated artifact contract; แก้ด้วยแผนจริงและ guard หลีกเลี่ยงข้อสรุปสาเหตุเชิงคนที่ไม่มีหลักฐาน
- Fix: [master-test-plan.md](cp2/master-test-plan.md) ระบุ risk 6 กลุ่ม, criteria, owners และ PERT มีที่มาของสมมติฐาน
- Retest: ตรวจ 8 หัวข้อ เนื้อหาเกณฑ์ตัวเลข/ตารางความเสี่ยง/สูตรประมาณการ และ guard; การยอมรับแผนโดยสมาชิกยังเป็นคนละขั้นกับการปิดข้อบกพร่องว่าไม่มีไฟล์
- Prevention: CI บังคับ path ของแผนและเอกสารชุดส่ง พร้อมอ้างแผนจาก CP3–CP5

## 5. ข้อจำกัดและข้อสรุป

สิ่งที่ตรวจยืนยันแล้วคือการไม่มีชิ้นงาน/ชื่อ path และการแก้ packaging รายงานไม่อ้างว่า defect ธุรกรรมเงิน/stock ทั้งหมดถูกค้นพบหรือปิดแล้ว การปิด issue เอกสารไม่เท่ากับยอมรับระบบตาม SRS; [Completion Report](cp5/test-completion-report.md) จึงยังเสนอ NO-GO ต่อการรับรอง SRS 1.1 ทั้งระบบ

สถานะหลัง retest c211e97: issue #1–3 ปิด completed จากผลแก้ที่ตรวจได้; backend และ Flutter ใน run 47618820659 จบ success การปิดงานนี้ไม่รวม peer CP1/UAT หรือการยอมรับ SRS ทั้งระบบ
