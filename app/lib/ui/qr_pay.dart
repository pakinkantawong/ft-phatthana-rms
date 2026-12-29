// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   รับโอนผ่าน QR ของร้าน (SRS T02 F-08): หน้ารายการโอน แนบสลิป ตรวจสลิป
// │   รายการโอนที่ต้องทำต่อ และหน้าตั้งค่า QR ของร้าน (ผู้จัดการ)
// │ ■ ใครใช้
// │   หน้ารายการโอนและรายการที่ต้องทำต่อ: พนักงานและผู้จัดการ | ตั้งค่า QR: ผู้จัดการเท่านั้น
// │ ■ ขั้นตอนหลัก
// │   แสดง QR ของร้าน → ลูกค้าโอน → แนบสลิป (ยอด วันเวลา เลขอ้างอิง) → คนตรวจ 4 ข้อ
// │   → ยืนยันรับเงิน → ระบบออกบิลและตัดสต็อกเอง | สลิปไม่ผ่าน → ระบุเหตุผล → แนบสลิปใหม่
// │   QR บนจอและสลิปที่แนบยังไม่ใช่เงินที่ได้รับ จนกว่าคนตรวจยืนยัน
// └────────────────────────────────────────────────────────────

// Money by transfer through the shop's own QR (SRS T02 F-08): one transfer,
// its slips and their check; the transfers somebody still has to finish; and
// the manager's page for the shop's QR.
//
// No bank is asked. A QR on the screen or a slip attached is not money: the
// money is counted when a person has checked the slip and confirmed it, and
// the system then writes the bill (or finishes the exchange) itself.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;
import 'package:qr_flutter/qr_flutter.dart';

import '../platform/qr_picture.dart';
import '../slip_qr.dart';

import '../store.dart';
import 'operations.dart';
import 'payments.dart';
import 'theme.dart';

// ▸ qrLiveUpdates = ให้หน้ารายการโอนถามสถานะเองเป็นระยะหรือไม่ (ชุดทดสอบปิดไว้)
/// Whether the transfer page asks for its status by itself, so that a slip
/// confirmed on another device shows here. Tests turn it off.
bool qrLiveUpdates = true;

// ▸ สถานะที่ยังไม่จบ
const transferOpen = ['AWAITING_SLIP', 'TO_REVIEW', 'NEEDS_FIX'];

// ▸ แปลงสถานะรายการโอนเป็นคำของร้าน
/// Where a transfer stands, in the shop's words.
String qrStatusLabel(Object? status) => switch ('$status') {
  'AWAITING_SLIP' => 'รอหลักฐาน',
  'TO_REVIEW' => 'รอตรวจ',
  'NEEDS_FIX' => 'ต้องแก้ไข',
  'CONFIRMED' => 'ยืนยันแล้ว',
  'CANCELLED' => 'ยกเลิก',
  _ => '$status',
};

// ▸ สิ่งที่ยังต้องทำกับรายการโอนนี้ (null = ไม่มี)
/// What somebody still has to do about a transfer, or null.
String? qrFollowLabel(Json p) => switch ('${p['follow']}') {
  'slip' => 'รอแนบสลิป',
  'review' => 'มีสลิปรอตรวจ',
  'fix' => 'สลิปไม่ผ่าน ต้องแนบสลิปใหม่',
  'money' => 'ยืนยันรับเงินแล้ว ยังไม่มีบิล',
  _ => null,
};

// ▸ ผลการตรวจสลิปเป็นคำของร้าน
String slipResultLabel(Object? result) => switch ('$result') {
  'PENDING' => 'รอตรวจ',
  'PASS' => 'ผ่าน',
  'FAIL' => 'ไม่ผ่าน',
  'REPLACED' => 'แทนด้วยสลิปใหม่',
  _ => '$result',
};

// ▸ รูป QR ของร้าน (โหลดจากเซิร์ฟเวอร์)
/// The shop's QR picture, for the customer to scan.
/// [qrId] is the QR a transfer was started with; without it, the one in use now.
class StoreQrImage extends StatefulWidget {
  const StoreQrImage({
    super.key,
    required this.store,
    this.size = 260,
    this.qrId,
  });
  final PosStore store;
  final double size;
  final String? qrId;
  @override
  State<StoreQrImage> createState() => _StoreQrImageState();
}

class _StoreQrImageState extends State<StoreQrImage> {
  // Fetched once: the page redraws every few seconds while it waits for the slip.
  late Future<List<int>> picture = widget.store.storeQrImage(widget.qrId);
  double get size => widget.size;

