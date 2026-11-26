// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ส่งไฟล์ที่แอปสร้าง (รูปใบเสร็จ ไฟล์ป้าย) ให้ผู้ใช้ ในเบราว์เซอร์คือการดาวน์โหลด
// │   ไฟล์นี้เลือกตัวจริงตามแพลตฟอร์ม: save_file_web.dart (เว็บ) หรือ save_file_stub.dart (อื่น ๆ)
// └────────────────────────────────────────────────────────────

// Hands a file made here (the picture of a receipt) to the person using the
// system. In a browser that is a download.
export 'save_file_stub.dart' if (dart.library.js_interop) 'save_file_web.dart';
