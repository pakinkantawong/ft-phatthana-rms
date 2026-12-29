// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ชิ้นเล็กที่หน้างานร้านใช้ร่วมกัน: วันที่ ป้ายสถานะ กล่องยืนยัน กล่องถามเหตุผลและจำนวนเงิน
// │   ตัวเลือกสินค้า ปุ่มสลับกล่อง/เชลฟ์ ช่องรูปหลักฐาน และ Loader (โหลดข้อมูลแล้วแสดงผล)
// │ ■ ใครใช้
// │   ทุกไฟล์ในโฟลเดอร์ operations/
// └────────────────────────────────────────────────────────────

// Small pieces the shop-job pages share: dates, status chips, confirm and money dialogs, the product picker, the box/shelf toggle, evidence photos and the page loader.
part of '../operations.dart';

// ▸ ━━ ส่วน: วันที่ และชื่อสินค้า ━━
// ▸ แปลงตัวเลขเป็นข้อความ 2 หลัก
String two(int v) => v.toString().padLeft(2, '0');
// ▸ วันที่ตามเวลาไทย เป็น yyyy-mm-dd
String bangkokDay([DateTime? at]) {
  final d = (at ?? DateTime.now()).toUtc().add(const Duration(hours: 7));
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

// ▸ วันที่แบบไทย เช่น 10 ต.ค. 2569
String thaiDay(String day) {
  final p = day.substring(0, 10).split('-').map(int.parse).toList();
  return '${p[2]} ${thaiMonths[p[1] - 1]} ${p[0] + 543}';
}

// ▸ ชื่อสินค้าพร้อมสีและไซซ์
String skuLabel(Json p) => dotted([modelName(p), colorOf(p), sizeOf(p)]);

// ▸ statusLabel = คำแปลภาษาไทยของสถานะที่เซิร์ฟเวอร์ส่งมา
const statusLabel = {
  'pending': 'รออนุมัติ',
  'approved': 'อนุมัติแล้ว',
  'rejected': 'ไม่อนุมัติ',
  'counting': 'กำลังนับ',
  'submitted': 'รอผู้จัดการ',
  'cancelled': 'ยกเลิก',
  'completed': 'เสร็จแล้ว',
  'draft': 'กำลังบันทึก',
  'active': 'ใช้งาน',
};

// ▸ StatusChip เป็น StatelessWidget: แค่แสดงป้ายสถานะตามค่าที่รับเข้ามา
class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});
  final String status;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'approved' || 'completed' => green,
      'rejected' || 'cancelled' => dangerInk,
      'pending' || 'submitted' => amber,
      _ => brand,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: switch (color) {
          dangerInk => dangerTint,
          green => successTint,
          amber => warningTint,
          _ => brandTint,
        },
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        statusLabel[status] ?? status,
        style: TextStyle(color: color, fontSize: 15),
      ),
    );
  }
}

