# กรณีทดสอบ — D10 และ D11

| ชิ้นงาน | เนื้อหา | สถานะ |
|---|---|---|
| [requirements-cases.md](requirements-cases.md) | 5 FR สำคัญจาก SRS 1.1, EP/BVA/decision table/concurrency รวม 20 subcases | DESIGNED; execution NOT RUN |
| [acceptance-state-cases.md](acceptance-state-cases.md) | 4 stories แบบ GWT และ 11 state cases (ST-07 มี 3 subcases) | DESIGNED; execution NOT RUN |
| [RTM จาก SRS](../rtm-srs-v1.1.md) | 139 requirement rows ใช้ TC ID จากต้นฉบับ | ทะเบียน ไม่ใช่ผล coverage 139/139 |
| [TDS](../cp3/test-design-specification.md) | เงื่อนไขทดสอบ/เทคนิค/ข้อมูล/เกณฑ์ผ่านและข้อจำกัด | 1.0 |
| [กรณีฐานเดิม 62 ข้อ](../archive/requirements-cases-legacy.md) | ประวัติ REQ-TC/Omise ก่อนเปลี่ยนขอบเขต | ไม่ใช่ชุดรับรอง SRS ปัจจุบัน |

ผล automated ที่มีจริงอ่าน [CI report 6 ธันวาคม 2569](../cp3/verification-2026-12-06.md) การบันทึกผลใหม่ต้องระบุ case, commit/tag, environment, data, actual result, status, log/defect และผู้ตรวจ ไม่ปรับเป็น PASS เพียงเพราะเขียนกรณีเสร็จ
