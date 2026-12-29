# เอกสารโครงงาน F.T. พัฒนา Cloud RMS

ทีม T02 อัปเดต 6 ธันวาคม 2569 ตามแม่แบบ ENGSE601 ตารางสมาชิกและหน้าที่หลักอยู่ที่ [README หัวข้อ 2](../README.md#2-ทีมและหน้าที่) เว็บโปรเจค: [ft-phatthana-rms.onrender.com](https://ft-phatthana-rms.onrender.com/)

## 1. เอกสารข้อกำหนดและการออกแบบ

| เอกสาร | ไฟล์ | ฉบับ/สถานะ |
|---|---|---|
| SRS | [SRS-T02.docx](srs/SRS-T02.docx), [PDF](srs/SRS-T02.pdf) | 1.1 วันที่ 27 ธ.ค. 2569; [บันทึกฉบับ 1.0](srs/v1.0/README.md) |
| RTM | [RTM-T02.csv](srs/RTM-T02.csv) | 163 ข้อตาม SRS 1.1 วันที่ 27 ธ.ค. 2569 รอผลทดสอบ |
| การเทียบขอบเขตใหม่กับของเดิม | [srs-v1.1-alignment.md](vv/srs-v1.1-alignment.md) | QR ร้าน/ตรวจสลิปด้วยคนต่างจาก Omise ในโค้ดเดิม |
| SDD | [Word](design/SDD-T02.docx), [PDF](design/SDD-T02.pdf) | ฉบับ 1.0 (D08-B) ยังไม่ใส่ tag; [SDD 1.0 เดิม](design/v1.0/SDD-T02.md) |
| สถาปัตยกรรม/ER/API | [design/](design/) | แผนภาพและ [สัญญา API](design/openapi.yaml) 149 รายการ |

D05 ใช้ [SE02 ฉบับสมบูรณ์ PDF](srs/proposal.pdf) และ [ต้นฉบับ Word](srs/proposal.docx) ที่เจ้าของส่งให้วันที่ 6 ธันวาคม 2569 ส่วน SRS 1.1 เป็นชุด D07 แยกต่างหาก ประวัติชุดเดิมดู [บันทึกการเทียบขอบเขต](vv/srs-v1.1-alignment.md)

## 2. ชุดงาน V&V ตามรายวิชา

| งาน | ชิ้นงาน | สถานะ |
|---|---|---|
| D02 | [V&V Profile](vv/00-vv-profile.md) | 1.1 ปรับตาม SRS ปัจจุบัน |
| D03 | [ใบงานกรณีศึกษา](vv/01-case-analysis.pdf) | ต้นฉบับที่มีใน repo |
| D04 | [Issue tracker](vv/d04-issue-tracker.md) | แนวทาง labels และ defect form |
| D05 | [proposal.pdf](srs/proposal.pdf), [proposal.docx](srs/proposal.docx) | SE02 ฉบับสมบูรณ์จากเจ้าของ อัปเดต 6 ธ.ค. 2569 |
| D07 | [SRS](srs/SRS-T02.docx), [RTM](srs/RTM-T02.csv) | ฉบับ 1.0 อยู่ที่ tag `srs-v1.0` ฉบับ CP1 อยู่ที่ tag `srs-v1.1` |
| D06 | [V&V Strategy](vv/02-vv-strategy.md) | 1.1 แผนทดสอบตามความเสี่ยง |
| CP1 | [Inspection SRS](vv/cp1/) | มีโครงตามแม่แบบ รอผลตรวจจากทีมคู่ |
| D08 | [เอกสารออกแบบ](design/) | ส่ง D08-A แล้ว; D08-B เตรียมไฟล์แล้ว รอยืนยันและใส่ tag |
| D09/D15 | [Quality workflow](../.github/workflows/quality.yml) | มี syntax/analyzer และ tests; ยังต้องเก็บ PR review จริงสำหรับ D09 |
| CP2 | [แผนการทดสอบหลัก](vv/cp2/) | [แผนหลัก 1.0](vv/cp2/master-test-plan.md) มี risk/entry/exit/PERT |
| D10/D11/CP3 | [กรณีทดสอบ](vv/test-cases/), [CP3](vv/cp3/) | มี [D10/D11](vv/test-cases/) และ [TDS](vv/cp3/test-design-specification.md); [ผล CI 6 ธ.ค.](vv/cp3/verification-2026-12-06.md) แยกจาก execution cases ใหม่ |
| D12 | [แผนข้อมูลทดสอบ](vv/test-data-plan.md) | ข้อมูลสังเคราะห์ รอเทียบกรณีใหม่ |
| D13 | [Integration tests](../tests/integration/) | จุดเรียกชุดทดสอบเดิม |
| D14/CP4 | [แผน UAT](vv/uat-plan.md), [CP4](vv/cp4/) | [Execution report](vv/cp4/test-execution-report.md) มีผล automated จริง; UAT ข้ามตามเจ้าของ |
| D16/CP5 | [RCA](vv/rca.md), [CP5](vv/cp5/) | [RCA](vv/rca.md) มี defect ชุดส่งงาน 3 รายการ; [completion report](vv/cp5/test-completion-report.md) เสนอ NO-GO ต่อการรับรองทั้งระบบ |
| SHOW | [Showcase](vv/showcase/) | ร่าง ต้องเติมผล/หลักฐานก่อนนำเสนอ |

## 3. คู่มือและประวัติระบบ

[OPERATIONS.md](ops/OPERATIONS.md), [SECURITY-VERIFICATION.md](ops/SECURITY-VERIFICATION.md) และ [REQUIREMENTS-ADDENDUM.md](ops/REQUIREMENTS-ADDENDUM.md)

เอกสารรุ่นเก่าที่เอาออกเมื่อ 29 ธ.ค. 2569 ดูได้ที่ [tag before-tidy-2026-12-29](https://github.com/pakinkantawong/ft-phatthana-rms/tree/before-tidy-2026-12-29)

แม่แบบและรายการส่งงาน: [ENGSE601](https://se-rmutl.github.io/engse601/deliverables.html)

