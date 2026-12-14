# เอกสารออกแบบ — D08

| เอกสาร | ฉบับ/สถานะ |
|---|---|
| SDD ปัจจุบัน: [Word](SDD-T02.docx), [PDF](SDD-T02.pdf) | ฉบับ 0.1 วันที่ 14 ธ.ค. 2569 สำหรับ D08-A ตาม SRS 1.1 และโค้ดรุ่น 2.19.0 |
| [C2](figures/SDD-T02-v0.1-C2.png), [C3](figures/SDD-T02-v0.1-C3.png), [ต้นฉบับ draw.io](figures/SDD-T02-v0.1-C2-C3.drawio) | รูปใน SDD 0.1 |
| [SDD-T02.md](SDD-T02.md) | ฉบับเก่า 1.0 ของโค้ด 2.16.12 ที่ใช้ Omise เก็บเพื่อย้อนตรวจ ไม่ใช่ต้นฉบับของ Word/PDF ปัจจุบัน |
| [Architecture](figures/architecture.mmd), [ERD](figures/erd.mmd) | แผนภาพเดิมบางส่วน ยังไม่ตรงโค้ดรุ่น 2.19.0 |
| [openapi.yaml](openapi.yaml) | เฉพาะ health/login ยังไม่ครบ API ระบบ |

SRS ปัจจุบันคือ [SRS-T02.docx](../srs/SRS-T02.docx) ฉบับ 1.1 ใช้ QR ร้าน/ตรวจสลิปด้วยคน SDD 0.1 ครอบคลุมบท 2 และหัวข้อ 3.1–3.3 ส่วนแผนภาพการติดตั้ง ER, sequence และ API ฉบับเต็มส่งใน D08-B จุดที่ต้องปรับจากโค้ดจริงอยู่ใต้ตารางที่ 3 ของ SDD

อย่ารัน `tools/vv/export-documents.py --only SDD-T02` เพราะจะสร้าง Word/PDF จาก `SDD-T02.md` ฉบับเก่าทับฉบับ 0.1

ผู้รับผิดชอบ: ภาคินจัดทำสถาปัตยกรรม/ข้อมูล/API; ธวัชชัยตรวจ flow และ UX ตาม [ตารางหลัก](../../README.md#2-ทีมและหน้าที่) รายการค้างดู [alignment](../vv/srs-v1.1-alignment.md)

แม่แบบอ้าง [D08](https://se-rmutl.github.io/engse601/deliverables.html#item-D08)
