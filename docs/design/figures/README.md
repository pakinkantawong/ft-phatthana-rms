# แผนภาพการออกแบบ

architecture.mmd แสดงบริการและการติดต่อหลัก ส่วน erd.mmd แสดงความสัมพันธ์แกน
ผู้ใช้ สินค้า ขาย รับเข้า และจ่ายผู้ขายจาก schema.sql และ migrations/001_v1_catalog.sql,
002_v2_v3_operations.sql, 012_suppliers_cost.sql, 020_model_supplier.sql

ERD เป็นภาพย่อ ไม่ใช่ physical schema ทั้งหมด ตารางเงิน เคลม เปลี่ยน ตรวจนับ
และ gateway ยังต้องเพิ่มจาก migrations ก่อนใช้เป็น ERD ฉบับส่งตรวจ
ดู schema เต็มจาก migrations/ ตามลำดับ ไม่สร้างฐานจากภาพเพียงอย่างเดียว
