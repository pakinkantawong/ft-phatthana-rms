# เอกสารโครงงาน F.T. พัฒนา

โครงสร้างตามภาพอ้างอิง จัดทำวันที่ 26 พฤศจิกายน 2026 จากโค้ดรุ่น 2.16.12 และเอกสารใน repository
รหัส Dxx/CPx/SHOW ใช้เป็นป้ายส่งงานตามภาพ ไม่ใช่หลักฐานว่าอาจารย์ตรวจผ่านแล้ว
ทีม `T02` ยืนยันโดยผู้ใช้แล้ว เอกสารที่สร้างใหม่เป็น **ร่างเพื่อทบทวน** ไม่ใช่เอกสารอนุมัติ

ปรับตามแม่แบบ ENGSE601 วันที่ 1 ธันวาคม 2569: [ขอบเขตชุดส่งงานและข้อจำกัด](vv/submission-baselines.md)
SRS/SDD ฉบับ 1.0 ใช้ tags `srs-v1.0` และ `sdd-v1.0` สำหรับ baseline ก่อนการทบทวน
CP1 มี [self-review](vv/cp1/self-review.md) และ [revision log](vv/cp1/revision-log.md)
การตรวจไขว้ทีมในคาบและ UAT ยังต้องเก็บหลักฐานจริงตามแผน

| ตำแหน่ง | งาน | สถานะ |
|---|---|---|
| `../.github/workflows/quality.yml` | D09 D15 | syntax/analyzer และ tests ทุก PR/push main |
| `srs/` | D05 D07 CP1 | proposal ต้นฉบับ 57 หน้า และร่าง SRS |
| `design/` | D08 | ร่าง SDD, OpenAPI บางส่วน และแผนภาพ |
| `vv/00-vv-profile.md` | D02 | สมาชิกตาม proposal และบทบาท V&V ที่เสนอ |
| `vv/01-case-analysis.pdf` | D03 | ใบงาน CrowdStrike ต้นฉบับ 3 หน้าที่ผู้ใช้แนบ |
| `vv/d04-issue-tracker.md` | D04 | Issues, labels และลิงก์ใบงานที่ผู้ใช้เรียก D04 |
| `vv/02-vv-strategy.md` | D06 | กลยุทธ์ตามความเสี่ยง |
| `vv/cp1/` ถึง `vv/cp5/` | CP1–CP5 | checklist และผู้รับผิดชอบที่เสนอ รอสมาชิกยืนยัน |
| `vv/test-cases/`, `vv/rtm.csv` | D10 D11 | 10 mappings ไปยัง tests เดิม และ 62 กรณีระดับข้อกำหนดพร้อม RTM รอทบทวน/รัน |
| `vv/test-data-plan.md` | D12 | ข้อมูลจำลองและการแยก environment |
| `../tests/integration/` | D13 | จุดเรียก API และ integration tests เดิม |
| `vv/uat-plan.md` | D14 | ลิงก์แผน UAT เดิมและแบบบันทึก |
| `vv/rca.md` | D16 | แบบวิเคราะห์ 3 รายการ รอ defect จริง |
| `vv/showcase/slides.pdf` | SHOW | สไลด์ร่างจากหลักฐานใน repo |

คู่มือโครงสร้างรูปเล่มและ mapping: `reference/README.md` และ `reference/thesis-handbook.pdf`

แหล่งข้อกำหนดหลัก: `srs/proposal.pdf` ฉบับสมบูรณ์ที่ผู้ใช้ระบุวันที่ 26 พฤศจิกายน 2026
แหล่งข้อมูลการติดตั้งและประวัติ: `../README.md`, `REQUIREMENTS-ADDENDUM.md`,
`UAT-PLAN.md`, `SECURITY-VERIFICATION.md`, `AUTOMATIC-OMISE.md` และ source API/Flutter
ผลตรวจเก่าในเอกสารเหล่านี้เป็นประวัติ ต้องใช้ log รอบใหม่เมื่อต้องการอ้างผลปัจจุบัน

การส่งงานจริงของทีม T02: ยืนยันผู้รับผิดชอบ V&V ส่วนย่อย ทบทวน SRS/SDD
ทบทวนและรันกรณีระดับข้อกำหนดที่เชื่อมใน RTM เก็บผล CI และทำ UAT/RCA จากข้อมูลจริงก่อนเปลี่ยนสถานะเป็นส่งตรวจ
