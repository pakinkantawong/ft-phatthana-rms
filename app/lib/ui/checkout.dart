// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   รับชำระเงิน (เงินสด หรือโอนผ่าน QR ของร้านแล้วตรวจสลิป) และแสดงใบเสร็จ
// │ ■ ใครใช้
// │   พนักงานและผู้จัดการ เปิดจากหน้าขายเมื่อกด "ชำระเงิน"
// │ ■ ขั้นตอนหลัก
// │   เงินสด: กรอกเงินที่รับ → submit → store.checkout → ใบเสร็จ (ReceiptPage)
// │   QR: startQr → หน้ารายการโอน → แนบสลิป → คนตรวจยืนยัน → ระบบออกบิลและตัดสต็อกเอง
// │   ก่อนส่งจะเทียบราคากับตอนเปิดหน้า ถ้าราคาเปลี่ยนหรือสินค้าถูกลบ ต้องยืนยันใหม่
// └────────────────────────────────────────────────────────────

// Taking payment (cash, or a transfer to the shop's QR checked by a person) and the receipt.
import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../store.dart';
import 'theme.dart';
import 'operations.dart';
import 'payments.dart';
import 'qr_pay.dart';

import 'package:qr_flutter/qr_flutter.dart';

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
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          saving = false;
        });
      }
    }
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
    final mine = pendingIsThisBill;
    final sale = widget.store.pending?['path'] == '/api/sales';
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final result = await widget.store.retryPending();
      if (!mounted) return;
      if (mine) return Navigator.pop(context, result);
      setState(() => saving = false);
      if (sale) {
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
                        ? 'ยังไม่เชื่อมต่อ จึงยืนยันขายไม่ได้ ตรวจอินเทอร์เน็ตก่อน'
                        : widget.store.pending != null
                        ? 'ต้องกด “ตรวจผลรายการนี้” ด้านบนก่อน จึงยืนยันขายได้'
                        : 'มีสินค้าที่ไม่พร้อมขายแล้ว เอาออกจากบิลก่อน จึงยืนยันขายได้',
                    key: const Key('confirm-reason'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: amber, fontSize: 15),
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
                          'สินค้าอาจถูกลบหรือกำลังรอผู้จัดการยืนยันราคา จึงยังยืนยันขายไม่ได้ รายการอื่นในบิลยังอยู่ครบ',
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
                          'ยอดที่ต้องชำระด้านล่างคิดตามราคาใหม่แล้ว บอกลูกค้าก่อนรับเงิน',
                          style: TextStyle(fontSize: 15, color: muted),
                        ),
                      ],
                    ),
                  ),
                ),
              const Text(
                'ยอดที่ต้องชำระ',
                style: TextStyle(color: muted, fontSize: 16),
              ),
              Text(
                baht(payable < 0 ? 0 : payable),
                style: const TextStyle(
                  fontSize: 44,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              Text(
                '$count ชิ้น · หยิบจาก${mixed ? 'เชลฟ์และกล่อง' : place(at(widget.cart.keys.first))}',
                style: const TextStyle(color: muted, fontSize: 15),
              ),
              const Divider(height: 36),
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
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          ActionChip(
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
                      const Divider(),
                      // Not typed yet, not enough, exact and change due are four
                      // different things; a plain "change 0" looked like "ready".
                      Row(
                        key: const Key('change-line'),
                        children: [
                          Expanded(
                            child: Text(
                              cash.text.trim().isEmpty
                                  ? 'ยังไม่ได้กรอกเงินที่รับ'
                                  : parseMoney(cash.text) == null
                                  ? 'จำนวนเงินไม่ถูกต้อง'
                                  : received < payable
                                  ? 'ยังขาด'
                                  : received == payable
                                  ? 'รับพอดี ไม่มีเงินทอน'
                                  : 'เงินทอน',
                              style: const TextStyle(
                                color: muted,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          Text(
                            cash.text.trim().isEmpty ||
                                    parseMoney(cash.text) == null
                                ? '–'
                                : received < payable
                                ? baht(payable - received)
                                : baht(received - payable),
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              color:
                                  cash.text.trim().isEmpty ||
                                      parseMoney(cash.text) == null
                                  ? muted
                                  : received < payable
                                  ? amber
                                  : green,
                            ),
                          ),
                        ],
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
                  child: Text(
                    error!,
                    style: const TextStyle(color: Colors.red),
                  ),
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
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(baht(priceOf(e.key) * e.value)),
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

// ▸ ━━ ส่วน: ใบเสร็จสำหรับลูกค้า (QR) ━━
// ▸ ที่อยู่หน้าใบเสร็จของบิลที่ลูกค้าเปิดในมือถือตัวเองได้โดยไม่ต้องเข้าสู่ระบบ
/// Where the customer's copy of a bill opens, on the customer's own phone.
String receiptLink(Json r) => '${PosStore.endpoint}/r/${r['receipt_token']}';

// ▸ หน้าที่หันจอให้ลูกค้าดูใบเสร็จและสแกน QR เก็บไว้ เป็น StatelessWidget เพราะแสดงอย่างเดียว
/// The screen turned to the customer: the bill as on paper, and a QR code of
/// its link to scan and keep the bill on their own phone. It looks like the
/// page the link opens.
class CustomerReceiptPage extends StatelessWidget {
  const CustomerReceiptPage({super.key, required this.receipt});
  final Json receipt;

  // ▸ ช่องข้อมูลบิลหนึ่งช่อง (หัวข้อเล็ก ค่าตัวหนา)
  Widget _fact(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 14, color: muted)),
      Text(
        value,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ],
  );

  // ▸ แถวตัวเลขในส่วนสรุป
  Widget _sumRow(String label, String value) => Row(
    children: [
      Expanded(
        child: Text(label, style: const TextStyle(fontSize: 16, color: muted)),
      ),
      Text(value, style: const TextStyle(fontSize: 16, color: muted)),
    ],
  );

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final r = receipt;
    final lines = (r['lines'] as List? ?? const []).cast<Map>();
    final pieces = lines.fold<int>(0, (a, l) => a + (l['qty'] as int));
    final cancelled = r['status'] == 'cancelled';
    final date = dateLabel(r['date']);
    return Scaffold(
      backgroundColor: canvas,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x1F0A2947),
                          blurRadius: 10,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // The shop, on its own colour.
                        Container(
                          color: brand,
                          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                          child: const Row(
                            children: [
                              BrandLogo(width: 52),
                              SizedBox(width: 14),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    shopName,
                                    style: TextStyle(
                                      color: cream,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    'เชียงใหม่',
                                    style: TextStyle(
                                      color: cream,
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const Expanded(
                                    child: Text(
                                      'ใบเสร็จรับเงิน',
                                      style: TextStyle(
                                        fontSize: 21,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: cancelled
                                          ? const Color(0xFFFBE4E4)
                                          : const Color(0xFFE3EFE8),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      cancelled ? 'ยกเลิกแล้ว' : 'ชำระแล้ว',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: cancelled
                                            ? const Color(0xFF9B1C1C)
                                            : green,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: canvas,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: _fact('เลขที่บิล', '${r['id']}'),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(child: _fact('วันที่', date)),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                              for (final (i, l) in lines.indexed)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    border: i == lines.length - 1
                                        ? null
                                        : const Border(
                                            bottom: BorderSide(color: sage),
                                          ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              modelName(l),
                                              style: const TextStyle(
                                                fontSize: 17,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            Text(
                                              dotted([
                                                variantLabel(l),
                                                '${l['qty']} × ${baht(l['price'])}',
                                              ]),
                                              style: const TextStyle(
                                                fontSize: 14,
                                                color: muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        baht(
                                          (l['price'] as int) *
                                              (l['qty'] as int),
                                        ),
                                        style: const TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                        // What was paid, set apart like the foot of a bill.
                        Container(
                          color: brandTint,
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                          child: Column(
                            children: [
                              _sumRow('จำนวน', '$pieces ชิ้น'),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  const Expanded(
                                    child: Text(
                                      'รวมทั้งสิ้น',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    baht(r['total']),
                                    key: const Key('customer-total'),
                                    style: const TextStyle(
                                      fontSize: 30,
                                      fontWeight: FontWeight.w700,
                                      color: brand,
                                    ),
                                  ),
                                ],
                              ),
                              _sumRow('ชำระโดย', methodLabel(r['method'])),
                              _sumRow('รับเงิน', baht(r['received'])),
                              if ((r['change'] as int? ?? 0) > 0)
                                _sumRow('เงินทอน', baht(r['change'])),
                            ],
                          ),
                        ),
                        // The QR code: the same bill, kept on the customer's phone.
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                          child: Column(
                            children: [
                              const Text(
                                'สแกนเพื่อเก็บใบเสร็จไว้ในมือถือ',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 10),
                              QrImageView(
                                key: const Key('customer-qr'),
                                data: receiptLink(r),
                                size: 220,
                                backgroundColor: Colors.white,
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'ใช้กล้องมือถือสแกน ไม่ต้องลงแอป\nไม่ใช่ใบกำกับภาษี · เก็บไว้ใช้ตอนขอเปลี่ยนไซซ์หรือสี',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: muted,
                                  height: 1.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    key: const Key('customer-done'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                    ),
                    onPressed: () => Navigator.pop(context),
                    child: const Text('เสร็จ'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ▸ ━━ ส่วน: หน้าใบเสร็จ ━━
// ▸ หน้าใบเสร็จ เป็น StatefulWidget เพราะข้อมูลบิลเปลี่ยนได้ (เช่น หลังยกเลิกบิล) และมีสถานะบันทึกรูป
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
    // Bills saved before line locations existed carry only the bill's place.
    final places = {
      for (final l in r['lines'] as List) '${l['location'] ?? r['location']}',
    };
    // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
    return PageFrame(
      title: 'ใบเสร็จ',
      store: widget.store,
      bottom: FilledButton(
        key: const Key('receipt-close'),
        onPressed: () => Navigator.pop(context),
        child: Text(widget.justSold ? 'กลับไปขายสินค้า' : 'กลับรายการบิล'),
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (widget.justSold && !cancelled)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Panel(
                key: const Key('sold-banner'),
                color: const Color(0xFFEAF3EE),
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
            ),
          if (cancelled)
            Text(
              'ยกเลิกบิลแล้ว · ${r['cancellation']?['reason'] ?? ''}',
              style: TextStyle(color: Colors.red.shade700),
            )
          else ...[
            const Center(child: SuccessStamp()),
            const SizedBox(height: 6),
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
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: BrandLogo(width: 64)),
                const SizedBox(height: 8),
                const Text(
                  shopName,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const Text(
                  'เชียงใหม่ · ใบเสร็จรับเงิน',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: muted),
                ),
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  children: [
                    Text(
                      r['id'],
                      style: const TextStyle(fontSize: 14, color: muted),
                    ),
                    Text(
                      dateLabel(r['date']),
                      style: const TextStyle(fontSize: 14, color: muted),
                    ),
                  ],
                ),
                const Divider(),
                for (final l in r['lines'] as List)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                modelName(l),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                dotted([
                                  variantLabel(l),
                                  '${l['qty']} ชิ้น × ${baht(l['price'])}',
                                  if (places.length > 1)
                                    'จาก${place('${l['location'] ?? r['location']}')}',
                                ]),
                                style: const TextStyle(
                                  color: muted,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          baht(l['price'] * l['qty']),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                const Divider(),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'รวมทั้งสิ้น',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Text(
                      baht(r['total']),
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('ชำระโดย ${methodLabel(r['method'])} · รับ ${baht(r['received'])}'),
                Text('เงินทอน ${baht(r['change'])}'),
                const SizedBox(height: 24),
                Text(
                  'พนักงาน: ${r['actor']}\nหยิบจาก${places.length > 1 ? 'เชลฟ์และกล่อง' : place(places.first)}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted, fontSize: 14),
                ),
                const SizedBox(height: 10),
                const Text(
                  'ไม่ใช่ใบกำกับภาษี\nเก็บบิลนี้ไว้ใช้ตอนขอเปลี่ยนไซซ์หรือสี',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 14),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // The shop prints nothing: the customer scans the bill's QR code
          // and keeps the bill on their own phone (owner, 2026-10-22).
          if (r['receipt_token'] != null) ...[
            FilledButton.icon(
              key: const Key('receipt-show-customer'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
              ),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => CustomerReceiptPage(receipt: r),
                ),
              ),
              icon: const Icon(Icons.qr_code_2),
              label: const Text('แสดงใบเสร็จให้ลูกค้า'),
            ),
            const SizedBox(height: 10),
          ],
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
                    child: Text(
                      '${productLabel(l)}\n'
                      'ออกจาก${place('${l['location'] ?? r['location']}')} ${l['qty']} ชิ้น'
                      '${l['left'] == null ? '' : ' · เหลือ ${l['left']} ชิ้น'}',
                      style: const TextStyle(fontSize: 16, height: 1.4),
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
