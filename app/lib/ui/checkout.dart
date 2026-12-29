// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   รับชำระเงิน (เงินสด หรือโอนผ่าน QR ของร้านแล้วตรวจสลิป) และแสดงสรุปการขาย
// │ ■ ใครใช้
// │   พนักงานและผู้จัดการ เปิดจากหน้าขายเมื่อกด "ชำระเงิน"
// │ ■ ขั้นตอนหลัก
// │   เงินสด: กรอกเงินที่รับ → submit → store.checkout → ใบเสร็จ (ReceiptPage)
// │   QR: startQr → หน้ารายการโอน → แนบสลิป → คนตรวจยืนยัน → ระบบออกบิลและตัดสต็อกเอง
// │   ก่อนส่งจะเทียบราคากับตอนเปิดหน้า ถ้าราคาเปลี่ยนหรือสินค้าถูกลบ ต้องยืนยันใหม่
// └────────────────────────────────────────────────────────────

// Taking payment (cash, or a transfer to the shop's QR checked by a person) and the receipt.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../platform/save_file.dart';
import '../store.dart';
import 'theme.dart';
import 'operations.dart';
import 'payments.dart';
import 'qr_pay.dart';

// ▸ ━━ ส่วน: หน้าชำระเงิน ━━
// ▸ หน้าชำระเงิน เป็น StatefulWidget เพราะเก็บวิธีชำระ เงินที่รับ และสถานะกำลังบันทึก
class CheckoutPage extends StatefulWidget {
  const CheckoutPage({
    super.key,
    required this.store,
    required this.cart,
    required this.location,
    this.locations = const {},
  });
  final PosStore store;
  // ▸ cart = ตะกร้า (รหัสสินค้า → จำนวน)
  final Map<String, int> cart;

  // ▸ location = ตำแหน่งที่หยิบของของทั้งบิล
  /// Where the bill is picked from; [locations] overrides it for single lines.
  final String location;
  // ▸ locations = ตำแหน่งที่หยิบรายสินค้า (ถ้าต่างจากของบิล)
  final Map<String, String> locations;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

// ▸ State ของหน้าชำระเงิน
class _CheckoutPageState extends State<CheckoutPage> {
  // ▸ cash = ตัวควบคุมช่องเงินสดที่รับ
  final cash = TextEditingController();
  // ▸ method = วิธีชำระที่เลือก
  String method = 'เงินสด';
  // ▸ confirmed = ยืนยันแล้วหรือยัง, saving = กำลังบันทึก
  bool confirmed = false, saving = false;
  // ▸ error = ข้อความผิดพลาด
  String? error;
  // ▸ payment = เงินที่รับไว้ก่อนแล้วซึ่งเลือกมาใช้กับบิลนี้
  Json? payment;

  // ▸ hasPrepaid = มีเงิน QR ที่ยังไม่มีบิลอยู่หรือไม่ (ถ้ามีจึงแสดงตัวเลือก)
  /// Whether this account has money recorded before a bill. The option to
  /// use it is a rare case, so it only appears when such money exists.
  bool hasPrepaid = false;

  /// The amount the money was checked against when the box was ticked. A
  /// tick stands for that amount only: a line taken off or a price changed
  /// from another device takes it off again.
  int? confirmedFor;
  // ▸ เงินที่เลือกมาใช้กับบิลนี้ตรวจแล้วว่าใช้ได้หรือไม่
  // A payment record was already checked when the money was received. The
  // API validates its remaining balance; it is not another incoming transfer.
  bool get verified =>
      payment != null || (confirmed && confirmedFor == payable);

  // ▸ opened = ชื่อและราคาของสินค้าตอนเปิดหน้า ใช้บอกเมื่อราคาเปลี่ยนหรือสินค้าถูกลบ
  /// What each line was called and cost when this page opened: a product
  /// deleted meanwhile can still be named, and a changed price be shown.
  late final Map<String, (String, int)> opened = {
    for (final id in widget.cart.keys)
      id: (
        find(id) == null ? id : productLabel(find(id)!),
        (find(id)?['price'] as int?) ?? 0,
      ),
  };

