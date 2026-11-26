// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   เตรียมตัวอ่านบาร์โค้ดของกล้อง ไฟล์นี้เลือกตัวจริงตามแพลตฟอร์ม (เว็บ หรืออื่น ๆ)
// │   บนเว็บใช้ตัวอ่านของเบราว์เซอร์ถ้ามี ไม่อย่างนั้นใช้ ZXing ที่เว็บเราแจกเอง (ไม่โหลดจาก CDN)
// └────────────────────────────────────────────────────────────

// Getting the camera's barcode reader ready. In a browser the reader is the
// browser's own where it has one, and otherwise the copy of the ZXing library
// that this site hands out itself: the pages may load scripts from nowhere
// else, so the scanner must not go to a CDN for it.
export 'scan_setup_stub.dart'
    if (dart.library.js_interop) 'scan_setup_web.dart';

// ▸ รุ่นของแพ็กเกจ mobile_scanner ที่ไฟล์ตัวอ่านชุดนี้เข้าคู่กัน (ชุดทดสอบ scanner_test.dart ตรวจว่ายังตรง)
/// The mobile_scanner release this copy of the reader belongs to. A newer
/// release may pin another ZXing version: the file under web/zxing/ is then
/// replaced and both lines below updated (test/scanner_test.dart checks).
const scannerPackageVersion = '7.4.2';

// ▸ ที่อยู่ของไฟล์ตัวอ่าน ZXing บนเว็บของเราเอง
/// Where the pages get the reader from, under the site's own address. The
/// file is `umd/index.min.js` of the npm package `@zxing/library` 0.23.0.
const scannerScript = 'zxing/zxing-library-0.23.0.min.js';
