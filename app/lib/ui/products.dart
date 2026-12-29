// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   เพิ่มและแก้สินค้า: ชื่อ ราคา ไซซ์และสี หมวด จุดเตือน บาร์โค้ดจากโรงงาน และรูปสินค้า
// │ ■ ใครใช้
// │   พนักงานแก้ได้บางส่วน ราคาต้องให้ผู้จัดการยืนยันก่อนจึงขายได้
// │ ■ ขั้นตอนหลัก
// │   เพิ่ม: ProductFormPage → เลือกไซซ์หลายไซซ์ → store.createProducts (คำขอเดียว)
// │   แก้ทั้งรุ่น: ModelEditPage → store.updateModel | แก้หนึ่งสี/ไซซ์: SkuEditPage → store.updateProduct
// └────────────────────────────────────────────────────────────

// Adding and editing products: name, price, sizes and colours, category, alert points.
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../store.dart';
import 'inventory.dart';
import 'operations.dart';
import 'suppliers.dart';
import 'theme.dart';

// ▸ ━━ ส่วน: รูปสินค้า ━━
// ▸ รูปของสินค้า: รูปถ่ายถ้าร้านใส่ไว้ ไม่อย่างนั้นใช้รูปวาด เป็น StatelessWidget
/// The model's photo when the shop has added one, else the drawn picture.
class ProductPhoto extends StatelessWidget {
  const ProductPhoto(this.store, this.product, {super.key, this.size = 72});
  final PosStore store;
  // ▸ product = สินค้าที่แสดงรูป
  final Json product;
  // ▸ size = ขนาดของรูป
  final double size;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final drawn = ProductThumb('${product['name']}', size: size);
    if (product['image'] == null) return drawn;
    return FutureBuilder<Uint8List?>(
      future: store.productImage(product),
      builder: (_, photo) => photo.data == null
          ? drawn
          : ClipRRect(
              borderRadius: BorderRadius.circular(size * .2),
              child: Image.memory(
                photo.data!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => drawn,
              ),
            ),
    );
  }
}

// ▸ ให้ผู้ใช้เลือกรูปสินค้าจากกล้องหรือคลังรูป คืนไบต์ของรูปหรือ null
// ▸ ↳ รับ: context | คืน: ไบต์ของรูป หรือ null เมื่อไม่ได้เลือก
/// Asks where the photo comes from and returns it small enough to store,
/// or null when nothing was chosen.
Future<Uint8List?> pickProductPhoto(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('รูปสินค้า', style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: () => Navigator.pop(c, ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('ถ่ายรูปใหม่'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
              ),
              onPressed: () => Navigator.pop(c, ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('เลือกจากรูปในเครื่อง'),
            ),
          ],
        ),
      ),
    ),
  );
  if (source == null) return null;
  try {
    final file = await ImagePicker().pickImage(
      source: source,
      maxWidth: 900,
      maxHeight: 900,
      imageQuality: 72,
    );
    if (file == null) return null;
    return await prepareProductPhoto(await file.readAsBytes());
  } catch (_) {
    if (context.mounted) {
      toast(
        context,
        'อ่านรูปไม่ได้ ลองเลือกรูป JPG หรือ PNG จากเครื่องอีกครั้ง',
      );
    }
    return null;
  }
}

// ตรวจว่ารูปเปิดได้จริง และย่อรูปใหญ่/แปลงรูปที่เบราว์เซอร์อ่านได้เป็น PNG ก่อนส่ง
Future<Uint8List> prepareProductPhoto(Uint8List bytes) async {
  const maximumBytes = 500 * 1024;
  if (bytes.isEmpty || bytes.length > 30 * 1024 * 1024) {
    throw const PosError('อ่านรูปไม่ได้ ลองเลือกรูป JPG หรือ PNG');
  }
  try {
    final original = await ui.instantiateImageCodec(bytes);
    late int width, height;
    try {
      final frame = await original.getNextFrame();
      width = frame.image.width;
      height = frame.image.height;
      frame.image.dispose();
    } finally {
      original.dispose();
    }
    final jpeg =
        bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff;
    final png =
        bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47;
    if ((jpeg || png) &&
        bytes.length <= maximumBytes &&
        math.max(width, height) <= 900) {
      return bytes;
    }
    for (final side in [900, 720, 576, 460, 368, 294, 235]) {
      final scale = math.min(1.0, side / math.max(width, height));
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: math.max(1, (width * scale).round()),
        targetHeight: math.max(1, (height * scale).round()),
        allowUpscaling: false,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data != null && data.lengthInBytes <= maximumBytes) {
            return data.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            );
          }
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
  } catch (_) {
    throw const PosError('อ่านรูปไม่ได้ ลองเลือกรูป JPG หรือ PNG');
  }
  throw const PosError('ย่อรูปไม่สำเร็จ ลองเลือกรูปอื่น');
}

// ▸ ━━ ส่วน: หน้าสินค้าหนึ่งรุ่น (ทุกสี/ไซซ์) ━━
// ▸ หน้าของสินค้าหนึ่งรุ่น (ทุกสี/ไซซ์) เป็น StatefulWidget เพราะมีสถานะกำลังทำงาน
/// One product with all its colours and sizes: what staff look at for stock,
/// and where the manager edits, adds sizes or removes it.
class ProductPage extends StatefulWidget {
  const ProductPage({super.key, required this.store, required this.modelId});
  final PosStore store;
  // ▸ modelId = รหัสของรุ่นสินค้า
  final String modelId;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ProductPage> createState() => _ProductPageState();
}

// ▸ State ของหน้าสินค้า
class _ProductPageState extends State<ProductPage> {
  // ▸ busy = กำลังส่งคำสั่ง
  bool busy = false;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;

