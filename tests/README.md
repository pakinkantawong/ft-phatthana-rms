# ชุดทดสอบของทีม

ใช้ชุดทดสอบจริงใน `test/` และ `app/test/` ต่อไป เพื่อรักษา import และคำสั่งเดิม
โฟลเดอร์นี้เป็นจุดเรียกและจัดหมวดตามโครงสร้างส่งงาน ไม่คัดลอก test ให้ซ้ำกัน

```sh
npm ci
node tests/run.mjs unit --coverage
node tests/run.mjs integration --coverage
cd app
flutter pub get
flutter analyze
flutter test --coverage
```

Unit: database configuration และ Omise adapter ที่จำลอง HTTP ภายนอก
Flutter มีทั้ง unit และ widget tests จึงต้องอ่านชื่อกรณีก่อนอ้างว่าเป็นการทดสอบระดับใด
Integration: API/ธุรกรรม PostgreSQL และ webhook proxy ดู [integration/README.md](integration/README.md)
Coverage ของ backend ถูกเขียนลง `docs/vv/cp3/backend-*.lcov`; Flutter อยู่ที่ `app/coverage/lcov.info`
CI อัปโหลดทั้งสองชุดเป็น artifact และไม่ commit รายงานที่เปลี่ยนทุกครั้ง
ไม่มีเกณฑ์ coverage ที่อาจารย์ยืนยันในภาพ จึงรายงานค่าจริงและยังไม่กำหนดเปอร์เซ็นต์ผ่านเอง