// ▸ ━━ ส่วน: กล่องโต้ตอบ: ยืนยัน ถามเหตุผล ถามจำนวนเงิน ━━
// ▸ กล่องยืนยันก่อนทำสิ่งสำคัญ คืน true เมื่อกดยืนยัน
// ▸ ↳ รับ: context หัวเรื่อง ข้อความ และชื่อปุ่ม | คืน: true เมื่อกดยืนยัน
// ▸ ↳ ปุ่มถอยไม่ใช้คำว่า "ยกเลิก" เพราะในแอปนี้คำนั้นหมายถึงการยกเลิกรายการ
Future<bool> confirmAction(
  BuildContext context,
  String title,
  String message, {
  String action = 'ยืนยัน',

  /// The button that leaves without doing it. Never "ยกเลิก": in this app that
  /// word cancels a bill, a count or an entry.
  String back = 'กลับไปก่อน',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            key: const Key('confirm-back'),
            onPressed: () => Navigator.pop(c, false),
            child: Text(back),
          ),
          FilledButton(
            key: const Key('confirm-do'),
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ==
    true;

// ▸ กล่องถามเหตุผล คืนข้อความหรือ null
// ▸ ↳ รับ: context และหัวเรื่อง | คืน: เหตุผลที่พิมพ์ หรือ null เมื่อกลับไปก่อน
Future<String?> askReason(
  BuildContext context,
  String title, {
  String action = 'ยืนยัน',
  String back = 'กลับไปก่อน',
}) async {
  final controller = TextEditingController();
  var empty = false;
  final result = await showDialog<String>(
    context: context,
    // ▸ StatefulBuilder ทำให้กล่องโต้ตอบมีค่าที่เปลี่ยนได้ (เช่น ข้อความผิดพลาด) โดยไม่ต้องเขียนคลาส State แยก
    builder: (c) => StatefulBuilder(
      builder: (c, update) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('reason'),
          controller: controller,
          autofocus: true,
          maxLength: 300,
          onChanged: (_) {
            if (empty) update(() => empty = false);
          },
          decoration: InputDecoration(
            labelText: 'เหตุผล',
            // Pressed with nothing typed: say why nothing happened.
            errorText: empty ? 'พิมพ์เหตุผลก่อน จึงกด “$action” ได้' : null,
            errorMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(back)),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(c, controller.text.trim());
              } else {
                update(() => empty = true);
              }
            },
            key: const Key('reason-do'),
            child: Text(action),
          ),
        ],
      ),
    ),
  );
  // Controllers are left to GC: the dialog still animates out after it returns.
  return result;
}

// ▸ กล่องกรอกจำนวนเงินและเหตุผล คืน (สตางค์, เหตุผล) หรือ null
// ▸ ↳ รับ: context หัวเรื่อง, needReason (บังคับเหตุผล), allowZero (ยอมรับ 0) | คืน: (สตางค์, เหตุผล) หรือ null
/// Amount (satang) and reason entry; [needReason] makes the reason mandatory.
Future<(int, String)?> askMoney(
  BuildContext context,
  String title, {
  bool needReason = true,
  bool allowZero = false,
  String reasonLabel = 'เหตุผล',

  /// The amount the field starts with, in satang; empty when not given.
  int? initial,
  int? maxAmount,
}) async {
  final amount = TextEditingController(
        text: initial == null ? '' : money(initial),
      ),
      reason = TextEditingController();
  String? error;
  final result = await showDialog<(int, String)>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, update) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('amount'),
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'จำนวนเงิน (บาท)',
                prefixText: '฿ ',
              ),
            ),
            if (maxAmount != null)
              Text('เติมได้สูงสุด ${baht(maxAmount)} ต่อครั้ง'),
            const SizedBox(height: 12),
            TextField(
              key: const Key('money-reason'),
              controller: reason,
              maxLength: 300,
              decoration: InputDecoration(
                labelText: needReason ? reasonLabel : '$reasonLabel (ถ้ามี)',
              ),
            ),
            if (error != null) Text(error!, style: formErrorStyle),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('กลับไปก่อน'),
          ),
          FilledButton(
            onPressed: () {
              final v = parseMoney(amount.text);
              if (v == null || (!allowZero && v == 0)) {
                return update(() => error = 'กรอกจำนวนเงินให้ถูกต้อง');
              }
              if (maxAmount != null && v > maxAmount) {
                return update(
                  () => error = 'เติมได้ไม่เกิน ${baht(maxAmount)}',
                );
              }
              if (needReason && reason.text.trim().isEmpty) {
                return update(() => error = 'กรอกเหตุผล');
              }
              Navigator.pop(c, (v, reason.text.trim()));
            },
            key: const Key('money-save'),
            child: const Text('บันทึก'),
          ),
        ],
      ),
    ),
  );
  // Controllers are left to GC: the dialog still animates out after it returns.
  return result;
}

