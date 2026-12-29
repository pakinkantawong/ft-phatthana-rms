// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   อ่านข้อความใน QR จากรูปที่แนบ ใช้ตอนผู้จัดการตั้ง QR ของร้าน
// │   บนเว็บใช้ ZXing ที่เว็บเราแจกเอง (ไฟล์เดียวกับที่กล้องสแกนใช้)
// └────────────────────────────────────────────────────────────

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'qr_picture_stub.dart'
    if (dart.library.js_interop) 'qr_picture_web.dart';

// ▸ อ่านข้อความใน QR จากรูป คืน null ถ้าหา QR ไม่เจอ
/// The text of the QR code in a picture (JPEG or PNG), or null when none can
/// be read. Tried at a few sizes: a code that fails at one is often read at
/// another.
Future<String?> readQrPicture(Uint8List picture) async {
  for (final side in const [1000, 600, 1600]) {
    final buffer = await ui.ImmutableBuffer.fromUint8List(picture);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        final longest = w > h ? w : h;
        if (longest <= side) return ui.TargetImageSize(width: w, height: h);
        return ui.TargetImageSize(
          width: (w * side / longest).round(),
          height: (h * side / longest).round(),
        );
      },
    );
    final image = (await codec.getNextFrame()).image;
    final width = image.width, height = image.height;
    final data = await image.toByteData();
    image.dispose();
    codec.dispose();
    if (data == null) return null;
    final text = await decodeQr(
      greyOf(data.buffer.asUint8List(), width * height),
      width,
      height,
    );
    if (text != null && text.isNotEmpty) return text;
  }
  return null;
}

// ▸ แปลงพิกเซลสีเป็นเทา พื้นใสนับเป็นขาว
/// Brightness of each pixel; what is see-through counts as white paper.
Uint8ClampedList greyOf(Uint8List rgba, int pixels) {
  final out = Uint8ClampedList(pixels);
  for (var i = 0; i < pixels; i++) {
    final p = i * 4;
    // Colours come already multiplied by their alpha.
    out[i] =
        (rgba[p] * 306 + rgba[p + 1] * 601 + rgba[p + 2] * 117) ~/ 1024 +
        255 -
        rgba[p + 3];
  }
  return out;
}
