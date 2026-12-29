// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   openPage ตัวจริงบนเว็บ: เปิดแท็บใหม่ ตอบ false ถ้าเบราว์เซอร์กันไว้
// └────────────────────────────────────────────────────────────

import 'package:web/web.dart' as web;

/// Opens [url] in a new tab; false when the browser blocks it.
bool openPage(String url) => web.window.open(url, '_blank') != null;
