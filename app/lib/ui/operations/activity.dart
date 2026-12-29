// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ประวัติรายการ: ใครทำอะไร เมื่อไร และรายการนั้นเปลี่ยนอะไร
// │ ■ ใครใช้
// │   ผู้จัดการ
// │ ■ ขั้นตอนหลัก
// │   load → store.activity (ทีละหน้า) → แปลงแต่ละรายการเป็นคำของร้าน → แตะเพื่อดูรายละเอียด หรือไปที่บิล/สินค้า
// └────────────────────────────────────────────────────────────

// The record of who did what and when, and what each record changed.
part of '../operations.dart';

// ▸ actionLabel = คำแปลภาษาไทยของชื่อการกระทำที่เซิร์ฟเวอร์บันทึก (เช่น 'sale.cancelled' → 'ยกเลิกบิล')
const actionLabel = {
  'omise.fees_synced': 'บันทึกค่าธรรมเนียมรับชำระจาก Omise',
  'omise.transfer_synced': 'บันทึกยอดโอนอัตโนมัติจาก Omise',
  'omise_transfer.recorded': 'บันทึกยอดโอน Omise',
  'omise_transfer.cancelled': 'ยกเลิกยอดโอน Omise',
  'product.created': 'เพิ่มสินค้า',
  'product.deleted': 'ลบสินค้า',
  'model.updated': 'แก้ชื่อหรือราคาสินค้า',
  'model.image': 'เปลี่ยนรูปสินค้า',
  'model.image.deleted': 'ลบรูปสินค้า',
  'data.cleared': 'ล้างข้อมูลทดลอง',
  'product.updated': 'แก้สินค้า/ราคา/จุดเตือน',
  'user.created': 'สร้างบัญชี',
  'auth.logout': 'ออกจากระบบ',
  'auth.revoked': 'ยกเลิกการเข้าสู่ระบบของบัญชี',
  'access.denied': 'ปฏิเสธการเข้าถึง',
  'privacy.acknowledged': 'รับทราบข้อความแจ้งการใช้ข้อมูล',
  'user.updated': 'แก้บัญชี',
  'labels.exported': 'สร้างไฟล์ป้ายสินค้า',
  'products.imported': 'นำเข้าสินค้าจากไฟล์ของร้าน',
  'legacy.recorded': 'บันทึกบิลกระดาษเดิม',
  'exchange.requested': 'ขอเปลี่ยนสินค้า',
  'exchange.approved': 'อนุมัติเปลี่ยนสินค้า',
  'exchange.rejected': 'ไม่อนุมัติเปลี่ยนสินค้า',
  'exchange.goods_chosen': 'เลือกและกันสินค้าใหม่ของการเปลี่ยน',
  'exchange.completed': 'บันทึกการเปลี่ยนสินค้าเสร็จ',
  'exchange.cancelled': 'ยกเลิกการเปลี่ยนสินค้า',
  'sale.cancelled': 'ยกเลิกบิล',
  'payment.received': 'บันทึกเงินรับ',
  'refund.recorded': 'คืนเงิน',
  'refund.settled': 'จ่ายคืนผู้จัดการ',
  'cash.opening': 'นับเงินต้น',
  'cash.in': 'เงินเข้าลิ้นชัก',
  'cash.out': 'เงินออกลิ้นชัก',
  'day.counted': 'นับเงินปิดรอบ',
  'receipt.recorded': 'รับสินค้าเข้า',
  'supplier.created': 'เพิ่มผู้ขาย',
  'supplier.updated': 'แก้ข้อมูลผู้ขาย',
  'supplier.paid': 'จ่ายเงินผู้ขาย',
  'supplier.payment_cancelled': 'ยกเลิกรายการจ่ายเงินผู้ขาย',
  'week.handed': 'ส่งมอบเงินประจำสัปดาห์',
  'week.confirmed': 'ผู้จัดการยืนยันรับเงินส่งมอบ',
  'week.handover_cancelled': 'ยกเลิกรายการส่งมอบเงิน',
  'week.deposited': 'นำฝากธนาคาร',
  'week.deposit_cancelled': 'ยกเลิกรายการนำฝาก',
  'week.compensated': 'หักชดเชยผู้จัดการจากเงินส่งมอบ',
  'transfer.requested': 'เริ่มรายการโอนผ่าน QR',
  'transfer.slip_attached': 'แนบสลิปโอนเงิน',
  'transfer.slip_failed': 'ตรวจสลิปไม่ผ่าน',
  'transfer.confirmed': 'ตรวจสลิปและยืนยันรับเงินโอน',
  'transfer.confirmed_no_sale': 'ยืนยันรับเงินโอนแล้ว แต่ระบบออกบิลไม่ได้',
  'transfer.cancelled': 'ยกเลิกรายการโอน',
  'store_qr.set': 'ตั้งค่า QR ของร้าน',
  'close_adjustment.approved': 'อนุมัติรายการปรับปรุงรอบ',
  'privacy.updated': 'แก้ข้อความแจ้งเรื่องข้อมูลส่วนบุคคล',
  'gateway.requested': 'สร้าง QR รับชำระ',
  'gateway.paid': 'Payment Gateway ยืนยันรับเงิน',
  'gateway.paid_no_sale': 'เงินเข้าแล้ว แต่ระบบออกบิลไม่ได้',
  'gateway.cancelled': 'ยกเลิก QR',
  'claim.requested': 'ขอเคลมผู้ขาย',
  'claim.approved': 'อนุมัติเคลมผู้ขาย',
  'claim.rejected': 'ไม่อนุมัติเคลมผู้ขาย',
  'claim.shipped': 'ส่งของเคลมคืนผู้ขาย',
  'claim.settled': 'บันทึกผลเคลม',
  'claim.closed': 'ปิดเคลม',
  'claim.settlement_cancelled': 'ยกเลิกผลเคลม',
  'day.confirmed': 'ผู้จัดการยืนยันยอดของรอบ',
  'receipt.cancelled': 'ยกเลิกใบรับสินค้า',
  'count.started': 'เริ่มตรวจนับ',
  'count.submitted': 'ส่งผลตรวจนับ',
  'count.cancelled': 'ยกเลิกตรวจนับ',
  'count.approved': 'อนุมัติปรับยอด',
  'count.rejected': 'ไม่อนุมัติปรับยอด',
};

