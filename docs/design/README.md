# แบบระบบ SDD ฉบับ 1.0 ของทีม T02 (D08-B)

| เรื่อง | ไฟล์ |
|---|---|
| เล่มแบบ | [Word](SDD-T02.docx) · [PDF](SDD-T02.pdf) |
| สัญญา API ระบบใหม่ 149 รายการ | [openapi.yaml](openapi.yaml) |
| ทะเบียน API สิทธิ์ และผล | [api-operations-t02.csv](api-operations-t02.csv) |
| พจนานุกรมข้อมูล 71 ตาราง | [data-dictionary-full.csv](data-dictionary-full.csv) |
| แผนภาพ | [figures/drawio/](figures/drawio/) ต้นฉบับ [แผนภาพทั่วไป](figures/drawio/SDD-diagrams.drawio) และ [ERD](figures/drawio/SDD-ERD.drawio) |
| ข้อกำหนดและสอบย้อนกลับ | [SRS 1.1](../srs/SRS-T02.pdf) · [RTM](../srs/RTM-T02.csv) · [แผนทดสอบ](../srs/test-cases-planned.csv) |

แบบนี้เป็นของระบบใหม่ โค้ดใน repo ยังไม่ตรงกับสัญญา API นี้ และแผนทดสอบ 163 รายการยังไม่ได้รัน

## ประเด็นค้าง

- คำถามที่ทีมต้องตอบ 14 ข้ออยู่ในภาคผนวก ก ของเล่ม และมีผลกับข้อกำหนด 12 ข้อที่ RTM ระบุสถานะ "ทวน SDD"
- หน้าปกระบุฉบับ 1.0 แต่ตารางประวัติการแก้ไขระบุ 1.1 ต้องยืนยันก่อนใส่ tag `sdd-v1.0`

## ฉบับก่อนหน้า

| ฉบับ | ดูได้ที่ |
|---|---|
| 0.1 วันที่ 14 ธ.ค. 2569 (D08-A) | [tag before-tidy-2026-12-29](https://github.com/pakinkantawong/ft-phatthana-rms/tree/before-tidy-2026-12-29/docs/design) |
| 1.0 เดิมของโค้ด 2.16.12 ที่ใช้ Omise | [v1.0/](v1.0/SDD-T02.md) |

## บันทึกการแก้ไข

- **29 ธ.ค. 2569** นำ SDD ชุดใหม่แทน 0.1 พร้อมสัญญา API ฉบับเต็ม และแก้ชื่อไฟล์ที่เล่มอ้างให้ตรงกับชื่อที่รายวิชากำหนด ได้แก่ `openapi.yaml` และ `SRS-T02.docx` เนื้อหาการออกแบบไม่เปลี่ยน