// ▸ ━━ ส่วน: ตัวเลือกสินค้า ━━
// ▸ เปิดแผ่นเลือกสินค้า คืนสินค้าที่เลือกหรือ null
// ▸ ↳ รับ: context, store, where (ตัวกรองว่าสินค้าใดเลือกได้) | คืน: สินค้า (Json) หรือ null
Future<Json?> pickSku(
  BuildContext context,
  PosStore store, {
  bool Function(Json)? where,
  String title = 'เลือกสินค้า',
  String? sourceLocation,
}) => showModalBottomSheet<Json>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: Colors.white,
  builder: (_) => SizedBox(
    height: MediaQuery.of(context).size.height * .8,
    child: _SkuSheet(
      store: store,
      where: where,
      title: title,
      sourceLocation: sourceLocation,
    ),
  ),
);

// ▸ _SkuSheet เป็น StatefulWidget เพราะเก็บคำค้นหาที่เปลี่ยนตามการพิมพ์
class _SkuSheet extends StatefulWidget {
  const _SkuSheet({
    required this.store,
    this.where,
    required this.title,
    this.sourceLocation,
  });
  final PosStore store;
  final bool Function(Json)? where;
  final String title;
  final String? sourceLocation;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<_SkuSheet> createState() => _SkuSheetState();
}

