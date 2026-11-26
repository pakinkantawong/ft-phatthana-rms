// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   สร้างไฟล์ป้ายให้ร้านพิมพ์และติดเอง: บาร์โค้ดเส้นสำหรับของบนเชลฟ์ หรือ QR สำหรับกล่องในห้องสต็อก
// │ ■ ใครใช้
// │   พนักงานและผู้จัดการ
// │ ■ ขั้นตอนหลัก
// │   เลือกชนิดป้าย → ใส่จำนวนป้ายของแต่ละสินค้า → export → store.labels (PDF) → ดาวน์โหลด
// └────────────────────────────────────────────────────────────

// Making the label file the shop prints and sticks itself: a line barcode for
// a product on the shelf, or a QR code for its box in the stock room.
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../platform/save_file.dart';
import '../store.dart';
import 'theme.dart';

// ▸ saveLabelFile = ฟังก์ชันที่ส่งไฟล์ให้ผู้ใช้ (ดาวน์โหลด) เก็บเป็นตัวแปรเพื่อให้ชุดทดสอบเปลี่ยนเป็นของปลอมได้
/// Hands the label file to the person: the browser downloads it. Tests put
/// their own in its place.
Future<bool> Function(Uint8List bytes, String name) saveLabelFile = (
  bytes,
  name,
) => saveFile(bytes, name, 'application/pdf');

// ▸ LabelsPage เป็น StatefulWidget เพราะต้องเก็บจำนวนป้ายที่เลือก คำค้นหา ชนิดป้าย และสถานะกำลังสร้างไฟล์
class LabelsPage extends StatefulWidget {
  const LabelsPage({super.key, required this.store, this.initial = const {}});
  final PosStore store;
  // ▸ initial = จำนวนป้ายที่ใส่ไว้ให้แล้ว (เช่น ของที่เพิ่งรับเข้า: หนึ่งป้ายต่อชิ้น)
  /// Labels already put in: the goods just received, one label a piece.
  final Map<String, int> initial;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<LabelsPage> createState() => _LabelsPageState();
}

// ▸ State ของหน้า
class _LabelsPageState extends State<LabelsPage> {
  // ▸ counts = จำนวนป้ายของแต่ละสินค้า (รหัส → จำนวน) สินค้าที่ไม่อยู่ในนี้คือไม่พิมพ์
  /// How many labels of each product; a product not here gets none.
  late final counts = <String, int>{...widget.initial};

  // ▸ wrong = สินค้าที่พิมพ์จำนวนป้ายผิด พร้อมข้อความว่าผิดอย่างไร
  /// Products whose number of labels was typed wrong, with what is wrong: a
  /// wrong entry is not "no label", and no file is made until it is put right.
  final wrong = <String, String>{};
  // ▸ saving = กำลังสร้างไฟล์อยู่หรือไม่
  bool saving = false;
  // ▸ query = คำที่พิมพ์ในช่องค้นหา
  String query = '';
  // ▸ error = ข้อความเมื่อสร้างไฟล์ไม่สำเร็จ
  String? error;

  // ▸ kind = ชนิดป้ายของไฟล์นี้: 'shelf' (บาร์โค้ด) หรือ 'box' (คิวอาร์)
  /// Where the labels of this file will be stuck. A product on the shelf gets
  /// a line barcode, a box gets a QR code. One file holds one kind.
  String kind = 'shelf';
  // ▸ withPrice = พิมพ์ราคาบนป้ายหรือไม่ (ผู้ใช้เลือกเองทุกครั้ง)
  /// The price on the label, as the person chooses. A label stays on the
  /// goods: with the price, it must be printed again when the price changes.
  bool withPrice = true;
  // ▸ จำนวนป้ายรวมทั้งหมด
  int get labels => counts.values.fold(0, (a, b) => a + b);

  // ▸ เหตุผลที่ยังสร้างไฟล์ไม่ได้ (null = สร้างได้)
  /// Why no file can be made yet, as what to do about it.
  String? get blocked {
    if (saving) return null;
    if (wrong.isNotEmpty) {
      final p = widget.store.products
          .where((p) => p['id'] == wrong.keys.first)
          .firstOrNull;
      return 'แก้จำนวนป้ายที่กรอกผิดก่อน: ${p == null ? wrong.keys.first : productLabel(p)}';
    }
    if (counts.isEmpty) return 'ค้นหาสินค้า แล้วกด + เพื่อใส่จำนวนป้ายก่อน';
    if (labels > 1000) {
      return 'รวม $labels ป้าย เกิน 1,000 ป้ายต่อครั้ง ลดจำนวน หรือแบ่งทำหลายครั้ง';
    }
    // A price not yet confirmed is never printed: it would stay on the goods.
    final unpriced = unconfirmed;
    if (withPrice && unpriced.isNotEmpty) {
      return 'มี ${unpriced.length} สินค้าที่ยังไม่ยืนยันราคา เช่น ${productLabel(unpriced.first)} '
          'ปิด “พิมพ์ราคาบนป้าย” หรือให้ผู้จัดการยืนยันราคาก่อน';
    }
    return null;
  }

