// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   decodeQr ตัวจริงบนเว็บ: อ่าน QR จากภาพขาวดำด้วย ZXing ของเว็บเรา
// └────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'scan_setup.dart' show scannerScript;

@JS('ZXing.RGBLuminanceSource')
extension type _Source._(JSObject _) implements JSObject {
  external factory _Source(JSUint8ClampedArray grey, int width, int height);
}

@JS('ZXing.HybridBinarizer')
extension type _Binarizer._(JSObject _) implements JSObject {
  external factory _Binarizer(_Source source);
}

@JS('ZXing.BinaryBitmap')
extension type _Bitmap._(JSObject _) implements JSObject {
  external factory _Bitmap(_Binarizer binarizer);
}

@JS('ZXing.QRCodeReader')
extension type _Reader._(JSObject _) implements JSObject {
  external factory _Reader();
  external _Result decode(_Bitmap bitmap);
}

extension type _Result._(JSObject _) implements JSObject {
  external String getText();
}

// ▸ โหลด ZXing ครั้งเดียว (กล้องสแกนอาจโหลดไว้แล้ว)
/// Loads the reader unless the camera scanner already has.
Future<void> _load() async {
  if (globalContext.has('ZXing')) return;
  final done = Completer<void>();
  final script = web.HTMLScriptElement()
    ..src = scannerScript
    ..onload = ((web.Event _) => done.complete()).toJS
    ..onerror = ((JSAny? _) => done.completeError(
      Exception('โหลดตัวอ่าน QR ไม่สำเร็จ ลองใหม่อีกครั้ง'),
    )).toJS;
  web.document.head!.append(script);
  await done.future;
}

// ▸ อ่าน QR จากภาพเทา คืน null ถ้าหาไม่เจอ
Future<String?> decodeQr(Uint8ClampedList grey, int width, int height) async {
  await _load();
  try {
    return _Reader()
        .decode(_Bitmap(_Binarizer(_Source(grey.toJS, width, height))))
        .getText();
  } on Object {
    // ZXing throws when it finds no code.
    return null;
  }
}
