// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   saveFile ตัวจริงบนเว็บ: สร้างลิงก์ชั่วคราวแล้วให้เบราว์เซอร์ดาวน์โหลดไฟล์
// └────────────────────────────────────────────────────────────

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

// ▸ saveFile ในเบราว์เซอร์: สั่งดาวน์โหลดไบต์เป็นไฟล์
// ▸ ↳ รับ: ไบต์ของไฟล์ ชื่อไฟล์ และชนิดไฟล์ | ไฟล์ไปอยู่ในโฟลเดอร์ดาวน์โหลดของเบราว์เซอร์
/// Downloads [bytes] as a file called [name], through a link the browser is
/// asked to follow; the file lands in the browser's download folder.
Future<bool> saveFile(Uint8List bytes, String name, String type) async {
  // ▸ blob = ก้อนข้อมูลของไฟล์ในหน่วยความจำของเบราว์เซอร์
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: type));
  // ▸ url = ที่อยู่ชั่วคราวที่ชี้ไปยัง blob
  final url = web.URL.createObjectURL(blob);
  // ▸ link = ลิงก์ <a> ที่มองไม่เห็น ใช้สั่งดาวน์โหลด
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = name
    ..style.display = 'none';
  web.document.body!.append(link);
  link.click();
  link.remove();
  web.URL.revokeObjectURL(url);
  return true;
}
