# F.T. พัฒนา Cloud RMS

เว็บแอปพลิเคชันช่วยพนักงานและผู้จัดการร้าน F.T. พัฒนา จัดการการขาย สินค้าคงคลัง และการเงินร่วมกันบนคลาวด์

## 1. ภาพรวมโครงงาน

- รหัสทีม ENGSE601: **T02** โครงงาน ENGSE212 ภาคการศึกษาที่ 2/2569
- ชื่อโครงงาน: การพัฒนาเว็บแอปพลิเคชันสำหรับบริหารการขายและสินค้าคงคลังบนคลาวด์แบบเรียลไทม์สำหรับร้าน F.T. พัฒนา
- ระบบทำอะไร: จัดการสินค้าแยกกล่องและเชลฟ์ ขายและออกใบเสร็จ รับเข้า ย้าย ตรวจนับ เปลี่ยนและเคลมสินค้า พร้อมบันทึกรายจ่าย นับเงิน ส่งมอบเงิน และรายงานตามสิทธิ์ ข้อมูลธุรกรรมและสต็อกใช้ฐานข้อมูลร่วมกันและแจ้งการเปลี่ยนแปลงผ่าน WebSocket
- ผู้ใช้หลัก: พนักงานและผู้จัดการร้าน ลูกค้าและผู้ขายเกี่ยวข้องกับธุรกรรมแต่ไม่ใช่บัญชีผู้ใช้ภายในตาม SRS v1.1
- หน่วยงานที่ร่วมโครงงาน: ร้าน F.T. พัฒนา เป็นแหล่งความต้องการและกลุ่มผู้ใช้เป้าหมายสำหรับ UAT
- สถานะ ณ 14 ธันวาคม 2569: API รุ่น `2.19.0` มี source และชุดทดสอบแล้ว มีชุดแผน/ออกแบบ/รายงาน V&V และผล CI ล่าสุด; หลักฐานไม่ได้กำหนดหมายเลข Sprint ผล inspection ข้ามทีมและ UAT ยังรอเก็บจริง
- ระบบที่ deploy แล้ว: **[เปิดเว็บโปรเจค](https://ft-phatthana-rms.onrender.com/)** บน Render; หน้าเว็บตอบ HTTP 200 เมื่อ 14 ธันวาคม 2569 การเปิดหน้าเว็บได้ยังไม่ใช่ผลผ่าน UAT
- ข้อกำหนดปัจจุบัน: **[SRS-T02.docx](docs/srs/SRS-T02.docx)** และ [PDF](docs/srs/SRS-T02.pdf) ฉบับ 1.1 วันที่ 27 ธันวาคม 2569 (ชุดที่ส่ง CP1 วันที่ 10 ธันวาคมอยู่ที่ [tag srs-v1.1](https://github.com/pakinkantawong/ft-phatthana-rms/tree/srs-v1.1)); [บันทึก baseline ของฉบับ 1.0 เดิม](docs/srs/v1.0/README.md)

**ส่วนที่ต้องปรับให้ตรงกัน:** โค้ดรุ่น 2.19.0 ใช้ QR ของร้านที่มียอดของรายการและให้พนักงานตรวจสลิป ตาม SRS และไม่มี Omise adapter/webhook แล้ว แต่เอกสาร V&V บางส่วนยังอ้างรุ่น 2.16.12 และ Omise จึงต้องเทียบขอบเขตใหม่ก่อนรับรองระบบ จุดที่ต้องปรับจากโค้ดจริงอยู่ใต้ตารางที่ 3 ของ [SDD 0.1](https://github.com/pakinkantawong/ft-phatthana-rms/blob/before-tidy-2026-12-29/docs/design/SDD-T02.pdf) ส่วน [สถานะเทียบ SRS กับระบบ](docs/vv/srs-v1.1-alignment.md) เป็นบันทึกก่อนเปลี่ยนรุ่น

## 2. ทีมและหน้าที่

ตารางนี้เป็นตารางอ้างอิงหน้าที่หลักสำหรับเอกสาร V&V และจุดตรวจต่าง ๆ การทบทวน/ลงนามต้องบันทึกผู้ทำและผลจริงในแต่ละจุดตรวจ

| สมาชิก | GitHub | บทบาทในโครงงาน | ฟีเจอร์หรือโมดูลที่รับผิดชอบ | งาน V&V ที่รับผิดชอบ |
|---|---|---|---|---|
| นายภาคิน กันทะวงค์ | [@pakinkantawong](https://github.com/pakinkantawong) | Backend และฐานข้อมูล | Node.js/Express, PostgreSQL, สิทธิ์, ธุรกรรมขาย/สต็อก/การเงิน และ deploy | Unit/API/integration tests, CI, RTM และตรวจ SRS–SDD–API; ผู้บันทึก CP1 |
| นายธวัชชัย สุหงษา | [@Thawatchai67](https://github.com/Thawatchai67) | ความต้องการและ Frontend/UX | Flutter Web, หน้าจองานร้าน และคู่มือ | กรณีทดสอบจากผู้ใช้, system test, ประสาน UAT/SUS และผู้ตรวจ SRS ใน CP1 |

- อาจารย์ที่ปรึกษาโครงงาน: **อาจารย์นุรักษ์ ไชยศรี** ตาม SRS v1.1

## 3. เทคโนโลยีและการรันระบบ

- ภาษา/เฟรมเวิร์ก: JavaScript ES modules, Node.js 24, Express 5 และ Dart/Flutter Web
- ฐานข้อมูล/การสื่อสาร: PostgreSQL, HTTPS API และ WebSocket
- บริการภายนอก: Render (Docker) และ Neon PostgreSQL; รับโอนด้วย QR ของร้านและตรวจสลิปด้วยคน ไม่เชื่อม API ธนาคารหรือ payment gateway
- สิ่งที่ต้องติดตั้ง: Git, Node.js 24/npm, PostgreSQL สำหรับฐานทดสอบของตนเอง และ Flutter 3.47.7 เมื่อต้องแก้หรือทดสอบ frontend (เวอร์ชันตาม CI)

ติดตั้งบนเครื่องตัวเอง:

```sh
git clone https://github.com/pakinkantawong/ft-phatthana-rms.git
cd ft-phatthana-rms
npm ci
```

สร้างฐาน PostgreSQL ทดสอบชื่อ `ft_rms_dev` และไฟล์ `.env` ที่ root ตั้งค่าให้ตรงกับฐานของตนเอง:

```dotenv
DATABASE_URL=postgresql://USER:PASSWORD@127.0.0.1:5432/ft_rms_dev
REQUIRE_CLOUD=false
JWT_SECRET=REPLACE_WITH_A_RANDOM_SECRET_OF_AT_LEAST_32_CHARACTERS
HOST=127.0.0.1
PORT=3200
PLAIN_HTTP=true
WEB_DIR=./web
SEED_DEMO=true
SEED_PASSWORD=
```

กรอก `SEED_PASSWORD` เป็นรหัส 6 หลักที่ไม่เรียงหรือซ้ำทั้งหมด เพื่อสร้างบัญชีเริ่มต้น `01` (manager) และ `02` (staff) ในฐานทดสอบใหม่ หลังสร้างบัญชีแล้วนำค่านี้ออกจาก `.env`

```sh
npm run migrate
npm start
```

เปิด [http://127.0.0.1:3200](http://127.0.0.1:3200) เว็บใช้ build ใน `web/` ส่วน source อยู่ใน `app/` ตัวแปรคลาวด์ดู [.env.cloud.example](.env.cloud.example) และขั้นตอนสำรองข้อมูลดู [คู่มือปฏิบัติการ](docs/ops/OPERATIONS.md)

รันชุดทดสอบ:

```sh
npm run check
npm run test:unit
npm run test:integration
cd app
flutter pub get
flutter analyze
flutter test --coverage
```

API/integration tests ใช้ PostgreSQL ชั่วคราวและข้อมูลสังเคราะห์ ผล UAT บนอุปกรณ์จริงต้องเก็บแยกจาก automated tests รายงาน coverage อยู่ใน CI artifacts และ `docs/vv/cp3/`

โครงสร้าง repo:

| โฟลเดอร์ | คืออะไร |
|---|---|
| `backend/` | API (Node.js), ฐานข้อมูล (`migrations/`, `views/`, `schema.sql`) และสคริปต์ดูแลระบบ (`scripts/`) |
| `app/` | source หน้าเว็บ Flutter และ widget tests |
| `web/` | หน้าเว็บที่ build แล้ว Render ใช้ชุดนี้ ไม่แก้ด้วยมือ |
| `tests/` | `unit/` และ `integration/` ของ backend |
| `docs/` | เอกสารส่งงาน: `srs/`, `design/`, `vv/` และคู่มือดูแลระบบใน `ops/` |
| `tools/` | เครื่องมือตรวจชุดส่งงาน (`vv/`) และงานสำรองฐานข้อมูล (`cloud-backup/`) |

`Dockerfile`, `render.yaml` และ `package.json` อยู่ที่รากเพราะ Render และ npm อ่านจากตรงนั้น เมื่อแก้ Flutter ต้อง build และอัปเดต `web/` จาก `app/build/web/` พร้อมตรวจรุ่น API/client ก่อน deploy

## 4. เอกสารของโครงงาน

| เอกสาร | ไฟล์ใน repo | ฉบับหรือสถานะ |
|---|---|---|
| สารบัญเอกสาร | [docs/README.md](docs/README.md) | ปรับล่าสุด 6 ธ.ค. 2569 |
| D05 แบบเสนอโครงงาน SE02 | [proposal.pdf](docs/srs/proposal.pdf), [proposal.docx](docs/srs/proposal.docx) | ฉบับสมบูรณ์ล่าสุดที่เจ้าของส่งให้ 6 ธ.ค. 2569; ใช้ไฟล์ต้นฉบับโดยไม่แปลงหรือแก้เนื้อหา |
| SRS และ RTM ปัจจุบัน | [SRS-T02.docx](docs/srs/SRS-T02.docx), [PDF](docs/srs/SRS-T02.pdf), [RTM หลัก](docs/srs/RTM-T02.csv) | 1.1 วันที่ 27 ธ.ค. 2569; 116 FR, 16 NFR และ 31 DR/UI/SI; ชุดที่ส่ง CP1 อยู่ที่ [tag srs-v1.1](https://github.com/pakinkantawong/ft-phatthana-rms/tree/srs-v1.1) |
| สถานะเทียบ SRS กับระบบ | [srs-v1.1-alignment.md](docs/vv/srs-v1.1-alignment.md) | ขอบเขต QR/สลิปและงานก่อนรับรอง |
| เอกสารออกแบบ | [SDD-T02.docx](docs/design/SDD-T02.docx), [PDF](docs/design/SDD-T02.pdf), [openapi.yaml](docs/design/openapi.yaml) | ฉบับ 1.0 (D08-B) ตาม SRS 1.1 วันที่ 27 ธ.ค. 2569; มีคำถามค้าง 14 ข้อ และยังไม่ใส่ tag |
| V&V Profile | [00-vv-profile.md](docs/vv/00-vv-profile.md) | 1.1 วันที่ 6 ธ.ค. 2569 |
| ใบงานกรณีศึกษา | [01-case-analysis.pdf](docs/vv/01-case-analysis.pdf) | D03 ใบงานที่มีอยู่ใน repo |
| Issue tracker | [d04-issue-tracker.md](docs/vv/d04-issue-tracker.md) | D04 วิธีบันทึกข้อบกพร่อง |
| V&V Strategy | [02-vv-strategy.md](docs/vv/02-vv-strategy.md) | 1.1 แผนตามขอบเขต SRS ปัจจุบัน |
| CP1 ทบทวน SRS | [cp1/](docs/vv/cp1/) | ชุดส่ง 10 ธ.ค. 2569: ส่งผล T03 แล้ว; รับ 14 ข้อ แก้ 12 และติดตามนโยบาย 2; มีผล AI รอบสองและ SRS 1.1 |
| CP2 แผนการทดสอบหลัก | [cp2/](docs/vv/cp2/) | [Master Test Plan 1.0](docs/vv/cp2/master-test-plan.md) พร้อม risk/criteria/PERT |
| CP3 ออกแบบการทดสอบและ component tests | [cp3/](docs/vv/cp3/) | [TDS](docs/vv/cp3/test-design-specification.md), [ผล CI 6 ธ.ค.](docs/vv/cp3/verification-2026-12-06.md); cases ใหม่ยัง NOT RUN |
| CP4 ผล integration/system/UAT/NFR | [cp4/](docs/vv/cp4/) | [Execution report](docs/vv/cp4/test-execution-report.md); ผลอุปกรณ์/UAT ไม่รวมในรอบนี้ |
| CP5 สรุป V&V | [cp5/](docs/vv/cp5/) | [Completion report](docs/vv/cp5/test-completion-report.md) เทียบ exit criteria; NO-GO ต่อการรับรองทั้งระบบ |
| D10/D11 กรณีทดสอบปัจจุบัน | [test-cases/](docs/vv/test-cases/), [RTM](docs/vv/rtm-srs-v1.1.md) | 20 D10 subcases และ GWT/state cases ตาม SRS 1.1 |
| เอกสารรุ่นเก่าที่เอาออก | [tag before-tidy-2026-12-29](https://github.com/pakinkantawong/ft-phatthana-rms/tree/before-tidy-2026-12-29) | ภาพของ repo ก่อนจัดโครงสร้าง 29 ธ.ค. 2569 |
| ข้อมูลทดสอบและแผน UAT | [test-data-plan.md](docs/vv/test-data-plan.md), [uat-plan.md](docs/vv/uat-plan.md) | แผน รอปรับตาม SRS 1.1 และรันทดสอบ |
| RCA และ Showcase | [rca.md](docs/vv/rca.md), [showcase/](docs/vv/showcase/) | RCA 3 defect ชุดส่งงานที่ตรวจพบจริง; Showcase PDF ยังเป็นร่างเดิม |
| คู่มือดูแลระบบและข้อกำหนดเพิ่มเติม | [OPERATIONS.md](docs/ops/OPERATIONS.md), [SECURITY-VERIFICATION.md](docs/ops/SECURITY-VERIFICATION.md), [REQUIREMENTS-ADDENDUM.md](docs/ops/REQUIREMENTS-ADDENDUM.md) | คู่มือและผลตรวจรุ่น 2.16.11 อ่านร่วมกับสถานะเทียบ SRS |

## 5. การทำงานร่วมกันและการแจ้งข้อบกพร่อง

- branch หลัก: `main` การปรับเอกสารครั้งนี้ push ตรงตามคำขอเจ้าของ repo; แนวทางงานถัดไปคือแยก branch และเปิด pull request ให้เพื่อนรีวิวอย่างน้อย 1 คนก่อน merge ยังไม่อ้างว่าตั้ง branch protection แล้ว
- CI: [Quality and V&V](.github/workflows/quality.yml) รันทุก pull request และ push เข้า `main` ตรวจ syntax, Node unit/integration พร้อม coverage และ Flutter analyze/tests
- งานที่ CI ไม่ผ่านต้องแก้ก่อนรวมโค้ด หาก test ไม่นิ่งให้เปิด issue พร้อมหลักฐาน
- แจ้งข้อบกพร่องที่ [GitHub Issues](https://github.com/pakinkantawong/ft-phatthana-rms/issues/new/choose) โดยใช้ [แบบบันทึก defect](.github/ISSUE_TEMPLATE/defect.yml) ระบุ requirement, commit, ขั้นตอนทำซ้ำ, ผลคาดหวัง/ผลจริง และหลักฐาน ติดป้าย `type:defect` กับ `severity:critical`, `severity:major` หรือ `severity:minor` ตามผลกระทบ
- รุ่นเอกสารใช้ Git tag เช่น `srs-v1.0`, `srs-v1.1` และ `sdd-v1.0` โดยตรวจเนื้อหาที่ tag อ้างถึงก่อนใช้เป็น baseline ชื่อไฟล์ 1.1 เพียงอย่างเดียวไม่ยืนยันว่าผ่านกิจกรรม CP1
- เก็บค่าลับใน environment หรือ `.env` ที่ไม่ commit และใช้ข้อมูลทดสอบสังเคราะห์ใน repo/CI

รูปแบบอ้างอิง [แม่แบบ README ENGSE601](https://se-rmutl.github.io/engse601/handouts/readme-template.md) และ [ข้อกำหนด REPO](https://se-rmutl.github.io/engse601/deliverables.html#item-REPO) ตรวจวันที่ 6 ธันวาคม 2569