  // ▸ ทำงานหนึ่งอย่างพร้อมสถานะกำลังทำงาน แล้วแจ้งผล
  Future<void> run(Future<void> Function() action, String done) async {
    setState(() => busy = true);
    try {
      await action();
      if (mounted) toast(context, done);
    } catch (e) {
      if (mounted) toast(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  // ▸ เปลี่ยนรูปของสินค้า
  Future<void> changePhoto() async {
    final bytes = await pickProductPhoto(context);
    if (bytes == null || !mounted) return;
    await run(() => s.setModelImage(widget.modelId, bytes), 'เปลี่ยนรูปแล้ว');
  }

  // ▸ เอารูปที่ใช้ร่วมกันทุกสี/ไซซ์ออก (ถามยืนยันก่อน)
  Future<void> removePhoto() async {
    final ok = await confirmAction(
      context,
      'เอารูปภาพออก?',
      'รูปนี้จะถูกเอาออกจากสินค้าทุกสีและไซซ์ของรุ่นนี้ '
          'สินค้าและจำนวนคงเหลือยังอยู่ตามเดิม สามารถใส่รูปใหม่ได้ภายหลัง',
      action: 'เอารูปภาพออก',
      back: 'เก็บรูปไว้',
    );
    if (!ok || !mounted) return;
    await run(() => s.deleteModelImage(widget.modelId), 'เอารูปภาพออกแล้ว');
  }

  // ▸ ลบสินค้า (ถามยืนยันก่อน)
  Future<void> remove(List<Json> products) async {
    final left = products.fold(0, (a, p) => a + remaining(p));
    final ok = await confirmAction(
      context,
      'ลบ ${products.first['name']}?',
      '${products.length == 1 ? 'สินค้านี้' : 'สินค้านี้ทั้ง ${products.length} สี/ไซซ์'}จะหายจากหน้าขายและสต็อก'
          '${left > 0 ? ' ของที่เหลือ $left ชิ้นจะถูกตัดออกจากยอด' : ''}'
          ' บิลเก่ายังดูได้ตามเดิม ลบแล้วเรียกคืนไม่ได้',
      action: 'ลบสินค้า',
      back: 'ไม่ลบ',
    );
    if (!ok || !mounted) return;
    setState(() => busy = true);
    try {
      await s.deleteModel(widget.modelId);
      if (mounted) {
        toast(context, 'ลบสินค้าแล้ว');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        toast(context, e);
        setState(() => busy = false);
      }
    }
  }

  // ▸ ListenableBuilder วาดใหม่เมื่อข้อมูลของร้านเปลี่ยน
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (context, _) {
      final products =
          s.products.where((p) => p['model_id'] == widget.modelId).toList()
            ..sort(compareVariants);
      if (products.isEmpty) {
        return PageFrame(
          title: 'สินค้า',
          store: s,
          child: const EmptyState('ไม่พบสินค้านี้', 'อาจถูกลบไปแล้ว'),
        );
      }
      final first = products.first;
      final prices =
          products.map((p) => p['price']).whereType<int>().toSet().toList()
            ..sort();
      final total = products.fold(0, (a, p) => a + remaining(p));
      final colors = products.map(colorOf).toSet();
      final sized = products.any((p) => sizeOf(p).isNotEmpty);
      return PageFrame(
        title: 'จัดการสินค้า',
        store: s,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Panel(
              color: brand,
              child: DefaultTextStyle.merge(
                style: const TextStyle(color: Colors.white),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ProductPhoto(
                          s,
                          first,
                          size: largeText(context) ? 52 : 72,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                modelName(first),
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(color: Colors.white),
                              ),
                              Text(
                                prices.isEmpty
                                    ? 'รอผู้จัดการยืนยันราคา'
                                    : prices.length == 1
                                    ? baht(prices.first)
                                    : '${baht(prices.first)} – ${baht(prices.last)}',
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  color: cream,
                                ),
                              ),
                              if (first['category'] != null)
                                Text(
                                  'หมวด ${first['category']}',
                                  style: const TextStyle(
                                    color: Color(0xFFD8E4EE),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const Divider(color: Color(0xFF53728E), height: 24),
                    Text(
                      'ขายได้จากเชลฟ์ ${products.fold(0, (n, p) => n + s.sellableShelf(p))} ชิ้น',
                      key: const Key('model-sellable'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'ในกล่อง ${products.fold(0, (n, p) => n + (p['box'] as int))} ชิ้น · ย้ายมาเชลฟ์ก่อนขาย',
                    ),
                    const Divider(color: Color(0xFF53728E), height: 20),
                    Text(
                      products.length > 1
                          ? 'เหลือรวมทุกสี/ไซซ์ $total ชิ้น (เชลฟ์ + กล่อง)'
                          : 'เหลือรวม $total ชิ้น (เชลฟ์ + กล่อง)',
                      style: const TextStyle(
                        color: Color(0xFFD8E4EE),
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (products.any((p) => !priceReady(p)))
              const InfoNote('สินค้าใหม่รอผู้จัดการยืนยันก่อนขาย'),
            const SizedBox(height: 12),
            if (s.manager || products.any((p) => !priceReady(p)))
              OutlinedButton.icon(
                key: const Key('edit-model'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: busy
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              ModelEditPage(store: s, modelId: widget.modelId),
                        ),
                      ),
                icon: const Icon(Icons.edit_outlined),
                label: Text(
                  s.manager
                      ? (products.any((p) => !priceReady(p))
                            ? 'กำหนดและยืนยันราคา'
                            : 'แก้ชื่อ ราคา หรือหมวด')
                      : 'ใส่ราคาสินค้าใหม่',
                ),
              ),
            const SizedBox(height: 8),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: 8,
              overflowSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('add-variant'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 52),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: busy
                      ? null
                      : () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                ProductFormPage(store: s, model: first),
                          ),
                        ),
                  icon: const Icon(Icons.add),
                  label: const Text('เพิ่มสีหรือไซซ์'),
                ),
                OutlinedButton.icon(
                  key: const Key('change-photo'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 52),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: busy ? null : changePhoto,
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(
                    first['image'] == null
                        ? 'ใส่รูปสินค้า'
                        : 'เปลี่ยนรูปสินค้า',
                  ),
                ),
              ],
            ),
            if (s.manager && first['image'] != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('remove-photo'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: busy ? null : removePhoto,
                icon: const Icon(Icons.image_not_supported_outlined),
                label: const Text('เอารูปภาพออก'),
              ),
            ],
            for (final color in colors) ...[
              SectionLabel(
                colors.length > 1
                    ? (color.isEmpty ? 'ไม่ระบุสี' : 'สี$color')
                    : sized
                    ? 'เลือกไซซ์เพื่อรับเข้าหรือย้ายสินค้า'
                    : 'ของที่เหลือ',
              ),
              for (final p in products.where((p) => colorOf(p) == color))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    color: Colors.white,
                    child: InkWell(
                      key: Key('sku-${p['id']}'),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => SkuPage(store: s, id: p['id']),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 12, 10, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    // A product with no colour or size
                                    // is told apart by nothing but its name.
                                    sizeOf(p).isEmpty
                                        ? (colorOf(p).isEmpty
                                              ? '${p['name']}'
                                              : colorOf(p))
                                        : colors.length == 1
                                        ? 'ไซซ์ ${sizeOf(p)}'
                                        : variantLabel(p),
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    dotted([
                                      if (s.sellableShelf(p) != p['shelf'])
                                        'เชลฟ์ ${p['shelf']}'
                                            '${shelfLow(p) ? ' (ใกล้หมด)' : ''}'
                                      else if (!needsOpening(p) &&
                                          p['shelf'] == 0)
                                        'เชลฟ์หมด'
                                      else if (shelfLow(p))
                                        'เชลฟ์ใกล้หมด',
                                      'กล่อง ${p['box']}'
                                          '${!needsOpening(p) && p['box'] == 0
                                              ? ' (หมด)'
                                              : boxLow(p)
                                              ? ' (ใกล้หมด)'
                                              : ''}',
                                    ]),
                                    style: TextStyle(
                                      color: lowStock(p) ? amber : muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: s.sellableShelf(p) > 0
                                    ? successTint
                                    : warningTint,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    s.sellableShelf(p) == p['shelf']
                                        ? 'ขายได้จากเชลฟ์'
                                        : 'ขายได้',
                                    style: const TextStyle(fontSize: 15),
                                  ),
                                  Text(
                                    '${s.sellableShelf(p)} ชิ้น',
                                    key: Key('sellable-${p['id']}'),
                                    style: TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w700,
                                      color: s.sellableShelf(p) > 0
                                          ? green
                                          : amber,
                                    ),
                                  ),
                                  Text(
                                    needsOpening(p)
                                        ? 'ตรวจยอดตั้งต้น'
                                        : remaining(p) == 0
                                        ? 'สินค้าหมด'
                                        : 'รวม ${remaining(p)} ชิ้น',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      color: muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right, color: brand),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
            ...[
              const SizedBox(height: 16),
              TextButton.icon(
                key: const Key('delete-model'),
                style: TextButton.styleFrom(
                  foregroundColor: dangerInk,
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: busy ? null : () => remove(products),
                icon: const Icon(Icons.delete_outline),
                label: const Text('ลบสินค้านี้'),
              ),
            ],
          ],
        ),
      );
    },
  );
}

// ▸ ━━ ส่วน: ตัวเลือกหมวดสินค้า ━━
// ▸ ตัวเลือกหมวดสินค้า เป็น StatelessWidget เพราะค่าที่เลือกเก็บอยู่ที่หน้าที่ใช้มัน
/// The product's category: one tap on a category the shop already uses,
/// or "หมวดใหม่" to name another. Tapping the chosen one again clears it.
class CategoryPicker extends StatelessWidget {
  const CategoryPicker({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });
  // ▸ options = หมวดที่มีให้เลือก
  final List<String> options;
  // ▸ value = หมวดที่เลือกอยู่
  final String value;
  // ▸ onChanged = ฟังก์ชันเมื่อเลือกหมวดใหม่
  final ValueChanged<String> onChanged;
  // ▸ enabled = แก้ได้หรือไม่
  final bool enabled;

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    bool same(String a, String b) => a.toLowerCase() == b.toLowerCase();
    final all = [
      ...options,
      if (value.isNotEmpty && !options.any((o) => same(o, value))) value,
    ];
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final c in all)
          ChoiceChip(
            key: Key('pick-category-$c'),
            label: Text(c),
            selected: same(c, value),
            showCheckmark: false,
            selectedColor: brand,
            labelStyle: TextStyle(
              fontSize: 17,
              color: same(c, value) ? Colors.white : ink,
            ),
            onSelected: enabled ? (on) => onChanged(on ? c : '') : null,
          ),
        ActionChip(
          key: const Key('new-category'),
          avatar: const Icon(Icons.add, size: 18, color: brand),
          label: const Text(
            'หมวดใหม่',
            style: TextStyle(fontSize: 17, color: brand),
          ),
          onPressed: !enabled
              ? null
              : () async {
                  final name = await showDialog<String>(
                    context: context,
                    builder: (_) => const _CategoryNameDialog(),
                  );
                  if (name != null && name.isNotEmpty) onChanged(name);
                },
        ),
      ],
    );
  }
}

