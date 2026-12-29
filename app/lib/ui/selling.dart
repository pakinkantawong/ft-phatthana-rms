// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   หน้าขาย: หาสินค้าด้วยการค้นหรือสแกน เลือกไซซ์ ใส่ตะกร้า แล้วไปชำระเงิน
// │ ■ ใครใช้
// │   พนักงานและผู้จัดการ (แท็บแรกของแอป)
// │ ■ ขั้นตอนหลัก
// │   ค้น/สแกน → เลือกไซซ์ (chooseVariant) → ตะกร้า (cart) → pay → หน้าชำระเงิน → ล้างตะกร้าเมื่อขายสำเร็จ
// │   ขายจากเชลฟ์เท่านั้น: จำนวนที่ใส่ได้ไม่เกินของบนเชลฟ์ที่ไม่ได้กันไว้
// │   ตะกร้าถูกเก็บในเครื่องแยกตามผู้ใช้ ปิดแอปแล้วกลับมาขายต่อได้
// └────────────────────────────────────────────────────────────

// The selling page: finding a product by search or scan, choosing a size, and the cart.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../product_search.dart';
import '../store.dart';
import 'theme.dart';
import 'products.dart';
import 'scanner.dart';
import 'checkout.dart';
import 'inventory.dart' show openStock;
import 'operations.dart' show confirmAction, thaiDay;

// ▸ หน้าขาย (เนื้อหาของแท็บขาย) เป็น StatefulWidget เพราะเก็บตะกร้า คำค้น และหมวดที่เลือก
class SellingView extends StatefulWidget {
  const SellingView({super.key, required this.store, this.scrollController});
  final ScrollController? scrollController;
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<SellingView> createState() => SellingViewState();
}

// ▸ State ของหน้าขาย (ชื่อไม่ขึ้นต้นด้วย _ เพราะหน้าหลักต้องเรียกใช้ผ่าน GlobalKey)
class SellingViewState extends State<SellingView> {
  // ▸ cart = ตะกร้า (รหัสสินค้า → จำนวน)
  final cart = <String, int>{};

  // ▸ search = ตัวควบคุมช่องค้นหา
  final search = TextEditingController();
  // ▸ query = คำค้นหา
  String query = '';

  // ▸ location = ขายจากเชลฟ์เท่านั้น (ค่าคงที่)
  /// The shop sells from the shelf only. What is in the box is shown beside
  /// it, and is moved to the shelf before it can be sold.
  static const location = 'shelf';

  // ▸ category = หมวดที่กรองอยู่ (null = ทุกหมวด)
  /// Only products of this category are listed; null lists them all.
  String? category;
  bool readyOnly = false;

  /// What the last scan did, and whether it added a piece: said on the page
  /// under the scan button, where it stays until the next scan. A passing
  /// message would lie over the bill's buttons and be gone before it is read.
  (String, bool)? scanned;

  // ▸ seen = ชื่อและราคาของสินค้าในตะกร้าตอนที่ใส่ ใช้บอกเมื่อมีการเปลี่ยนจากเครื่องอื่น
  /// What each line looked like when the seller last saw it: its label and
  /// price. A change made on another phone is said here, not applied in silence.
  final seen = <String, (String, int)>{};

  // ▸ notices = ข้อความแจ้งเกี่ยวกับตะกร้า (ราคาเปลี่ยน สินค้าถูกลบ ฯลฯ)
  /// Things the seller should know about the cart: it was brought back after
  /// the app was closed, a price changed, a product was removed.
  final notices = <String>[];

