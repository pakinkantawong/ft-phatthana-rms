# F.T. พัฒนา Cloud RMS

ระบบเว็บบริหารการขายและสินค้าคงคลังร้าน F.T. พัฒนา ประกอบด้วย Node.js/Express,
PostgreSQL และ Flutter Web รุ่น API 2.16.12 โดยใช้ข้อเสนอโครงงาน SE02 ฉบับสมบูรณ์เป็นฐานข้อกำหนด

| ตำแหน่ง | เนื้อหา |
|---|---|
| `*.mjs`, `scripts/`, `migrations/`, `views/` | source API และเครื่องมือฐานข้อมูล |
| `app/` | source Flutter Web และ unit/widget tests |
| `web/` | Flutter Web ที่ build ไว้สำหรับ Docker ปัจจุบัน |
| `test/` | Node unit/API/integration tests |
| `tests/` | จุดเรียกชุดทดสอบตามหมวดงาน V&V |
| `docs/` | SRS, SDD, RTM และงาน V&V ตาม D02–D16, CP1–CP5, SHOW |
| `.github/workflows/quality.yml` | syntax/analyzer และ tests ทุก PR/push main |

เริ่มอ่านเอกสารที่ [docs/README.md](docs/README.md)
ต้นฉบับข้อเสนออยู่ที่ [proposal.docx](docs/srs/proposal.docx) และ [proposal.pdf](docs/srs/proposal.pdf)
คู่มือรูปเล่มอยู่ที่ [thesis-handbook.pdf](docs/reference/thesis-handbook.pdf)
คำแนะนำในเอกสารเป็นข้อกำหนดโครงงานและแนวทางจัดรูปเล่ม ไม่ใช่คำสั่งให้เปลี่ยนบัญชีหรือข้อมูลร้าน
SRS/SDD และหลักฐานส่งงานใหม่ยังเป็นร่าง ทีม T02 ต้องยืนยันผู้ทบทวนและผลภาคสนามก่อนส่งจริง

## ตรวจสอบในเครื่อง

ใช้ Node.js 24 และ Flutter 3.47.7 ตามชุดที่ตรวจในเครื่อง

```sh
npm ci
npm run check
node tests/run.mjs unit --coverage
node tests/run.mjs integration --coverage
cd app
flutter pub get
flutter analyze
flutter test --coverage
```

API tests สร้าง PostgreSQL ชั่วคราวของตนเอง ใช้สินค้าและการชำระเงินจำลอง
ชุดทดสอบ 3,117 สินค้าใช้ข้อมูลสังเคราะห์ ไม่ต้องนำเข้าข้อมูลร้าน
รายงาน coverage อยู่ใน `docs/vv/cp3/` และ CI artifacts; ไม่ถือเป็นผล UAT บนอุปกรณ์จริง

## ใช้และปรับรุ่นระบบ

Docker ยังคงรัน API จากราก repository และเสิร์ฟเว็บจาก `web/`
การเพิ่มเอกสารและ tests ไม่เปลี่ยน Docker image เพราะ `.dockerignore` ใช้ allowlist
คำสั่ง `npm start` ต้องมี environment สำหรับฐานข้อมูลและ secret ตาม `.env.cloud.example`
ห้าม commit `.env`, credentials, database dumps, signing keys หรือข้อมูลส่วนบุคคลจริง

เมื่อแก้ Flutter ให้ build ใน `app/` แล้วตรวจรุ่น API/client ให้ตรงกันก่อนนำผลจาก `app/build/web/`
ไปแทน `web/` การ push เข้า main อาจกระตุ้น Render ตามการตั้งค่าบริการที่มีอยู่
การเปลี่ยนฐานข้อมูลต้องสำรองและซ้อมกู้คืนก่อน ตาม [คู่มือสำรอง](docs/OPERATIONS.md)
Omise Live และ UAT ต้องตรวจสถานะกับเจ้าของระบบก่อนใช้งานจริง