// ▸ ━━ ส่วน: แปลงรายการประวัติเป็นคำของร้าน ━━
// ▸ แปลงเลขอ้างอิงของรายการเป็นคำที่ร้านเข้าใจ
/// A record's reference as the shop would say it. Document numbers (a bill, a
/// receipt of goods) stay as they are printed elsewhere; a day or a drawer
/// entry is said in words; a code that only the system uses is left out.
String? referenceLabel(Object? reference) {
  final ref = '${reference ?? ''}';
  final day = RegExp(r'^(\d{4}-\d{2}-\d{2})(?: r(\d+))?$').firstMatch(ref);
  if (day != null) {
    return 'รอบวันที่ ${thaiDay(day[1]!)}${day[2] == null ? '' : ' นับครั้งที่ ${day[2]}'}';
  }
  final cash = RegExp(r'^CASH-(\d+)$').firstMatch(ref);
  if (cash != null) return 'รายการเงินลิ้นชักที่ ${cash[1]}';
  if (ref.isEmpty || ref == 'PDF') return null;
  if (RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-').hasMatch(ref)) return null;
  return ref;
}

// ▸ _productFields = ช่องของสินค้าที่แก้ได้: (ชื่อช่อง, คำเรียกภาษาไทย, เป็นเงินหรือไม่)
/// What a product edit can change: the field, its name in the shop's words,
/// and whether it is money.
const _productFields = [
  ('name', 'ชื่อ', false),
  ('color', 'สี', false),
  ('size', 'ไซซ์', false),
  ('price', 'ราคา', true),
  ('threshold', 'เตือนเมื่อเชลฟ์เหลือไม่เกิน', false),
  ('box_threshold', 'เตือนเมื่อกล่องเหลือไม่เกิน', false),
  ('category', 'หมวด', false),
];

// ▸ แปลงหนึ่งรายการประวัติเป็นบรรทัด (หัวข้อ, ค่า)
/// What one record changed, as lines of "what: value" in the shop's words: an
/// edit shows the value before and after, a cancelled bill its goods and its
/// refund, a day close the cash counted against the cash worked out.
List<(String, String)> activityLines(PosStore store, Json r) {
  final d = (r['details'] as Map?) ?? const {};
  final out = <(String, String)>[];
  String item(Object? id) {
    final p = store.products.where((p) => p['id'] == id).firstOrNull;
    return p == null ? '$id' : productLabel(p);
  }

  String shown(Object? v, bool money) => v == null || '$v'.isEmpty
      ? 'ไม่มี'
      : money && v is int
      ? baht(v)
      : '$v';
  void add(String what, Object? value) {
    if (value != null && '$value'.isNotEmpty) out.add((what, '$value'));
  }

  String from(Object? v) => v == 'manager'
      ? 'ผู้จัดการสำรองจ่าย'
      : v == 'transfer'
      ? 'โอนจากบัญชีร้าน'
      : 'จ่ายจากลิ้นชัก';

  if (r['kind'] == 'stock') {
    add('สินค้า', item(d['sku']));
    add('จำนวน', '${d['qty']} ชิ้น');
    add('ที่', place('${d['location']}'));
    return out;
  }
  switch (r['action']) {
    case 'omise.fees_synced':
      for (final f in [
        ('amount', 'ยอดรับชำระ'),
        ('fee', 'ค่าธรรมเนียมรวม VAT'),
        ('net', 'ยอดสุทธิใน Omise'),
      ]) {
        if (d[f.$1] is int) add(f.$2, baht(d[f.$1]));
      }
    case 'omise.transfer_synced':
      add(
        'สถานะ',
        d['status'] == 'PAID'
            ? 'โอนสำเร็จ'
            : d['status'] == 'PENDING'
            ? 'รอโอน'
            : d['status'] == 'PROCESSING'
            ? 'กำลังโอน'
            : d['status'] == 'CANCELLED'
            ? 'ยกเลิก'
            : 'โอนไม่สำเร็จ',
      );
      for (final f in [
        ('gross', 'ยอดก่อนหักค่าโอน'),
        ('fee', 'ค่าธรรมเนียมรวม VAT'),
        ('deposited', 'ยอดเข้าบัญชี'),
      ]) {
        if (d[f.$1] is int) add(f.$2, baht(d[f.$1]));
      }
    case 'omise_transfer.recorded':
      add('เลขอ้างอิง', d['reference_no']);
      add('วันที่โอน', d['transferred_on']);
      for (final field in [
        ('gross', 'ยอดก่อนหัก'),
        ('fee', 'ค่าธรรมเนียม'),
        ('deposited', 'ยอดเข้าบัญชี'),
      ]) {
        if (d[field.$1] is int) add(field.$2, baht(d[field.$1]));
      }
    case 'omise_transfer.cancelled':
      add('เหตุผล', d['reason']);
    case 'product.created' || 'product.updated':
      final before = d['before'] as Map?, after = (d['after'] as Map?) ?? {};
      for (final (key, what, money) in _productFields) {
        final was = before?[key], now = after[key];
        if (now == null) continue;
        if (before == null) {
          add(what, shown(now, money));
        } else if ('$was' != '$now') {
          add(what, '${shown(was, money)} → ${shown(now, money)}');
        }
      }
      if (before != null && out.isEmpty) {
        add('ที่แก้', 'ไม่มีค่าที่เปลี่ยนในชื่อ ราคา หรือจุดเตือน');
      }
      add('เหตุผล', after['reason']);
    case 'model.updated':
      final changes = (d['changes'] as Map?) ?? {};
      final before = (d['before'] as List?)?.cast<Map>();
      for (final (key, what, money) in _productFields) {
        if (!changes.containsKey(key)) continue;
        final now = shown(changes[key], money);
        // The sizes of one product can differ: every old value is listed.
        final was = key == 'category'
            ? (d.containsKey('category_before')
                  ? shown(d['category_before'], false)
                  : null)
            : before?.map((p) => shown(p[key], money)).toSet().join(', ');
        add(what, was == null ? 'เปลี่ยนเป็น $now' : '$was → $now');
      }
      add('ใช้กับ', '${(d['products'] as List?)?.length ?? 0} สี/ไซซ์');
    case 'product.deleted':
      add(
        'สินค้า',
        dotted([d['name'], optionText(d['color']), optionText(d['size'])]),
      );
      if (d['price'] is int) add('ราคา', baht(d['price'] as int));
      // What was still in the shop when it was removed, by place.
      final left = d['stock'];
      add(
        'ของที่เหลือตอนลบ',
        left is Map
            ? 'เชลฟ์ ${left['shelf'] ?? 0} · กล่อง ${left['box'] ?? 0} ชิ้น'
            : left == null
            ? null
            : '$left ชิ้น',
      );
    case 'user.created' || 'user.updated':
      add('ชื่อ', d['name']);
      add('รหัสพนักงาน', d['username']);
      add('ตำแหน่ง', d['role'] == 'manager' ? 'ผู้จัดการ' : 'พนักงาน');
      add('สถานะ', d['active'] == false ? 'ปิดบัญชี' : 'ใช้งาน');
      if (d['passwordChanged'] == true) add('รหัสผ่าน', 'ตั้งใหม่');
    case 'cash.in' || 'cash.out' || 'cash.opening':
      if (d['amount'] is int) add('จำนวนเงิน', baht(d['amount'] as int));
      add('เหตุผล', d['reason']);
      if (d['adjustment'] == true) add('ประเภท', 'ปรับยอดให้ตรงเงินจริง');
      if (d['reverses'] != null) add('ประเภท', 'ยกเลิกรายการที่บันทึกผิด');
      add('อ้างอิง', d['reference']);
    case 'sale.cancelled':
      add('เหตุผล', d['reason']);
      final returns = (d['returns'] as List?) ?? [];
      if (returns.isEmpty) add('รับสินค้ากลับ', 'ไม่ได้รับกลับ');
      for (final x in returns.cast<Map>()) {
        add(
          'รับสินค้ากลับ',
          '${item(x['id'])} ${x['qty']} ชิ้น เข้า${place('${x['location']}')}',
        );
      }
      add('คืนเงิน', d['refund'] ?? 'ไม่คืนเงิน');
    case 'refund.recorded' || 'refund.settled':
      if (d['amount'] is int) add('จำนวนเงิน', baht(d['amount'] as int));
      add('ช่องทาง', d['method']);
      add('จ่ายจาก', from(d['paid_from']));
    case 'day.confirmed':
      if (d['counted'] is int) {
        add('เงินสดที่นับได้', baht(d['counted'] as int));
      }
      if (d['difference'] is int) {
        add(
          'ส่วนต่าง',
          d['difference'] == 0 ? 'ตรงกัน' : signedBaht(d['difference'] as int),
        );
      }
    case 'day.counted':
      final counted = d['counted'], expected = d['expected'];
      if (expected is int) add('เงินสดที่ระบบคำนวณ', baht(expected));
      if (counted is int) add('เงินสดที่นับได้', baht(counted));
      if (counted is int && expected is int) {
        add(
          'ส่วนต่าง',
          counted == expected ? 'ตรงกัน' : signedBaht(counted - expected),
        );
      }
    case 'exchange.requested':
      add('บิลเดิม', d['sale']);
      // An entry of the older one-step exchange names one piece for another.
      if (d['from'] != null) add('ลูกค้าคืน', item(d['from']));
      if (d['to'] != null) add('ลูกค้ารับ', item(d['to']));
      for (final x in ((d['items'] as List?) ?? []).whereType<Map>()) {
        add('ลูกค้าคืน', '${item(x['id'])} ${x['quantity']} ชิ้น');
      }
    case 'exchange.approved':
      if (d['value'] is int) add('มูลค่าที่เปลี่ยน', baht(d['value'] as int));
    case 'exchange.rejected' || 'exchange.cancelled':
      add('เหตุผล', d['reason']);
    case 'exchange.goods_chosen':
      for (final x in ((d['items'] as List?) ?? []).whereType<Map>()) {
        add('สินค้าใหม่ที่กันไว้', '${item(x['id'])} ${x['quantity']} ชิ้น');
      }
      if (d['difference'] is int) {
        add('ส่วนต่าง', signedBaht(d['difference'] as int));
      }
    case 'exchange.completed':
      for (final x in ((d['back'] as List?) ?? []).whereType<Map>()) {
        add('รับคืนเข้าเชลฟ์', '${item(x['id'])} ${x['quantity']} ชิ้น');
      }
      for (final x in ((d['goods'] as List?) ?? []).whereType<Map>()) {
        add('ตัดออกจากเชลฟ์', '${item(x['id'])} ${x['quantity']} ชิ้น');
      }
      if (d['difference'] is int) {
        final v = d['difference'] as int;
        add(
          'ส่วนต่าง',
          v > 0
              ? 'ลูกค้าจ่ายเพิ่ม ${baht(v)}${d['method'] == null ? '' : ' (${d['method'] == 'เงินสด' ? 'เงินสด' : 'QR'})'}'
              : v < 0
              ? 'คืนลูกค้า ${baht(-v)}${d['paid_from'] == 'manager' ? ' (ผู้จัดการจ่ายแทน)' : ' (จากลิ้นชัก)'}'
              : 'ไม่มี',
        );
      }
    case 'count.started':
      add('ที่นับ', d['location'] == null ? null : place('${d['location']}'));
      add('จำนวนสินค้า', '${(d['items'] as List?)?.length ?? 0} รายการ');
    case 'count.submitted':
      add('ที่นับ', d['location'] == null ? null : place('${d['location']}'));
      for (final e in ((d['counted'] as Map?) ?? {}).entries) {
        add('นับได้', '${item(e.key)} ${e.value} ชิ้น');
      }
    case 'receipt.cancelled':
      add('เหตุผล', d['reason']);
      if (d['total_cost'] is int) {
        add('ราคาซื้อรวม', baht(d['total_cost'] as int));
      }
      for (final x in ((d['items'] as List?) ?? []).whereType<Map>()) {
        add(
          'ของที่นำออก',
          '${item(x['id'] ?? x['product_id'])} ${x['quantity'] ?? x['qty']} ชิ้น${x['location'] == null ? '' : ' จาก${place('${x['location']}')}'}',
        );
      }
    case 'labels.exported':
      add(
        'แบบป้าย',
        d['place'] == 'box'
            ? 'ป้ายกล่อง (คิวอาร์โค้ด)'
            : 'ป้ายเชลฟ์ (บาร์โค้ด)',
      );
      for (final x in ((d['items'] as List?) ?? []).whereType<Map>()) {
        add('ป้าย', '${item(x['id'])} ${x['count']} ป้าย');
      }
    case 'products.imported':
      add('ไฟล์', d['file']);
      add(
        'สินค้าที่เพิ่ม',
        d['products_added'] == null ? null : '${d['products_added']} รายการ',
      );
      add(
        'ผู้ขายที่เพิ่ม',
        d['suppliers_added'] == null ? null : '${d['suppliers_added']} ราย',
      );
    case 'week.handed' ||
        'week.confirmed' ||
        'week.handover_cancelled' ||
        'week.deposited' ||
        'week.deposit_cancelled' ||
        'week.compensated':
      add('สำหรับ', d['week'] ?? d['refund']);
      if (d['amount'] is int) add('จำนวนเงิน', baht(d['amount'] as int));
      if (d['expected'] is int) add('ควรส่งมอบ', baht(d['expected'] as int));
      add('ผู้รับเงิน', d['receiver']);
      add(
        'วันที่นำฝาก',
        d['deposited_on'] == null ? null : thaiDay('${d['deposited_on']}'),
      );
      add('เลขที่ใบนำฝาก', d['reference_no']);
      if (d['still_owed'] is int) {
        add('ยังค้างชดเชย', baht(d['still_owed'] as int));
      }
      add('เหตุผล', d['reason']);
    case 'transfer.requested' ||
        'transfer.slip_attached' ||
        'transfer.confirmed' ||
        'transfer.confirmed_no_sale' ||
        'transfer.cancelled' ||
        'transfer.slip_failed' ||
        'close_adjustment.approved':
      if (d['amount'] is int) add('ยอดเงิน', baht(d['amount'] as int));
      add('จำนวน', d['pieces'] == null ? null : '${d['pieces']} ชิ้น');
      add('การเปลี่ยนสินค้า', d['exchange']);
      add('เลขอ้างอิงในสลิป', d['reference_no']);
      add('รอบ', d['round']);
      add('เหตุผล', d['reason']);
    case 'store_qr.set':
      add('ชื่อผู้รับ', d['receiver_name']);
    case 'gateway.requested' ||
        'gateway.paid' ||
        'gateway.paid_no_sale' ||
        'gateway.cancelled':
      if (d['amount'] is int) add('ยอดเงิน', baht(d['amount'] as int));
      add('จำนวน', d['pieces'] == null ? null : '${d['pieces']} ชิ้น');
    case 'claim.requested' || 'claim.approved' || 'claim.closed':
      add('บิลซื้อเดิม', d['receipt']);
      add('จำนวน', d['pieces'] == null ? null : '${d['pieces']} ชิ้น');
      if (d['total_cost'] is int) {
        add('มูลค่าที่เคลม', baht(d['total_cost'] as int));
      }
      add('เหตุผล', d['reason']);
    case 'claim.shipped':
      for (final x in ((d['items'] as List?) ?? []).whereType<Map>()) {
        add(
          'ของที่ส่งคืน',
          '${item(x['product_id'])} ${x['quantity']} ชิ้น จาก${place('${x['location']}')}',
        );
      }
    case 'claim.settled' || 'claim.settlement_cancelled':
      add('เคลม', d['claim']);
      add('ผู้ขายให้', d['type'] == null ? null : claimResultLabel(d['type']));
      if (d['amount'] is int) add('จำนวนเงิน', baht(d['amount'] as int));
      add('หักจากใบรับ', d['receipt']);
      add(
        'เงินเข้าทาง',
        d['channel'] == null ? null : claimChannelLabel(d['channel']),
      );
      add('เลขเอกสารของผู้ขาย', d['ref_doc_no']);
      if (d['remaining'] is int) {
        add('ยอดคงเหลือของเคลม', baht(d['remaining'] as int));
      }
      add('เหตุผล', d['reason']);
    case 'legacy.recorded':
      add('เลขที่บิลกระดาษ', d['paper_no']);
      add(
        'วันที่ในบิล',
        d['sold_on'] == null ? null : thaiDay('${d['sold_on']}'),
      );
      for (final x in ((d['items'] as List?) ?? []).whereType<Map>()) {
        add('สินค้า', '${item(x['id'])} ${x['qty']} ชิ้น');
      }
    default:
      // Reasons and paper bill numbers are the same under every action.
      add('เหตุผล', d['reason']);
      add('เลขที่บิลกระดาษ', d['paper_no']);
  }
  return out;
}

// ▸ ━━ ส่วน: หน้าประวัติรายการ ━━
// ▸ ActivityPage เป็น StatefulWidget เพราะเก็บรายการที่โหลดมา ตัวชี้หน้าถัดไป และสถานะกำลังโหลด
class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

// ▸ State ของหน้า
class _ActivityPageState extends State<ActivityPage> {
  // ▸ rows = รายการประวัติที่โหลดมาแล้ว
  final rows = <Json>[];
  // ▸ next = ตัวชี้หน้าถัดไป, error = ข้อความผิดพลาด
  String? next, error;
  // ▸ loading = กำลังโหลด, started = โหลดสำเร็จอย่างน้อยหนึ่งครั้งแล้ว
  bool loading = false, started = false;
  // ▸ s = ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    seen = s.data;
    s.addListener(changed);
    load();
  }

  // ▸ seen = ข้อมูลร้านชุดที่หน้านี้โหลดตามแล้ว, paged = เปิดรายการก่อนหน้าเพิ่มแล้ว
  Json? seen;
  bool paged = false;

  // ▸ เครื่องอื่นบันทึกอะไร: โหลดหน้าแรกใหม่เอง
  // ▸ ↳ ถ้ากดดูรายการก่อนหน้าไว้แล้ว ไม่โหลดใหม่ ตำแหน่งที่อ่านอยู่จะได้ไม่หาย
  /// What happens on another device shows here by itself, unless the person
  /// has opened older pages and would lose their place.
  void changed() {
    if (!mounted || identical(seen, s.data)) return;
    seen = s.data;
    if (!paged && !loading) load();
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร
  @override
  void dispose() {
    s.removeListener(changed);
    super.dispose();
  }

  // ▸ โหลดประวัติ (more = โหลดรายการก่อนหน้า)
  Future<void> load({bool more = false}) async {
    if (loading) return;
    if (more) paged = true;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final r = await s.activity(more ? next : null);
      if (!mounted) return;
      setState(() {
        if (!more) rows.clear();
        rows.addAll(
          (r['rows'] as List).map((v) => Map<String, dynamic>.from(v)),
        );
        next = r['next'] as String?;
        started = true;
      });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  // ▸ หัวเรื่องของหนึ่งรายการ
  String title(Json r) {
    if (r['kind'] == 'stock') {
      final d = r['details'] as Map;
      final p = s.products.where((p) => p['id'] == d['sku']).firstOrNull;
      final item = p == null ? '${d['sku']}' : productLabel(p);
      return '${r['action']} · $item · ${d['qty']} ชิ้น · ${place(d['location'])}';
    }
    return actionLabel[r['action']] ?? r['action'];
  }

  // ▸ เลขที่บิลที่รายการนี้พูดถึง (ถ้ามี)
  /// The bill a record is about, when its reference is a bill number.
  String? billOf(Json r) => RegExp(r'^FT-\d+$').hasMatch('${r['reference']}')
      ? '${r['reference']}'
      : null;

  // ▸ สินค้าที่รายการนี้พูดถึง (ถ้ายังมีในร้าน)
  /// The product a record is about, when it is still in the shop: the id of
  /// one colour/size, or of the whole product.
  ({String? sku, String? model}) productOf(Json r) {
    final ref = r['kind'] == 'stock'
        ? (r['details'] as Map)['sku']
        : r['reference'];
    final action = '${r['action']}';
    if (r['kind'] == 'stock' ||
        action == 'product.created' ||
        action == 'product.updated') {
      return (
        sku: s.products.any((p) => p['id'] == ref) ? '$ref' : null,
        model: null,
      );
    }
    if (action.startsWith('model.')) {
      return (
        sku: null,
        model: s.products.any((p) => p['model_id'] == ref) ? '$ref' : null,
      );
    }
    return (sku: null, model: null);
  }

  // ▸ เปิดหน้าใบเสร็จของบิลเลขที่ที่ระบุ
  Future<void> openBill(String number) async {
    try {
      final found = ((await s.history(query: number))['rows'] as List)
          .map((v) => Map<String, dynamic>.from(v))
          .where((b) => b['id'] == number)
          .firstOrNull;
      if (!mounted) return;
      if (found == null) return toast(context, 'ไม่พบบิล $number');
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ReceiptPage(store: s, receipt: found),
        ),
      );
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ เปิดแผ่นรายละเอียดของหนึ่งรายการ
  // ▸ ↳ รับ: รายการประวัติหนึ่งรายการ | มีปุ่มไปยังบิลหรือสินค้าที่รายการนั้นพูดถึง
  /// One record in full, over the list: what changed (old → new), and a
  /// worded button to the bill or the product it is about.
  Future<void> details(Json r) {
    final lines = activityLines(s, r);
    final bill = billOf(r);
    final product = productOf(r);
    // ▸ showModalBottomSheet แสดงรายละเอียดทับรายการ ผู้ใช้ไม่ต้องออกจากหน้า
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          key: const Key('activity-sheet'),
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title(r),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  '${dateLabel(r['date'])} · โดย ${r['actor']}',
                  if (referenceLabel(r['reference']) case final ref?)
                    ref == '${r['reference']}' ? 'เลขอ้างอิง $ref' : ref,
                ].join('\n'),
                style: const TextStyle(color: muted, fontSize: 15, height: 1.5),
              ),
              const Divider(height: 24),
              if (lines.isEmpty)
                const Text(
                  'รายการนี้ไม่มีรายละเอียดเพิ่มเติม',
                  style: TextStyle(color: muted),
                ),
              for (final (what, value) in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        what,
                        style: const TextStyle(color: muted, fontSize: 15),
                      ),
                      Text(value, style: const TextStyle(fontSize: 17)),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              if (bill != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton.icon(
                    key: const Key('activity-open-bill'),
                    onPressed: () {
                      Navigator.pop(c);
                      openBill(bill);
                    },
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: Text('เปิดบิล $bill'),
                  ),
                ),
              if (product.sku != null || product.model != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton.icon(
                    key: const Key('activity-open-product'),
                    onPressed: () {
                      Navigator.pop(c);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => product.sku != null
                              ? SkuPage(store: s, id: product.sku!)
                              : ProductPage(store: s, modelId: product.model!),
                        ),
                      );
                    },
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: const Text('เปิดหน้าสินค้านี้'),
                  ),
                ),
              FilledButton(
                key: const Key('activity-close'),
                onPressed: () => Navigator.pop(c),
                child: const Text('ปิดรายละเอียด'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ▸ PageFrame = โครงหน้ามาตรฐานของแอป
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'ประวัติรายการ',
    store: s,
    child: RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (loading && !started) const LinearProgressIndicator(),
          if (error != null) LoadFailed(error!, onRetry: loading ? null : load),
          if (started && rows.isEmpty)
            const EmptyState(
              'ยังไม่มีประวัติ',
              'รายการที่ทำในระบบจะแสดงที่นี่',
              icon: Icons.history,
            ),
          for (final (i, r) in rows.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                padding: EdgeInsets.zero,
                // The whole card opens the record, and a worded button says
                // so: a card alone does not look like something to press.
                child: InkWell(
                  onTap: () => details(r),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 8, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title(r),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          dotted([
                            dateLabel(r['date']),
                            r['actor'],
                            referenceLabel(r['reference']),
                          ]),
                          style: const TextStyle(color: muted, fontSize: 15),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            key: Key('activity-detail-$i'),
                            onPressed: () => details(r),
                            icon: const Icon(Icons.chevron_right, size: 20),
                            iconAlignment: IconAlignment.end,
                            label: const Text('ดูรายละเอียด'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (next != null)
            OutlinedButton(
              onPressed: loading ? null : () => load(more: true),
              child: const Text('ดูรายการก่อนหน้า'),
            ),
        ],
      ),
    ),
  );
}
