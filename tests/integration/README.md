# Integration และ API tests — D13

รันจากราก repository: `node tests/run.mjs integration --coverage`

| ชุดทดสอบจริง | ขอบเขต |
|---|---|
| `tests/integration/api.test.mjs` | authentication, sales, stock, migration, permissions, session, evidence |
| `tests/integration/operations.test.mjs` | exchange, claims, cash drawer, day close, concurrency |

รันทีละไฟล์ด้วย `--test-concurrency=1` เพื่อลดปัญหาชุด PostgreSQL ทำงานพร้อมกัน
API tests สร้างฐาน PostgreSQL ชั่วคราวบน loopback ของตนเอง ไม่อ่านฐานร้านจาก `DATABASE_URL`
อ้างอิง Test Case ID ใน `docs/vv/test-cases/README.md` และ `docs/srs/RTM-T02.csv`