  // ▸ สินค้าตามข้อมูลปัจจุบันของร้าน (null = ถูกลบแล้ว)
  /// The product as the shop has it now, or null when it was deleted.
  Json? find(String id) =>
      widget.store.products.where((p) => p['id'] == id).firstOrNull;
  // ▸ ราคาปัจจุบันของสินค้า (ถ้าถูกลบใช้ราคาตอนเปิดหน้า)
  int priceOf(String id) => (find(id)?['price'] as int?) ?? opened[id]!.$2;

  // ▸ รายการในตะกร้าที่สินค้าไม่มีขายแล้ว
  /// Lines whose product is no longer sold.
  List<String> get gone => [
    for (final id in widget.cart.keys)
      if (find(id) == null || !priceReady(find(id)!)) id,
  ];

  // ▸ รายการในตะกร้าที่ราคาเปลี่ยนจากตอนเปิดหน้า
  /// Lines whose price is not the one this page opened with.
  List<String> get repriced => [
    for (final id in widget.cart.keys)
      if (find(id) != null &&
          priceReady(find(id)!) &&
          find(id)!['price'] != opened[id]!.$2)
        id,
  ];
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    opened; // read now, while every product of the cart is still there
    widget.store
        .read('/api/payments')
        .then((r) {
          if (mounted && (r['rows'] as List? ?? const []).isNotEmpty) {
            setState(() => hasPrepaid = true);
          }
        })
        .catchError((_) {});
  }

