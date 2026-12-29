// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ตัวแทนของ decodeQr เมื่อไม่ได้รันในเบราว์เซอร์: อ่านรูปไม่ได้
// └────────────────────────────────────────────────────────────

import 'dart:typed_data';

// ▸ นอกเบราว์เซอร์ไม่มีตัวอ่าน คืน null เสมอ
/// Outside a browser there is no reader for a picture.
Future<String?> decodeQr(Uint8ClampedList grey, int width, int height) async =>
    null;