// ▸ กล่องตั้งชื่อหมวดใหม่ เป็น StatefulWidget เพราะมีช่องกรอก
class _CategoryNameDialog extends StatefulWidget {
  const _CategoryNameDialog();
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<_CategoryNameDialog> createState() => _CategoryNameDialogState();
}

// ▸ State ของกล่องตั้งชื่อหมวด
class _CategoryNameDialogState extends State<_CategoryNameDialog> {
  // ▸ name = ตัวควบคุมช่องชื่อหมวด
  final name = TextEditingController();
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  // ▸ ปิดกล่องและส่งชื่อหมวดกลับ
  void done() => Navigator.pop(context, name.text.trim());
  // ▸ AlertDialog = กล่องโต้ตอบกลางจอ
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('หมวดใหม่'),
    content: TextField(
      key: const Key('category-name'),
      controller: name,
      autofocus: true,
      maxLength: 40,
      onSubmitted: (_) => done(),
      decoration: const InputDecoration(
        labelText: 'ชื่อหมวด',
        hintText: 'เช่น อุปกรณ์กีฬา',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('กลับไปก่อน'),
      ),
      FilledButton(
        key: const Key('category-ok'),
        onPressed: done,
        child: const Text('ใช้หมวดนี้'),
      ),
    ],
  );
}

