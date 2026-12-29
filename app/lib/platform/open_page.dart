// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   openPage เปิดหน้าเว็บในแท็บใหม่ ใช้เปิดหน้าพิมพ์ใบเสร็จ
// │   บนเว็บเปิดได้จริง บนเครื่องอื่นตอบ false
// └────────────────────────────────────────────────────────────

import 'open_page_stub.dart'
    if (dart.library.js_interop) 'open_page_web.dart'
    as platform;

// ▸ openPage: เปิด [url] ในแท็บใหม่ ตอบ false ถ้าเปิดไม่ได้ (เช่น เบราว์เซอร์กันหน้าต่างใหม่)
// ▸ ↳ เป็นตัวแปร เพื่อให้การทดสอบเปลี่ยนเป็นตัวจำลองได้
/// Opens [url] in a new tab; false when it cannot (the browser blocked the
/// new window, or this is not a browser). A variable, so tests can stand in.
bool Function(String url) openPage = platform.openPage;