  // ▸ ยอดรวมของบิล
  int get total =>
      widget.cart.entries.fold(0, (a, e) => a + priceOf(e.key) * e.value);
  // ▸ จำนวนชิ้นรวม
  int get count => widget.cart.values.fold(0, (a, b) => a + b);
  // ▸ ตำแหน่งที่หยิบของของสินค้านี้
  String at(String id) => widget.locations[id] ?? widget.location;
  // ▸ บิลนี้หยิบจากทั้งเชลฟ์และกล่องหรือไม่
  bool get mixed => widget.cart.keys.map(at).toSet().length > 1;
  // ▸ ยอดที่ต้องชำระ (ร้านไม่มีส่วนลด จึงเท่ากับยอดรวม)
  // The shop gives no discounts: what is paid is the sum of the lines.
  int get payable => total;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    cash.dispose();
    super.dispose();
  }

  // ▸ เลือกสแกน QR แต่ร้านยังไม่ได้ตั้ง QR: ปุ่มกดไม่ได้และบอกเหตุผลบนปุ่ม
  bool get qrMissing =>
      method == 'พร้อมเพย์' && payment == null && widget.store.storeQrMissing;

  // ▸ ตรวจข้อมูลแล้วส่งบิลขาย (เงินสด หรือเงินที่รับไว้แล้ว)
  // ▸ ↳ เรียกเมื่อ: กดปุ่มยืนยันการขาย
  // ▸ ↳ ขั้นตอน: หยุดถ้ามีสินค้าที่ไม่พร้อมขาย → ตรวจเงินที่รับ → ส่งบิลผ่าน store.checkout
  Future<void> submit() async {
    if (saving) return;
    if (gone.isNotEmpty) {
      setState(() => error = 'มีสินค้าที่ไม่พร้อมขายแล้ว เอาออกจากบิลก่อน');
      return;
    }
    final received = payment != null
        ? payable
        : method == 'เงินสด'
        ? parseMoney(cash.text)
        : payable;
    if (received == null || received < payable) {
      setState(
        () => error = 'ใส่เงินที่รับให้ครบ ต้องไม่น้อยกว่ายอดที่ต้องชำระ',
      );
      return;
    }
    if (method == 'พร้อมเพย์' && payment == null) return startQr();
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final receipt = await widget.store.checkout(
        widget.cart,
        widget.location,
        method,
        received,
        confirmed: verified,
        paymentRecordId: payment?['id'],
        locations: widget.locations,
        expectedPrices: {for (final id in widget.cart.keys) id: priceOf(id)},
      );
      if (mounted) Navigator.pop(context, receipt);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          saving = false;
        });
      }
    }
  }

  // ▸ สร้าง QR ให้ลูกค้าสแกน แล้วเปิดหน้า QR รอผล
  // ▸ ↳ QR บนจอและสลิปยังไม่ใช่เงินที่ได้รับ: บิลและการตัดสต็อกเกิดเมื่อคนตรวจสลิปแล้วยืนยันเท่านั้น
  /// By transfer the bill is not written here. A transfer is started for
  /// exactly this amount; its page shows the shop's QR and takes the slip, and
  /// the system writes the bill and cuts the stock itself when a person has
  /// checked the slip and confirmed the money.
  Future<void> startQr() async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final asked = await widget.store.createQr(
        widget.cart,
        expectedPrices: {for (final id in widget.cart.keys) id: priceOf(id)},
      );
      if (!mounted) return;
      setState(() => saving = false);
      await showTransfer(asked);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          saving = false;
        });
      }
    }
  }

  // ▸ เปิดหน้ารายการโอนของบิลนี้ แล้วรับผลกลับ
  Future<void> showTransfer(Json asked) async {
    final result = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => QrPaymentPage(store: widget.store, payment: asked),
      ),
    );
    if (!mounted) return;
    unawaited(widget.store.refreshQuietly());
    final receipt = result?['receipt'];
    if (receipt is Map) {
      return Navigator.pop(context, Map<String, dynamic>.from(receipt));
    }
    // Money came but no bill could be written: it is now money received,
    // and this bill can be made from it without taking money again.
    if (result?['money'] == true) setState(() => hasPrepaid = true);
  }

  // ▸ คำสั่งที่ยังไม่ทราบผลคือบิลนี้เองหรือไม่
  /// The request that never got its answer is this very bill.
  bool get pendingIsThisBill {
    final p = widget.store.pending;
    return p != null &&
        p['path'] == '/api/sales' &&
        mapEquals((p['body'] as Map)['cart'] as Map?, widget.cart);
  }

  // ▸ ตรวจผลของบิลที่ส่งไปแล้วยังไม่ได้คำตอบ
  // ▸ ↳ ถ้าบิลถูกบันทึกแล้วจะแสดงใบเสร็จ ถ้าเซิร์ฟเวอร์ปฏิเสธ หน้านี้ยืนยันใหม่ได้
  /// Asks the server about the request whose answer never came, here, without
  /// going back to the main page. A sale that was saved comes back as its
  /// receipt; one that the server refused frees the page to confirm again.
  Future<void> checkPending() async {
    if (saving) return;
    final mine = pendingIsThisBill;
    final pending = widget.store.pending;
    final sale = pending?['path'] == '/api/sales';
    // The transfer of this very bill: its page (with the QR) opens.
    final transfer =
        pending?['path'] == '/api/transfers' &&
        mapEquals((pending!['body'] as Map)['cart'] as Map?, widget.cart);
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final result = await widget.store.retryPending();
      if (!mounted) return;
      if (mine) return Navigator.pop(context, result);
      setState(() => saving = false);
      if (transfer) {
        await showTransfer(result);
      } else if (sale) {
        // An earlier bill, not this one: show its receipt, then come back here.
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ReceiptPage(
              store: widget.store,
              receipt: result,
              justSold: true,
            ),
          ),
        );
      } else {
        toast(context, 'ตรวจแล้ว รายการก่อนหน้าบันทึกเรียบร้อย');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '$e';
        });
      }
    }
  }

  // ▸ ListenableBuilder วาดใหม่เมื่อข้อมูลของร้านเปลี่ยน (เช่น ราคาถูกแก้จากเครื่องอื่น)
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (_, _) {
      final received = parseMoney(cash.text) ?? 0;
      return PopScope(
        canPop: !saving,
        child: PageFrame(
          title: 'ชำระเงิน',
          pendingStrip: false,
          store: widget.store,
          bottom: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!saving &&
                  (!widget.store.online ||
                      widget.store.pending != null ||
                      gone.isNotEmpty))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    !widget.store.online
                        ? 'ยังไม่เชื่อมต่อ ตรวจอินเทอร์เน็ตก่อนยืนยันขาย'
                        : widget.store.pending != null
                        ? 'กด “ตรวจผลรายการนี้” ก่อนยืนยันขาย'
                        : 'มีสินค้าที่ไม่พร้อมขายแล้ว เอาออกจากบิลก่อน จึงยืนยันขายได้',
                    key: const Key('confirm-reason'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: amber,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              FilledButton(
                key: const Key('confirm-sale'),
                onPressed:
                    saving ||
                        qrMissing ||
                        !widget.store.online ||
                        widget.store.pending != null ||
                        gone.isNotEmpty
                    ? null
                    : submit,
                child: Text(
                  saving
                      ? 'กำลังบันทึก…'
                      : qrMissing
                      ? 'ยังรับโอนไม่ได้ ร้านยังไม่ได้ตั้ง QR'
                      : method == 'พร้อมเพย์' && payment == null
                      ? 'แสดง QR ร้านให้ลูกค้าโอน'
                      : 'ยืนยันขาย',
                ),
              ),
            ],
          ),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              // A product deleted on another phone while this bill is open:
              // named, the sale held, and the line taken off right here so
              // that the money typed below is not lost.
              if (gone.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Panel(
                    key: const Key('gone-panel'),
                    color: warningTint,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'สินค้านี้ไม่พร้อมขายแล้ว',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        for (final id in gone)
                          Text(
                            '${opened[id]!.$1} ${widget.cart[id]} ชิ้น',
                            style: const TextStyle(fontSize: 16),
                          ),
                        const SizedBox(height: 4),
                        const Text(
                          'สินค้านี้อาจถูกลบหรือรอผู้จัดการยืนยันราคา จึงยังขายไม่ได้ รายการอื่นยังอยู่ครบ',
                          style: TextStyle(fontSize: 15),
                        ),
                        const SizedBox(height: 10),
                        FilledButton(
                          key: const Key('drop-gone'),
                          onPressed: saving
                              ? null
                              : () {
                                  // Nothing left to sell: back to the products.
                                  if (widget.cart.length == gone.length) {
                                    return Navigator.pop(context);
                                  }
                                  setState(
                                    () => widget.cart.removeWhere(
                                      (id, _) =>
                                          find(id) == null ||
                                          !priceReady(find(id)!),
                                    ),
                                  );
                                },
                          child: const Text('เอาออกจากบิลนี้ แล้วทำต่อ'),
                        ),
                        TextButton(
                          key: const Key('back-to-cart'),
                          onPressed: saving
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('กลับไปแก้ตะกร้า'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (repriced.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Panel(
                    key: const Key('price-changed'),
                    color: warningTint,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final id in repriced)
                          Text(
                            'ราคา ${opened[id]!.$1} เปลี่ยนจาก ${baht(opened[id]!.$2)} เป็น ${baht(priceOf(id))}',
                            style: const TextStyle(fontSize: 16),
                          ),
                        const Text(
                          'ยอดด้านล่างเป็นราคาใหม่ แจ้งลูกค้าก่อนรับเงิน',
                          style: TextStyle(fontSize: 15, color: muted),
                        ),
                      ],
                    ),
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: brand,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'ยอดที่ต้องชำระ',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      baht(payable < 0 ? 0 : payable),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 44,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$count ชิ้น · หยิบจาก${mixed ? 'เชลฟ์และกล่อง' : place(at(widget.cart.keys.first))}',
                      style: const TextStyle(
                        color: Color(0xFFDEF0FF),
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'วิธีชำระเงิน',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'เงินสด',
                    icon: Icon(Icons.payments_outlined),
                    label: Text('เงินสด'),
                  ),
                  ButtonSegment(
                    value: 'พร้อมเพย์',
                    icon: Icon(Icons.qr_code_2),
                    label: Text('สแกน QR'),
                  ),
                ],
                selected: {method},
                onSelectionChanged: saving
                    ? null
                    : (v) => setState(() {
                        method = v.first;
                        payment = null;
                        confirmed = false;
                        error = null;
                      }),
              ),
              // Said before anyone picks QR, not after a press fails.
              if (widget.store.storeQrMissing)
                const Padding(
                  key: Key('qr-missing'),
                  padding: EdgeInsets.only(top: 10),
                  child: Text(
                    'ยังรับโอนไม่ได้: ผู้จัดการต้องตั้ง QR ของร้านก่อน '
                    '(งานร้าน → ติดตามรายการโอน → ตั้งค่า QR ของร้าน)',
                    style: TextStyle(fontSize: 15, color: amber),
                  ),
                ),
              const SizedBox(height: 20),
              if (hasPrepaid)
                OutlinedButton.icon(
                  key: const Key('choose-payment'),
                  onPressed: saving
                      ? null
                      : () async {
                          final chosen = await Navigator.push<Json>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => PaymentsPage(
                                store: widget.store,
                                select: true,
                              ),
                            ),
                          );
                          if (chosen != null && mounted) {
                            setState(() {
                              payment = chosen;
                              method = chosen['method'];
                              confirmed = false;
                              confirmedFor = null;
                            });
                          }
                        },
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('ใช้เงินที่รับและบันทึกไว้แล้ว'),
                ),
              if (payment != null)
                ListTile(
                  title: Text('ใช้เงินรับเดิม ${baht(payment!['available'])}'),
                  subtitle: const Text(
                    'ไม่รับเงินจากลูกค้าซ้ำ เงินส่วนที่เหลือจะคงอยู่ในรายการเงินรับ',
                  ),
                  trailing: IconButton(
                    tooltip: 'ยกเลิกใช้เงินรับเดิม',
                    onPressed: saving
                        ? null
                        : () => setState(() {
                            payment = null;
                            confirmed = false;
                            confirmedFor = null;
                          }),
                    icon: const Icon(Icons.close),
                  ),
                ),
              if (payment != null)
                const SizedBox.shrink()
              else if (method == 'เงินสด')
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const Key('cash-received'),
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                          color: brand,
                        ),
                        controller: cash,
                        enabled: !saving,
                        onChanged: (_) => setState(() {}),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: 'เงินที่รับ (บาท)',
                          prefixText: '฿ ',
                          hintText: '0.00',
                          // Said at the field, in numbers: what is wrong and by how much.
                          errorText: cash.text.trim().isEmpty
                              ? null
                              : parseMoney(cash.text) == null
                              ? 'ใส่เป็นตัวเลข เช่น 500 หรือ 1,000'
                              : received < payable
                              ? 'เงินที่รับยังขาด ${baht(payable - received)}'
                              : null,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ChipTheme(
                        data: ChipTheme.of(context).copyWith(
                          side: const BorderSide(color: actionBlue, width: 1.3),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 10,
                          ),
                          labelStyle: const TextStyle(
                            fontFamily: 'Sarabun',
                            color: brand,
                            fontWeight: FontWeight.w700,
                            fontSize: 18,
                          ),
                        ),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ActionChip(
                              backgroundColor: brandTint,
                              label: const Text('พอดี'),
                              onPressed: saving
                                  ? null
                                  : () => setState(
                                      () => cash.text = money(payable),
                                    ),
                            ),
                            for (final value in {
                              50000,
                              100000,
                              ((payable / 100000).ceil()) * 100000,
                            }.where((v) => v > payable))
                              ActionChip(
                                label: Text(baht(value)),
                                onPressed: saving
                                    ? null
                                    : () => setState(
                                        () => cash.text = money(value),
                                      ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      _CashFeedback(
                        amount: cash.text.trim().isEmpty
                            ? null
                            : parseMoney(cash.text),
                        payable: payable,
                        empty: cash.text.trim().isEmpty,
                      ),
                    ],
                  ),
                )
              else
                Panel(
                  key: const Key('qr-panel'),
                  child: Column(
                    children: const [
                      Icon(Icons.qr_code_2, size: 34, color: brand),
                      SizedBox(height: 12),
                      Text(
                        'รับโอนผ่าน QR ของร้าน',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      SizedBox(height: 8),
                      Text(
                        'กดปุ่มด้านล่างเพื่อแสดง QR ของร้าน ให้ลูกค้าโอนแล้วแนบสลิป '
                        'เมื่อตรวจสลิปครบและกดยืนยันรับเงิน ระบบจะออกบิลและตัดสต็อกให้เอง',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted),
                      ),
                    ],
                  ),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(error!, style: formErrorStyle),
                ),
              if (widget.store.pending != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Panel(
                    key: const Key('pending-panel'),
                    color: warningTint,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          pendingIsThisBill
                              ? 'ยังไม่รู้ว่าบิลนี้บันทึกแล้วหรือยัง'
                              : 'มีรายการก่อนหน้าที่ยังไม่รู้ผล',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          pendingIsThisBill
                              ? 'อย่าเพิ่งขายซ้ำ กดปุ่มนี้ให้ระบบตรวจ ถ้าบันทึกแล้วจะได้ใบเสร็จทันที'
                              : 'ต้องตรวจรายการนั้นก่อน จึงจะยืนยันบิลนี้ได้',
                          style: const TextStyle(fontSize: 16),
                        ),
                        const SizedBox(height: 10),
                        FilledButton(
                          key: const Key('check-pending'),
                          onPressed: saving || !widget.store.online
                              ? null
                              : checkPending,
                          child: Text(
                            saving ? 'กำลังตรวจ…' : 'ตรวจผลรายการนี้',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SectionLabel('รายการในบิล'),
              Panel(
                child: Column(
                  children: [
                    for (final e in widget.cart.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    find(e.key)?['name'] ?? opened[e.key]!.$1,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    dotted([
                                      find(e.key) == null
                                          ? 'ไม่พร้อมขายแล้ว'
                                          : variantLabel(find(e.key)!),
                                      '${e.value} ชิ้น',
                                      if (mixed) 'จาก${place(at(e.key))}',
                                    ]),
                                    style: const TextStyle(
                                      color: muted,
                                      fontSize: 15,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              baht(priceOf(e.key) * e.value),
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontFeatures: AppLayout.numbers,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _CashFeedback extends StatelessWidget {
  const _CashFeedback({
    required this.amount,
    required this.payable,
    required this.empty,
  });
  final int? amount;
  final int payable;
  final bool empty;

  @override
  Widget build(BuildContext context) {
    final difference = (amount ?? 0) - payable;
    final label = empty
        ? 'ยังไม่ได้กรอกเงินที่รับ'
        : amount == null
        ? 'จำนวนเงินไม่ถูกต้อง'
        : difference < 0
        ? 'ยังขาด'
        : difference == 0
        ? 'รับพอดี ไม่มีเงินทอน'
        : 'เงินทอน';
    final ready = amount != null && difference >= 0;
    final color = empty
        ? muted
        : ready
        ? green
        : amber;
    return Container(
      key: const Key('change-line'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: empty
            ? canvas
            : ready
            ? successTint
            : warningTint,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            amount == null ? '–' : baht(difference.abs()),
            style: TextStyle(
              color: color,
              fontSize: 30,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _SaleSummary extends StatelessWidget {
  const _SaleSummary(this.bill, {required this.justSold});
  final bool justSold;
  final Json bill;

  @override
  Widget build(BuildContext context) {
    final total = bill['total'] as int;
    final pieces = (bill['lines'] as List).fold<int>(
      0,
      (sum, line) => sum + (line['qty'] as int),
    );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ยอดขาย · $pieces ชิ้น', style: const TextStyle(fontSize: 17)),
          Text(
            baht(total),
            key: const Key('receipt-total'),
            style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
          ),
          if (bill['method'] == 'เงินสด')
            Text(
              justSold
                  ? 'รับเงินสด ${baht(bill['received'] ?? total)}'
                  : 'รับเงินสด ${baht(bill['received'] ?? total)} · ทอน ${baht(bill['change'] ?? 0)}',
            )
          else
            Text('ชำระด้วย${methodLabel(bill['method'])}'),
          const Divider(height: 24),
          Text(
            '${bill['id']}',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Text(dateLabel(bill['date'])),
          if (bill['actor'] != null) Text('พนักงานขาย ${bill['actor']}'),
          for (final e in bill['exchanges'] as List? ?? const [])
            Text('เปลี่ยนสินค้า ${e['number']} · ${dateLabel(e['date'])}'),
        ],
      ),
    );
  }
}

Future<bool> Function(Uint8List bytes, String name) saveReceiptFile = (
  bytes,
  name,
) => saveFile(bytes, name, 'application/pdf');

class ReceiptPdfButton extends StatefulWidget {
  const ReceiptPdfButton({super.key, required this.store, required this.bill});
  final PosStore store;
  final Json bill;

  @override
  State<ReceiptPdfButton> createState() => _ReceiptPdfButtonState();
}

class _ReceiptPdfButtonState extends State<ReceiptPdfButton> {
  bool saving = false;

  Future<void> download() async {
    if (saving) return;
    setState(() => saving = true);
    final name = "${widget.bill['id']}.pdf";
    try {
      final bytes = await widget.store.receiptPdf(widget.bill['uuid']);
      if (!mounted) return;
      final saved = await saveReceiptFile(
        bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
        name,
      );
      if (mounted) {
        toast(
          context,
          saved
              ? 'เปิดไฟล์ $name ในรายการดาวน์โหลด แล้วเลือกพิมพ์ A4'
              : 'ยังไม่ได้บันทึกไฟล์ใบเสร็จ',
        );
      }
    } on PosError catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'บันทึกไฟล์ใบเสร็จไม่สำเร็จ กรุณาลองใหม่');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: saving ? null : download,
    icon: const Icon(Icons.picture_as_pdf_outlined),
    style: FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      minimumSize: const Size(48, 56),
    ),
    label: Text(
      saving ? 'กำลังสร้างไฟล์…' : 'สร้างไฟล์ใบเสร็จ PDF',
      textAlign: TextAlign.center,
    ),
  );
}

// Compare calendar days in Bangkok, independent of the device time zone.
String? exchangeTimeLeft(Json r, DateTime now) {
  if (r['status'] == 'cancelled' || r['exchange_until'] == null) return null;
  final end = DateTime.tryParse("${r['exchange_until']}T00:00:00Z");
  if (end == null) return null;
  final local = now.toUtc().add(const Duration(hours: 7));
  final days = end
      .difference(DateTime.utc(local.year, local.month, local.day))
      .inDays;
  if (days < 0) return 'พ้นกำหนดเปลี่ยนสินค้าแล้ว';
  if (days == 0) return 'วันนี้เป็นวันสุดท้ายที่เปลี่ยนสินค้าได้';
  return 'เหลือเวลาเปลี่ยนสินค้าอีก $days วัน';
}

// ▸ ━━ ส่วน: หน้าใบเสร็จ ━━
// ▸ หน้าใบเสร็จ เป็น StatefulWidget เพราะข้อมูลบิลเปลี่ยนได้ (เช่น หลังยกเลิกบิล)
class ReceiptPage extends StatefulWidget {
  const ReceiptPage({
    super.key,
    required this.store,
    required this.receipt,
    this.justSold = false,
  });
  final PosStore store;
  // ▸ receipt = บิลที่แสดง
  final Json receipt;

  // ▸ justSold = เพิ่งขายเสร็จหรือไม่ (แสดงเงินทอนตัวใหญ่และปุ่มกลับไปขายต่อ)
  /// Opened straight after the sale (not from the list of bills): the page
  /// says the sale is done, shows the change large, and leads back to selling.
  final bool justSold;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ReceiptPage> createState() => _ReceiptPageState();
}

// ▸ State ของหน้าใบเสร็จ
class _ReceiptPageState extends State<ReceiptPage> {
  // ▸ r = ข้อมูลบิลล่าสุด
  late Json r = widget.receipt;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final cancelled = r['status'] == 'cancelled';
    // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
    return PageFrame(
      title: 'ใบเสร็จ',
      store: widget.store,
      bottom: Builder(
        builder: (context) {
          final back = OutlinedButton(
            key: const Key('receipt-close'),
            onPressed: () => Navigator.pop(context),
            child: Text(
              widget.justSold ? 'กลับไปขายสินค้า' : 'กลับรายการบิล',
              textAlign: TextAlign.center,
            ),
          );
          if (r['uuid'] == null) return back;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ReceiptPdfButton(
                key: const Key('receipt-pdf'),
                store: widget.store,
                bill: r,
              ),
              const SizedBox(height: 8),
              back,
            ],
          );
        },
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (widget.justSold && !cancelled)
            Panel(
              key: const Key('sold-banner'),
              color: successTint,
              child: Column(
                children: [
                  const Text(
                    'ขายสำเร็จ',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: green,
                    ),
                  ),
                  Text(
                    r['method'] != 'เงินสด'
                        ? 'รับ${methodLabel(r['method'])} ${baht(r['total'])} ครบแล้ว'
                        : (r['change'] as int? ?? 0) > 0
                        ? 'ทอนเงิน ${baht(r['change'])}'
                        : 'รับเงินพอดี ไม่ต้องทอน',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          if (cancelled)
            Text(
              'ยกเลิกบิลแล้ว · ${r['cancellation']?['reason'] ?? ''}',
              style: TextStyle(color: dangerInk),
            )
          else if (!widget.justSold) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.check_circle, color: green, size: 18),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'บันทึกการขายแล้ว · ตัดสต็อกแล้ว',
                    style: const TextStyle(
                      color: green,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          _SaleSummary(r, justSold: widget.justSold && !cancelled),
          const SizedBox(height: 16),
          if (exchangeTimeLeft(r, DateTime.now()) case final String message)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          // For the shop, not the customer. Money
          // came in, so each line says what left which place and what is
          // left there (recorded with the sale, not today's figure).
          const SizedBox(height: 12),
          Panel(
            key: const Key('stock-check'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      cancelled ? Icons.undo : Icons.verified_outlined,
                      color: cancelled ? amber : green,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        cancelled
                            ? 'ของที่ตัดจากสต็อกตอนขาย (บิลนี้ยกเลิกแล้ว)'
                            : 'ตรวจของออกจากสต็อก',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                for (final l in r['lines'] as List)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${productLabel(l)}\n'
                          'ออกจาก${place('${l['location'] ?? r['location']}')} ${l['qty']} ชิ้น'
                          '${l['left'] == null ? '' : ' · เหลือ ${l['left']} ชิ้น'}',
                          style: const TextStyle(fontSize: 16, height: 1.4),
                        ),
                        if (l['price'] != null)
                          Text(
                            "${baht(l['price'])} × ${l['qty']} = ${baht(l['net'] ?? l['price'] * l['qty'])}",
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (!cancelled && r['uuid'] != null) ...[
            TextButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      ExchangePage(store: widget.store, document: r['id']),
                ),
              ),
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: const Text('เปลี่ยนสินค้าจากบิลนี้'),
            ),
            if (widget.store.manager)
              TextButton(
                key: const Key('cancel-sale'),
                onPressed: () async {
                  final result = await Navigator.push<Json>(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          CancelSalePage(store: widget.store, receipt: r),
                    ),
                  );
                  if (result != null && mounted) setState(() => r = result);
                },
                child: const Text('ยกเลิกทั้งบิลนี้'),
              ),
          ],
        ],
      ),
    );
  }
}
