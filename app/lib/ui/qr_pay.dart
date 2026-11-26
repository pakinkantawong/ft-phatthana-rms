import 'dart:convert';
// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ชำระด้วย QR ผ่าน Payment Gateway: หน้า QR และผล, รายการที่ต้องติดตาม, และปุ่มของตัวจำลอง
// │ ■ ใครใช้
// │   หน้า QR และรายการติดตาม: พนักงานและผู้จัดการ | ตัวจำลอง Gateway: ผู้จัดการเท่านั้น
// │ ■ ขั้นตอนหลัก
// │   แสดง QR → รอผล (นับเวลาถอยหลัง) → Gateway ยืนยัน → ระบบออกบิลเอง → หน้านี้ส่งบิลกลับ
// │   QR บนจอไม่ใช่เงินที่ได้รับ หน้านี้เพียงแสดงสถานะและถาม Gateway ซ้ำเมื่อสั่ง
// └────────────────────────────────────────────────────────────

// Paying by QR through the payment gateway: the QR and its result, the list
// of payments somebody still has to look at, and the simulator's controls.
//
// A QR on the screen is not money received. The bill is written by the system
// itself, when the gateway has confirmed the money; this page only shows where
// the payment stands and asks the gateway again when told to.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../store.dart';
import 'operations.dart';
import 'payments.dart';
import 'theme.dart';

// ▸ qrLiveUpdates = ให้หน้า QR ถามสถานะเองและนับเวลาหรือไม่ (ชุดทดสอบปิดไว้)
/// Whether the QR page asks for the status by itself and counts the time
/// down. Tests turn it off and press the buttons instead.
bool qrLiveUpdates = true;

// ▸ แปลงสถานะการชำระ QR เป็นคำของร้าน
/// Where a QR payment stands, in the shop's words.
String qrStatusLabel(Object? status) => switch ('$status') {
  'PENDING' => 'รอลูกค้าชำระ',
  'SUCCEEDED' => 'ชำระสำเร็จ',
  'FAILED' => 'ชำระไม่สำเร็จ',
  'EXPIRED' => 'QR หมดอายุ',
  'CANCELLED' => 'ยกเลิก QR แล้ว',
  _ => 'ยังไม่ทราบผล',
};

// ▸ สิ่งที่ยังต้องทำกับรายการชำระนี้ (null = ไม่มี)
/// What somebody still has to do about a payment, or null.
String? qrFollowLabel(Json p) => switch ('${p['follow']}') {
  'wait' => 'ลูกค้ากำลังชำระ',
  'check' => 'ต้องตรวจสถานะกับ Payment Gateway',
  'money' => 'เงินเข้าแล้ว ยังไม่มีบิล',
  _ => null,
};

// ▸ ━━ ส่วน: หน้า QR และผลการชำระ ━━
// ▸ QrPaymentPage เป็น StatefulWidget เพราะสถานะของการชำระเปลี่ยนเองตามเวลา (ถามเซิร์ฟเวอร์ทุก 3 วินาที และนับเวลาถอยหลัง)
/// The QR of one payment and its result.
///
/// Pops with `{'receipt': sale}` once the bill was written, `{'closed': true}`
/// when the payment ended without money, `{'money': true}` when money came but
/// no bill could be made, and nothing when it is left to be followed up.
class QrPaymentPage extends StatefulWidget {
  const QrPaymentPage({
    super.key,
    required this.store,
    required this.payment,
    this.live,
    this.now,
  });
  // ▸ store = ตัวกลางเรียก API
  final PosStore store;
  // ▸ payment = ข้อมูลการชำระที่ส่งมาตอนเปิดหน้า
  final Json payment;

  // ▸ live = บังคับเปิด/ปิดการถามเอง (ไม่ระบุ = ใช้ qrLiveUpdates)
  /// Asks for the status by itself every few seconds and counts the time
  /// down; [qrLiveUpdates] when not said.
  final bool? live;

  // ▸ now = นาฬิกาที่ชุดทดสอบกำหนดเองได้
  /// The clock; tests set it.
  final DateTime Function()? now;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<QrPaymentPage> createState() => _QrPaymentPageState();
}

