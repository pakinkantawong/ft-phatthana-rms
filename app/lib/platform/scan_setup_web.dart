// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   prepareScanner ตัวจริงบนเว็บ: เลือกตัวอ่านบาร์โค้ดครั้งเดียวก่อนเปิดกล้อง
// └────────────────────────────────────────────────────────────

import 'dart:js_interop';

import 'package:mobile_scanner/mobile_scanner.dart';

import 'scan_setup.dart' show scannerScript;

// ▸ ถามเบราว์เซอร์ว่าอ่านบาร์โค้ดรูปแบบใดได้เอง
@JS('BarcodeDetector.getSupportedFormats')
external JSPromise<JSArray<JSString>> _nativeFormats();

// ▸ _setup = งานเลือกตัวอ่านที่เริ่มไปแล้ว เก็บไว้เพื่อให้ทุกคนที่เรียกรอผลเดียวกัน (เลือกครั้งเดียว)
Future<void>? _setup;

// ▸ เลือกตัวอ่านบาร์โค้ดครั้งเดียว ทุกคนที่เรียกรอผลเดียวกัน
// ▸ ↳ เรียกเมื่อ: ก่อนเปิดกล้องสแกน | เรียกกี่ครั้งก็เลือกจริงเพียงครั้งเดียว
/// Chooses the reader once, before the camera is first started. Everyone who
/// asks waits for the same answer: a camera started while the choice was
/// still being made would fall back to the scanner's own default, which
/// fetches its reader from a CDN that the pages are not allowed to load.
///
/// Chrome on Android (and a few others) read barcodes themselves: that reader
/// is the fastest and needs no script. Everywhere else (Chrome and Edge on
/// Windows, Safari on an iPhone, Firefox) the ZXing library is used, loaded
/// from this site.
Future<void> prepareScanner() => _setup ??= _choose();

// ▸ เลือกจริง: ใช้ตัวอ่านของเบราว์เซอร์ถ้ามี ไม่อย่างนั้นใช้ ZXing ของเว็บเรา
Future<void> _choose() async {
  // ▸ native = เบราว์เซอร์นี้อ่านบาร์โค้ดได้เองหรือไม่
  var native = false;
  try {
    native = (await _nativeFormats().toDart).toDart.isNotEmpty;
  } on Object {
    // No BarcodeDetector in this browser.
  }
  // ▸ scanner = ตัวจัดการกล้องของแพ็กเกจ mobile_scanner
  final scanner = MobileScannerPlatform.instance;
  if (native) {
    scanner.setWebBarcodeReader(WebBarcodeReader.barcodeDetector);
  } else {
    scanner
      ..setWebBarcodeReader(WebBarcodeReader.zxingJs)
      ..setBarcodeLibraryScriptUrl(scannerScript);
  }
}
