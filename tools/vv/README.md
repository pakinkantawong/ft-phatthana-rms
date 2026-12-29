# ส่งออกเอกสารร่าง

แก้ต้นฉบับ Markdown แล้วใช้ Python ที่มี python-docx พร้อม Codex `render_docx.py`,
LibreOffice, Poppler และฟอนต์ Leelawadee UI เพื่อสร้าง Word/PDF และภาพ QA ใหม่

```sh
python tools/vv/export-documents.py --renderer /absolute/path/to/render_docx.py
```

ส่งออก showcase เป็น PDF ส่วน SRS และ SDD แก้ในไฟล์ Word โดยตรง
ไฟล์ docs/vv/01-case-analysis.pdf เป็นใบงานต้นฉบับที่ผู้ใช้แนบ จึงไม่สร้างทับจาก Markdown สรุป
ภาพและ Word ชั่วคราวอยู่ใน `.review/vv/` ซึ่งไม่เข้า git
ต้องเปิดภาพตรวจทุกหน้าหลังแก้ไข ก่อน commit เอกสารส่งออก
PDF ทั้งหมดติดสถานะ DRAFT รอทีมตรวจและอนุมัติข้อมูล

สถานะ REVIEW หมายถึงชุดให้ตรวจ ไม่ใช่การลงชื่ออนุมัติหรือผลทดสอบผ่าน