// ▸ State ของหน้า QR ถือตัวจับเวลาสองตัวและข้อมูลการชำระล่าสุด
class _QrPaymentPageState extends State<QrPaymentPage> {
  // ▸ p = ข้อมูลการชำระล่าสุดจากเซิร์ฟเวอร์
  late Json p = widget.payment;
  // ▸ poll = ตัวจับเวลาถามสถานะทุก 3 วินาที, tick = ตัวจับเวลานับถอยหลังทุก 1 วินาที
  Timer? poll, tick;
  // ▸ busy = กำลังส่งคำสั่ง, asked = ถาม Gateway ตอนหมดเวลาไปแล้วหรือยัง (ถามครั้งเดียว)
  bool busy = false, asked = false;
  // ▸ message = ข้อความแจ้งปัญหาบนหน้า
  String? message;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ รหัส สถานะ เวลาปัจจุบัน และเวลาที่เหลือของรายการชำระ
  String get id => '${p['id']}';
  String get status => '${p['status']}';
  DateTime get now => (widget.now ?? DateTime.now)();
  Duration get left => DateTime.parse('${p['expires_at']}').difference(now);

  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    if (widget.live ?? qrLiveUpdates) {
      poll = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
      tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || status != 'PENDING') return;
        // When the time runs out the gateway is asked, once, what became of it.
        if (left.isNegative && !asked) {
          asked = true;
          check();
        } else {
          setState(() {});
        }
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => settled());
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    poll?.cancel();
    tick?.cancel();
    super.dispose();
  }

  // ▸ QR นี้เป็นของส่วนต่างการเปลี่ยนสินค้าหรือไม่
  /// This QR is for the difference of an exchange, not for a bill.
  bool get forExchange => p['exchange_id'] != null;

  // ▸ ถ้าออกบิลหรือบันทึกการเปลี่ยนแล้ว ปิดหน้าและส่งผลกลับ
  // ▸ ↳ เรียกเมื่อ: ได้ข้อมูลรายการชำระใหม่ | ปิดหน้าทันทีเมื่อมีบิลหรือบันทึกการเปลี่ยนแล้ว
  /// The bill was written (or the exchange recorded): hand it back at once.
  void settled() {
    if (!mounted || status != 'SUCCEEDED') return;
    final exchanged = forExchange && p['exchange_status'] == 'completed';
    if (p['receipt'] == null && !exchanged) return;
    poll?.cancel();
    tick?.cancel();
    Navigator.pop(
      context,
      exchanged
          ? {'exchange': true}
          : {'receipt': Map<String, dynamic>.from(p['receipt'] as Map)},
    );
  }

  // ▸ ขอข้อมูลล่าสุดของรายการชำระจากเซิร์ฟเวอร์
  Future<void> refresh() async {
    final open = status == 'PENDING' || status == 'UNKNOWN';
    if (busy || !mounted || !open) return;
    try {
      final fresh = await s.qrPayment(id);
      if (!mounted) return;
      setState(() => p = fresh);
      settled();
    } catch (_) {
      // The next round asks again.
    }
  }

  // ▸ ทำงานหนึ่งอย่างกับรายการชำระ แล้วอัปเดตจอด้วยผลที่ได้
  // ▸ ↳ รับ: งานที่คืนข้อมูลรายการชำระ, silent = ข้อความที่แสดงแทนข้อผิดพลาดเมื่อไม่สำเร็จ
  Future<void> run(Future<Json> Function() action, {String? silent}) async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final fresh = await action();
      if (!mounted) return;
      setState(() {
        p = fresh;
        if (fresh['answered'] == false) {
          message = 'ยังติดต่อ Payment Gateway ไม่ได้ จึงยังไม่ทราบผล ลองตรวจอีกครั้ง';
        }
      });
      settled();
    } catch (e) {
      if (mounted) setState(() => message = silent ?? '$e');
    }
    if (mounted) setState(() => busy = false);
  }

  // ▸ ถาม Gateway ว่าสถานะล่าสุดคืออะไร
  Future<void> check() => run(() => s.qrCheck(id));

  // ▸ ยกเลิก QR (ถามยืนยันก่อน)
  // ▸ ↳ ระบบถาม Gateway ก่อนว่ายังไม่ได้จ่ายจริง จึงยกเลิกได้
  Future<void> cancel() async {
    final ok = await confirmAction(
      context,
      'ยกเลิก QR นี้ใช่ไหม',
      forExchange
          ? 'ระบบจะถาม Payment Gateway ก่อนว่าลูกค้ายังไม่ได้จ่าย ถ้าจ่ายแล้วจะบันทึกการเปลี่ยนสินค้าให้แทน'
          : 'ระบบจะถาม Payment Gateway ก่อนว่าลูกค้ายังไม่ได้จ่าย ถ้าจ่ายแล้วจะออกบิลให้แทน',
      action: 'ยกเลิก QR นี้',
      back: 'ไม่ยกเลิก',
    );
    if (ok && mounted) await run(() => s.qrCancel(id));
  }

  // ▸ ตัวจำลองเท่านั้น: ทำเหมือนลูกค้าจ่ายแล้ว
  /// Simulator only: the "customer" pays, and the page shows what follows.
  Future<void> pretendPaid() async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await s.simulate('pay', '${p['internal_ref']}');
      final fresh = await s.qrPayment(id);
      if (!mounted) return;
      setState(() => p = fresh);
      settled();
    } catch (e) {
      if (mounted) setState(() => message = '$e');
    }
    if (mounted) setState(() => busy = false);
  }

  // ▸ เวลาที่เหลือเป็นข้อความ นาที:วินาที
  String get clock {
    final t = left.isNegative ? Duration.zero : left;
    return '${two(t.inMinutes)}:${two(t.inSeconds % 60)}';
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final open = status == 'PENDING' || status == 'UNKNOWN';
    final amount = p['amount'] as int;
    final lines = (((p['intent'] as Map?)?['lines'] as List?) ?? const [])
        .cast<Map>();
    // ▸ PopScope กันการย้อนกลับระหว่างกำลังส่งคำสั่ง ครอบ PageFrame
    return PopScope(
      canPop: !busy,
      // ▸ PageFrame = โครงหน้ามาตรฐาน; pendingStrip: false ปิดแถบ "รายการค้าง" ของโครงหน้า เพราะหน้านี้แสดงสถานะเอง
      child: PageFrame(
        title: 'ชำระผ่าน QR',
        store: s,
        busy: busy,
        pendingStrip: false,
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (open) ...[
              FilledButton.icon(
                key: const Key('qr-check'),
                onPressed: busy ? null : check,
                icon: const Icon(Icons.sync),
                label: Text(busy ? 'กำลังตรวจ…' : 'ตรวจสถานะล่าสุด'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('qr-cancel'),
                onPressed: busy ? null : cancel,
                child: const Text('ยกเลิก QR นี้'),
              ),
            ] else if (status == 'SUCCEEDED' && forExchange) ...[
              FilledButton(
                key: const Key('qr-back'),
                onPressed: () => Navigator.pop(context, {'money': true}),
                child: const Text('กลับไปที่รายการเปลี่ยนสินค้า'),
              ),
            ] else if (status == 'SUCCEEDED') ...[
              FilledButton(
                key: const Key('qr-money'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => PaymentsPage(store: s)),
                ),
                child: const Text('เปิดรายการเงิน QR ที่ยังไม่มีบิล'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('qr-back'),
                onPressed: () => Navigator.pop(context, {'money': true}),
                child: const Text('กลับ'),
              ),
            ] else
              FilledButton(
                key: const Key('qr-back'),
                onPressed: () => Navigator.pop(context, {'closed': true}),
                child: const Text('กลับไปเลือกวิธีชำระ'),
              ),
          ],
        ),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'ยอดที่ต้องชำระ',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 16),
            ),
            Text(
              baht(amount),
              key: const Key('qr-amount'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 44,
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: StatusTag(
                qrStatusLabel(status),
                key: const Key('qr-status'),
                warning: status != 'SUCCEEDED',
              ),
            ),
            if (s.gateway?['test_mode'] == true)
              const InfoNote('Omise โหมดทดสอบ · ไม่รับเงินจริง'),
            const SizedBox(height: 14),
            if (status == 'PENDING') ...[
              if (p['qr_payload'] != null)
                Center(
                  child: Container(
                    key: const Key('qr-image'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: line),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    // ▸ QrImageView (แพ็กเกจ qr_flutter) วาดรูป QR จากข้อความ
                    child: gatewayQrImage('${p['qr_payload']}'),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                'ให้ลูกค้าสแกน QR นี้ · เหลือเวลา $clock นาที',
                key: const Key('qr-time'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              InfoNote(
                forExchange
                    ? 'ยังไม่ถือว่ารับเงิน จนกว่า Payment Gateway จะยืนยัน '
                          'เมื่อยืนยันแล้วระบบจะบันทึกการเปลี่ยนสินค้า ${p['exchange'] ?? ''} ให้เอง'
                    : 'ยังไม่ถือว่ารับเงิน จนกว่า Payment Gateway จะยืนยัน '
                          'เมื่อยืนยันแล้วระบบจะออกบิลและตัดสต็อกให้เอง',
              ),
            ],
            if (status == 'UNKNOWN')
              Panel(
                key: const Key('qr-unknown'),
                color: warningTint,
                child: Text(
                  p['qr_payload'] == null
                      ? 'ยังสร้าง QR กับ Payment Gateway ไม่สำเร็จ และยังไม่ทราบผลของรายการนี้ '
                            'กด “ตรวจสถานะล่าสุด” อีกครั้ง หรือรับเป็นเงินสดแทน'
                      : 'ยังไม่รู้ว่าลูกค้าจ่ายแล้วหรือยัง อย่าเก็บเงินลูกค้าซ้ำ '
                            'กด “ตรวจสถานะล่าสุด” เพื่อถาม Payment Gateway',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
            if (status == 'SUCCEEDED')
              Panel(
                key: const Key('qr-no-bill'),
                color: warningTint,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      (p['available'] as int? ?? 0) > 0
                          ? forExchange
                                ? 'เงินเข้าแล้ว ${baht(p['available'] as int)} แต่ยังไม่ได้บันทึกการเปลี่ยนสินค้า'
                                : 'เงินเข้าแล้ว ${baht(p['available'] as int)} แต่ยังไม่มีบิล'
                          : forExchange
                          ? 'บันทึกการเปลี่ยนสินค้า ${p['exchange'] ?? ''} แล้ว'
                          : p['sale'] == null
                          ? 'เงินก้อนนี้ออกบิลหรือคืนเงินครบแล้ว'
                          : 'ออกบิล ${p['sale']} แล้ว',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if ((p['available'] as int? ?? 0) > 0) ...[
                      if (p['sale_error'] != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'เหตุผล: ${p['sale_error']}',
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                      const SizedBox(height: 6),
                      Text(
                        forExchange
                            ? 'ไม่ต้องเก็บเงินลูกค้าอีก กลับไปที่รายการเปลี่ยนสินค้า แล้วกด '
                                  '“ใช้เงิน QR ที่เข้าแล้ว” หรือให้ผู้จัดการบันทึกคืนเงิน '
                                  '(ระบบไม่คืนเงินให้เอง)'
                            : 'ไม่ต้องเก็บเงินลูกค้าอีก ให้ออกบิลใหม่แล้วเลือก '
                                  '“ใช้เงินที่รับและบันทึกไว้แล้ว” หรือให้ผู้จัดการบันทึกคืนเงิน '
                                  '(ระบบไม่คืนเงินให้เอง)',
                        style: const TextStyle(fontSize: 16),
                      ),
                    ],
                  ],
                ),
              ),
            if (status == 'FAILED' ||
                status == 'EXPIRED' ||
                status == 'CANCELLED')
              Panel(
                key: const Key('qr-closed'),
                child: Text(
                  'ไม่มีการรับเงินจากรายการนี้ '
                  '${status == 'EXPIRED' ? 'QR หมดเวลาแล้ว ' : ''}'
                  'เลือกวิธีชำระใหม่ได้',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
            if (p['problem'] != null && status != 'SUCCEEDED')
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  '${p['problem']}',
                  key: const Key('qr-problem'),
                  style: const TextStyle(color: amber, fontSize: 16),
                ),
              ),
            if (message != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  message!,
                  key: const Key('qr-message'),
                  style: const TextStyle(color: Colors.red, fontSize: 16),
                ),
              ),
            const SizedBox(height: 14),
            Text(
              'เลขอ้างอิง ${p['internal_ref']}'
              '${p['created_by'] == null ? '' : ' · ${p['created_by']}'}'
              '${p['created_at'] == null ? '' : ' · ${dateLabel('${p['created_at']}')}'}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted, fontSize: 15),
            ),
            if (lines.isNotEmpty) ...[
              const SectionLabel('สินค้าในรายการนี้'),
              for (final l in lines)
                Text(
                  '${dotted([l['name'], optionText(l['color']), optionText(l['size'])])} × ${l['qty']}',
                  style: const TextStyle(fontSize: 16),
                ),
            ],
            if (s.gatewaySimulated && status == 'PENDING') ...[
              const SizedBox(height: 18),
              Panel(
                key: const Key('qr-simulator'),
                color: brandTint,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'ตัวจำลอง Payment Gateway (ใช้ทดสอบ ไม่ใช่เงินจริง)',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('qr-pretend'),
                      onPressed: busy ? null : pretendPaid,
                      child: const Text('จำลองว่าลูกค้าสแกนจ่ายแล้ว'),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      GatewaySimulatorPage(store: s),
                                ),
                              );
                              if (mounted) await refresh();
                            },
                      child: const Text('กรณีทดสอบอื่น ๆ'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ▸ ━━ ส่วน: หน้ารายการ QR ที่ต้องติดตาม ━━
// ▸ QrFollowPage เป็น StatefulWidget เพราะเก็บตัวกรอง (เฉพาะที่ต้องติดตาม/ทั้งหมด) และเลขรุ่นสำหรับโหลดใหม่
/// QR payments somebody still has to look at: a result not known yet, or
/// money that came in but has no bill.
class QrFollowPage extends StatefulWidget {
  const QrFollowPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<QrFollowPage> createState() => _QrFollowPageState();
}

class _QrFollowPageState extends State<QrFollowPage> {
  // ▸ followOnly = แสดงเฉพาะรายการที่ต้องติดตามหรือไม่
  bool followOnly = true;
  // ▸ version = เลขรุ่น เพิ่มทุกครั้งที่ต้องการให้ Loader โหลดใหม่
  int version = 0;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ โหลดข้อมูลของหน้าใหม่ (เพิ่มเลขรุ่น)
  void reload() => setState(() => version++);

  // ▸ เปิดหน้า QR ของรายการหนึ่ง แล้วโหลดรายการใหม่เมื่อกลับมา
  Future<void> open(Json p) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => QrPaymentPage(store: s, payment: p),
      ),
    );
    if (!mounted) return;
    unawaited(s.refreshQuietly());
    reload();
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'ติดตามการชำระ QR',
    store: s,
    actions: [
      // Money a QR brought in after its sale could not be made: used for a bill, or given back.
      TextButton.icon(
        key: const Key('open-late-money'),
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => PaymentsPage(store: s)),
        ),
        icon: const Icon(Icons.payments_outlined),
        label: const Text('เงินค้าง'),
      ),
    ],
    bottom: s.gatewaySimulated
        ? OutlinedButton(
            key: const Key('open-simulator'),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => GatewaySimulatorPage(store: s),
                ),
              );
              if (mounted) reload();
            },
            child: const Text('ตัวจำลอง Payment Gateway (ทดสอบ)'),
          )
        : null,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: SegmentedButton<bool>(
            key: const Key('qr-filter'),
            segments: const [
              ButtonSegment(value: true, label: Text('ต้องติดตาม')),
              ButtonSegment(value: false, label: Text('ทั้งหมด')),
            ],
            selected: {followOnly},
            onSelectionChanged: (v) => setState(() {
              followOnly = v.first;
              version++;
            }),
          ),
        ),
        Expanded(
          child: Loader<List<Json>>(
            key: ValueKey(version),
            watch: s,
            load: () => s.qrPayments(follow: followOnly),
            builder: (context, list, _) => ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (list.isEmpty)
                  EmptyState(
                    followOnly
                        ? 'ไม่มีรายการที่ต้องติดตาม'
                        : 'ยังไม่มีการชำระผ่าน QR',
                    'รายการที่ยังไม่ทราบผล หรือเงินเข้าแล้วแต่ยังไม่มีบิล จะแสดงที่นี่',
                    icon: Icons.qr_code_2,
                  ),
                for (final p in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Panel(
                      padding: EdgeInsets.zero,
                      child: InkWell(
                        key: Key('qr-${p['internal_ref']}'),
                        onTap: () => open(p),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '${baht(p['amount'] as int)} · ${qrStatusLabel(p['status'])}',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (qrFollowLabel(p) != null)
                                Text(
                                  qrFollowLabel(p)!,
                                  style: const TextStyle(
                                    color: amber,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              Pieces([
                                '${p['internal_ref']}',
                                '${p['created_by']}',
                                dateLabel('${p['created_at']}'),
                                if (p['sale'] != null) 'บิล ${p['sale']}',
                              ]),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

// ▸ _simActions = คำสั่งที่บอกตัวจำลองได้ พร้อมคำอธิบาย
/// What the simulated gateway is told to do, in plain words.
const _simActions = [
  ('pay', 'ลูกค้าจ่ายแล้ว (แจ้งผลมาที่ร้าน)'),
  ('pay_silently', 'ลูกค้าจ่ายแล้ว แต่ผลแจ้งมาไม่ถึงร้าน'),
  ('fail', 'จ่ายไม่สำเร็จ'),
  ('resend', 'ส่งผลแจ้งเดิมซ้ำอีกครั้ง'),
  ('renotify', 'แจ้งผลเดิมเป็นข้อความใหม่'),
  ('forge', 'ผลแจ้งปลอม (ไม่ได้มาจาก Gateway)'),
  ('wrong_amount', 'ผลแจ้งที่ยอดเงินไม่ตรง'),
  ('stale_fail', 'ผลเก่าที่มาถึงช้า (แจ้งว่าไม่สำเร็จ)'),
  ('expire', 'ทำให้ QR หมดอายุ'),
];

// ▸ แปลงคำตอบของการจำลองเป็นคำอธิบายภาษาไทย
/// What the shop's system answered the simulated gateway, in plain words.
String simAnswer(Json r) {
  final shop = r['shop'];
  if (shop is! Map) {
    return switch ('${r['result']}') {
      'paid, not told' =>
        'ธนาคารรับเงินแล้ว แต่ไม่ได้แจ้งร้าน ให้ร้านกดตรวจสถานะเอง',
      'expired' => 'QR หมดอายุแล้ว',
      'offline' => 'Gateway ไม่ตอบแล้ว',
      'online' => 'Gateway กลับมาตอบแล้ว',
      'nothing was sent yet' => 'ยังไม่เคยส่งผลแจ้งของรายการนี้',
      'nothing to tell yet' => 'รายการนี้ยังไม่มีผลให้แจ้ง',
      'not found' => 'ไม่พบรายการนี้ในตัวจำลอง',
      _ => 'ทำไม่ได้: รายการนี้ ${r['result']}',
    };
  }
  final body = (shop['body'] as Map?) ?? const {};
  return switch ('${body['result']}') {
    'applied' => 'ร้านยืนยันผลแล้ว',
    'duplicate' => 'ร้านตอบว่าเคยได้รับผลแจ้งนี้แล้ว ไม่บันทึกซ้ำ',
    'already paid' => 'ร้านตอบว่ารับเงินรายการนี้ไปแล้ว ไม่บันทึกซ้ำ',
    'stale' => 'ร้านไม่เปลี่ยนสถานะ: รายการนี้ชำระสำเร็จไปแล้ว',
    'rejected' => switch ('${body['reason']}') {
      'signature' => 'ร้านปฏิเสธ: ตรวจที่มาของผลแจ้งไม่ผ่าน',
      'amount' => 'ร้านปฏิเสธ: ยอดเงินไม่ตรงกับรายการ',
      'reference' => 'ร้านปฏิเสธ: ไม่รู้จักเลขอ้างอิงนี้',
      _ => 'ร้านปฏิเสธผลแจ้งนี้',
    },
    _ => 'ร้านรับทราบ แต่ไม่มีอะไรเปลี่ยน',
  };
}

// ▸ ━━ ส่วน: หน้าตัวจำลอง Gateway (ผู้จัดการ) ━━
// ▸ GatewaySimulatorPage เป็น StatefulWidget เพราะเก็บคำตอบล่าสุดของร้านและสถานะกำลังทำงาน
/// The simulator's controls: the tester plays the customer and the bank.
class GatewaySimulatorPage extends StatefulWidget {
  const GatewaySimulatorPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<GatewaySimulatorPage> createState() => _GatewaySimulatorPageState();
}

class _GatewaySimulatorPageState extends State<GatewaySimulatorPage> {
  int version = 0;
  bool busy = false;
  // ▸ answer = คำตอบล่าสุดของระบบร้านต่อการจำลอง
  String? answer;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;

  // ▸ สั่งตัวจำลองทำการกระทำหนึ่งอย่าง แล้วแสดงคำตอบ
  Future<void> act(String action, [String? ref]) async {
    setState(() => busy = true);
    try {
      final r = await s.simulate(action, ref);
      if (mounted) setState(() => answer = simAnswer(r));
    } catch (e) {
      if (mounted) setState(() => answer = '$e');
    }
    if (mounted) {
      setState(() {
        busy = false;
        version++;
      });
    }
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'ตัวจำลอง Payment Gateway',
    store: s,
    busy: busy,
    child: Loader<Json>(
      key: ValueKey(version),
      load: s.simulator,
      builder: (context, d, _) {
        final rows = (d['rows'] as List).cast<Json>();
        final offline = d['offline'] == true;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const InfoNote(
              'ใช้ทดสอบเท่านั้น ไม่มีเงินจริง หน้านี้แทนลูกค้าและธนาคาร '
              'เพื่อดูว่าระบบของร้านรับมือผลชำระแบบต่าง ๆ อย่างไร',
            ),
            if (answer != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Panel(
                  key: const Key('sim-answer'),
                  color: brandTint,
                  child: Text(answer!, style: const TextStyle(fontSize: 17)),
                ),
              ),
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('sim-offline'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Gateway ไม่ตอบ (จำลองระบบล่ม)'),
              subtitle: const Text('สร้าง QR และตรวจสถานะจะไม่ได้คำตอบ'),
              value: offline,
              onChanged: busy ? null : (v) => act(v ? 'offline' : 'online'),
            ),
            const SectionLabel('รายการที่ร้านขอชำระ'),
            if (rows.isEmpty)
              const Text(
                'ยังไม่มีรายการ สร้าง QR จากหน้าชำระเงินก่อน',
                style: TextStyle(color: muted, fontSize: 16),
              ),
            for (final o in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Panel(
                  padding: EdgeInsets.zero,
                  child: ExpansionTile(
                    key: Key('sim-${o['internal_ref']}'),
                    title: Text(
                      '${baht(o['amount'] as int)} · ${switch ('${o['status']}') {
                        'PAID' => 'จ่ายแล้ว',
                        'FAILED' => 'ไม่สำเร็จ',
                        'EXPIRED' => 'หมดอายุ',
                        _ => 'รอจ่าย',
                      }}',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text('${o['internal_ref']}'),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    children: [
                      for (final (action, label) in _simActions)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              key: Key('sim-$action-${o['internal_ref']}'),
                              onPressed: busy
                                  ? null
                                  : () => act(action, '${o['provider_ref']}'),
                              child: Text(label),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

// Omise can return a PNG; encode only raw payment data as a QR, never the image address.
Widget gatewayQrImage(String payload) {
  if (payload.startsWith('data:image/png;base64,')) {
    try {
      return Image.memory(
        base64Decode(payload.substring(22)),
        width: 240,
        height: 240,
        errorBuilder: (_, _, _) =>
            const Text('โหลดรูป QR ไม่สำเร็จ กรุณาตรวจสถานะก่อนรับเงิน'),
      );
    } catch (_) {
      return const Text('โหลดรูป QR ไม่สำเร็จ กรุณาตรวจสถานะก่อนรับเงิน');
    }
  }
  return QrImageView(data: payload, size: 240, backgroundColor: Colors.white);
}