class _SkuSheetState extends State<_SkuSheet> {
  // ▸ query = คำค้นหาในตัวเลือกสินค้า
  String query = '';
  bool onlySource = true;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final items = widget.store.products
        .where((p) => widget.where?.call(p) ?? true)
        .where(
          (p) =>
              widget.sourceLocation == null ||
              !onlySource ||
              (p[widget.sourceLocation] as int) > 0,
        )
        .where(
          (p) =>
              '${p['id']} ${p['name']} ${p['supplier'] ?? ''} ${p['color']} ${p['size']}'
                  .toLowerCase()
                  .contains(query.toLowerCase()),
        )
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('sku-search'),
                  onChanged: (v) => setState(() => query = v.trim()),
                  decoration: InputDecoration(
                    hintText: widget.title,
                    prefixIcon: const Icon(Icons.search),
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () async {
                  final code = await scanBarcode(context);
                  // A box label names the same product as a shelf label.
                  if (code != null && mounted) {
                    setState(() => query = readLabel(code).code);
                  }
                },
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('สแกน'),
              ),
            ],
          ),
        ),
        if (widget.sourceLocation != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  key: const Key('sku-source-only'),
                  label: Text('มีของใน${place(widget.sourceLocation!)}'),
                  selected: onlySource,
                  onSelected: (_) => setState(() => onlySource = true),
                ),
                ChoiceChip(
                  key: const Key('sku-source-all'),
                  label: const Text('ทั้งหมด'),
                  selected: !onlySource,
                  onSelected: (_) => setState(() => onlySource = false),
                ),
              ],
            ),
          ),
        Expanded(
          child: items.isEmpty
              ? EmptyState(
                  'ไม่พบสินค้า',
                  widget.sourceLocation != null && onlySource
                      ? 'ไม่มีของใน${place(widget.sourceLocation!)}ที่ตรงคำค้น ลองค้นหาใหม่หรือแตะ “ทั้งหมด”'
                      : 'ลองค้นหาด้วยรหัส ชื่อ สี หรือไซซ์',
                )
              : ListView(
                  children: [
                    for (final p in items)
                      ListTile(
                        title: Text(skuLabel(p)),
                        subtitle: Text(
                          '${p['id']} · กล่อง ${p['box']} · เชลฟ์ ${p['shelf']}',
                        ),
                        trailing: Text(baht(p['price'])),
                        onTap: () => Navigator.pop(context, p),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

// ▸ LocationToggle เป็น StatelessWidget: ค่าที่เลือกถูกเก็บโดยหน้าที่ใช้มัน ตัวมันเองแค่แสดงและแจ้งเมื่อถูกแตะ
class LocationToggle extends StatelessWidget {
  const LocationToggle({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final String value;
  final ValueChanged<String>? onChanged;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => SegmentedButton<String>(
    segments: const [
      ButtonSegment(value: 'shelf', label: Text('เชลฟ์')),
      ButtonSegment(value: 'box', label: Text('กล่อง')),
    ],
    selected: {value},
    onSelectionChanged: onChanged == null ? null : (v) => onChanged!(v.first),
  );
}

// ▸ ━━ ส่วน: ช่องรูปหลักฐาน ━━
// ▸ EvidenceField เป็น StatefulWidget เพราะต้องจำรูปที่แนบ รูปที่ส่งไม่สำเร็จ และสถานะกำลังส่ง
/// Picks a photo, uploads it privately and reports the evidence id. When a
/// new photo fails to go, the one attached before stays attached, and the
/// field says so: the words never claim less than what will be saved.
bool evidencePdf(List<int> bytes) =>
    bytes.length >= 5 &&
    utf8.decode(bytes.take(5).toList(), allowMalformed: true) == '%PDF-';

class EvidenceField extends StatefulWidget {
  const EvidenceField({
    super.key,
    required this.store,
    required this.onChanged,
    this.label = 'แนบรูปหลักฐาน',
    this.picker,
    this.imagesOnly = false,
    this.check,
  });
  final PosStore store;
  final ValueChanged<String?> onChanged;
  final String label;

  /// Slips and the shop's QR are pictures only (JPEG or PNG), not PDF.
  final bool imagesOnly;

  // ▸ ตรวจรูปก่อนส่ง ถ้าใช้ไม่ได้ให้ throw PosError
  /// Looks at the picture before it is sent; throws a [PosError] to refuse it.
  final Future<void> Function(Uint8List data)? check;

  /// Where the picture comes from; the camera or the gallery when null.
  /// Tests give their own.
  final Future<Uint8List?> Function(ImageSource source)? picker;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<EvidenceField> createState() => _EvidenceFieldState();
}

class _EvidenceFieldState extends State<EvidenceField> {
  // ▸ bytes = รูปที่แนบอยู่ตอนนี้ (ส่งสำเร็จแล้ว)
  /// The picture that is attached now (its id was given to the page).
  Uint8List? bytes;

  // ▸ waiting = รูปที่เลือกแล้วแต่ส่งไม่สำเร็จ เก็บไว้ส่งซ้ำได้โดยไม่ต้องถ่ายใหม่
  /// A picture that was chosen and did not go: kept so that it can be sent
  /// again without taking it anew.
  Uint8List? waiting;
  // ▸ uploading = กำลังส่งรูปอยู่หรือไม่
  bool uploading = false;
  // ▸ checking = กำลังตรวจรูปก่อนส่ง
  bool checking = false;
  // ▸ ส่งรูปไม่สำเร็จหรือไม่
  bool get failed => waiting != null && !uploading;

  // ▸ เอารูปมาจากกล้องหรือคลังรูป
  Future<Uint8List?> _take(ImageSource source) async {
    if (widget.picker != null) return widget.picker!(source);
    final file = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 70,
    );
    return file?.readAsBytes();
  }

  // ▸ ตรวจรูปก่อนส่ง ระหว่างนั้นเลือกรูปอื่นไม่ได้
  Future<void> _check(Uint8List data) async {
    final check = widget.check;
    if (check == null) return;
    setState(() => checking = true);
    try {
      await check(data);
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  // ▸ เลือกรูปแล้วส่ง
  Future<void> pick(ImageSource source) async {
    try {
      final data = await _take(source);
      if (data == null || !mounted) return;
      await _check(data);
      if (mounted) await send(data);
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  Future<void> pickFile() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: [
          widget.imagesOnly
              ? const XTypeGroup(
                  label: 'JPEG PNG',
                  extensions: ['jpg', 'jpeg', 'png'],
                  mimeTypes: ['image/jpeg', 'image/png'],
                )
              : const XTypeGroup(
                  label: 'JPEG PNG PDF',
                  extensions: ['jpg', 'jpeg', 'png', 'pdf'],
                  mimeTypes: ['image/jpeg', 'image/png', 'application/pdf'],
                ),
        ],
      );
      if (file == null || !mounted) return;
      if (await file.length() > 5 * 1024 * 1024) {
        throw const PosError('แนบไฟล์ไม่เกิน 5 MB');
      }
      final data = await file.readAsBytes();
      if (widget.imagesOnly && evidencePdf(data)) {
        throw const PosError('ต้องเป็นรูป JPEG หรือ PNG เท่านั้น');
      }
      await _check(data);
      if (mounted) await send(data);
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ ส่งรูปขึ้นเซิร์ฟเวอร์
  // ▸ ↳ รับ: ไบต์ของรูป | ส่งผ่าน store.uploadEvidence แล้วแจ้งรหัสรูปให้หน้าที่ใช้
  Future<void> send(Uint8List data) async {
    setState(() {
      uploading = true;
      waiting = data;
    });
    evidenceBusy.value = true;
    try {
      final id = await widget.store.uploadEvidence(data);
      if (!mounted) return;
      setState(() {
        bytes = data;
        waiting = null;
      });
      widget.onChanged(id);
    } catch (e) {
      if (mounted) toast(context, e);
    } finally {
      evidenceBusy.value = false;
      if (mounted) setState(() => uploading = false);
    }
  }

  // ▸ เอารูปออก
  void remove() {
    setState(() {
      bytes = null;
      waiting = null;
    });
    widget.onChanged(null);
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    // The page went away mid-upload: nothing is left waiting for it.
    if (uploading) evidenceBusy.value = false;
    super.dispose();
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (bytes != null && evidencePdf(bytes!))
              TextButton.icon(
                onPressed: () =>
                    saveFile(bytes!, 'หลักฐาน.pdf', 'application/pdf'),
                icon: const Icon(Icons.picture_as_pdf),
                label: const Text('ดาวน์โหลด PDF'),
              )
            else if (bytes != null)
              // Tap the small picture to see it large before saving.
              InkWell(
                key: const Key('evidence-view'),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => Dialog(
                    child: InteractiveViewer(child: Image.memory(bytes!)),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    bytes!,
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                  ),
                ),
              )
            else
              const Icon(Icons.receipt_outlined, color: muted),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                uploading
                    ? 'กำลังส่งรูป… รอสักครู่'
                    : failed && bytes != null
                    ? 'รูปใหม่ส่งไม่สำเร็จ ขณะนี้ยังแนบรูปเดิม'
                    : failed
                    ? 'ส่งรูปไม่สำเร็จ ยังไม่มีรูปแนบ'
                    : bytes == null
                    ? widget.label
                    : evidencePdf(bytes!)
                    ? 'แนบ PDF แล้ว กดปุ่มเพื่อดาวน์โหลด'
                    : 'แนบรูปแล้ว แตะรูปเพื่อดู',
                key: const Key('evidence-state'),
                style: TextStyle(color: failed ? amber : null),
              ),
            ),
          ],
        ),
        // Each button says what it does: a bare symbol would be guessed.
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              key: const Key('evidence-camera'),
              onPressed: uploading || checking
                  ? null
                  : () => pick(ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: Text(bytes == null ? 'ถ่ายรูป' : 'ถ่ายรูปใหม่'),
            ),
            TextButton.icon(
              key: const Key('evidence-gallery'),
              onPressed: uploading || checking
                  ? null
                  : () => pick(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('เลือกรูปในเครื่อง'),
            ),
            // Pictures only (slip, shop QR): two buttons, take or choose.
            // The file button is for PDF evidence; for pictures it opened
            // nearly the same list as the one above, without shrinking them.
            if (!widget.imagesOnly)
              TextButton.icon(
                key: const Key('evidence-file'),
                onPressed: uploading || checking ? null : pickFile,
                icon: const Icon(Icons.attach_file),
                label: const Text('เลือกไฟล์ JPEG PNG หรือ PDF'),
              ),
            if (bytes != null && !uploading && !checking)
              TextButton.icon(
                key: const Key('evidence-remove'),
                onPressed: remove,
                icon: const Icon(Icons.close),
                label: const Text('เอารูปออก'),
              ),
          ],
        ),
        // The picture did not go: send the same one again, or settle for
        // what is attached, in words.
        if (failed)
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                key: const Key('evidence-retry'),
                onPressed: () => send(waiting!),
                child: const Text('ลองส่งรูปนี้อีกครั้ง'),
              ),
              TextButton(
                key: const Key('evidence-keep'),
                onPressed: () => setState(() => waiting = null),
                child: Text(bytes != null ? 'ใช้รูปเดิม' : 'ไม่แนบรูป'),
              ),
            ],
          ),
      ],
    ),
  );
}