// ▸ แถบปุ่มบันทึกพร้อมข้อความผิดพลาด เป็น StatelessWidget
/// The save button of a form with what is wrong said right above it, so the
/// message is seen without scrolling to the end of the form.
class _SaveBar extends StatelessWidget {
  const _SaveBar({required this.error, required this.button, this.reason});
  // ▸ error = ข้อความผิดพลาดที่แสดงเหนือปุ่ม
  final String? error;

  // ▸ reason = เหตุผลที่ปุ่มกดไม่ได้
  /// Why the button is greyed out, when it is.
  final String? reason;
  // ▸ button = ปุ่มบันทึก
  final Widget button;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            error!,
            key: const Key('form-error'),
            style: const TextStyle(
              color: dangerInk,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      WhyNot(reason: reason, child: button),
    ],
  );
}

// ▸ _commonSizes = ไซซ์ที่ใช้บ่อย ให้แตะเลือก
/// Sizes most clothing uses; anything else is typed.
const _commonSizes = ['S', 'M', 'L', 'XL', '2XL', 'ฟรีไซซ์'];

// ▸ ━━ ส่วน: แบบฟอร์มเพิ่มสินค้า ━━
// ▸ แบบฟอร์มเพิ่มสินค้าใหม่หรือเพิ่มสี/ไซซ์ เป็น StatefulWidget เพราะเป็นแบบฟอร์ม
/// New product in one short form: name, price, whether it comes in sizes,
/// and optionally a colour and a category. The server gives every
/// size its own code. With [model] it adds colours or sizes to that product
/// instead.
class ProductFormPage extends StatefulWidget {
  const ProductFormPage({super.key, required this.store, this.model});
  final PosStore store;

  // ▸ model = สินค้าเดิมที่จะเพิ่มสี/ไซซ์ (null = สินค้าใหม่)
  /// Any item of the product that gets more colours or sizes.
  final Json? model;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ProductFormPage> createState() => _ProductFormPageState();
}

// ▸ State ของแบบฟอร์มสินค้า; FormMemory จำค่าตั้งต้นเพื่อเตือนก่อนออก
class _ProductFormPageState extends State<ProductFormPage> with FormMemory {
  // ▸ ค่าทั้งหมดของฟอร์มเป็นข้อความเดียว ใช้เทียบว่ามีการแก้ที่ยังไม่บันทึก
  @override
  String get held => [
    name.text,
    price.text,
    color.text,
    other.text,
    threshold.text,
    boxThreshold.text,
    sizes.join(','),
    sized,
    category,
    supplier?['id'],
    photo != null,
  ].join('\u0001');

  // ▸ ไซซ์ที่ยังพิมพ์ค้างในช่อง "ไซซ์อื่น" (ถ้าเป็นไซซ์ใหม่)
  /// The size still in the "other size" field, when it is a new one.
  String? get _typedSize {
    final v = other.text.trim();
    return v.isEmpty || sizes.any((x) => x.toLowerCase() == v.toLowerCase())
        ? null
        : v;
  }

  // ▸ จำนวนไซซ์ที่จะถูกบันทึก
  /// How many sizes a save makes: the chosen ones and the one being typed.
  int get _willSave => sizes.length + (_typedSize == null ? 0 : 1);

  // ▸ name = ตัวควบคุมช่องชื่อสินค้า
  late final name = TextEditingController(text: widget.model?['name'] ?? '');
  // ▸ price = ตัวควบคุมช่องราคา
  late final price = TextEditingController(
    text: widget.model == null ? '' : plainMoney(widget.model!['price']),
  );
  // ▸ color, other = ตัวควบคุมช่องสี และช่องไซซ์อื่น ๆ
  final color = TextEditingController(), other = TextEditingController();

  // ▸ threshold = ตัวควบคุมช่องจุดเตือนของใกล้หมด
  // The shelf and the box each have an alert point; more sizes of a product
  // start with the numbers it already uses.
  late final threshold = TextEditingController(
        text: '${widget.model?['threshold'] ?? 3}',
      ),
      boxThreshold = TextEditingController(
        text: '${widget.model?['box_threshold'] ?? 3}',
      );
  // ▸ sizes = ไซซ์ที่เลือก
  final sizes = <String>[];

  // ▸ existing = สี/ไซซ์ที่สินค้านี้มีอยู่แล้ว
  /// What the product already has, when colours or sizes are being added.
  late final existing = [
    if (widget.model != null)
      for (final p in widget.store.products)
        if (p['model_id'] == widget.model!['model_id']) p,
  ];