  // ▸ สินค้าที่เลือกไว้แต่ยังไม่ยืนยันราคา
  List<Json> get unconfirmed => [
    for (final id in counts.keys)
      if (widget.store.products.where((p) => p['id'] == id).firstOrNull
          case final p? when !priceReady(p))
        p,
  ];

  // ▸ ใส่จำนวนป้ายตามของที่มีในร้าน ให้ทุกสินค้าที่ค้นเจอ (ค้นด้วยชื่อบริษัทได้)
  /// Labels for what the shop holds, for every product the search found: a
  /// piece label for every piece (shelf and box), or one box label for each
  /// product that has a box.
  void fillFromStock(List<Json> found) {
    var added = 0;
    setState(() {
      for (final p in found) {
        final n = kind == 'box'
            ? ((p['box'] as int) > 0 ? 1 : 0)
            : (p['shelf'] as int) + (p['box'] as int);
        wrong.remove(p['id']);
        if (n > 0) {
          counts['${p['id']}'] = n > 1000 ? 1000 : n;
          added++;
        } else {
          counts.remove(p['id']);
        }
      }
    });
    toast(
      context,
      added == 0
          ? 'สินค้าที่ค้นเจอยังไม่มีของในร้าน'
          : 'ใส่จำนวนป้ายตามของที่มีแล้ว $added สินค้า รวม $labels ป้าย',
    );
  }

