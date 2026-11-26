// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ตัวแทนของ saveFile เมื่อไม่ได้รันในเบราว์เซอร์ (เช่น ตอนทดสอบ): ไม่บันทึกอะไร
// └────────────────────────────────────────────────────────────

import 'dart:typed_data';

// ▸ saveFile นอกเบราว์เซอร์: ไม่บันทึกอะไร คืน false
/// Outside a browser there is nowhere to hand the file to: nothing is saved.
Future<bool> saveFile(Uint8List bytes, String name, String type) async => false;
