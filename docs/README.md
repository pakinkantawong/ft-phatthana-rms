# เอกสารโครงงาน F.T. พัฒนา Cloud RMS

ทีม T02 อัปเดต 6 ธันวาคม 2569 ตามแม่แบบ ENGSE601 ตารางสมาชิกและหน้าที่หลักอยู่ที่ [README หัวข้อ 2](../README.md#2-ทีมและหน้าที่) เว็บโปรเจค: [ft-phatthana-rms.onrender.com](https://ft-phatthana-rms.onrender.com/)

## 1. เอกสารข้อกำหนดและการออกแบบ

| เอกสาร | ไฟล์ | ฉบับ/สถานะ |
|---|---|---|
| SRS | [SRS-T02.docx](srs/SRS-T02.docx), [PDF](srs/SRS-T02.pdf) | 1.0 วันที่ 7 ธ.ค. 2569 ชุด v1.0-verified ที่เจ้าของเลือก |
| RTM ปัจจุบัน | [rtm-current.md](vv/rtm-current.md) | ถอดจาก SRS 139 รายการ รอทบทวน/ทดสอบ |
| การเทียบขอบเขตใหม่กับของเดิม | [srs-v1.1-alignment.md](vv/srs-v1.1-alignment.md) | QR ร้าน/ตรวจสลิปด้วยคนต่างจาก Omise ในโค้ดเดิม |
| SDD | [SDD-T02.md](design/SDD-T02.md), [Word](design/SDD-T02.docx), [PDF](design/SDD-T02.pdf) | 1.0 อธิบายโค้ดเดิม ยังไม่ยืนยันความตรงกับ SRS 1.1 |
| สถาปัตยกรรม/ER/API | [design/](design/) | แผนภาพและ OpenAPI บางส่วน |
| คู่มือรูปเล่ม | [reference/](reference/) | เอกสารอ้างอิง |

D05 ใช้ [SE02 ฉบับสมบูรณ์ PDF](srs/proposal.pdf) และ [ต้นฉบับ Word](srs/proposal.docx) ที่เจ้าของส่งให้วันที่ 6 ธันวาคม 2569 ส่วน SRS 1.1 เป็นชุด D07 แยกต่างหาก ประวัติชุดเดิมดู [บันทึกการเทียบขอบเขต](vv/srs-v1.1-alignment.md)

## 2. ชุดงาน V&V ตามรายวิชา

| งาน | ชิ้นงาน | สถานะ |
|---|---|---|
| D02 | [V&V Profile](vv/00-vv-profile.md) | 1.1 ปรับตาม SRS ปัจจุบัน |
| D03 | [ใบงานกรณีศึกษา](vv/01-case-analysis.pdf) | ต้นฉบับที่มีใน repo |
| D04 | [Issue tracker](vv/d04-issue-tracker.md) | แนวทาง labels และ defect form |
| D05 | [proposal.pdf](srs/proposal.pdf), [proposal.docx](srs/proposal.docx) | SE02 ฉบับสมบูรณ์จากเจ้าของ อัปเดต 6 ธ.ค. 2569 |
| D07 | [SRS](srs/SRS-T02.docx), [RTM](vv/rtm-current.md) | SRS 1.0 วันที่ 7 ธ.ค. 2569 ตามไฟล์ที่เจ้าของเลือกส่ง |
| D06 | [V&V Strategy](vv/02-vv-strategy.md) | 1.1 แผนทดสอบตามความเสี่ยง |
| CP1 | [Inspection SRS](vv/cp1/) | มีโครงตามแม่แบบ รอผลตรวจจากทีมคู่ |
| D08 | [เอกสารออกแบบ](design/) | ร่าง 1.0 รอปรับ SRS 1.1 |
| D09/D15 | [Quality workflow](../.github/workflows/quality.yml) | มี syntax/analyzer และ tests; ยังต้องเก็บ PR review จริงสำหรับ D09 |
| CP2 | [แผนการทดสอบหลัก](vv/cp2/) | [แผนหลัก 1.0](vv/cp2/master-test-plan.md) มี risk/entry/exit/PERT |
| D10/D11/CP3 | [กรณีทดสอบ](vv/test-cases/), [CP3](vv/cp3/) | มี [D10/D11](vv/test-cases/) และ [TDS](vv/cp3/test-design-specification.md); [ผล CI 6 ธ.ค.](vv/cp3/verification-2026-12-06.md) แยกจาก execution cases ใหม่ |
| D12 | [แผนข้อมูลทดสอบ](vv/test-data-plan.md) | ข้อมูลสังเคราะห์ รอเทียบกรณีใหม่ |
| D13 | [Integration tests](../tests/integration/) | จุดเรียกชุดทดสอบเดิม |
| D14/CP4 | [แผน UAT](vv/uat-plan.md), [CP4](vv/cp4/) | [Execution report](vv/cp4/test-execution-report.md) มีผล automated จริง; UAT ข้ามตามเจ้าของ |
| D16/CP5 | [RCA](vv/rca.md), [CP5](vv/cp5/) | [RCA](vv/rca.md) มี defect ชุดส่งงาน 3 รายการ; [completion report](vv/cp5/test-completion-report.md) เสนอ NO-GO ต่อการรับรองทั้งระบบ |
| SHOW | [Showcase](vv/showcase/) | ร่าง ต้องเติมผล/หลักฐานก่อนนำเสนอ |

## 3. คู่มือและประวัติระบบ

[OPERATIONS.md](OPERATIONS.md), [UAT-PLAN.md](UAT-PLAN.md), [SECURITY-VERIFICATION.md](SECURITY-VERIFICATION.md), [AUTOMATIC-OMISE.md](AUTOMATIC-OMISE.md) และ [REQUIREMENTS-ADDENDUM.md](REQUIREMENTS-ADDENDUM.md) อธิบาย implementation หรือผลเก่า ต้องอ่านร่วมกับสถานะเทียบ SRS ปัจจุบัน

[rtm.csv](vv/rtm.csv), [กรณี REQ-TC เก็บใน archive](vv/archive/requirements-cases-legacy.md) และ self-review เดิมยังเก็บไว้เพื่อย้อนตรวจ แต่ไม่ได้ยืนยัน coverage ของ SRS 1.1 สถานะร่าง/รอทดสอบไม่ใช่การส่งผ่านหรือการอนุมัติของผู้สอน

แม่แบบและรายการส่งงาน: [ENGSE601](https://se-rmutl.github.io/engse601/deliverables.html)

เอกสารปัจจุบันเป็นชุด v1.0-verified ฉบับวันที่ 7 ธันวาคม อัปโหลดวันที่ 8 ธันวาคม 2569 ดู [บันทึก baseline](vv/srs-current-baseline.md) รายงานที่อ้าง SRS 1.1 วันที่ 6 ธันวาคมยังเป็นหลักฐานของรุ่นเดิม