  // ▸ sized = สินค้านี้มีไซซ์หรือไม่
  /// Clothing comes in sizes; a ball or a belt does not.
  late bool sized =
      existing.isEmpty || existing.any((p) => sizeOf(p).isNotEmpty);
  // ▸ category = หมวดที่เลือก
  String category = '';
  // ▸ supplier = บริษัทของสินค้า {id, name} (null = ไม่ระบุ)
  Json? supplier;
  // ▸ photo = รูปที่เลือก (ไบต์)
  Uint8List? photo;
  // ▸ saving = กำลังบันทึก
  bool saving = false;
  // ▸ error = ข้อความผิดพลาด
  String? error;
  // ▸ ชื่อย่อของ store และโหมดเพิ่มสี/ไซซ์ให้สินค้าเดิม
  PosStore get s => widget.store;
  bool get adding => widget.model != null;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    for (final c in [name, price, color, other, threshold, boxThreshold]) {
      c.dispose();
    }
    super.dispose();
  }

  // ▸ errorAt = ผิดที่ช่องไหน
  /// The field [error] is about ('name', 'price'): said there as well as
  /// above the save button, which can be a screen away from the field.
  String? errorAt;

  // ▸ ล้างข้อผิดพลาดเมื่อผู้ใช้แก้ช่องกรอก
  void touched() {
    if (error != null) {
      setState(() {
        error = null;
        errorAt = null;
      });
    }
  }

  // ▸ เพิ่มไซซ์ที่พิมพ์ในช่อง "ไซซ์อื่น" ลงในรายการ
  void addOther() {
    final v = other.text.trim();
    if (v.isEmpty) return;
    setState(() {
      error = null;
      if (!sizes.any((x) => x.toLowerCase() == v.toLowerCase())) sizes.add(v);
      other.clear();
    });
  }

  // ▸ ตรวจช่องกรอกแล้วบันทึกสินค้า
  // ▸ ↳ ขั้นตอน: ตรวจชื่อ ราคา และไซซ์ → store.createProducts → ปิดหน้า
  Future<void> save() async {
    if (sized) addOther();
    final cents = parseMoney(price.text);
    final alert = int.tryParse(threshold.text.trim());
    final boxAlert = int.tryParse(boxThreshold.text.trim());
    final shade = optionText(color.text);
    final made = sized ? sizes : [''];
    bool same(String a, String b) => a.toLowerCase() == b.toLowerCase();
    final clash = made.any(
      (size) => existing.any(
        (p) => same(colorOf(p), shade) && same(sizeOf(p), optionText(size)),
      ),
    );
    final problem = name.text.trim().isEmpty
        ? 'ใส่ชื่อสินค้า'
        : s.manager && (cents == null || cents <= 0)
        ? 'ใส่ราคาขายเป็นตัวเลข เช่น 180'
        : sized && sizes.isEmpty
        ? 'เลือกไซซ์อย่างน้อยหนึ่งไซซ์ หรือแตะ “ไม่มีไซซ์”'
        : clash && !sized && shade.isEmpty
        ? 'ใส่สีที่จะเพิ่ม'
        : clash
        ? 'มีสีและไซซ์นี้อยู่แล้ว'
        : alert == null || alert < 0 || boxAlert == null || boxAlert < 0
        ? 'จำนวนที่เตือนต้องเป็นตัวเลข'
        : null;
    if (problem != null) {
      return setState(() {
        error = problem;
        errorAt = name.text.trim().isEmpty
            ? 'name'
            : cents == null || cents <= 0
            ? 'price'
            : null;
      });
    }
    setState(() {
      saving = true;
      error = null;
      errorAt = null;
    });
    try {
      final made = await s.createProducts({
        'name': name.text.trim(),
        if (s.manager) 'price': cents,
        if (!s.manager && adding) 'source_product_id': widget.model!['id'],
        'threshold': alert,
        'box_threshold': boxAlert,
        'model_id': ?widget.model?['model_id'],
        if (!adding && category.isNotEmpty) 'category': category,
        if (!adding && supplier != null) 'supplier_id': supplier!['id'],
        'variants': [
          for (final size in sized ? sizes : [''])
            {'color': shade, 'size': optionText(size)},
        ],
      });
      // The product exists now; a photo that fails to upload can be added
      // again from its page.
      if (photo != null) {
        try {
          await s.setModelImage(made['model_id'], photo!);
        } catch (_) {
          if (mounted) toast(context, 'บันทึกสินค้าแล้ว แต่ใส่รูปไม่สำเร็จ');
        }
      }
      if (mounted) Navigator.pop(context, made);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          saving = false;
        });
      }
    }
  }

  // ▸ PopScope กันการย้อนกลับระหว่างกำลังบันทึก
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: PageFrame(
      busy: saving,
      unsavedNow: () => changed,
      title: adding ? 'เพิ่มสีหรือไซซ์' : 'เพิ่มสินค้า',
      store: s,
      bottom: _SaveBar(
        error: error,
        reason: saving ? null : saveBlocked(s),
        button: FilledButton(
          key: const Key('save-product'),
          onPressed: saving || !s.online || s.pending != null ? null : save,
          // A size typed in "ไซซ์อื่น" and not yet added is saved as well, so
          // it is counted here and named under the field.
          child: Text(
            saving
                ? 'กำลังบันทึก…'
                : sized && _willSave > 1
                ? 'บันทึก $_willSave ไซซ์'
                : 'บันทึกสินค้า',
          ),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (adding)
            Panel(
              child: Row(
                children: [
                  ProductPhoto(s, widget.model!, size: 64),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      '${widget.model!['name']}\n${baht(widget.model!['price'])}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            TextField(
              key: const Key('product-name'),
              controller: name,
              enabled: !saving,
              onChanged: (_) => touched(),
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'ชื่อสินค้า',
                hintText: 'เช่น เสื้อนักเรียนชาย',
                errorText: errorAt == 'name' ? error : null,
              ),
            ),
            const SizedBox(height: 14),
            if (!s.manager)
              const InfoNote(
                'บันทึกสินค้าและไซซ์ได้ รอผู้จัดการกำหนดและยืนยันราคาก่อนขาย',
              )
            else
              TextField(
                key: const Key('product-price'),
                controller: price,
                enabled: !saving,
                onChanged: (_) => touched(),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: 'ราคาขาย (บาท)',
                  prefixText: '฿ ',
                  errorText: errorAt == 'price' ? error : null,
                ),
              ),
          ],
          const SectionLabel('สินค้านี้มีไซซ์ไหม'),
          SegmentedButton<bool>(
            key: const Key('has-sizes'),
            segments: const [
              ButtonSegment(value: true, label: Text('มีไซซ์')),
              ButtonSegment(value: false, label: Text('ไม่มีไซซ์')),
            ],
            selected: {sized},
            onSelectionChanged: saving
                ? null
                : (v) => setState(() {
                    error = null;
                    sized = v.first;
                  }),
          ),
          if (sized) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final size in {..._commonSizes, ...sizes})
                  FilterChip(
                    key: Key('size-chip-$size'),
                    label: Text(size),
                    selected: sizes.contains(size),
                    showCheckmark: false,
                    selectedColor: brand,
                    labelStyle: TextStyle(
                      fontSize: 17,
                      color: sizes.contains(size) ? Colors.white : ink,
                    ),
                    onSelected: saving
                        ? null
                        : (on) => setState(() {
                            error = null;
                            on ? sizes.add(size) : sizes.remove(size);
                          }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('other-size'),
                    controller: other,
                    enabled: !saving,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => addOther(),
                    decoration: InputDecoration(
                      labelText: 'ไซซ์อื่น',
                      hintText: 'เช่น 36 หรือ เบอร์ 5',
                      helperMaxLines: 3,
                      helperText: _typedSize == null
                          ? null
                          : 'ไซซ์ $_typedSize ที่พิมพ์ค้างไว้จะถูกบันทึกด้วย',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: saving ? null : addOther,
                  child: const Text('เพิ่ม'),
                ),
              ],
            ),
          ] else
            const InfoNote(
              'เหมาะกับอุปกรณ์กีฬา กระเป๋า เข็มขัด และของที่มีแบบเดียว',
            ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('product-color'),
            controller: color,
            enabled: !saving,
            onChanged: (_) => touched(),
            decoration: const InputDecoration(
              labelText: 'สี (เว้นว่างได้)',
              hintText: 'เช่น ขาว',
            ),
          ),
          if (!adding) ...[
            // The names in the companies' lists are their own model codes:
            // the company tells "L-105" apart on labels and in lists.
            const SectionLabel('บริษัท (เว้นว่างได้)'),
            SupplierChoice(
              store: s,
              value: supplier,
              enabled: !saving,
              onChanged: (v) => setState(() => supplier = v),
            ),
            const SectionLabel('หมวดหมู่ (เว้นว่างได้)'),
            CategoryPicker(
              options: s.categories,
              value: category,
              enabled: !saving,
              onChanged: (v) => setState(() => category = v),
            ),
            const SectionLabel('รูปสินค้า (ใส่ทีหลังได้)'),
            Row(
              children: [
                if (photo != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 14),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(
                        photo!,
                        width: 72,
                        height: 72,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('pick-photo'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: saving
                        ? null
                        : () async {
                            final bytes = await pickProductPhoto(context);
                            if (bytes != null && mounted) {
                              setState(() => photo = bytes);
                            }
                          },
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: Text(photo == null ? 'ใส่รูป' : 'เปลี่ยนรูป'),
                  ),
                ),
              ],
            ),
          ],
          // Rarely changed: most shops are fine being warned at 5 pieces.
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(top: 6, bottom: 8),
              maintainState: true,
              title: const Text(
                'ตั้งค่าเพิ่มเติม',
                style: TextStyle(fontSize: 17, color: brand),
              ),
              children: [
                TextField(
                  key: const Key('product-threshold'),
                  controller: threshold,
                  enabled: !saving,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'เตือนเมื่อเชลฟ์เหลือไม่เกิน (ชิ้น)',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const Key('product-box-threshold'),
                  controller: boxThreshold,
                  enabled: !saving,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'เตือนเมื่อกล่องเหลือไม่เกิน (ชิ้น)',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

// ▸ ━━ ส่วน: หน้าแก้ทั้งรุ่น ━━
// ▸ หน้าแก้ทั้งรุ่น (ชื่อ ราคา จุดเตือน หมวด ของทุกสี/ไซซ์) เป็น StatefulWidget เพราะเป็นแบบฟอร์ม
/// Name, price, alert point and category of a product, applied to all its
/// sizes.
class ModelEditPage extends StatefulWidget {
  const ModelEditPage({super.key, required this.store, required this.modelId});
  final PosStore store;
  // ▸ modelId = รหัสของรุ่นที่แก้
  final String modelId;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ModelEditPage> createState() => _ModelEditPageState();
}

// ▸ State ของหน้าแก้ทั้งรุ่น
class _ModelEditPageState extends State<ModelEditPage> with FormMemory {
  // ▸ ค่าทั้งหมดของฟอร์มเป็นข้อความเดียว ใช้เทียบว่ามีการแก้ที่ยังไม่บันทึก
  @override
  String get held => [
    name.text,
    price.text,
    threshold.text,
    boxThreshold.text,
    category,
    supplier?['id'],
  ].join('\u0001');

  // ▸ items = ทุกสี/ไซซ์ของรุ่นนี้
  late final items = widget.store.products
      .where((p) => p['model_id'] == widget.modelId)
      .toList();
  // ▸ ค่าของช่องหนึ่งเมื่อทุกสี/ไซซ์มีค่าเดียวกัน (ต่างกัน = null)
  T? shared<T>(String field) =>
      items.every((p) => p[field] == items.first[field])
      ? items.first[field] as T?
      : null;
  // ▸ name = ตัวควบคุมช่องชื่อ
  late final name = TextEditingController(text: '${items.first['name']}');
  // ▸ price = ตัวควบคุมช่องราคา (เว้นว่างเมื่อแต่ละไซซ์ราคาต่างกัน)
  // Left empty when sizes differ, so saving does not flatten them by accident.
  late final price = TextEditingController(
    text: shared<int>('price') == null ? '' : plainMoney(shared<int>('price')!),
  );
  // ▸ threshold = ตัวควบคุมช่องจุดเตือนของเชลฟ์
  late final threshold = TextEditingController(
    text: '${shared<int>('threshold') ?? ''}',
  );
  // ▸ boxThreshold = ตัวควบคุมช่องจุดเตือนของกล่อง
  late final boxThreshold = TextEditingController(
    text: '${shared<int>('box_threshold') ?? ''}',
  );
  // ▸ category = หมวดของรุ่น
  late String category = '${items.first['category'] ?? ''}';
  // ▸ supplier = บริษัทของรุ่น {id, name} (null = ไม่ระบุ)
  late Json? supplier = items.first['supplier_id'] == null
      ? null
      : {'id': items.first['supplier_id'], 'name': items.first['supplier']};
  // ▸ saving = กำลังบันทึก
  bool saving = false;
  // ▸ error = ข้อความผิดพลาด
  String? error;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    for (final c in [name, price, threshold, boxThreshold]) {
      c.dispose();
    }
    super.dispose();
  }

  // ▸ nameError, priceError = ข้อความผิดพลาดใต้ช่องชื่อและช่องราคา
  /// What is wrong with the name and with the price, said at each field.
  String? nameError, priceError;

  // ▸ ตรวจช่องกรอกแล้วบันทึกการแก้ทั้งรุ่น
  Future<void> save() async {
    final cents = price.text.trim().isEmpty ? null : parseMoney(price.text);
    final alert = threshold.text.trim().isEmpty
        ? null
        : int.tryParse(threshold.text.trim());
    final boxAlert = boxThreshold.text.trim().isEmpty
        ? null
        : int.tryParse(boxThreshold.text.trim());
    setState(() {
      nameError = name.text.trim().isEmpty ? 'ใส่ชื่อสินค้า' : null;
      priceError = price.text.trim().isNotEmpty && (cents == null || cents <= 0)
          ? 'ใส่ราคาเป็นตัวเลข เช่น 180'
          : null;
      error = null;
    });
    if (nameError != null || priceError != null) return;
    if ((threshold.text.trim().isNotEmpty && (alert == null || alert < 0)) ||
        (boxThreshold.text.trim().isNotEmpty &&
            (boxAlert == null || boxAlert < 0))) {
      return setState(() => error = 'จำนวนที่เตือนต้องเป็นตัวเลข');
    }
    final changes = <String, dynamic>{
      if (widget.store.manager && name.text.trim() != items.first['name'])
        'name': name.text.trim(),
      if (cents != null &&
          (cents != shared<int>('price') ||
              (widget.store.manager && items.any((p) => !priceReady(p)))))
        'price': cents,
      if (widget.store.manager &&
          alert != null &&
          alert != shared<int>('threshold'))
        'threshold': alert,
      if (widget.store.manager &&
          boxAlert != null &&
          boxAlert != shared<int>('box_threshold'))
        'box_threshold': boxAlert,
      if (widget.store.manager &&
          category != '${items.first['category'] ?? ''}')
        'category': category,
      if (widget.store.manager && supplier?['id'] != items.first['supplier_id'])
        'supplier_id': supplier?['id'],
    };
    if (changes.isEmpty) return Navigator.pop(context);
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.store.updateModel(widget.modelId, changes);
      if (mounted) {
        toast(context, 'บันทึกแล้ว');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          saving = false;
        });
      }
    }
  }

  // ▸ PopScope กันการย้อนกลับระหว่างกำลังบันทึก
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: PageFrame(
      busy: saving,
      unsavedNow: () => changed,
      title: 'แก้ไขสินค้า',
      store: widget.store,
      bottom: _SaveBar(
        error: error,
        reason: saving ? null : saveBlocked(widget.store),
        button: FilledButton(
          key: const Key('save-model'),
          onPressed:
              saving || !widget.store.online || widget.store.pending != null
              ? null
              : save,
          child: Text(saving ? 'กำลังบันทึก…' : 'บันทึก'),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            key: const Key('model-name'),
            controller: name,
            enabled: !saving && widget.store.manager,
            decoration: InputDecoration(
              labelText: 'ชื่อสินค้า',
              errorText: nameError,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('model-price'),
            controller: price,
            enabled: !saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'ราคาขาย (บาท)',
              prefixText: '฿ ',
              helperText: items.any((p) => !priceReady(p))
                  ? (widget.store.manager
                        ? 'ใส่ราคาแล้วบันทึก เพื่อยืนยันให้ขายได้ทุกสีและไซซ์ของสินค้านี้'
                        : 'ราคาที่ใส่รอผู้จัดการยืนยันก่อนขาย')
                  : shared<int>('price') == null
                  ? 'แต่ละไซซ์ราคาไม่เท่ากัน ใส่ตัวเลขถ้าจะให้เท่ากันทุกไซซ์'
                  : items.length > 1
                  ? 'ใช้กับทุกสีและไซซ์ของสินค้านี้'
                  : null,
              helperMaxLines: 2,
              errorText: priceError,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('model-threshold'),
            controller: threshold,
            enabled: !saving && widget.store.manager,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'เตือนเมื่อเชลฟ์เหลือไม่เกิน (ชิ้น)',
            ),
          ),
          // Shown once the backend keeps a separate number for the box.
          if (items.first['box_threshold'] != null) ...[
            const SizedBox(height: 14),
            TextField(
              key: const Key('model-box-threshold'),
              controller: boxThreshold,
              enabled: !saving && widget.store.manager,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'เตือนเมื่อกล่องเหลือไม่เกิน (ชิ้น)',
              ),
            ),
          ],
          const SectionLabel('บริษัท (เว้นว่างได้)'),
          SupplierChoice(
            store: widget.store,
            value: supplier,
            enabled: !saving && widget.store.manager,
            onChanged: (v) => setState(() => supplier = v),
          ),
          const SectionLabel('หมวดหมู่ (เว้นว่างได้)'),
          CategoryPicker(
            options: widget.store.categories,
            value: category,
            enabled: !saving && widget.store.manager,
            onChanged: (v) => setState(() => category = v),
          ),
          const InfoNote('บิลที่ขายไปแล้วไม่เปลี่ยนตาม'),
        ],
      ),
    ),
  );
}

