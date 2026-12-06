# กรณีทดสอบ — D10 D11

> ทะเบียนด้านล่างเป็นฐานเดิม 62 ข้อ (รวม Omise) ต้อง map ใหม่กับ [SRS 1.1/RTM 139 รายการ](../rtm-srs-v1.1.md) ก่อนอ้าง coverage หรือ acceptance ปัจจุบัน


10 กรณีเริ่มต้นนี้ครอบคลุมความเสี่ยงสำคัญ ส่วน RTM ขึ้นทะเบียน FR/NFR ทั้ง 62 ข้อจาก proposal.pdf แล้ว
กรณีระดับข้อกำหนดเพิ่มเติมครบ 62 ข้ออยู่ที่ [requirements-cases.md](requirements-cases.md) ทุกข้อมีสถานะ NOT RUN จนกว่าจะมีผลจริง
ทะเบียนเป็นดัชนีข้อกำหนด ไม่ใช่หลักฐานว่าตรวจผ่านหรือครอบคลุมรายละเอียดทุกเงื่อนไข
`VV-TC-xxx` เป็น ID ใหม่ของเอกสารนี้ ไม่เปลี่ยนชื่อ TC เดิมในโค้ด
ทุกกรณีใช้ฐานทดลองและสินค้าจำลอง หน่วยเงินของ API เป็นสตางค์

| Test Case ID | เงื่อนไขและวิธี | ผลที่คาด | ชุดทดสอบ |
|---|---|---|---|
| VV-TC-001 | staff เรียก API ที่อนุญาตเฉพาะ manager | ปฏิเสธและไม่เปลี่ยนข้อมูล | api: health, authentication and staff/manager permissions |
| VV-TC-002 | สต็อก 1 ชิ้น ยิงขายพร้อมกัน 2 คำขอคนละ key | สำเร็จครั้งเดียว stock ไม่ติดลบ | api: concurrent sales cannot oversell the last item |
| VV-TC-003 | ส่งคำขอขาย key เดิมพร้อมกัน | บิลและยอดเงินครั้งเดียว | api: replaying a sale key concurrently creates only one receipt |
| VV-TC-004 | จำลอง DB failure หลังเริ่มเขียน sale | rollback บิล stock audit request | api: database failure after writes rolls back sale, stock, audit and request |
| VV-TC-005 | idle 30 นาที อายุรวม 8 ชม. logout และ CSRF ผิด | session/mutation ถูกปฏิเสธตามกรณี | api: NFR-17 HttpOnly cookies, CSRF, idle timeout, absolute expiry, logout and revoked accounts |
| VV-TC-006 | login ผิดครบ 5 ครั้งต่อบัญชี/IP ใน 5 นาที | จำกัดคำขอ ไม่เปิดเผยบัญชี | api: NFR-18 five failures per account and IP in a five minute window, with identical unknown-account answers |
| VV-TC-007 | PDF/JPEG/PNG จริง ชนิดปลอม เกิน 5 MB และผู้ไม่มีสิทธิ์ | รับเฉพาะที่ถูกชนิด/ขนาด/สิทธิ์ | api: NFR-21 evidence accepts PDF through 5 MB, rejects spoofed types and oversized files, and stays private |
| VV-TC-008 | ขาย 16:59 และ 17:00 Asia/Bangkok | ลงรอบวันปัจจุบันและวันถัดไปตามลำดับ | operations: the round is cut at 17:00 Bangkok time: sold at 16:59 is that day, sold at 17:00 is the next |
| VV-TC-009 | ค้นหา 5 คน คนละ 20 ครั้งบนเครื่องจริง | p95 ไม่เกิน 2 วินาที | manual UAT-PLAN |
| VV-TC-010 | โอนเงิน Omise ถูกดึงซ้ำ หรือยังเป็น simulator | ไม่สร้างค่าธรรมเนียมจำลองหรือยอดขายซ้ำ | api: FR-31 manual finance routes are removed and simulator never invents fees |

บันทึกผลแยกจากนิยาม: Test Case ID, commit, เวลา, environment, actual result, PASS/FAIL/BLOCKED/NOT RUN,
log หรือ defect ID และผู้ตรวจ ใช้ workflow log ของ commit นั้นสำหรับกรณี automated
กรณี VV-TC-009 ยังต้องเก็บผลคนจริง ไม่สรุปจาก HTTP timing
