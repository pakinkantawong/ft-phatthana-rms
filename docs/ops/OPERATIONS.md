# การสำรองและตรวจรุ่นก่อนใช้งาน

repository นี้เก็บ API ใน backend/ และ Flutter source ใน app/ ส่วน web/ คือไฟล์ที่ Docker เสิร์ฟ
ขั้นตอนการเปลี่ยนฐานข้อมูลต้องใช้ผู้ดูแลและค่าการเชื่อมต่อที่เก็บนอก git

1. ตรวจ API/client version และรัน syntax, unit, integration และ Flutter tests
2. สำรองด้วย `node --env-file=.env.cloud backend/scripts/backup-database.mjs backup <label>`
3. ตรวจสำรองด้วย `node backend/scripts/backup-database.mjs verify <backup-directory> --migrate` บนสำเนา
4. ตรวจ Docker image และเว็บที่ build ให้ตรงรุ่น จากนั้นใช้กระบวนการ release ของทีม
5. หากมี migration ให้ตรวจความเข้ากันได้กับโค้ดก่อนใช้ `npm run db:migrate:cloud`
6. ตรวจ `/health`, `/version.json`, reconciliation และข้อมูลหลังเปลี่ยนรุ่น

รันทุกคำสั่งจากรากของ repository บน Windows ให้ตั้ง `POSTGRES_BIN` เป็นโฟลเดอร์ bin ของ PostgreSQL 18 ก่อนสำรองหรือรันชุดทดสอบ integration

งานเอกสารรอบนี้ไม่ได้รัน migration หรือคำสั่งแก้ข้อมูลร้าน
workflow สำรองข้อมูลเดิม `.github/workflows/database-backup.yml` คงใช้งานแยกจาก quality.yml
