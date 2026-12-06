# เอกสารออกแบบ — D08

| เอกสาร | ฉบับ/สถานะ |
|---|---|
| [SDD-T02.md](SDD-T02.md), [Word](SDD-T02.docx), [PDF](SDD-T02.pdf) | 1.0 ฐานโค้ดเดิม; Word/PDF ยังไม่ได้ปรับตาม SRS 1.1 |
| [Architecture](figures/architecture.mmd), [ERD](figures/erd.mmd) | แผนภาพบางส่วนสำหรับทบทวน |
| [openapi.yaml](openapi.yaml) | เฉพาะ health/login ยังไม่ครบ API ระบบ |

SRS ปัจจุบันคือ [SRS-T02-v1.1.docx](../srs/SRS-T02-v1.1.docx) ใช้ QR ร้าน/ตรวจสลิปด้วยคน ขณะที่ SDD เดิมอธิบาย Omise ต้องปรับ C2/deployment, ER, sequence, ADR และ API ฉบับเต็ม พร้อมเชื่อม [RTM 139 รายการ](../vv/rtm-srs-v1.1.md) ก่อน walkthrough

ผู้รับผิดชอบ: ภาคินจัดทำสถาปัตยกรรม/ข้อมูล/API; ธวัชชัยตรวจ flow และ UX ตาม [ตารางหลัก](../../README.md#2-ทีมและหน้าที่) รายการค้างดู [alignment](../vv/srs-v1.1-alignment.md)

แม่แบบอ้าง [D08](https://se-rmutl.github.io/engse601/deliverables.html#item-D08)