// ▸ ดึงรูปหลักฐานมาแสดงในกล่อง
Future<void> showEvidence(
  BuildContext context,
  PosStore store,
  String id,
) async {
  try {
    final bytes = Uint8List.fromList(await store.evidence(id));
    if (!context.mounted) return;
    if (evidencePdf(bytes)) {
      await saveFile(bytes, 'หลักฐาน.pdf', 'application/pdf');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (c) =>
          Dialog(child: InteractiveViewer(child: Image.memory(bytes))),
    );
  } catch (e) {
    if (context.mounted) toast(context, e);
  }
}

// ▸ ━━ ส่วน: Loader — โหลดข้อมูลแล้วแสดงผล ━━
// ▸ Loader<T> เป็น StatefulWidget แบบ generic: ถืองานโหลด (Future) ของข้อมูลชนิด T และเริ่มงานใหม่เมื่อสั่ง reload
/// Loads data once and on demand; shows an error with retry.
class Loader<T> extends StatefulWidget {
  const Loader({
    super.key,
    required this.load,
    required this.builder,
    this.watch,
  });
  final Future<T> Function() load;
  final PosStore? watch;
  final Widget Function(BuildContext, T, VoidCallback reload) builder;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  // ▸ future = งานโหลดข้อมูลที่กำลังทำหรือทำเสร็จแล้ว
  late Future<T> future = widget.load();
  Json? snapshot;
  @override
  void initState() {
    super.initState();
    snapshot = widget.watch?.data;
    widget.watch?.addListener(changed);
  }