  // ▸ _kept = ร่างตะกร้าที่บันทึกลงเครื่องล่าสุด
  /// The cart as it was last written to the phone, and whether the one left
  /// from before has been looked for yet (nothing is written until it has).
  String? _kept;
  // ▸ สถานะการค้นหาร่างตะกร้าที่ค้างไว้ในเครื่อง
  bool _lookedForDraft = false, _lookingForDraft = false;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ ━━ ส่วน: ตะกร้า — ยอดรวม และสิทธิ์แก้ ━━
  // ▸ ยอดรวมของตะกร้า
  int get total => cart.entries.fold(
    0,
    (v, e) => v + (s.product(e.key)['price'] as int) * e.value,
  );
  // ▸ จำนวนชิ้นในตะกร้า
  int get count => cart.values.fold(0, (a, b) => a + b);
  // ▸ แก้ตะกร้าได้หรือไม่ (ออนไลน์ ไม่ได้กำลังทำงาน และไม่มีรายการค้าง)
  bool get canEdit => s.online && !s.busy && s.pending == null;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    s.addListener(_bringBackCart);
    _bringBackCart();
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    s.removeListener(_bringBackCart);
    search.dispose();
    super.dispose();
  }

  // ▸ ━━ ส่วน: ตะกร้า — นำกลับมา ล้าง และเทียบกับข้อมูลล่าสุด ━━
  // ▸ นำตะกร้าที่ค้างไว้ในเครื่องกลับมา ตัดจำนวนตามของบนเชลฟ์ตอนนี้
  // ▸ ↳ เรียกเมื่อ: รู้รายการสินค้าแล้วหลังเปิดแอป | ราคาใช้ของวันนี้เสมอ
  /// Once the products are known, puts back the cart that was being built when
  /// the app was closed. Lines whose product is gone are left out and a line
  /// is cut to what the shelf holds now; prices are always today's.
  Future<void> _bringBackCart() async {
    if (_lookedForDraft ||
        _lookingForDraft ||
        s.user == null ||
        s.products.isEmpty) {
      return;
    }
    _lookingForDraft = true;
    final draft = await s.savedCart();
    final names = await s.savedCartNames();
    // Only now may the page write the cart to the phone: an empty cart
    // written while the old one was still being read would have erased it.
    _lookedForDraft = true;
    if (!mounted || draft.isEmpty || cart.isNotEmpty) return;
    var back = 0;
    // Every line that is not back as it was is named with its numbers: the
    // seller must not have to remember the old cart to find what changed.
    final changed = <String>[];
    setState(() {
      for (final e in draft.entries) {
        final p = s.products.where((p) => p['id'] == e.key).firstOrNull;
        if (p == null || !priceReady(p)) {
          changed.add(
            '${names[e.key] ?? e.key}: ไม่ได้นำกลับมา ${p == null ? 'เพราะสินค้านี้ถูกลบแล้ว' : 'เพราะรอผู้จัดการยืนยันราคา'} (เดิม ${e.value} ชิ้น)',
          );
          continue;
        }
        final label = productLabel(p);
        final have = p[location] as int;
        if (have <= 0) {
          changed.add(
            '$label: ไม่ได้นำกลับมา เพราะเชลฟ์หมด (เดิม ${e.value} ชิ้น'
            '${(p['box'] as int) > 0 ? ' · ในกล่องมี ${p['box']} ชิ้น ย้ายมาเชลฟ์ก่อนขาย' : ''})',
          );
          continue;
        }
        cart[e.key] = e.value > have ? have : e.value;
        back++;
        if (e.value > have) {
          changed.add(
            '$label: เดิม ${e.value} → เหลือ $have ชิ้น (บนเชลฟ์มีเท่านี้)',
          );
        }
      }
      notices.add(
        back == 0
            ? 'ตะกร้าที่ทำค้างไว้นำกลับมาไม่ได้:'
            : changed.isEmpty
            ? 'นำตะกร้าที่ทำค้างไว้กลับมาให้ครบ $back รายการ จำนวนเท่าเดิม'
            : 'นำตะกร้าที่ทำค้างไว้กลับมาให้ $back รายการ รายการที่ไม่เหมือนเดิม:',
      );
      notices.addAll(changed);
    });
  }

  // ▸ ล้างตะกร้าและคำค้นหลังขายเสร็จ ลูกค้าคนถัดไปจะเริ่มจากรายการเต็มทันที
  /// After a sale: the cart and the search both start empty for the next one.
  void clear() {
    if (!mounted) return;
    setState(() {
      cart.clear();
      scanned = null;
      search.clear();
      query = '';
    });
  }

  // ▸ เทียบตะกร้ากับข้อมูลล่าสุดของร้าน แล้วแจ้งสิ่งที่เปลี่ยน (ราคา สินค้าถูกลบ)
  // ▸ ↳ เรียกเมื่อ: store แจ้งว่าข้อมูลเปลี่ยน | เรียกซ้ำได้ ไม่แจ้งเรื่องเดิมสองครั้ง
  /// Brings the cart in line with the shop's data as it is now. A product
  /// removed by the manager cannot stay in the bill, and a price changed on
  /// another phone changes the total: both are said to the seller. Called by
  /// the page and by the cart sheet whenever the data changes, and safe to
  /// call twice (what was seen is remembered).
  void _reconcile() {
    for (final id in cart.keys.toList()) {
      final p = s.products.where((p) => p['id'] == id).firstOrNull;
      final was = seen[id];
      if (p == null || !priceReady(p)) {
        notices.add(
          '${was?.$1 ?? id} ถูกนำออกจากตะกร้า ${p == null ? 'เพราะสินค้านี้ถูกลบแล้ว' : 'เพราะรอผู้จัดการยืนยันราคา'}',
        );
        cart.remove(id);
      } else {
        if (was != null && was.$2 != p['price']) {
          notices.add(
            'ราคา ${was.$1} เปลี่ยนจาก ${baht(was.$2)} เป็น ${baht(p['price'] as int)}',
          );
        }
        seen[id] = (productLabel(p), p['price'] as int);
      }
    }
    seen.removeWhere((id, _) => !cart.containsKey(id));
  }

  // ▸ ━━ ส่วน: ตะกร้า — เพิ่มและลดจำนวน ━━
  // ▸ ใส่สินค้านี้ลงบิลได้อีกกี่ชิ้นจากเชลฟ์
  /// How many more of this SKU can go into the bill from the shelf.
  int left(Json p) => shelfFree(p) - (cart[p['id']] ?? 0);
  // ▸ เพิ่มสินค้านี้ได้อีกหรือไม่
  bool canAdd(Json p) => canEdit && priceReady(p) && left(p) > 0;

  // ▸ เพิ่มหนึ่งชิ้น (false = เพิ่มไม่ได้)
  // ▸ ↳ รับ: สินค้า | คืน: false เมื่อของบนเชลฟ์หมด สินค้าถูกพัก หรือมีรายการค้าง
  /// Adds one piece; false when stock or a pending request prevents it.
  bool increment(Json p) {
    if (!canAdd(p)) return false;
    setState(() => cart[p['id']] = (cart[p['id']] ?? 0) + 1);
    return true;
  }

  // ▸ เอาออกหนึ่งชิ้น (หมดแล้วลบบรรทัด)
  /// Takes one piece back out; the line goes when none is left.
  void decrement(Json p) {
    final id = p['id'] as String;
    final now = cart[id] ?? 0;
    if (now == 0 || !canEdit) return;
    setState(() {
      if (now == 1) {
        cart.remove(id);
      } else {
        cart[id] = now - 1;
      }
    });
  }

  // ▸ ━━ ส่วน: เลือกไซซ์ ━━
  // ▸ เปิดแผ่นเลือกไซซ์ของสินค้าที่มีหลายไซซ์
  // ▸ ↳ รับ: รหัสสินค้าของทุกไซซ์ในรุ่น | จำนวนในบิลเห็นตลอด และแตะครั้งเดียวเพื่อเอาออก
  /// One model, many colours and sizes: each has its own − number +, so the
  /// count in the bill is always in sight and one tap takes a piece back.
  Future<void> chooseVariant(List<String> ids) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    // ▸ ListenableBuilder วาดใหม่เมื่อข้อมูลของร้านเปลี่ยน
    builder: (context) => ListenableBuilder(
      listenable: s,
      builder: (_, _) => StatefulBuilder(
        builder: (context, update) {
          final variants = [
            for (final p in s.products)
              if (ids.contains(p['id']) && priceReady(p)) p,
          ]..sort(compareVariants);
          if (variants.isEmpty) return const SizedBox.shrink();
          final colors = variants.map(colorOf).toSet();
          // Without sizes, the colours themselves are the choices.
          final sized = variants.any((p) => sizeOf(p).isNotEmpty);
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .8,
              ),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              modelName(variants.first),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const Text(
                              'กด + เพื่อเพิ่มทีละชิ้น กด − เพื่อเอาออก',
                              style: TextStyle(fontSize: 15, color: muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (!sized)
                    for (final p in variants) _sizeRow(p, () => update(() {}))
                  else
                    for (final color in colors) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 8),
                        child: Text(
                          color.isNotEmpty
                              ? 'สี$color'
                              : colors.length == 1
                              ? 'ไซซ์'
                              : 'ไม่ระบุสี',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      for (final p in variants.where(
                        (p) => colorOf(p) == color,
                      ))
                        _sizeRow(p, () => update(() {})),
                    ],
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('variant-done'),
                    onPressed: () => Navigator.pop(context),
                    child: Text(
                      count == 0 ? 'ปิด' : 'เสร็จ · ตะกร้า $count ชิ้น',
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );

  // ▸ สร้างแถวของหนึ่งไซซ์ในแผ่นเลือกไซซ์ (ปุ่ม − +)
  /// One size (or colour) of a model: what is left where it will be picked
  /// from, and how many are in the bill. Touching the row itself does
  /// nothing; the number moves only with − and +.
  Widget _sizeRow(Json p, VoidCallback refresh) {
    final id = p['id'] as String;
    final inCart = cart[id] ?? 0;
    final none = left(p) <= 0;
    return Container(
      key: Key('size-$id'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: inCart > 0 ? brandTint : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: inCart > 0 ? brand : line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sizeOf(p).isNotEmpty
                      ? sizeOf(p)
                      : colorOf(p).isNotEmpty
                      ? colorOf(p)
                      : 'ไม่ระบุสี',
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  dotted([
                    baht(p['price']),
                    needsOpening(p)
                        ? 'ตรวจยอดตั้งต้น'
                        : none && inCart == 0
                        ? 'เชลฟ์หมด'
                        : 'เชลฟ์เหลือ ${left(p)} ชิ้น',
                    if ((p['box'] as int) > 0) 'ในกล่อง ${p['box']}',
                  ]),
                  style: TextStyle(fontSize: 15, color: none ? amber : muted),
                ),
              ],
            ),
          ),
          StepperControl(
            value: inCart,
            min: 0,
            max: canAdd(p) ? inCart + left(p) : inCart,
            enabled: canEdit,
            onChanged: (v) {
              v > inCart ? increment(p) : decrement(p);
              refresh();
            },
          ),
        ],
      ),
    );
  }

  // ▸ ━━ ส่วน: สแกนป้าย ━━
  // ▸ แสดงข้อความสั้นด้านล่างจอ
  void _say(String message, {bool added = false}) =>
      setState(() => scanned = (message, added));

  // ▸ สแกนป้ายแล้วเพิ่มสินค้าลงบิล (ป้ายกล่องพาไปย้ายของ)
  // ▸ ↳ ป้ายบนสินค้า (เชลฟ์) = เพิ่มลงบิล | ป้ายกล่อง = พาไปหน้าย้ายของ เพราะขายจากกล่องไม่ได้
  Future<void> scan() async {
    final scanned = await scanBarcode(
      context,
      hint: 'วางบาร์โค้ดที่ตัวสินค้าในกรอบ (ขายจากเชลฟ์)',
    );
    if (scanned == null || !mounted) return;
    // A box label names the same product, but it is not a label to sell by.
    final read = readLabel(scanned);
    final code = read.code;
    final selected = s.scannedProduct(scanned);
    if (selected == null) {
      setState(() {
        query = code;
        search.text = code;
      });
      _say('ไม่พบสินค้าของรหัสนี้ ลองค้นหาด้วยชื่อสินค้า');
      return;
    }
    if (!priceReady(selected)) {
      _say('สินค้านี้รอผู้จัดการยืนยันราคา');
      return;
    }
    // A scan is one piece of exactly this SKU, from the shelf.
    final p = s.product(selected['id']);
    final label = productLabel(p);
    if (read.place == 'box') {
      // The shop sells from the shelf only: said plainly, with the way on.
      final move = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          key: const Key('box-label'),
          title: const Text('ป้ายนี้เป็นป้ายกล่อง (สต็อก)'),
          content: Text(
            '$label\nบนเชลฟ์มี ${p['shelf']} ชิ้น · ในกล่องมี ${p['box']} ชิ้น\n\n'
            'ร้านขายจากเชลฟ์เท่านั้น จึงยังไม่ได้เพิ่มในบิล '
            'ย้ายสินค้าจากกล่องไปที่เชลฟ์ก่อน แล้วสแกนบาร์โค้ดอีกครั้ง',
          ),
          actions: [
            TextButton(
              key: const Key('box-label-back'),
              onPressed: () => Navigator.pop(c, false),
              child: const Text('กลับไปก่อน'),
            ),
            FilledButton(
              key: const Key('box-label-move'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('ย้ายมาเชลฟ์'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      _say('$label: ป้ายกล่อง ยังไม่ได้เพิ่มในบิล');
      if (move == true) openStock(context, s, transfer: true, id: p['id']);
      return;
    }
    final added = increment(p);
    _say(
      added
          ? 'เพิ่ม $label แล้ว'
          : !canEdit
          ? 'ยังเพิ่มสินค้าไม่ได้ตอนนี้'
          : ((p[location] as int) > 0
                ? '$label บนเชลฟ์มี ${p[location]} ชิ้น อยู่ในบิลครบแล้ว'
                : (p['box'] as int) > 0
                ? '$label บนเชลฟ์หมด ในกล่องมี ${p['box']} ชิ้น ย้ายมาเชลฟ์ก่อนขาย'
                : '$label หมด'),
      added: added,
    );
  }

  // ▸ ━━ ส่วน: ไปชำระเงิน ━━
  // ▸ ไปหน้าชำระเงิน แล้วล้างตะกร้าเมื่อขายสำเร็จ
  // ▸ ↳ ส่งสำเนาของตะกร้าให้ CheckoutPage | ได้ผลกลับมา (ขายสำเร็จ) จึงล้างตะกร้า
  Future<void> pay() async {
    final result = await Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => CheckoutPage(
          store: s,
          cart: Map.of(cart),
          location: location,
          locations: const {},
        ),
      ),
    );
    if (result != null && mounted) {
      clear();
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              ReceiptPage(store: s, receipt: result, justSold: true),
        ),
      );
    }
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    // Group matching SKUs by model, so one product is one card whatever its
    // number of colours and sizes.
    final models = displayModels(s.products);
    final matchesSearch = productMatcher(query);
    final groups = <String, List<Json>>{};
    if (!s.categories.contains(category)) category = null;
    for (final p in s.products) {
      if (!priceReady(p) || (readyOnly && shelfFree(p) <= 0)) continue;
      if ((category == null || p['category'] == category) &&
          matchesSearch(p)) {
        groups.putIfAbsent(displayKey(p, models), () => []).add(p);
      }
    }
    bool ready(List<Json> group) => group.any((p) => shelfFree(p) > 0);
    _reconcile();
    // Keep the cart on the phone whenever it changes (after the old one was read).
    final now = jsonEncode(cart);
    if (_lookedForDraft && now != _kept) {
      _kept = now;
      unawaited(
        s.saveCart(
          Map.of(cart),
          names: {for (final e in seen.entries) e.key: e.value.$1},
        ),
      );
    }
    final blocked = cart.entries.any(
      (e) => e.value > s.product(e.key)[location],
    );
    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: s.refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: MediaQuery.sizeOf(context).width < 390
                  ? const EdgeInsets.fromLTRB(12, 8, 12, 20)
                  : const EdgeInsets.fromLTRB(20, 12, 20, 20),
              controller: widget.scrollController,
              children: [
                if (notices.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Panel(
                      key: const Key('cart-notices'),
                      color: warningTint,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final n in notices)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                n,
                                style: const TextStyle(fontSize: 16),
                              ),
                            ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              key: const Key('notices-seen'),
                              onPressed: () => setState(notices.clear),
                              child: const Text('รับทราบ'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // Past 17:00 the system has closed today's round: selling goes on,
                // and the page says which day the bills now count for.
                if (s.afterClose)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: InfoNote(
                      'เลย 17:00 น. แล้ว ระบบปิดรอบของวันนี้ไปแล้ว บิลที่ขายตอนนี้นับเป็นยอดของวันที่ ${thaiDay('${s.roundDay}')}',
                      key: const Key('after-close-note'),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: search,
                        onChanged: (v) => setState(() => query = v.trim()),
                        decoration: InputDecoration(
                          prefixIcon: IconButton(
                            key: const Key('ready-only'),
                            tooltip: 'เฉพาะสินค้าพร้อมขาย',
                            isSelected: readyOnly,
                            onPressed: () =>
                                setState(() => readyOnly = !readyOnly),
                            icon: const Icon(Icons.filter_alt_outlined),
                            selectedIcon: const Icon(
                              Icons.filter_alt,
                              color: green,
                            ),
                          ),
                          hintText: readyOnly
                              ? 'ค้นหาเฉพาะพร้อมขาย'
                              : 'ค้นหาสินค้า',
                          suffixIcon: query.isEmpty
                              ? null
                              : IconButton(
                                  key: const Key('clear-search'),
                                  tooltip: 'ล้างคำค้น',
                                  onPressed: () => setState(() {
                                    search.clear();
                                    query = '';
                                  }),
                                  icon: const Icon(Icons.close),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Tooltip(
                      message: 'สแกนบาร์โค้ดสินค้า',
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          minimumSize: const Size(64, 56),
                        ),
                        onPressed: canEdit ? scan : null,
                        child: const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.qr_code_scanner, size: 22),
                            Text('สแกน', style: TextStyle(fontSize: 15)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (scanned != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Panel(
                      key: const Key('scan-result'),
                      color: scanned!.$2 ? successTint : warningTint,
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                      child: Row(
                        children: [
                          Icon(
                            scanned!.$2
                                ? Icons.check_circle_outline
                                : Icons.info_outline,
                            color: scanned!.$2 ? green : amber,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              scanned!.$1,
                              style: const TextStyle(fontSize: 16),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                CategoryBar(
                  categories: s.categories,
                  selected: category,
                  onChanged: (c) => setState(() => category = c),
                ),
                if (readyOnly)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: InputChip(
                      label: const Text('พร้อมขายเท่านั้น'),
                      onDeleted: () => setState(() => readyOnly = false),
                    ),
                  ),
                if (groups.isEmpty)
                  EmptyState(
                    'ไม่พบสินค้า',
                    'ลองเปลี่ยนคำค้น หรือเลือก “ทุกหมวด”',
                    action: TextButton(
                      onPressed: () => setState(() {
                        search.clear();
                        readyOnly = false;
                        query = '';
                        category = null;
                      }),
                      child: const Text('ล้างคำค้น'),
                    ),
                  ),
                for (final group in [
                  ...groups.values.where(ready),
                  ...groups.values.where((g) => !ready(g)),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: _modelCard(group),
                  ),
              ],
            ),
          ),
        ),
        // The bill stays out of the product list: this bar shows its size and
        // total, opens the items on tap, and goes to payment.
        Container(
          padding: const EdgeInsets.fromLTRB(12, 6, 20, 6),
          decoration: BoxDecoration(
            color: cart.isEmpty ? Colors.white : successTint,
            border: Border(top: BorderSide(color: cart.isEmpty ? line : green)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cart.isEmpty
                            ? 'ยังไม่ได้เลือกสินค้า'
                            : 'ตะกร้า · $count ชิ้น',
                        style: TextStyle(
                          fontSize: 15,
                          color: cart.isEmpty ? muted : brand,
                          fontWeight: cart.isEmpty
                              ? FontWeight.w400
                              : FontWeight.w600,
                        ),
                      ),
                      if (cart.isNotEmpty)
                        Text(
                          baht(total),
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                      if (blocked)
                        const Text(
                          'สินค้าไม่พอ กด “ดูหรือแก้ตะกร้า” เพื่อลดจำนวน',
                          style: TextStyle(color: amber, fontSize: 15),
                        )
                      // Goods are chosen but paying is greyed out: say why.
                      else if (cart.isNotEmpty && !s.busy && !canEdit)
                        Text(
                          !s.online
                              ? 'ยังไม่เชื่อมต่อ จึงยังชำระเงินไม่ได้'
                              : 'กด “ตรวจผลรายการ” ก่อนชำระเงิน',
                          key: const Key('pay-reason'),
                          style: const TextStyle(color: amber, fontSize: 15),
                        ),
                      // A button that looks like one: the line above reads as
                      // a summary, not as something to press.
                      if (cart.isNotEmpty)
                        OutlinedButton.icon(
                          key: const Key('open-cart'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          onPressed: openCart,
                          icon: const Icon(
                            Icons.shopping_basket_outlined,
                            size: 18,
                          ),
                          label: const Text('ดูหรือแก้ตะกร้า'),
                        ),
                    ],
                  ),
                ),
              ),
              FilledButton(
                onPressed: !canEdit || cart.isEmpty || blocked ? null : pay,
                key: const Key('checkout'),
                style: FilledButton.styleFrom(
                  backgroundColor: green,
                  minimumSize: const Size(120, 56),
                ),
                child: const Text('ชำระเงิน'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ▸ ━━ ส่วน: การ์ดสินค้าในหน้าขาย ━━
  // ▸ สร้างการ์ดของสินค้าหนึ่งรุ่นในหน้าขาย
  /// A model with one SKU adds directly; with several it opens the size picker.
  /// The name has the card's width; price and button sit below it. Sales come
  /// off the shelf, so the card counts the shelf and shows the box beside it:
  /// when the shelf is empty and the box is not, the button offers the move.
  Widget _modelCard(List<Json> group) {
    final single = group.length == 1;
    final first = group.first;
    final prices = group.map((p) => p['price'] as int).toList()..sort();
    // Pieces kept aside for an exchange are on the shelf but not for sale.
    final stock = group.fold(0, (a, p) => a + shelfFree(p));
    final boxed = group.fold(0, (a, p) => a + (p['box'] as int));
    final unchecked = group.every(needsOpening);
    final merged = group.any((p) => p['model_id'] != first['model_id']);
    final exhausted = group.every((p) => remaining(p) == 0);
    final chosen = group.fold(0, (a, p) => a + (cart[p['id']] ?? 0));
    final sized = group.any((p) => sizeOf(p).isNotEmpty);
    // Nothing on the shelf to sell, but the box can refill it.
    final refill = single && stock == 0 && boxed > 0 && chosen == 0;
    void open() => single
        ? increment(first)
        : chooseVariant([for (final p in group) p['id'] as String]);
    final button = TextButton.styleFrom(
      backgroundColor: actionBlue,
      foregroundColor: Colors.white,
      disabledBackgroundColor: disabledFill,
      disabledForegroundColor: disabledInk,
      minimumSize: const Size(88, 52),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // Only the button adds a piece: a touch while scrolling adds nothing.
        onTap: canEdit && !single && (!exhausted || merged) ? open : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProductPhoto(
                s,
                first,
                size:
                    largeText(context) || MediaQuery.sizeOf(context).width < 360
                    ? 72
                    : 88,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      modelName(first),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    if (!single || variantLabel(first).isNotEmpty)
                      Text(
                        single
                            ? variantLabel(first)
                            : '${group.length} ${sized ? 'สี/ไซซ์' : 'สี'}',
                        style: const TextStyle(fontSize: 15, color: muted),
                      ),
                    Pieces(
                      [
                        exhausted && group.any(needsOpening)
                            ? 'ตรวจยอดตั้งต้น'
                            : exhausted
                            ? 'สินค้าหมด'
                            : stock == 0
                            ? 'เชลฟ์หมด'
                            : 'เชลฟ์เหลือ $stock ชิ้น',
                        if (chosen > 0) 'ในตะกร้า $chosen',
                      ],
                      key: Key('shelf-${first['id']}'),
                      style: TextStyle(
                        fontSize: 15,
                        color: chosen > 0
                            ? brand
                            : stock <= 2
                            ? amber
                            : green,
                      ),
                    ),
                    if (boxed > 0)
                      Text(
                        refill
                            ? 'ในกล่องมี $boxed ชิ้น ย้ายมาเชลฟ์ก่อนขาย'
                            : 'ในกล่อง $boxed ชิ้น',
                        key: Key('box-${first['id']}'),
                        style: TextStyle(
                          fontSize: 15,
                          color: refill ? amber : muted,
                        ),
                      ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Text(
                            prices.first == prices.last
                                ? baht(prices.first)
                                : '${baht(prices.first)}–${baht(prices.last)}',
                            style: TextStyle(
                              fontSize: largeText(context) ? 20 : 24,
                              fontFeatures: AppLayout.numbers,
                              color: brand,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (single && chosen > 0)
                            // In the bill: the same − number + as everywhere,
                            // so one piece too many is taken back right here.
                            StepperControl(
                              key: Key('card-qty-${first['id']}'),
                              value: chosen,
                              min: 0,
                              max: canAdd(first)
                                  ? chosen + left(first)
                                  : chosen,
                              enabled: canEdit,
                              onChanged: (v) => v > chosen
                                  ? increment(first)
                                  : decrement(first),
                            )
                          else if (refill)
                            TextButton.icon(
                              key: Key('refill-${first['id']}'),
                              style: button,
                              onPressed: canEdit
                                  ? () => openStock(
                                      context,
                                      s,
                                      transfer: true,
                                      id: first['id'],
                                    )
                                  : null,
                              icon: const Icon(Icons.swap_horiz, size: 20),
                              label: const Text('ย้ายจากกล่อง'),
                            )
                          else
                            // A word, not only a symbol: the staff are 40-70 years old.
                            Tooltip(
                              message: single
                                  ? 'เพิ่ม ${first['id']}'
                                  : 'เลือก${sized ? 'ไซซ์' : 'สี'} ${first['name']}',
                              child: TextButton(
                                style: button,
                                onPressed:
                                    !canEdit ||
                                        (exhausted && !merged) ||
                                        (single && !canAdd(first))
                                    ? null
                                    : open,
                                child: Text(
                                  merged
                                      ? 'เลือกไซซ์'
                                      : unchecked
                                      ? 'รอนับ'
                                      : exhausted
                                      ? 'หมด'
                                      : !single
                                      ? (sized ? 'เลือกไซซ์' : 'เลือกสี')
                                      : canAdd(first) || !canEdit
                                      ? 'เพิ่ม'
                                      : 'หมด',
                                ),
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
      ),
    );
  }

  // ▸ ━━ ส่วน: แผ่นตะกร้า ━━
  // ▸ เปิดแผ่นตะกร้า ดูและแก้จำนวนได้
  // ▸ ↳ แก้จำนวนหรือเอารายการออกได้ในแผ่นนี้
  /// The items of the current bill, with quantities that can be changed or removed.
  Future<void> openCart() {
    // Lines taken out while the sheet is open stay listed with what they
    // held, so a slip of the finger is put right with one tap.
    final removed = <String, int>{};
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      // The sheet follows the shop's data like the page under it: a price or
      // a stock changed on another phone shows here at once, with what
      // changed said on top. It keeps its place and never closes by itself.
      builder: (context) => ListenableBuilder(
        listenable: s,
        builder: (context, _) => StatefulBuilder(
          builder: (context, update) {
            _reconcile();
            void change(VoidCallback edit) {
              setState(edit);
              update(() {});
              if (cart.isEmpty && removed.isEmpty && notices.isEmpty) {
                Navigator.pop(context);
              }
            }

            void remove(String id) => change(() {
              removed[id] = cart[id]!;
              cart.remove(id);
            });
            void restore(String id) => change(() {
              final qty = removed.remove(id)!;
              final have = s.product(id)[location] as int;
              if (have > 0) cart[id] = qty > have ? have : qty;
            });
            Future<void> clearAll() async {
              final ok = await confirmAction(
                context,
                'ล้างตะกร้า?',
                'เอาสินค้าทั้ง ${cart.length} รายการ รวม $count ชิ้น ออกจากตะกร้า',
                action: 'ล้างตะกร้า',
                back: 'ไม่ล้าง',
              );
              if (!ok || !context.mounted) return;
              removed.clear();
              setState(cart.clear);
              Navigator.pop(context);
            }

            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .75,
                ),
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'รายการในตะกร้า',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        TextButton(
                          key: const Key('clear-cart'),
                          onPressed: canEdit && cart.isNotEmpty
                              ? clearAll
                              : null,
                          child: const Text('ล้างตะกร้า'),
                        ),
                      ],
                    ),
                    if (notices.isNotEmpty)
                      Container(
                        key: const Key('sheet-notices'),
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.fromLTRB(14, 10, 6, 4),
                        decoration: BoxDecoration(
                          color: warningTint,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final n in notices)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  n,
                                  style: const TextStyle(fontSize: 15),
                                ),
                              ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                key: const Key('sheet-notices-seen'),
                                onPressed: () => change(notices.clear),
                                child: const Text('รับทราบ'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    for (final e in cart.entries.toList())
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    modelName(s.product(e.key)),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    dotted([
                                      variantLabel(s.product(e.key)),
                                      baht(
                                        (s.product(e.key)['price'] as int) *
                                            e.value,
                                      ),
                                    ]),
                                    style: const TextStyle(
                                      fontSize: 15,
                                      color: muted,
                                    ),
                                  ),
                                  if (e.value > s.product(e.key)[location])
                                    Text(
                                      'เหลือ ${s.product(e.key)[location]} ชิ้น กรุณาลดจำนวน',
                                      style: const TextStyle(
                                        color: amber,
                                        fontSize: 15,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            StepperControl(
                              value: e.value,
                              min: 0,
                              max: s.product(e.key)[location],
                              enabled: canEdit,
                              onChanged: (v) => v == 0
                                  ? remove(e.key)
                                  : change(() => cart[e.key] = v),
                            ),
                          ],
                        ),
                      ),
                    if (cart.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'ตะกร้าว่าง',
                          style: TextStyle(color: muted),
                        ),
                      ),
                    for (final id in removed.keys.toList())
                      if (s.products.any((p) => p['id'] == id))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'เอาออกแล้ว: ${productLabel(s.product(id))} ${removed[id]} ชิ้น',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: muted,
                                  ),
                                ),
                              ),
                              TextButton(
                                key: Key('undo-$id'),
                                onPressed: canEdit ? () => restore(id) : null,
                                child: const Text('คืนรายการ'),
                              ),
                            ],
                          ),
                        ),
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const Key('cart-done'),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('เสร็จ'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