// ▸ ━━ ส่วน: หน้าแก้หนึ่งสี/ไซซ์ ━━
// ▸ หน้าแก้สี/ไซซ์เดียว (สี ไซซ์ ราคา) เป็น StatefulWidget เพราะเป็นแบบฟอร์ม
/// One colour and size: its own colour, size, price and alert point. The
/// code and the product it belongs to never change here.
class SkuEditPage extends StatefulWidget {
  const SkuEditPage({super.key, required this.store, required this.product});
  final PosStore store;
  // ▸ product = สี/ไซซ์ที่แก้
  final Json product;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<SkuEditPage> createState() => _SkuEditPageState();
}

// ▸ State ของหน้าแก้สี/ไซซ์
class _SkuEditPageState extends State<SkuEditPage> with FormMemory {
  // ▸ ค่าทั้งหมดของฟอร์มเป็นข้อความเดียว ใช้เทียบว่ามีการแก้ที่ยังไม่บันทึก
  @override
  String get held => [
    color.text,
    size.text,
    price.text,
    threshold.text,
    boxThreshold.text,
  ].join('\u0001');

  // ▸ ชื่อย่อของสินค้าที่แก้
  Json get p => widget.product;
  // ▸ ตัวควบคุมช่องสี ไซซ์ และช่องอื่นของสี/ไซซ์นี้
  // Both may be empty: not every product has a colour or a size.
  late final color = TextEditingController(text: colorOf(p)),
      size = TextEditingController(text: sizeOf(p)),
      price = TextEditingController(text: plainMoney(p['price'])),
      threshold = TextEditingController(text: '${p['threshold']}'),
      boxThreshold = TextEditingController(text: '${p['box_threshold'] ?? ''}');
  // ▸ saving = กำลังบันทึก
  bool saving = false;
  // ▸ error = ข้อความผิดพลาด
  String? error;

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    for (final c in [color, size, price, threshold, boxThreshold]) {
      c.dispose();
    }
    super.dispose();
  }

  // ▸ ตรวจช่องกรอกแล้วบันทึกสี/ไซซ์นี้
  Future<void> save() async {
    final cents = parseMoney(price.text);
    final alert = int.tryParse(threshold.text.trim());
    final boxAlert = int.tryParse(boxThreshold.text.trim());
    if ((widget.store.manager || price.text.trim().isNotEmpty) &&
        (cents == null || cents <= 0)) {
      return setState(() => error = 'ใส่ราคาเป็นตัวเลข เช่น 180');
    }
    if (alert == null ||
        alert < 0 ||
        (p['box_threshold'] != null && (boxAlert == null || boxAlert < 0))) {
      return setState(() => error = 'จำนวนที่เตือนต้องเป็นตัวเลข');
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.store.updateProduct({
        'id': p['id'],
        if (widget.store.manager) 'name': p['name'],
        'color': optionText(color.text),
        'size': optionText(size.text),
        if (widget.store.manager) 'unit': p['unit'] ?? 'ชิ้น',
        if (widget.store.manager) 'model_id': p['model_id'] ?? p['id'],
        'price': ?cents,
        if (widget.store.manager) 'threshold': alert,
        if (widget.store.manager && p['box_threshold'] != null)
          'box_threshold': boxAlert,
        'version': p['version'],
      });
      if (mounted) {
        toast(context, 'บันทึกแล้ว');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          saving = false;
        });
      }
    }
  }

  // ▸ PopScope กันการย้อนกลับระหว่างกำลังบันทึก
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: PageFrame(
      busy: saving,
      unsavedNow: () => changed,
      title: variantLabel(p).isEmpty ? 'แก้ไขสินค้า' : 'แก้ไขสี/ไซซ์นี้',
      store: widget.store,
      bottom: _SaveBar(
        error: error,
        reason: saving ? null : saveBlocked(widget.store),
        button: FilledButton(
          key: const Key('save-sku'),
          onPressed:
              saving || !widget.store.online || widget.store.pending != null
              ? null
              : save,
          child: Text(saving ? 'กำลังบันทึก…' : 'บันทึก'),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(modelName(p), style: Theme.of(context).textTheme.titleLarge),
          if (!priceReady(p))
            const InfoNote('สินค้าใหม่รอผู้จัดการยืนยันก่อนขาย')
          else if (!widget.store.manager)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'ราคาขาย ${baht(p['price'] as int)} · เปลี่ยนได้เฉพาะผู้จัดการ',
                key: const Key('sku-price-fixed'),
                style: const TextStyle(fontSize: 16, color: muted),
              ),
            ),
          const SizedBox(height: 14),
          for (final (key, controller, label, numeric) in [
            ('sku-color', color, 'สี (เว้นว่างได้)', false),
            ('sku-size', size, 'ไซซ์ (เว้นว่างได้)', false),
            if (widget.store.manager || !priceReady(p))
              ('sku-price', price, 'ราคาขาย (บาท)', true),
            if (widget.store.manager)
              (
                'sku-threshold',
                threshold,
                'เตือนเมื่อเชลฟ์เหลือไม่เกิน (ชิ้น)',
                true,
              ),
            if (widget.store.manager && p['box_threshold'] != null)
              (
                'sku-box-threshold',
                boxThreshold,
                'เตือนเมื่อกล่องเหลือไม่เกิน (ชิ้น)',
                true,
              ),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: TextField(
                key: Key(key),
                controller: controller,
                enabled: !saving,
                keyboardType: numeric
                    ? const TextInputType.numberWithOptions(decimal: true)
                    : TextInputType.text,
                decoration: InputDecoration(labelText: label),
              ),
            ),
        ],
      ),
    ),
  );
}
