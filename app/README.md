# เว็บ F.T. พัฒนา

Flutter Web source สำหรับขาย รับเข้า ย้าย ตรวจนับ เปลี่ยน เคลม และจัดการเงินตามบทบาท
อ่านภาพรวมที่ [README ของระบบ](../README.md) และ [เอกสาร](../docs/README.md)

```sh
flutter pub get
flutter analyze
flutter test --coverage
flutter build web --release --no-web-resources-cdn --pwa-strategy=none --no-wasm-dry-run
```

ผล build อยู่ใน build/web/ ส่วน Docker ใช้ ../web/ ที่ build และตรวจรุ่นไว้แล้ว
การแก้ source ต้อง build และนำผลไปจัดรุ่นตามขั้นตอนของทีมก่อนขึ้นคลาวด์
web/zxing/ ต้องตรงกับ mobile_scanner ตาม scanner_test