  @override
  void didUpdateWidget(StoreQrImage old) {
    super.didUpdateWidget(old);
    if (old.qrId != widget.qrId) {
      picture = widget.store.storeQrImage(widget.qrId);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<int>>(
    future: picture,
    builder: (context, snap) {
      if (snap.hasError) {
        return const Text(
          'โหลดรูป QR ไม่สำเร็จ ให้ลูกค้าโอนตามชื่อบัญชีด้านล่าง หรือรับเป็นเงินสด',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16),
        );
      }
      if (!snap.hasData) {
        return SizedBox(
          width: size,
          height: size,
          child: const Center(child: CircularProgressIndicator()),
        );
      }
      return Image.memory(
        Uint8List.fromList(snap.data!),
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Text('เปิดรูป QR ไม่ได้'),
      );
    },
  );
}

// ▸ รูปสลิปหนึ่งใบ (แตะเพื่อดูใหญ่)
class _SlipPicture extends StatefulWidget {
  const _SlipPicture({
    super.key,
    required this.store,
    required this.transferId,
    required this.slipId,
  });
  final PosStore store;
  final String transferId;
  final String slipId;
  @override
  State<_SlipPicture> createState() => _SlipPictureState();
}

class _SlipPictureState extends State<_SlipPicture> {
  // Fetched once per slip, not on every redraw.
  late Future<List<int>> picture = widget.store.slipImage(
    widget.transferId,
    widget.slipId,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<List<int>>(
    future: picture,
    builder: (context, snap) {
      // The server's reason, such as a slip erased after its retention time.
      if (snap.hasError) return Text('เปิดรูปสลิปไม่ได้: ${snap.error}');
      if (!snap.hasData) {
        return const SizedBox(
          height: 120,
          child: Center(child: CircularProgressIndicator()),
        );
      }
      final bytes = Uint8List.fromList(snap.data!);
      return InkWell(
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) =>
              Dialog(child: InteractiveViewer(child: Image.memory(bytes))),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(
            bytes,
            height: 220,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Text('เปิดรูปสลิปไม่ได้'),
          ),
        ),
      );
    },
  );
}

// ▸ ━━ ส่วน: หน้ารายการโอนหนึ่งรายการ ━━
/// One transfer: the shop's QR, the slip, and its check.
///
/// Pops with `{'receipt': sale}` once the bill was written, `{'exchange': true}`
/// when the exchange was finished, `{'closed': true}` when it was cancelled,
/// `{'money': true}` when money was confirmed but no bill could be made, and
/// nothing when it is left to be finished later.
// ▸ จำนวนหน้ารายการโอนที่เปิดอยู่ ใช้ไม่ให้แถบ "มีสลิปใหม่" บังปุ่มบนหน้าเหล่านี้
/// Transfer pages open now: the new-slip notice stays away from them.
abstract final class QrPages {
  static int open = 0;
}

class QrPaymentPage extends StatefulWidget {
  const QrPaymentPage({
    super.key,
    required this.store,
    required this.payment,
    this.live,
    this.now,
    this.read = readQrPicture,
    this.picker,
  });
  final PosStore store;
  final Json payment;

  /// How a picture's QR is read, and where the picture comes from. Tests give
  /// their own.
  final Future<String?> Function(Uint8List picture) read;
  final Future<Uint8List?> Function(ImageSource source)? picker;

  /// Asks for the status by itself every few seconds; [qrLiveUpdates] when
  /// not said.
  final bool? live;

  /// The clock; tests set it.
  final DateTime Function()? now;
  @override
  State<QrPaymentPage> createState() => _QrPaymentPageState();
}

class _QrPaymentPageState extends State<QrPaymentPage> {
  late Json p = widget.payment;
  Timer? poll;
  bool busy = false;
  String? message;
  // ▸ ช่องกรอกของสลิปใหม่
  String? evidenceId;
  late final amount = TextEditingController(
    text: _bahtText(p['amount'] as int? ?? 0),
  );
  final reference = TextEditingController();
  late DateTime transferredAt = now;
  // ▸ ผลอ่าน QR ของสลิป: ของรูปที่แนบอยู่ และของรูปที่เพิ่งเลือก
  /// What the slip's own small QR said: of the picture attached, and of the
  /// one chosen last.
  SlipQr? slipQr, lastSlipQr;

  // ▸ อ่าน QR ในรูปสลิป อ่านไม่ได้ก็ยังแนบได้ ระบบเพียงเตือน
  /// Never stops the picture from being attached: a blurred slip of a real
  /// transfer is still a slip.
  Future<void> readSlip(Uint8List picture) async {
    try {
      lastSlipQr = SlipQr.of(await widget.read(picture));
    } catch (_) {
      lastSlipQr = const SlipQr(SlipQrKind.none);
    }
  }

  // ▸ รูปที่แนบเปลี่ยน: เติมเลขอ้างอิงจาก QR ให้ ถ้าอ่านได้
  void slipChanged(String? evidence) => setState(() {
    // A number read from the picture before goes with that picture.
    if (slipQr?.reference != null && reference.text == slipQr!.reference) {
      reference.clear();
    }
    evidenceId = evidence;
    slipQr = evidence == null ? null : lastSlipQr;
    if (slipQr?.reference != null) reference.text = slipQr!.reference!;
  });
  // ▸ รายการตรวจ 4 ข้อ
  final checks = <String, bool>{
    'receiver': false,
    'amount': false,
    'time': false,
    'account': false,
  };
  // ▸ เลขรุ่นของช่องแนบรูป เพิ่มเมื่อแนบสลิปแล้ว เพื่อล้างช่อง
  int slipForm = 0;

  PosStore get s => widget.store;
  String get id => '${p['id']}';
  String get status => '${p['status']}';
  DateTime get now => (widget.now ?? DateTime.now)();
  bool get forExchange => p['exchange_id'] != null;
  List<Json> get slips =>
      ((p['slips'] as List?) ?? const []).cast<Map>().map(Json.from).toList();
  Json? get pendingSlip =>
      slips.where((x) => x['result'] == 'PENDING').lastOrNull;