  @override
  void didUpdateWidget(covariant Loader<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.watch != widget.watch) {
      oldWidget.watch?.removeListener(changed);
      snapshot = widget.watch?.data;
      widget.watch?.addListener(changed);
      reload();
    }
  }

  void changed() {
    final store = widget.watch;
    if (!mounted || store == null) return;
    if (identical(snapshot, store.data)) {
      // pending/สิทธิ์เปลี่ยนให้ปุ่มวาดใหม่ แต่ไม่โหลดข้อมูลซ้ำ
      setState(() {});
      return;
    }
    snapshot = store.data;
    if (store.user != null) reload();
  }

  Future<void> refreshData() async {
    if (!mounted) return;
    final next = widget.load();
    setState(() {
      future = next;
    });
    // FutureBuilder แสดงข้อผิดพลาด ไม่ปล่อย error ของการรีเฟรชค้างนอกหน้า
    try {
      await next;
    } catch (_) {}
  }

  void reload() => unawaited(refreshData());
  @override
  void dispose() {
    widget.watch?.removeListener(changed);
    super.dispose();
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: future,
    builder: (context, snap) {
      if (snap.hasError) {
        return EmptyState(
          'เปิดข้อมูลไม่สำเร็จ',
          '${snap.error}',
          icon: Icons.cloud_off,
          action: TextButton(onPressed: reload, child: const Text('ลองใหม่')),
        );
      }
      if (!snap.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      return RefreshIndicator(
        onRefresh: refreshData,
        child: widget.builder(context, snap.data as T, reload),
      );
    },
  );
}

// ---------------------------------------------------------------- Exchange
