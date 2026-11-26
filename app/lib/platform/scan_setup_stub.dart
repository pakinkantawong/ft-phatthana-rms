// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ตัวแทนของ prepareScanner เมื่อไม่ได้รันในเบราว์เซอร์: ปลั๊กอินกล้องมีตัวอ่านเองอยู่แล้ว
// └────────────────────────────────────────────────────────────

// ▸ prepareScanner นอกเบราว์เซอร์: ไม่ต้องเตรียมอะไร
/// Outside a browser the camera plugin brings its own reader: nothing to set.
Future<void> prepareScanner() async {}
