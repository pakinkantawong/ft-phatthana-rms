// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   แยกข้อความของ QR เล็กบนสลิปโอนเงิน เพื่อเอาเลขอ้างอิง
// │   บอกได้เพียงว่ารูปมี QR ของสลิป ไม่ได้บอกว่าเงินเข้าแล้ว
// └────────────────────────────────────────────────────────────

/// What a picture attached as a slip turned out to hold.
enum SlipQrKind { slip, payment, none }

// ▸ ผลการอ่าน QR บนสลิป
/// The small QR a Thai bank prints on a transfer slip: field 00 holds the
/// sending bank (01) and the reference (02), and 91 a checksum of all before
/// it. It carries no amount, and anyone can make one: the money is still
/// checked by a person.
class SlipQr {
  const SlipQr(this.kind, [this.reference]);
  final SlipQrKind kind;
  final String? reference;

  factory SlipQr.of(String? text) {
    final t = text?.trim() ?? '';
    if (t.contains('A00000067701011')) return const SlipQr(SlipQrKind.payment);
    final fields = _fields(t);
    final ref = _fields(fields?['00'] ?? '')?['02'];
    final sum = fields?['91'];
    if (ref == null ||
        ref.isEmpty ||
        ref.length > 80 ||
        sum == null ||
        !t.endsWith(sum) ||
        _crc(t.substring(0, t.length - sum.length)) != sum.toUpperCase()) {
      return const SlipQr(SlipQrKind.none);
    }
    return SlipQr(SlipQrKind.slip, ref);
  }
}

// ▸ แยกช่องแบบ รหัส 2 หลัก + ความยาว 2 หลัก + ค่า คืน null ถ้ารูปแบบไม่ถูก
Map<String, String>? _fields(String text) {
  final out = <String, String>{};
  var i = 0;
  while (i < text.length) {
    if (i + 4 > text.length) return null;
    final length = int.tryParse(text.substring(i + 2, i + 4));
    if (length == null || length < 0 || i + 4 + length > text.length) {
      return null;
    }
    out[text.substring(i, i + 2)] = text.substring(i + 4, i + 4 + length);
    i += 4 + length;
  }
  return out;
}

// ▸ CRC-16/CCITT-FALSE ตัวเดียวกับ QR พร้อมเพย์
String _crc(String text) {
  var crc = 0xffff;
  for (final unit in text.codeUnits) {
    crc ^= unit << 8;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 0x8000) != 0 ? ((crc << 1) ^ 0x1021) : (crc << 1);
      crc &= 0xffff;
    }
  }
  return crc.toRadixString(16).toUpperCase().padLeft(4, '0');
}