  // ▸ สร้างไฟล์ป้าย PDF แล้วให้ดาวน์โหลด
  // ▸ ↳ เรียกเมื่อ: กดปุ่มสร้างไฟล์ป้าย | store.labels ให้ไบต์ PDF แล้วส่งให้ saveLabelFile ดาวน์โหลด
  Future<void> export() async {
    setState(() {
      saving = true;
      error = null;
    });
    final name = kind == 'box'
        ? 'labels-box-qr.pdf'
        : 'labels-shelf-barcode.pdf';
    try {
      final bytes = await widget.store.labels([
        for (final e in counts.entries) {'id': e.key, 'count': e.value},
      ], place: kind, price: withPrice);
      final saved = await saveLabelFile(Uint8List.fromList(bytes), name);
      if (mounted) {
        toast(
          context,
          !saved
              ? 'ยังไม่ได้บันทึกไฟล์ป้าย'
              : kind == 'box'
              ? 'ได้ไฟล์ป้ายกล่อง (คิวอาร์โค้ด) แล้ว เปิดไฟล์ $name เพื่อพิมพ์'
              : 'ได้ไฟล์ป้ายเชลฟ์ (บาร์โค้ด) แล้ว เปิดไฟล์ $name เพื่อพิมพ์',
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = 'สร้างไฟล์ป้ายไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  // ▸ สร้างแถวตัวเลือกชนิดป้ายหนึ่งแถว
  /// One of the two kinds of label, as a row that is tapped: what it is stuck
  /// on, what it looks like, and what it is for.
  Widget _kind(String value, String where, String what, IconData icon) {
    final chosen = kind == value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: chosen ? brandTint : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: chosen ? brand : line, width: chosen ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('labels-kind-$value'),
          onTap: saving ? null : () => setState(() => kind = value),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
            child: Row(
              children: [
                Icon(
                  chosen
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: chosen ? brand : muted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        where,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        what,
                        style: const TextStyle(fontSize: 15, color: muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(icon, size: 30, color: chosen ? brand : muted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ▸ สร้างแถวของสินค้าหนึ่งรายการพร้อมช่องจำนวนป้าย
  Widget _row(Json p) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                modelName(p),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                dotted([
                  if (variantLabel(p).isNotEmpty) variantLabel(p),
                  'รหัส ${p['id']}',
                ]),
                style: const TextStyle(color: muted, fontSize: 15),
              ),
              // Said at the product it is about: what was typed is not a
              // number of labels the file can hold.
              if (wrong[p['id']] != null)
                Text(
                  'กรอกผิด: ${wrong[p['id']]} ป้ายต่อสินค้า (เว้นว่างหรือ 0 คือไม่พิมพ์)',
                  key: Key('labels-error-${p['id']}'),
                  style: const TextStyle(
                    color: Color(0xFFB32323),
                    fontSize: 15,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        // ▸ QuantityPill = ช่องจำนวนของแอป พิมพ์หรือกด − + ได้ และแจ้งเมื่อพิมพ์ผิด
        // Typed or stepped; an empty field or 0 means no label, and anything
        // else that is not 1–1,000 is an error, not a zero.
        QuantityPill(
          fieldKey: Key('labels-${p['id']}'),
          value: counts[p['id']] ?? 0,
          min: 0,
          max: 1000,
          enabled: !saving,
          onProblem: (why) => setState(() {
            if (why == null) {
              wrong.remove(p['id']);
            } else {
              wrong['${p['id']}'] = why;
            }
          }),
          onChanged: (n) => setState(() {
            if (n > 0) {
              counts['${p['id']}'] = n;
            } else {
              counts.remove(p['id']);
            }
          }),
        ),
      ],
    ),
  );

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final q = query.toLowerCase();
    // With nothing typed, what was chosen so far; else what matches. The
    // shop has thousands of products: the rows are built as they come into view.
    final all = widget.store.products;
    final shown = q.isEmpty
        ? [
            for (final p in all)
              if (counts.containsKey(p['id']) || wrong.containsKey(p['id'])) p,
          ]
        : [
            for (final p in all)
              if ('${p['id']} ${p['name']} ${p['supplier'] ?? ''} ${p['color']} ${p['size']}'
                  .toLowerCase()
                  .contains(q))
                p,
          ];
    final head = <Widget>[
      const SectionLabel('ป้ายชุดนี้จะติดที่ไหน'),
      _kind(
        'shelf',
        'ติดที่ตัวสินค้าบนเชลฟ์',
        'เป็นบาร์โค้ด · สแกนที่หน้าขายเพื่อเพิ่มสินค้าในบิล',
        Icons.barcode_reader,
      ),
      _kind(
        'box',
        'ติดที่กล่อง (สต็อก)',
        'เป็นคิวอาร์โค้ด · ใช้กับงานสต็อก ไม่ใช้ขาย',
        Icons.qr_code_2,
      ),
      SwitchListTile(
        key: const Key('labels-price'),
        contentPadding: EdgeInsets.zero,
        value: withPrice,
        onChanged: saving ? null : (v) => setState(() => withPrice = v),
        title: const Text(
          'พิมพ์ราคาบนป้าย',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          withPrice
              ? 'ลูกค้าเห็นราคา · เปลี่ยนราคาเมื่อไรต้องพิมพ์ป้ายใหม่'
              : 'ไม่มีราคาบนป้าย · เปลี่ยนราคาได้โดยไม่ต้องพิมพ์ใหม่',
          style: const TextStyle(fontSize: 15),
        ),
      ),
      const InfoNote(
        'ค้นหาสินค้าหรือชื่อบริษัท แล้วใส่จำนวนป้าย · A4 แผ่นละ 12 ป้าย ครั้งละไม่เกิน 1,000 ป้าย',
      ),
      const SizedBox(height: 4),
      TextField(
        key: const Key('labels-search'),
        decoration: const InputDecoration(
          hintText: 'ค้นหาสินค้าด้วยชื่อหรือรหัส',
          prefixIcon: Icon(Icons.search, size: 22),
        ),
        onChanged: (v) => setState(() => query = v.trim()),
      ),
      const SizedBox(height: 8),
      if (q.isNotEmpty && shown.isNotEmpty)
        OutlinedButton.icon(
          key: const Key('labels-fill-stock'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
          onPressed: saving ? null : () => fillFromStock(shown),
          icon: const Icon(Icons.inventory_2_outlined),
          label: Text('ใส่จำนวนตามของที่มี (${shown.length} สินค้าที่ค้นเจอ)'),
        ),
      const SizedBox(height: 8),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            error!,
            key: const Key('labels-file-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
            q.isEmpty
                ? 'ยังไม่ได้เลือกสินค้า พิมพ์ชื่อหรือรหัสในช่องค้นหา'
                : 'ไม่พบสินค้าที่ค้นหา',
            key: const Key('labels-empty'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: muted, fontSize: 16),
          ),
        )
      else if (q.isEmpty)
        const SectionLabel('สินค้าที่เลือกไว้'),
    ];
    // ▸ PageFrame = โครงหน้ามาตรฐานของแอป (หัวเรื่อง ปุ่มวิธีทำ ปุ่มล่าง)
    return PageFrame(
      title: 'พิมพ์ป้ายสินค้า',
      help: 'พิมพ์ป้ายสินค้า',
      store: widget.store,
      busy: saving,
      // ▸ WhyNot = widget ของแอปที่บอกเหตุผลเมื่อปุ่มกดไม่ได้ ผู้ใช้จะรู้ว่าต้องทำอะไรก่อน
      bottom: WhyNot(
        reason: blocked,
        child: FilledButton.icon(
          key: const Key('export-labels'),
          onPressed: saving || blocked != null ? null : export,
          icon: const Icon(Icons.picture_as_pdf),
          label: Text(
            saving
                ? 'กำลังสร้างไฟล์ป้าย…'
                : kind == 'box'
                ? 'สร้างไฟล์ป้ายกล่อง $labels ป้าย'
                : 'สร้างไฟล์ป้ายเชลฟ์ $labels ป้าย',
          ),
        ),
      ),
      // ▸ ListView.builder สร้างแถวเฉพาะที่กำลังเห็นบนจอ จำเป็นเพราะร้านมีสินค้าหลายพันรายการ
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        itemCount: head.length + shown.length,
        itemBuilder: (_, i) =>
            i < head.length ? head[i] : _row(shown[i - head.length]),
      ),
    );
  }
}
