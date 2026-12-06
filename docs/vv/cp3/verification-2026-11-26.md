# ผลตรวจในเครื่องวันที่ 26 พฤศจิกายน 2026

> ผลประวัติของโค้ด/ฐานเดิม ไม่ใช่ผลทดสอบตาม SRS 1.1 วันที่ 6 ธ.ค. ดู [สถานะเทียบขอบเขต](../srs-v1.1-alignment.md)


ตรวจที่ `D:/F.T..phatthana/deploy-source` บน Windows ใน repo ft-phatthana-rms ฐาน `f64680b`
source Flutter/tests มาจาก source checkout ฐาน `9c2b2de`
พร้อมการเพิ่มเอกสาร workflow และ test runner ใน commit ที่มีรายงานฉบับนี้
API ใน Docker คงเดิม ไม่ได้รัน migration หรือคำสั่งแก้ข้อมูลร้าน; push main อาจกระตุ้น Render ตามการตั้งค่าเดิม

Environment: Node.js 24.19.0, Flutter 3.47.7, Dart 3.13.5

| คำสั่ง | ผล |
|---|---|
| `npm run check` ที่ราก repository | ผ่าน 37 JavaScript modules |
| `node tests/run.mjs unit --coverage` | ผ่าน 19 tests |
| `node tests/run.mjs integration --coverage` | ผ่าน 111 tests ทั้ง API, operations และ webhook proxy; exit 0 |
| `flutter analyze` ใน app | No issues found |
| `flutter test --coverage --reporter expanded` ใน app | ผ่าน 274 tests |

Node integration coverage ที่เครื่องรายงาน: lines 92.39%, branches 88.26%, functions 92.89%
Node unit coverage: lines 34.07%, branches 81.28%, functions 80.77% (เฉพาะไฟล์ที่ suite โหลด)
Flutter LCOV: ครอบคลุม 8,608 จาก 10,074 บรรทัด หรือ 85.45%
เป็นรายงานแยก suite ไม่ใช่ค่ารวม backend และไม่ยืนยันว่าโค้ดที่ไม่ถูกโหลดมี coverage

LCOV สร้างในเครื่องและถูก ignore; CI สร้างใหม่และเก็บ artifact ผูกกับ commit ที่รัน
ผล local ไม่ยืนยันผล GitHub Actions บน Linux ซึ่งต้องดู workflow ของ commit หลัง push
UAT, ความเร็วบนอุปกรณ์จริง, SUS และ RCA ของ defect จริงยังไม่ได้ทำในรอบนี้

API test 3,117 สินค้าใช้ CSV สังเคราะห์ที่สร้างใน test ไม่พึ่ง catalog ของร้าน
กรณี REQ-TC 62 ข้อมีขั้นตอนและผลคาดหวัง แต่ยังไม่ได้รัน requirement-level acceptance

`npm audit` รอบนี้พบ dependency เดิม 3 รายการ: body-parser (high), zod (high), qs (moderate)
งานเอกสารครั้งนี้ไม่ได้ปรับ dependency หรืออ้างว่าทดสอบโจมตีจริง ต้องวางแผนแก้ lockfile และ regression แยก