  static String _bahtText(int satang) => satang % 100 == 0
      ? '${satang ~/ 100}'
      : (satang / 100).toStringAsFixed(2);

  @override
  void initState() {
    super.initState();
    QrPages.open++;
    if (widget.live ?? qrLiveUpdates) {
      poll = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
    }
    // A transfer opened from a list carries no slips: fetch it whole.
    if (p['slips'] == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => refresh(force: true));
    }
    // Opened on one already confirmed (from the follow-up list): stay and show it.
    leaveWhenDone = transferOpen.contains(status);
    if (leaveWhenDone) {
      WidgetsBinding.instance.addPostFrameCallback((_) => settled());
    }
  }

  // ▸ นับคำสั่งที่กดบนหน้านี้ คำตอบของการถามสถานะก่อนหน้านั้นถือว่าเก่าแล้ว
  /// Goes up with each action here: a status asked for before it is old news.
  int actions = 0;

  // ▸ รับข้อมูลใหม่ของรายการ ถ้าสลิปที่รอตรวจเปลี่ยนใบ ต้องติ๊กตรวจใหม่
  /// Takes the transfer as it stands now. Ticks belong to the slip they were
  /// made on: when another slip waits, it is checked anew.
  void take(Json fresh) {
    final before = pendingSlip?['id'];
    setState(() {
      p = fresh;
      if (pendingSlip?['id'] != before) checks.updateAll((_, _) => false);
    });
    settled();
  }

  // ▸ ปิดหน้าเองเมื่อยืนยันแล้ว เฉพาะเมื่อเปิดมาตอนยังรอเงิน
  bool leaveWhenDone = true;

  @override
  void dispose() {
    QrPages.open--;
    poll?.cancel();
    amount.dispose();
    reference.dispose();
    super.dispose();
  }

  // ▸ ออกบิลหรือบันทึกการเปลี่ยนแล้ว: ปิดหน้าและส่งผลกลับ
  void settled() {
    if (!mounted || !leaveWhenDone || status != 'CONFIRMED') return;
    final exchanged = forExchange && p['exchange_status'] == 'completed';
    if (p['receipt'] == null && !exchanged) return;
    poll?.cancel();
    // Once only: a second answer arriving now must not close the page below.
    leaveWhenDone = false;
    Navigator.pop(
      context,
      exchanged
          ? {'exchange': true}
          : {'receipt': Map<String, dynamic>.from(p['receipt'] as Map)},
    );
  }

  Future<void> refresh({bool force = false}) async {
    if (busy || !mounted || (!force && !transferOpen.contains(status))) return;
    final asked = actions;
    try {
      final fresh = await s.qrPayment(id);
      if (!mounted || asked != actions) return;
      take(fresh);
    } catch (_) {
      // The next round asks again.
    }
  }

  Future<bool> run(Future<Json> Function() action) async {
    actions++;
    setState(() {
      busy = true;
      message = null;
    });
    var ok = false;
    try {
      final fresh = await action();
      if (!mounted) return false;
      ok = true;
      take(fresh);
    } catch (e) {
      if (mounted) setState(() => message = '$e');
    }
    if (mounted) setState(() => busy = false);
    return ok;
  }

  // ▸ ยอดที่พิมพ์ เป็นสตางค์ (null = อ่านไม่ได้)
  int? get typedAmount {
    final v = double.tryParse(amount.text.replaceAll(',', '').trim());
    if (v == null || v <= 0) return null;
    return (v * 100).round();
  }

  Future<void> pickTime() async {
    final day = await showDatePicker(
      context: context,
      initialDate: transferredAt,
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now,
      helpText: 'วันที่โอนตามสลิป',
      cancelText: 'กลับไปก่อน',
      confirmText: 'ใช้วันนี้',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(transferredAt),
      helpText: 'เวลาที่โอนตามสลิป',
      cancelText: 'กลับไปก่อน',
      confirmText: 'ใช้เวลานี้',
    );
    if (time == null || !mounted) return;
    setState(
      () => transferredAt = DateTime(
        day.year,
        day.month,
        day.day,
        time.hour,
        time.minute,
      ),
    );
  }

  Future<void> attach() async {
    final value = typedAmount;
    if (evidenceId == null) {
      setState(() => message = 'แนบรูปสลิปก่อน');
      return;
    }
    if (value == null) {
      setState(() => message = 'พิมพ์ยอดเงินตามสลิป');
      return;
    }
    final ok = await run(
      () => s.attachSlip(id, {
        'evidence_id': evidenceId,
        'amount': value,
        'transferred_at': transferredAt.toUtc().toIso8601String(),
        'reference_no': reference.text.trim(),
      }),
    );
    if (ok && mounted) clearForm();
  }

  // ▸ ล้างช่องกรอกหลังแนบสลิปแล้ว ใบต่อไปเริ่มจากยอดของบิลและเวลาปัจจุบัน
  void clearForm() => setState(() {
    evidenceId = null;
    slipQr = null;
    reference.clear();
    amount.text = _bahtText(p['amount'] as int? ?? 0);
    transferredAt = now;
    slipForm++;
  });

  // ▸ ตรวจผลของคำสั่งที่ไม่ได้คำตอบแล้ว (กดบนแถบในหน้านี้)
  /// The save whose answer was lost turned out to be saved.
  void recovered(Json fresh) {
    if (!mounted) return;
    actions++;
    message = null;
    take(fresh);
    if (mounted && status == 'TO_REVIEW') clearForm();
  }

  // ▸ ติ๊กครบ 4 ข้อแล้วกดปุ่มเดียวก็ยืนยันได้ ไม่ถามซ้ำ: การติ๊กคือการตั้งใจยืนยันแล้ว
  /// Four ticks are the deliberate check: one press confirms, no second ask.
  Future<void> pass(Json slip) async {
    // A quick second press, before the button greys out, sends nothing more.
    if (busy) return;
    await run(
      () => s.reviewSlip(id, {
        'slip_id': slip['id'],
        'result': 'PASS',
        'checks': Map.of(checks),
      }),
    );
  }

  Future<void> fail(Json slip) async {
    final reason = await askReason(
      context,
      'สลิปไม่ผ่านเพราะอะไร',
      action: 'บันทึกว่าไม่ผ่าน',
    );
    if (reason == null || !mounted) return;
    await run(
      () => s.reviewSlip(id, {
        'slip_id': slip['id'],
        'result': 'FAIL',
        'checks': Map.of(checks),
        'reason': reason,
      }),
    );
  }

  Future<void> cancel() async {
    final reason = await askReason(
      context,
      'ยกเลิกรายการโอนนี้ เพราะอะไร',
      action: 'ยกเลิกรายการโอนนี้',
    );
    if (reason == null || !mounted) return;
    await run(() => s.qrCancel(id, reason));
  }

  @override
  Widget build(BuildContext context) {
    final open = transferOpen.contains(status);
    final due = p['amount'] as int;
    final lines = (((p['intent'] as Map?)?['lines'] as List?) ?? const [])
        .cast<Map>();
    final waiting = pendingSlip;
    final allChecked = checks.values.every((v) => v);
    final askSlip = status == 'AWAITING_SLIP' || status == 'NEEDS_FIX';
    return PopScope(
      canPop: !busy,
      child: PageFrame(
        title: 'รับโอนผ่าน QR',
        store: s,
        busy: busy,
        saves: ['/api/transfers/$id/'],
        onPendingSaved: recovered,
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (open) ...[
              if (status == 'TO_REVIEW' && waiting != null) ...[
                FilledButton.icon(
                  key: const Key('qr-pass'),
                  onPressed: busy || !allChecked ? null : () => pass(waiting),
                  icon: const Icon(Icons.verified_outlined),
                  label: Text(
                    allChecked
                        ? 'ยืนยันรับเงิน ${baht(p['amount'] as int)}'
                        : 'ติ๊กตรวจให้ครบ 4 ข้อก่อนยืนยัน',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  key: const Key('qr-fail'),
                  onPressed: busy ? null : () => fail(waiting),
                  child: const Text('สลิปไม่ผ่าน (ระบุเหตุผล)'),
                ),
              ] else
                FilledButton.icon(
                  key: const Key('qr-attach'),
                  onPressed: busy ? null : attach,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('แนบสลิปนี้'),
                ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('qr-cancel'),
                onPressed: busy ? null : cancel,
                child: const Text('ยกเลิกรายการโอนนี้'),
              ),
            ] else if (status == 'CONFIRMED' && forExchange) ...[
              FilledButton(
                key: const Key('qr-back'),
                onPressed: () => Navigator.pop(context, {'money': true}),
                child: const Text('กลับไปที่รายการเปลี่ยนสินค้า'),
              ),
            ] else if (status == 'CONFIRMED') ...[
              FilledButton(
                key: const Key('qr-money'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => PaymentsPage(store: s)),
                ),
                child: const Text('เปิดรายการเงินที่ยังไม่มีบิล'),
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
              'ยอดที่ต้องโอน',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, fontSize: 16),
            ),
            Text(
              baht(due),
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
                warning: status != 'CONFIRMED',
              ),
            ),
            const SizedBox(height: 14),
            if (askSlip) ...[
              Center(
                child: Container(
                  key: const Key('qr-image'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: line),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  // The shop's QR with this amount in it; the picture only for
                  // a QR set before the system read its text.
                  child: p['qr'] is String
                      ? QrImageView(
                          key: const Key('qr-with-amount'),
                          data: p['qr'] as String,
                          size: 260,
                          semanticsLabel: 'QR รับโอน ${baht(due)}',
                        )
                      : StoreQrImage(
                          store: s,
                          qrId: p['store_qr_id'] as String?,
                        ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'ชื่อผู้รับ: ${p['receiver_name'] ?? '-'}'
                '${'${p['account_text'] ?? ''}'.isEmpty ? '' : ' · ${p['account_text']}'}',
                key: const Key('qr-receiver'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                p['qr'] is String
                    ? 'สแกนแล้วยอด ${baht(due)} ขึ้นในแอปธนาคารให้เอง'
                    : 'ลูกค้าต้องพิมพ์ยอด ${baht(due)} เอง',
                key: const Key('qr-amount-note'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 17),
              ),
              const SizedBox(height: 8),
              InfoNote(
                forExchange
                    ? 'ให้ลูกค้าสแกนโอน แล้วแนบสลิป ยังไม่ถือว่ารับเงินจนกว่าจะตรวจสลิปและกดยืนยัน '
                          'เมื่อยืนยันแล้วระบบจะบันทึกการเปลี่ยนสินค้า ${p['exchange'] ?? ''} ให้เอง'
                    : 'ให้ลูกค้าสแกนโอน แล้วแนบสลิป ยังไม่ถือว่ารับเงินจนกว่าจะตรวจสลิปและกดยืนยัน '
                          'เมื่อยืนยันแล้วระบบจะออกบิลและตัดสต็อกให้เอง',
              ),
            ],
            if (status == 'NEEDS_FIX')
              Panel(
                key: const Key('qr-needs-fix'),
                color: warningTint,
                child: Text(
                  'สลิปล่าสุดไม่ผ่าน: ${slips.where((x) => x['result'] == 'FAIL').lastOrNull?['reason'] ?? '-'} '
                  'ขอสลิปที่ถูกต้องจากลูกค้าแล้วแนบใหม่',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
            // ---- A new slip: the picture and what the person reads from it.
            if (askSlip) ...[
              const SectionLabel('แนบสลิปที่ลูกค้าโอน'),
              EvidenceField(
                key: ValueKey('slip-$slipForm'),
                store: s,
                imagesOnly: true,
                label: 'แนบรูปสลิป (JPEG หรือ PNG)',
                picker: widget.picker,
                check: readSlip,
                onChanged: slipChanged,
              ),
              if (slipQr != null) ...[
                const SizedBox(height: 8),
                Panel(
                  key: Key('slip-qr-${slipQr!.kind.name}'),
                  color: slipQr!.kind == SlipQrKind.slip ? null : warningTint,
                  child: Text(switch (slipQr!.kind) {
                    SlipQrKind.slip => 'อ่าน QR ในสลิปได้ เติมเลขอ้างอิงให้แล้ว ยังต้องตรวจยอดและชื่อผู้รับ',
                    SlipQrKind.payment =>
                      'รูปนี้เป็น QR รับเงิน กรุณาเลือกรูปสลิปหลังโอน',
                    SlipQrKind.none =>
                      'ไม่พบ QR ของสลิปในรูปนี้ ตรวจว่าเป็นรูปสลิปและเห็นครบทั้งใบ '
                          'ถ้าใช่สลิปจริง พิมพ์เลขอ้างอิงเองแล้วแนบต่อได้',
                  }, style: const TextStyle(fontSize: 16)),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                key: const Key('slip-amount'),
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
                decoration: const InputDecoration(
                  labelText: 'ยอดเงินตามสลิป (บาท)',
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const Key('slip-time'),
                onPressed: busy ? null : pickTime,
                icon: const Icon(Icons.schedule),
                label: Text(
                  'วันเวลาโอนตามสลิป: '
                  '${dateLabel(transferredAt.toUtc().toIso8601String())} (กดเพื่อแก้)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('slip-reference'),
                controller: reference,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'เลขอ้างอิงในสลิป (ถ้ามี)',
                ),
              ),
            ],
            // ---- The check, by a person.
            if (status == 'TO_REVIEW' && waiting != null) ...[
              const SectionLabel('ตรวจสลิป'),
              Panel(
                key: const Key('qr-review'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SlipPicture(
                      key: ValueKey(waiting['id']),
                      store: s,
                      transferId: id,
                      slipId: '${waiting['id']}',
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'ยอดตามสลิป ${baht(waiting['amount'] as int)} · '
                      'โอนเมื่อ ${dateLabel('${waiting['transferred_at']}')}'
                      '${'${waiting['reference_no'] ?? ''}'.isEmpty ? '' : ' · อ้างอิง ${waiting['reference_no']}'}',
                      style: const TextStyle(fontSize: 17),
                    ),
                    if ('${waiting['reference_no'] ?? ''}'.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'สลิปนี้ไม่มีเลขอ้างอิง ดูรูปให้แน่ใจว่าเป็นสลิปของครั้งนี้ก่อนยืนยัน',
                          key: Key('qr-no-reference'),
                          style: TextStyle(color: amber, fontSize: 16),
                        ),
                      ),
                    if (waiting['amount'] != due)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'ยอดในสลิปไม่ตรงกับยอดที่ต้องโอน ${baht(due)} ยืนยันไม่ได้ ให้กด “สลิปไม่ผ่าน”',
                          key: const Key('qr-amount-mismatch'),
                          style: const TextStyle(color: amber, fontSize: 16),
                        ),
                      ),
                    const SizedBox(height: 6),
                    for (final (k, label) in [
                      (
                        'receiver',
                        'ชื่อผู้รับในสลิปตรงกับ ${p['receiver_name'] ?? 'ร้าน'}',
                      ),
                      ('amount', 'ยอดเงินในสลิปตรงกับ ${baht(due)}'),
                      ('time', 'วันเวลาโอนตรงกับตอนที่ลูกค้าอยู่ที่ร้าน'),
                      ('account', 'ดูในแอปธนาคารของร้านแล้ว เงินเข้าจริง'),
                    ])
                      CheckboxListTile(
                        key: Key('check-$k'),
                        contentPadding: EdgeInsets.zero,
                        value: checks[k],
                        onChanged: busy
                            ? null
                            : (v) => setState(() => checks[k] = v == true),
                        title: Text(
                          label,
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (status == 'CONFIRMED')
              Panel(
                key: const Key('qr-no-bill'),
                color: warningTint,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      (p['available'] as int? ?? 0) > 0
                          ? forExchange
                                ? 'ยืนยันรับเงิน ${baht(p['available'] as int)} แล้ว แต่ยังไม่ได้บันทึกการเปลี่ยนสินค้า'
                                : 'ยืนยันรับเงิน ${baht(p['available'] as int)} แล้ว แต่ยังไม่มีบิล'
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
                            ? 'ไม่ต้องเก็บเงินลูกค้าอีก กลับไปที่รายการเปลี่ยนสินค้า แล้วใช้เงินโอนที่ยืนยันแล้ว '
                                  'หรือบันทึกคืนเงิน'
                            : 'ไม่ต้องเก็บเงินลูกค้าอีก ให้ออกบิลใหม่แล้วเลือก '
                                  '“ใช้เงินที่รับและบันทึกไว้แล้ว” หรือบันทึกคืนเงิน',
                        style: const TextStyle(fontSize: 16),
                      ),
                    ],
                    if (p['adjustment'] is Map)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'ยืนยันหลังปิดรอบ ${(p['adjustment'] as Map)['business_date']} แล้ว '
                          'จึงเป็นรายการปรับปรุงรอบให้ผู้จัดการอนุมัติ',
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                  ],
                ),
              ),
            if (status == 'CANCELLED')
              Panel(
                key: const Key('qr-closed'),
                child: Text(
                  'ยกเลิกรายการโอนนี้แล้ว ไม่มีการรับเงินจากรายการนี้'
                  '${p['cancel_reason'] == null ? '' : ' (เหตุผล: ${p['cancel_reason']})'} '
                  'เลือกวิธีชำระใหม่ได้',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
            if (message != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  message!,
                  key: const Key('qr-message'),
                  style: formErrorStyle,
                ),
              ),
            const SizedBox(height: 14),
            Text(
              'เลขอ้างอิง ${p['reference']}'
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
            if (slips.isNotEmpty) ...[
              const SectionLabel('สลิปที่แนบ'),
              for (final x in slips)
                Text(
                  '${slipResultLabel(x['result'])} · ${baht(x['amount'] as int)} · '
                  'แนบโดย ${x['uploaded_by']}'
                  '${x['checked_by'] == null ? '' : ' · ตรวจโดย ${x['checked_by']}'}'
                  '${x['reason'] == null ? '' : ' · ${x['reason']}'}',
                  style: const TextStyle(fontSize: 15),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

// ▸ ━━ ส่วน: หน้ารายการโอนที่ต้องทำต่อ ━━
/// Transfers somebody still has to finish: a slip to attach or check, or
/// confirmed money with no bill.
class QrFollowPage extends StatefulWidget {
  const QrFollowPage({super.key, required this.store});
  final PosStore store;
  @override
  State<QrFollowPage> createState() => _QrFollowPageState();
}

class _QrFollowPageState extends State<QrFollowPage> {
  bool followOnly = true;
  int version = 0;

  @override
  void initState() {
    super.initState();
    QrPages.open++;
  }

  @override
  void dispose() {
    QrPages.open--;
    super.dispose();
  }

  PosStore get s => widget.store;
  void reload() => setState(() => version++);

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

  @override
  Widget build(BuildContext context) {
    const title = 'ติดตามรายการโอน';
    final separateTitle =
        MediaQuery.sizeOf(context).width < 480 || largeText(context);
    return PageFrame(
      title: separateTitle ? '' : title,
      store: s,
      actions: [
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
      bottom: s.manager
          ? OutlinedButton.icon(
              key: const Key('open-store-qr'),
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => StoreQrPage(store: s)),
                );
                if (mounted) reload();
              },
              icon: const Icon(Icons.qr_code_2),
              label: const Text('ตั้งค่า QR ของร้าน'),
            )
          : null,
      child: Column(
        children: [
          if (separateTitle)
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).appBarTheme.titleTextStyle,
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: SegmentedButton<bool>(
              key: const Key('qr-filter'),
              segments: const [
                ButtonSegment(value: true, label: Text('ต้องทำต่อ')),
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
                          ? 'ไม่มีรายการที่ต้องทำต่อ'
                          : 'ยังไม่มีรายการโอน',
                      'รายการที่รอแนบสลิป รอตรวจ หรือยืนยันแล้วแต่ยังไม่มีบิล จะแสดงที่นี่',
                      icon: Icons.qr_code_2,
                    ),
                  for (final p in list)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Panel(
                        padding: EdgeInsets.zero,
                        child: InkWell(
                          key: Key('qr-${p['reference']}'),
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
                                  '${p['reference']}',
                                  '${p['created_by']}',
                                  dateLabel('${p['created_at']}'),
                                  if (p['sale'] != null) 'บิล ${p['sale']}',
                                  if (p['exchange'] != null) '${p['exchange']}',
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
}

// ▸ ━━ ส่วน: ตั้งค่า QR ของร้าน (ผู้จัดการ) ━━
/// The manager's page for the shop's QR: the one in use, a new one, and the
/// ones used before. A new QR retires the old one; both stay in history.
class StoreQrPage extends StatefulWidget {
  const StoreQrPage({
    super.key,
    required this.store,
    this.read = readQrPicture,
    this.picker,
  });
  final PosStore store;

  /// How a picture's QR is read, and where the picture comes from. Tests give
  /// their own.
  final Future<String?> Function(Uint8List picture) read;
  final Future<Uint8List?> Function(ImageSource source)? picker;
  @override
  State<StoreQrPage> createState() => _StoreQrPageState();
}

class _StoreQrPageState extends State<StoreQrPage> {
  final receiver = TextEditingController();
  final account = TextEditingController();
  String? imageId;
  // ▸ ข้อความใน QR ของรูปที่แนบอยู่ (payload) และของรูปที่เพิ่งเลือก (lastRead)
  /// The text of the picture that is attached, and of the one chosen last: a
  /// picture that did not go must not lend its account to the one attached.
  String? payload, lastRead;
  bool busy = false;
  int version = 0;
  PosStore get s => widget.store;

  // ▸ อ่าน QR จากรูป ถ้าไม่ใช่ QR พร้อมเพย์ให้บอกทันทีก่อนส่งรูป
  Future<String> readPayload(Uint8List picture) async {
    final text = (await widget.read(picture))?.trim();
    if (text == null || text.isEmpty) {
      throw const PosError(
        'อ่าน QR ในรูปไม่ได้ ใช้รูปที่บันทึกจากแอปธนาคาร หรือถ่ายใหม่ให้ชัดและตรง',
      );
    }
    if (!text.contains('A00000067701011')) {
      throw const PosError(
        'รูปนี้ไม่ใช่ QR พร้อมเพย์ ใช้รูป QR รับเงินของร้านจากแอปธนาคาร',
      );
    }
    return text;
  }

  // ▸ เปลี่ยน QR ที่ใช้อยู่ให้มียอดในตัว โดยใช้รูปและชื่อเดิม
  /// The QR in use was set before its text was read: reads its own picture,
  /// so the manager has nothing to attach or type again.
  Future<void> addAmount(Json active) async {
    setState(() => busy = true);
    try {
      final picture = await s.storeQrImage('${active['id']}');
      final text = await readPayload(Uint8List.fromList(picture));
      await s.setStoreQr({
        'image_id': active['image_id'],
        'receiver_name': active['receiver_name'],
        'account_text': active['account_text'] ?? '',
        'payload': text,
      });
      if (!mounted) return;
      toast(context, 'ต่อไปลูกค้าสแกนแล้วยอดขึ้นให้เอง');
      unawaited(s.refreshQuietly());
      setState(() => version++);
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  void dispose() {
    receiver.dispose();
    account.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (imageId == null || payload == null || receiver.text.trim().isEmpty) {
      toast(context, 'แนบรูป QR และพิมพ์ชื่อผู้รับเงินก่อน');
      return;
    }
    final ok = await confirmAction(
      context,
      'ใช้ QR ใหม่นี้ใช่ไหม',
      'QR เดิมจะเลิกใช้ทันที แต่ยังเก็บไว้ในประวัติ รายการโอนที่เริ่มไปแล้วยังอ้าง QR เดิม',
      action: 'ใช้ QR ใหม่',
    );
    if (!ok || !mounted) return;
    setState(() => busy = true);
    try {
      await s.setStoreQr({
        'image_id': imageId,
        'receiver_name': receiver.text.trim(),
        'account_text': account.text.trim(),
        'payload': payload,
      });
      if (!mounted) return;
      toast(context, 'ตั้งค่า QR ของร้านแล้ว');
      unawaited(s.refreshQuietly());
      setState(() {
        imageId = null;
        payload = null;
        receiver.clear();
        account.clear();
        version++;
      });
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'ตั้งค่า QR ของร้าน',
    store: s,
    busy: busy,
    bottom: FilledButton.icon(
      key: const Key('store-qr-save'),
      onPressed: busy ? null : save,
      icon: const Icon(Icons.save_outlined),
      label: const Text('ใช้ QR ใหม่นี้'),
    ),
    child: Loader<List<Json>>(
      key: ValueKey(version),
      watch: s,
      load: s.storeQrHistory,
      builder: (context, rows, _) {
        final active = rows.where((r) => r['active'] == true).firstOrNull;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const SectionLabel('QR ที่ใช้อยู่'),
            if (active == null)
              const InfoNote(
                'ยังไม่ได้ตั้งค่า QR ร้านจะรับโอนไม่ได้ จนกว่าจะตั้งค่า (รับเงินสดได้ตามปกติ)',
              )
            else
              Panel(
                child: Column(
                  children: [
                    StoreQrImage(
                      store: s,
                      size: 200,
                      qrId: active['id'] as String?,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${active['receiver_name']}'
                      '${'${active['account_text'] ?? ''}'.isEmpty ? '' : ' · ${active['account_text']}'}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'ตั้งโดย ${active['created_by']} · ${dateLabel('${active['created_at']}')}',
                      style: const TextStyle(color: muted, fontSize: 15),
                    ),
                    const SizedBox(height: 8),
                    if (active['with_amount'] == true)
                      const Text(
                        'ตอนรับโอน ระบบใส่ยอดของบิลใน QR ให้ ลูกค้าสแกนแล้วยอดขึ้นเอง',
                        key: Key('store-qr-with-amount'),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 16),
                      )
                    else ...[
                      const Text(
                        'QR นี้ยังไม่มียอด ลูกค้าต้องพิมพ์ยอดเอง',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 16, color: amber),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        key: const Key('store-qr-add-amount'),
                        onPressed: busy ? null : () => addAmount(active),
                        icon: const Icon(Icons.qr_code_2),
                        label: const Text('ให้ยอดขึ้นใน QR นี้'),
                      ),
                    ],
                  ],
                ),
              ),
            const SectionLabel('ตั้ง QR ใหม่'),
            EvidenceField(
              key: ValueKey('qr-image-$version'),
              store: s,
              imagesOnly: true,
              label: 'แนบรูป QR พร้อมเพย์ของร้าน (JPEG หรือ PNG)',
              picker: widget.picker,
              check: (data) async => lastRead = await readPayload(data),
              onChanged: (v) => setState(() {
                imageId = v;
                payload = v == null ? null : lastRead;
              }),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('store-qr-receiver'),
              controller: receiver,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'ชื่อผู้รับเงินที่แสดงในสลิป',
              ),
            ),
            TextField(
              key: const Key('store-qr-account'),
              controller: account,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'ธนาคาร / เลขบัญชีบางส่วน (ถ้ามี)',
              ),
            ),
            if (rows.any((r) => r['active'] != true)) ...[
              const SectionLabel('QR ที่เคยใช้'),
              for (final r in rows.where((r) => r['active'] != true))
                Text(
                  '${r['receiver_name']} · ตั้ง ${dateLabel('${r['created_at']}')}'
                  '${r['retired_at'] == null ? '' : ' · เลิกใช้ ${dateLabel('${r['retired_at']}')}'}',
                  style: const TextStyle(fontSize: 15),
                ),
            ],
          ],
        );
      },
    ),
  );
}

// ▸ ━━ ส่วน: รายการปรับปรุงรอบที่ปิดแล้ว (FR-06.07) ━━
/// Money by transfer confirmed after its round had closed. The closed round is
/// not rewritten: each one is an adjustment the manager approves.
class CloseAdjustmentsPage extends StatefulWidget {
  const CloseAdjustmentsPage({super.key, required this.store});
  final PosStore store;
  @override
  State<CloseAdjustmentsPage> createState() => _CloseAdjustmentsPageState();
}

class _CloseAdjustmentsPageState extends State<CloseAdjustmentsPage> {
  bool pendingOnly = true;
  bool busy = false;
  int version = 0;
  PosStore get s => widget.store;

  Future<void> approve(Json a) async {
    final ok = await confirmAction(
      context,
      'อนุมัติรายการปรับปรุงรอบ ${a['number']} ใช่ไหม',
      'เงินโอน ${baht(a['amount'] as int)} (${a['reference'] ?? '-'}) ยืนยันหลังปิดรอบ ${a['business_date']} '
          'รอบเดิมไม่ถูกแก้ ยอดนี้นับในรอบที่ยืนยันรับเงิน',
      action: 'อนุมัติ',
    );
    if (!ok || !mounted) return;
    setState(() => busy = true);
    try {
      await s.approveCloseAdjustment('${a['id']}');
      unawaited(s.refreshQuietly());
      if (mounted) setState(() => version++);
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'ปรับปรุงรอบที่ปิดแล้ว',
    store: s,
    busy: busy,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('รออนุมัติ')),
              ButtonSegment(value: false, label: Text('ทั้งหมด')),
            ],
            selected: {pendingOnly},
            onSelectionChanged: (v) => setState(() {
              pendingOnly = v.first;
              version++;
            }),
          ),
        ),
        Expanded(
          child: Loader<List<Json>>(
            key: ValueKey(version),
            watch: s,
            load: () => s.closeAdjustments(pending: pendingOnly),
            builder: (context, rows, _) => ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (rows.isEmpty)
                  const EmptyState(
                    'ไม่มีรายการปรับปรุงรอบ',
                    'เงินโอนที่ยืนยันหลังปิดรอบแล้วจะแสดงที่นี่ ให้ผู้จัดการอนุมัติ',
                    icon: Icons.fact_check_outlined,
                  ),
                for (final a in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${a['number']} · ${baht(a['amount'] as int)} · รอบ ${a['business_date']}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Pieces([
                            'โอน ${a['reference'] ?? '-'}',
                            'ยืนยันโดย ${a['created_by']}',
                            dateLabel('${a['created_at']}'),
                            a['status'] == 'APPROVED'
                                ? 'อนุมัติแล้วโดย ${a['decided_by']}'
                                : 'รออนุมัติ',
                          ]),
                          if (a['status'] == 'PENDING' && s.manager)
                            Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton(
                                key: Key('approve-${a['number']}'),
                                onPressed: busy ? null : () => approve(a),
                                child: const Text('อนุมัติ'),
                              ),
                            ),
                        ],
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
