// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   แท็บสต็อก: รายการสินค้า ของใกล้หมด รายละเอียดสินค้า รับสินค้าเข้า และย้ายของระหว่างกล่องกับเชลฟ์
// │ ■ ใครใช้
// │   พนักงานและผู้จัดการ
// │ ■ ขั้นตอนหลัก
// │   รับเข้า: เลือกผู้ขาย → เพิ่มสินค้า จำนวน ราคาซื้อ ที่เก็บ → save → store.receiveStock
// │   ย้ายของ: เลือกต้นทาง → เพิ่มสินค้าและจำนวน → save → store.transferStock
// │   รายการที่ทำค้างถูกเก็บเป็นร่างในเครื่อง ปิดแอปแล้วกลับมาทำต่อได้
// └────────────────────────────────────────────────────────────

// The stock tab: the product list, what is running low, one product's detail, receiving goods and moving them between box and shelf.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../product_search.dart';
import '../store.dart';
import 'operations.dart';
import 'labels.dart';
import 'products.dart';
import 'suppliers.dart';
import 'theme.dart';
import 'scanner.dart';

// ▸ ━━ ส่วน: แท็บสต็อก — รายการสินค้า ━━
// ▸ หน้าสต็อก (เนื้อหาของแท็บสต็อก) เป็น StatefulWidget เพราะเก็บคำค้นและตัวกรอง
class InventoryView extends StatefulWidget {
  const InventoryView({super.key, required this.store, this.scrollController});
  final ScrollController? scrollController;
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<InventoryView> createState() => _InventoryViewState();
}

// ▸ State ของหน้าสต็อก
class _InventoryViewState extends State<InventoryView> {
  // ▸ search = ตัวควบคุมช่องค้นหา
  final search = TextEditingController();
  // ▸ query = คำค้นหา
  String query = '';
  // ▸ category = หมวดที่กรองอยู่
  String? category;

  // ▸ low = ตัวกรองของใกล้หมด ('shelf' หรือ 'box'; null = ทั้งหมด)
  /// Only products running low in this place ('shelf' or 'box'); null lists
  /// them all.
  String? low;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    if (!widget.store.categories.contains(category)) category = null;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final all = widget.store.products;
    final display = displayModels(all);
    final tasks = <String, int>{};
    final models = <String, List<Json>>{};
    for (final p in all) {
      models.putIfAbsent(displayKey(p, display), () => []).add(p);
      final task = stockTask(p);
      if (task != null) tasks[task] = (tasks[task] ?? 0) + 1;
    }
    final pendingCount = all.where((p) => !priceReady(p)).length;
    if (pendingCount == 0 && low == 'pending') low = null;
    final filtering = query.isNotEmpty || category != null || low != null;
    final matchesSearch = productMatcher(query);
    final matches = all.where(
      (p) =>
          (low == null ||
              (low == 'pending'
                  ? !priceReady(p)
                  : low == 'box' || low == 'shelf'
                  ? lowAt(p, low!)
                  : stockTask(p) == low)) &&
          (category == null || p['category'] == category) &&
          matchesSearch(p),
    );
    final groups = <String, List<Json>>{};
    for (final p in matches) {
      groups.putIfAbsent(displayKey(p, display), () => []).add(p);
    }
    final statusLabels = <String?, String>{
      null: 'ทั้งหมด',
      'shelf': 'เชลฟ์ใกล้หมด (${all.where(shelfLow).length})',
      'box': 'กล่องใกล้หมด (${all.where(boxLow).length})',
      if (pendingCount > 0) 'pending': 'รอยืนยันราคา ($pendingCount สี/ไซซ์)',
    };
    final taskLabels = <String, String>{
      'refill': 'เติมเชลฟ์',
      'order': 'ควรสั่งซื้อ',
      'empty': 'หมดทั้งร้าน',
      'opening': 'ตรวจยอดตั้งต้น',
    };
    return RefreshIndicator(
      onRefresh: widget.store.refresh,
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: MediaQuery.sizeOf(context).width < 390
            ? const EdgeInsets.fromLTRB(12, 8, 12, 24)
            : const EdgeInsets.fromLTRB(20, 16, 20, 24),
        controller: widget.scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('inventory-search'),
                  controller: search,
                  onChanged: (v) => setState(() => query = v.trim()),
                  decoration: InputDecoration(
                    hintText: 'ค้นหาสินค้า',
                    prefixIcon: const Icon(Icons.search, size: 22),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            key: const Key('clear-inventory-search'),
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
                message: 'สแกนค้นหาสต็อก',
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    minimumSize: const Size(64, 56),
                  ),
                  onPressed: () async {
                    final scanned = await scanBarcode(context);
                    if (scanned != null && mounted) {
                      // A box label names the same product as a shelf label.
                      final code = readLabel(scanned).code;
                      setState(() {
                        search.text = code;
                        query = code;
                      });
                    }
                  },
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
          const SizedBox(height: 12),
          _StockActions(store: widget.store),
          const SizedBox(height: 8),
          if (phone)
            Row(
              children: [
                Expanded(
                  child: _StockFilter(
                    title: 'สถานะสต็อก',
                    icon: Icons.tune,
                    value: low,
                    options: {
                      ...statusLabels,
                      for (final e in taskLabels.entries)
                        if (tasks.containsKey(e.key) || low == e.key)
                          e.key: '${e.value} (${tasks[e.key] ?? 0})',
                    },
                    onChanged: (v) => setState(() => low = v),
                  ),
                ),
                if (widget.store.categories.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: _StockFilter(
                      title: 'หมวดสินค้า',
                      icon: Icons.category_outlined,
                      value: category,
                      options: {
                        null: 'ทุกหมวด',
                        for (final c in widget.store.categories) c: c,
                      },
                      onChanged: (v) => setState(() => category = v),
                    ),
                  ),
                ],
              ],
            )
          else ...[
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final columns = largeText(context) || width < 312
                    ? 1
                    : width >= 700
                    ? (pendingCount > 0 ? 4 : 3)
                    : 2;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final MapEntry(key: where, value: label)
                        in statusLabels.entries)
                      SizedBox(
                        width:
                            columns == 2 && pendingCount == 0 && where == null
                            ? width
                            : (width - 8 * (columns - 1)) / columns,
                        child: Semantics(
                          selected: low == where,
                          child: OutlinedButton(
                            key: Key('low-${where ?? 'all'}'),
                            style: OutlinedButton.styleFrom(
                              backgroundColor: low == where
                                  ? brand
                                  : Colors.white,
                              foregroundColor: low == where
                                  ? Colors.white
                                  : ink,
                              side: BorderSide(
                                color: low == where ? brand : fieldLine,
                              ),
                              minimumSize: const Size(48, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 6,
                              ),
                              textStyle: const TextStyle(
                                fontFamily: 'Sarabun',
                                fontWeight: FontWeight.w600,
                                fontSize: 16,
                              ),
                            ),
                            onPressed: () => setState(() => low = where),
                            child: Text(label, textAlign: TextAlign.center),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            CategoryBar(
              categories: widget.store.categories,
              selected: category,
              onChanged: (c) => setState(() => category = c),
            ),
            if (tasks.isNotEmpty)
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final MapEntry(:key, value: label) in taskLabels.entries)
                    if (tasks.containsKey(key) || low == key)
                      FilterChip(
                        key: Key('task-$key'),
                        label: Text('$label (${tasks[key] ?? 0})'),
                        selected: low == key,
                        onSelected: (v) => setState(() => low = v ? key : null),
                      ),
                ],
              ),
          ],
          if (low == 'opening')
            const Text(
              'ยอดเป็นศูนย์และยังไม่มีประวัติรับเข้า เคลื่อนไหว หรือตรวจนับที่อนุมัติแล้ว',
              style: TextStyle(color: muted),
            ),
          if (filtering)
            Text(
              'แสดง ${groups.length} รุ่น · ${matches.length} สี/ไซซ์',
              key: const Key('inventory-result-count'),
              style: const TextStyle(color: muted, fontSize: 16),
            ),
          if (low == 'pending')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                widget.store.manager
                    ? 'เปิดสินค้า แล้วกดแก้ไขเพื่อยืนยันราคา ก่อนนำไปขาย'
                    : 'รายการเหล่านี้ยังขายไม่ได้ ให้ผู้จัดการยืนยันราคาก่อน',
                style: const TextStyle(color: amber, fontSize: 16),
              ),
            ),
          if (groups.isEmpty)
            EmptyState(
              query.isEmpty ? 'ยังไม่มีสินค้าในรายการนี้' : 'ไม่พบ “$query”',
              filtering ? 'ลองเปลี่ยนคำค้นหาหรือตัวกรอง' : '',
              action: !filtering
                  ? null
                  : TextButton(
                      onPressed: () => setState(() {
                        search.clear();
                        query = '';
                        low = null;
                        category = null;
                      }),
                      child: const Text('ดูทั้งหมด'),
                    ),
            )
          else
            const SizedBox(height: 14),
          for (final group in groups.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Builder(
                builder: (context) {
                  final total = group.fold(0, (sum, p) => sum + remaining(p));
                  final wholeModel = models[displayKey(group.first, display)]!;
                  final allEmpty = wholeModel.every(
                    (p) => remaining(p) == 0 && !needsOpening(p),
                  );
                  final filtered = group.length != wholeModel.length;
                  final prices =
                      group
                          .where(priceReady)
                          .map((p) => p['price'])
                          .whereType<int>()
                          .toList()
                        ..sort();
                  final shelf = group.fold<int>(
                    0,
                    (sum, p) => sum + (p['shelf'] as int),
                  );
                  final available = group.fold<int>(
                    0,
                    (sum, p) => sum + widget.store.sellableShelf(p),
                  );
                  final item = group.first;
                  final price = prices.isEmpty
                      ? 'รอผู้จัดการยืนยันราคา'
                      : '${baht(prices.first)}${prices.first == prices.last ? '' : '–${baht(prices.last)}'}${group.any((p) => !priceReady(p)) ? ' · มีไซซ์รอราคา' : ''}';
                  final variation = group.length == 1
                      ? variantLabel(item)
                      : '${group.length} สี/ไซซ์';
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () async {
                        var id = item['model_id'] as String?;
                        if (wholeModel.any((p) => p['model_id'] != id)) {
                          id = await showModalBottomSheet<String>(
                            context: context,
                            isScrollControlled: true,
                            showDragHandle: true,
                            builder: (sheet) => SafeArea(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight:
                                      MediaQuery.sizeOf(sheet).height * .75,
                                ),
                                child: ListView(
                                  shrinkWrap: true,
                                  children: [
                                    ListTile(
                                      title: Text(modelName(item)),
                                      subtitle: const Text(
                                        'เลือกไซซ์เพื่อเปิดรุ่นเดิมและจัดการสต็อก',
                                      ),
                                    ),
                                    for (final p
                                        in (group.toList()
                                          ..sort(compareVariants)))
                                      ListTile(
                                        key: Key("stock-size-${p['id']}"),
                                        title: Text(
                                          dotted([
                                            variantLabel(p),
                                            priceReady(p)
                                                ? baht(p['price'])
                                                : 'รอยืนยันราคา',
                                          ]),
                                        ),
                                        subtitle: Text(
                                          needsOpening(p)
                                              ? 'ตรวจยอดตั้งต้น'
                                              : 'ขายได้ ${widget.store.sellableShelf(p)} · ในกล่อง ${p['box']}',
                                        ),
                                        trailing: const Icon(
                                          Icons.chevron_right,
                                        ),
                                        onTap: () =>
                                            Navigator.pop(sheet, p['model_id']),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                          if (id == null || !context.mounted) return;
                        }
                        final original = '$id';
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ProductPage(
                              store: widget.store,
                              modelId: original,
                            ),
                          ),
                        );
                      },
                      child: Padding(
                        padding: EdgeInsets.all(phone ? 10 : 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                ProductPhoto(
                                  widget.store,
                                  item,
                                  size: phone || largeText(context) ? 48 : 64,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        modelName(item),
                                        style: const TextStyle(
                                          fontSize: 19,
                                          fontWeight: FontWeight.w700,
                                          height: 1.35,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        dotted([price, variation]),
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          color: prices.isEmpty ? amber : muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(
                                  Icons.chevron_right,
                                  size: 24,
                                  color: actionBlue,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (filtered)
                              const Text(
                                'เฉพาะสี/ไซซ์ที่แสดง',
                                style: TextStyle(color: muted),
                              ),
                            if (group.every(needsOpening))
                              const Text(
                                'ตรวจยอดตั้งต้น',
                                style: TextStyle(color: muted),
                              )
                            else
                              Wrap(
                                spacing: 12,
                                runSpacing: 4,
                                children: [
                                  Text(
                                    available == shelf
                                        ? 'ขายได้จากเชลฟ์'
                                        : 'ขายได้',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '$available ชิ้น',
                                    style: TextStyle(
                                      color: available > 0 ? green : amber,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Pieces([
                                    if (available != shelf) 'บนเชลฟ์ $shelf',
                                    'ในกล่อง ${group.fold(0, (a, p) => a + (p['box'] as int))}',
                                  ], key: Key('stock-split-${item['model_id']}')),
                                ],
                              ),
                            if (group.any(lowStock)) const SizedBox(height: 8),
                            if (group.any(needsOpening) &&
                                !group.every(needsOpening))
                              Text(
                                'ตรวจยอดตั้งต้นอีก ${group.where(needsOpening).length} สี/ไซซ์',
                                style: const TextStyle(color: muted),
                              ),
                            if (total == 0 && !group.any(needsOpening))
                              Text(
                                allEmpty ? 'สินค้าหมด' : 'สี/ไซซ์ที่แสดงหมด',
                                key: Key(
                                  'out-of-stock-${group.first['model_id']}',
                                ),
                                style: const TextStyle(
                                  color: dangerInk,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 17,
                                ),
                              ),
                            for (final where in ['shelf', 'box'])
                              if (total > 0 &&
                                  group.any((p) => lowAt(p, where)))
                                Text(
                                  dotted([
                                    group.length == 1
                                        ? '${place(where)}${group.first[where] == 0 ? 'หมด' : 'ใกล้หมด'}'
                                        : '${place(where)}${group.every((p) => p[where] == 0) ? 'หมด' : 'ใกล้หมด'} ${group.where((p) => lowAt(p, where)).length} สี/ไซซ์',
                                    lowAdvice(
                                      group.where((p) => lowAt(p, where)),
                                      where,
                                    ),
                                  ], ' · '),
                                  key: Key(
                                    'low-tag-$where-${group.first['model_id']}',
                                  ),
                                  style: const TextStyle(
                                    color: amber,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

// เริ่มเอกสารโดยไม่เลือกสินค้าล่วงหน้า เพื่อเปิดร่างเดิมได้
class _StockFilter extends StatelessWidget {
  const _StockFilter({
    required this.title,
    required this.icon,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final String title;
  final IconData icon;
  final String? value;
  final Map<String?, String> options;
  final ValueChanged<String?> onChanged;
  @override
  Widget build(BuildContext context) => OutlinedButton(
    key: Key('filter-$title'),
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      backgroundColor: value == null ? Colors.white : brandTint,
    ),
    onPressed: () async {
      final selection = await showModalBottomSheet<MapEntry<String?, String>>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * .75,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(
                    title,
                    style: Theme.of(sheet).textTheme.titleLarge,
                  ),
                ),
                for (final e in options.entries)
                  ListTile(
                    title: Text(e.value),
                    selected: e.key == value,
                    trailing: e.key == value ? const Icon(Icons.check) : null,
                    onTap: () => Navigator.pop(sheet, e),
                  ),
              ],
            ),
          ),
        ),
      );
      if (context.mounted && selection != null) onChanged(selection.key);
    },
    child: Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            value == null && title == 'สถานะสต็อก'
                ? 'ทุกสถานะ'
                : options[value] ?? title,
          ),
        ),
        const Icon(Icons.expand_more, size: 18),
      ],
    ),
  );
}

class _StockActions extends StatelessWidget {
  const _StockActions({required this.store});
  final PosStore store;

  @override
  Widget build(BuildContext context) {
    final count = store.products.where(lowStock).length;
    final actions = [
      (
        'receive-stock',
        Icons.add_box_outlined,
        'รับสินค้าเข้า',
        () => BulkTransferPage(store: store, receive: true),
      ),
      (
        'transfer-stock',
        Icons.swap_horiz,
        'ย้ายสินค้า',
        () => BulkTransferPage(store: store),
      ),
      (
        'add-product',
        Icons.add,
        'เพิ่มสินค้าใหม่',
        () => ProductFormPage(store: store),
      ),
      (
        'low-stock',
        Icons.warning_amber_rounded,
        'สินค้าใกล้หมด ($count)',
        () => LowStockPage(store: store),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width >= 288 && width < 560 && !largeText(context)) {
          const captions = {
            'receive-stock': 'รับเข้า',
            'transfer-stock': 'ย้ายของ',
            'add-product': 'เพิ่มใหม่',
            'low-stock': 'ใกล้หมด',
          };
          return Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Row(
              children: [
                for (final (id, icon, label, page) in actions)
                  Expanded(
                    child: Tooltip(
                      message: label,
                      child: InkWell(
                        key: Key(id),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => page()),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          child: Column(
                            children: [
                              Badge(
                                isLabelVisible: id == 'low-stock' && count > 0,
                                label: Text('$count'),
                                backgroundColor: amber,
                                child: Icon(icon, color: actionBlue, size: 23),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                captions[id]!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: brand,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }
        final columns = largeText(context) || width < 288
            ? 1
            : width >= 760
            ? 4
            : 2;
        final buttonWidth = (width - 8 * (columns - 1)) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (id, icon, label, page) in actions)
              SizedBox(
                width: buttonWidth,
                child: OutlinedButton(
                  key: Key(id),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 8,
                    ),
                    foregroundColor: actionBlue,
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: actionBlue),
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => page()),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (buttonWidth >= 205) ...[
                        Icon(icon, size: 22),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

// ▸ ━━ ส่วน: หน้าของใกล้หมด ━━
// ▸ หน้าของใกล้หมด เป็น StatefulWidget เพราะจำว่าดูรายการของเชลฟ์หรือกล่อง
/// Products that need attention, as two separate lists. Shelf: at or below
/// its alert point, to be refilled from the box. Box: at or below its own
/// alert point, to be ordered again.
class LowStockPage extends StatefulWidget {
  const LowStockPage({super.key, required this.store, this.initial = 'shelf'});
  final PosStore store;

  // ▸ initial = รายการที่แสดงก่อน ('shelf' หรือ 'box')
  /// The list shown first: 'shelf' or 'box'.
  final String initial;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<LowStockPage> createState() => _LowStockPageState();
}

// ▸ State ของหน้าของใกล้หมด
class _LowStockPageState extends State<LowStockPage> {
  // ▸ where = รายการที่กำลังดู
  late String where = widget.initial;
  // ▸ ชื่อย่อของ widget.store
  PosStore get store => widget.store;
  // ▸ ListenableBuilder วาดใหม่เมื่อข้อมูลของร้านเปลี่ยน
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final items = store.products.where((p) => lowAt(p, where)).toList()
        ..sort((a, b) => (a[where] as int).compareTo(b[where] as int));
      final shelf = where == 'shelf';
      return PageFrame(
        title: 'สินค้าใกล้หมด',
        store: store,
        child: RefreshIndicator(
          onRefresh: store.refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              SegmentedButton<String>(
                key: const Key('low-where'),
                segments: [
                  ButtonSegment(
                    value: 'shelf',
                    label: Text(
                      'เชลฟ์ (${store.products.where(shelfLow).length})',
                    ),
                  ),
                  ButtonSegment(
                    value: 'box',
                    label: Text(
                      'กล่อง (${store.products.where(boxLow).length})',
                    ),
                  ),
                ],
                selected: {where},
                onSelectionChanged: (v) => setState(() => where = v.first),
              ),
              const SizedBox(height: 12),
              Panel(
                child: Row(
                  children: [
                    Icon(
                      items.isEmpty
                          ? Icons.check_circle_outline
                          : Icons.inventory_2_outlined,
                      color: items.isEmpty ? green : brand,
                      size: 28,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        items.isEmpty
                            ? (shelf
                                  ? 'ไม่มีรายการเตือนบนเชลฟ์'
                                  : 'ไม่มีรายการเตือนในกล่อง')
                            : shelf
                            ? items.every((p) => p['box'] > 0)
                                  ? 'เชลฟ์ใกล้หมด ${items.length} รายการ ควรเติมจากกล่อง'
                                  : 'เติมจากกล่องได้ ${items.where((p) => p['box'] > 0).length} · ต้องสั่งเพิ่ม ${items.where((p) => p['box'] == 0).length}'
                            : 'กล่องใกล้หมด ${items.length} รายการ ควรสั่งเพิ่ม',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
              ),
              for (final p in items)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => SkuPage(store: store, id: p['id']),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              modelName(p),
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (variantLabel(p).isNotEmpty)
                              Text(
                                variantLabel(p),
                                style: const TextStyle(
                                  fontSize: 15,
                                  color: muted,
                                ),
                              ),
                            const SizedBox(height: 6),
                            Text(
                              '${place(where)}เหลือ ${p[where]} ${p['unit'] ?? 'ชิ้น'}',
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                color: amber,
                              ),
                            ),
                            // What the other place holds decides what to do.
                            Text(
                              !shelf
                                  ? 'บนเชลฟ์มี ${p['shelf']} ${p['unit'] ?? 'ชิ้น'}'
                                  : (p['box'] as int) > 0
                                  ? 'ในกล่องมี ${p['box']} ${p['unit'] ?? 'ชิ้น'} เติมเชลฟ์ได้'
                                  : remaining(p) == 0
                                  ? 'หมดทั้งร้าน · ควรสั่งเพิ่ม'
                                  : 'ในกล่องไม่มีของ ควรสั่งเพิ่ม',
                              style: const TextStyle(fontSize: 17),
                            ),
                            Text(
                              'เตือนเมื่อ${place(where)}เหลือไม่เกิน ${p[shelf ? 'threshold' : 'box_threshold']}',
                              style: const TextStyle(color: muted),
                            ),
                            if (!shelf || (p['box'] as int) > 0)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: OutlinedButton.icon(
                                  key: Key(
                                    '${shelf ? 'refill' : 'receive'}-${p['id']}',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size.fromHeight(52),
                                  ),
                                  onPressed: () => openStock(
                                    context,
                                    store,
                                    transfer: shelf,
                                    id: p['id'],
                                  ),
                                  icon: Icon(
                                    shelf
                                        ? Icons.swap_horiz
                                        : Icons.add_box_outlined,
                                  ),
                                  label: Text(
                                    shelf
                                        ? 'ย้ายจากกล่องมาเชลฟ์'
                                        : 'รับสินค้าเข้ากล่อง',
                                  ),
                                ),
                              ),
                            if (store.manager)
                              TextButton(
                                onPressed: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        SkuEditPage(store: store, product: p),
                                  ),
                                ),
                                child: const Text('แก้จำนวนที่เตือน'),
                              )
                            else
                              const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

// ▸ ━━ ส่วน: หน้ารายละเอียดสินค้าหนึ่งสี/ไซซ์ ━━
// ▸ หน้าของสี/ไซซ์เดียว (จำนวน ย้าย รับเข้า ประวัติ) เป็น StatefulWidget เพราะมีสถานะกำลังทำงาน
/// One colour and size: how many are left and where, with the two things
/// staff do from here. The code and history sit under "more".
class SkuPage extends StatefulWidget {
  const SkuPage({super.key, required this.store, required this.id});
  final PosStore store;
  // ▸ id = รหัสสินค้า
  final String id;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<SkuPage> createState() => _SkuPageState();
}

// ▸ State ของหน้าสี/ไซซ์
class _SkuPageState extends State<SkuPage> {
  // ▸ busy = กำลังส่งคำสั่ง
  bool busy = false;
  // ▸ ชื่อย่อของ widget.store และรหัสสินค้า
  PosStore get store => widget.store;
  String get id => widget.id;

  // ▸ แสดงประวัติราคาของสินค้า
  Future<void> showPrices() async {
    try {
      final rows = await store.prices(id);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('ประวัติราคา'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final h in rows)
                    ListTile(
                      title: Text(baht(h['price'])),
                      subtitle: Text(
                        "${dateLabel(h['created_at'])} · ${h['actor_name'] ?? 'ข้อมูลเริ่มต้น'}\n${h['reason']}",
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('ปิด'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ ลบสินค้า (ถามยืนยันก่อน)
  Future<void> remove(Json p) async {
    final left = remaining(p);
    final ok = await confirmAction(
      context,
      'ลบ ${productLabel(p)}?',
      '${variantLabel(p).isEmpty ? 'สินค้านี้' : 'สี/ไซซ์นี้'}จะหายจากหน้าขายและสต็อก'
          '${left > 0 ? ' ของที่เหลือ $left ชิ้นจะถูกตัดออกจากยอด' : ''}'
          ' บิลเก่ายังดูได้ตามเดิม ลบแล้วเรียกคืนไม่ได้',
      action: 'ลบ',
      back: 'ไม่ลบ',
    );
    if (!ok || !mounted) return;
    setState(() => busy = true);
    try {
      await store.deleteProduct(id);
      if (mounted) {
        toast(context, 'ลบแล้ว');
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
    listenable: store,
    builder: (_, _) {
      final p = store.products.where((p) => p['id'] == id).firstOrNull;
      if (p == null) {
        return PageFrame(
          title: 'สต็อกสินค้า',
          store: store,
          child: const EmptyState('ไม่พบสินค้านี้', 'อาจถูกลบไปแล้ว'),
        );
      }
      final available = store.sellableShelf(p);
      final showShelf = available != p['shelf'];
      final reserved = (p['reserved'] as int?) ?? 0;
      final moves = store.movements
          .where((m) => m['sku'] == id)
          .toList()
          .reversed
          .take(10);
      return PageFrame(
        title: 'สต็อกสินค้า',
        store: store,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                ProductPhoto(store, p, size: 72),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        modelName(p),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        dotted([variantLabel(p), baht(p['price'])]),
                        style: const TextStyle(fontSize: 17),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Panel(
              color: Colors.white,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('ขายได้จากเชลฟ์', style: TextStyle(color: muted)),
                  if (needsOpening(p))
                    const Text('ตรวจยอดตั้งต้น')
                  else if (remaining(p) == 0)
                    const Text(
                      'สินค้าหมด',
                      key: Key('sku-out-of-stock'),
                      style: TextStyle(
                        color: dangerInk,
                        fontWeight: FontWeight.w700,
                        fontSize: 22,
                      ),
                    ),
                  Text(
                    '$available ${p['unit'] ?? 'ชิ้น'}',
                    style: TextStyle(
                      color: available > 0 ? green : amber,
                      fontSize: 40,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    'เหลือทั้งร้าน ${remaining(p)} ${p['unit'] ?? 'ชิ้น'} (เชลฟ์ + กล่อง)',
                    style: const TextStyle(fontSize: 15, color: muted),
                  ),
                  const Divider(height: 20),
                  if (!showShelf && shelfLow(p) && remaining(p) > 0)
                    Text(
                      available == 0 ? 'เชลฟ์หมด' : 'เชลฟ์ใกล้หมด',
                      style: const TextStyle(color: amber),
                    ),
                  for (final loc in [if (showShelf) 'shelf', 'box'])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            // Each place carries its own alert, and says
                            // what its number means: only the shelf is sold
                            // from.
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  dotted([
                                    loc == 'shelf' ? 'บนเชลฟ์' : 'ในกล่อง',
                                    if (!needsOpening(p) && p[loc] == 0)
                                      'หมด'
                                    else if (lowAt(p, loc))
                                      'ใกล้หมด',
                                  ]),
                                  style: TextStyle(
                                    fontSize: 18,
                                    color: !lowAt(p, loc) ? ink : amber,
                                  ),
                                ),
                                Text(
                                  loc == 'shelf'
                                      ? dotted([
                                          if (reserved > 0)
                                            'กันไว้ $reserved ${p['unit'] ?? 'ชิ้น'}',
                                          if (!priceReady(p)) 'รอยืนยันราคา',
                                        ])
                                      : 'ย้ายมาเชลฟ์ก่อน จึงขายได้',
                                  key: Key('scope-$loc'),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '${p[loc]}',
                            style: TextStyle(
                              fontSize: 22,
                              color: lowAt(p, loc) ? amber : ink,
                              fontFeatures: AppLayout.numbers,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final stack = largeText(context) || constraints.maxWidth < 340;
                final width = stack
                    ? constraints.maxWidth
                    : (constraints.maxWidth - 12) / 2;
                return Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: width,
                      child: FilledButton.icon(
                        onPressed: () =>
                            openStock(context, store, transfer: false, id: id),
                        icon: const Icon(Icons.add_box_outlined),
                        label: const Text('รับสินค้าเข้า'),
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                        ),
                        onPressed: () =>
                            openStock(context, store, transfer: true, id: id),
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('ย้ายสินค้า'),
                      ),
                    ),
                  ],
                );
              },
            ),
            ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('edit-sku'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: busy
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => SkuEditPage(store: store, product: p),
                        ),
                      ),
                icon: const Icon(Icons.edit_outlined),
                label: Text(
                  store.manager
                      ? (p['price'] == null
                            ? 'กำหนดและยืนยันราคา'
                            : 'แก้ไขราคา สี ไซซ์')
                      : priceReady(p)
                      ? 'แก้สี ไซซ์'
                      : 'ใส่ราคา สี ไซซ์',
                ),
              ),
            ],
            Theme(
              data: Theme.of(context)
                  .copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: const Key('sku-more'),
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                title: const Text(
                  'รายละเอียดเพิ่มเติม',
                  style: TextStyle(fontSize: 17, color: brand),
                ),
                children: [
                  SelectableText('รหัสสินค้า $id'),
                  const Text('ป้ายบาร์โค้ดและคิวอาร์ของร้านใช้รหัสสินค้านี้'),
                  Text('เตือนเมื่อเชลฟ์เหลือไม่เกิน ${p['threshold']} ชิ้น'),
                  if (p['box_threshold'] != null)
                    Text(
                      'เตือนเมื่อกล่องเหลือไม่เกิน ${p['box_threshold']} ชิ้น',
                    ),
                  if (store.manager) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: showPrices,
                        child: const Text('ดูประวัติราคา'),
                      ),
                    ),
                    const Text(
                      'รายการเข้า–ออกล่าสุด',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (moves.isEmpty)
                      const Text(
                        'ยังไม่มีรายการ',
                        style: TextStyle(color: muted),
                      ),
                    for (final m in moves)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          '${m['type']} ${m['qty']} ชิ้น · ${place(m['location'])}\n${dateLabel(m['date'])} · ${m['actor']}',
                        ),
                      ),
                  ],
                  ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('delete-sku'),
                        style: TextButton.styleFrom(foregroundColor: dangerInk),
                        onPressed: busy ? null : () => remove(p),
                        icon: const Icon(Icons.delete_outline),
                        label: Text(
                          variantLabel(p).isEmpty
                              ? 'ลบสินค้านี้'
                              : 'ลบสี/ไซซ์นี้',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

// ▸ เปิดหน้ารับสินค้าเข้าหรือย้ายสินค้า
void openStock(
  BuildContext context,
  PosStore store, {
  required bool transfer,
  String? id,
}) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) =>
        BulkTransferPage(store: store, receive: !transfer, initialId: id),
  ),
);

// ▸ ━━ ส่วน: หน้ารับสินค้าเข้า / ย้ายสินค้า (หลายรายการในเอกสารเดียว) ━━
// ▸ หน้ารับสินค้าเข้า/ย้ายสินค้าหลายรายการ เป็น StatefulWidget เพราะเก็บรายการ จำนวน ราคา และร่างในเครื่อง
/// Receiving goods or moving them between box and shelf: one page for one
/// item or many. Products are found by searching or scanning, never from a
/// long list, and quantities can be typed.
class BulkTransferPage extends StatefulWidget {
  const BulkTransferPage({
    super.key,
    required this.store,
    this.receive = false,
    this.initialId,
    this.initialSupplier,
  });
  final PosStore store;
  // ▸ receive = true คือรับสินค้าเข้า, false คือย้ายระหว่างกล่องกับเชลฟ์
  final bool receive;

  // ▸ initialSupplier = ผู้ขายที่เลือกไว้แล้วตอนเปิด
  /// A receipt opened from a supplier's page: that supplier (id, code, name)
  /// is already chosen.
  final Json? initialSupplier;

  // ▸ initialId = สินค้าที่ใส่ในรายการไว้ก่อนตอนเปิด
  /// Starts with this product already in the list (opened from its page).
  final String? initialId;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<BulkTransferPage> createState() => _BulkTransferPageState();
}

// ▸ State ของหน้ารับเข้า/ย้าย
class _BulkTransferPageState extends State<BulkTransferPage> {
  // ▸ location = รับเข้า: ที่เก็บของรายการถัดไป, ย้าย: ต้นทาง
  /// Receive: where the next added item is stored. Transfer: the source.
  String location = 'box';

  // ▸ invoice = ตัวควบคุมช่องเลขที่บิลของผู้ขาย
  /// A receipt: the number on the supplier's own bill, when there is one.
  final invoice = TextEditingController();

  // ▸ supplier = ผู้ขายของใบรับนี้
  /// A receipt: who the goods come from (id, code, name).
  late Json? supplier = widget.initialSupplier;

  // ▸ costs = ตัวควบคุมช่องราคาซื้อของแต่ละสินค้า
  /// A receipt: what one piece of each product was bought for, as typed.
  /// One product has one price in a receipt, whatever place its pieces go to.
  final costs = <String, TextEditingController>{};
  // ▸ ช่องราคาซื้อของสินค้า (สร้างเมื่อใช้ครั้งแรก เริ่มด้วยราคาซื้อครั้งก่อน)
  TextEditingController costOf(String id) => costs.putIfAbsent(id, () {
    // The price paid last time is offered; it is typed over when it changed.
    final last = s.product(id)['unit_cost'];
    return TextEditingController(text: last is int ? money(last) : '')
      ..addListener(_keep);
  });

  // ▸ lines = รายการสินค้าในเอกสาร (สินค้า ที่เก็บ จำนวน)
  /// Lines of the document. A transfer has one source for all of them, so
  /// only receipt lines carry their own location. Quantity 0 = not valid yet.
  late final lines = <Json>[
    if (widget.initialId != null)
      {'id': widget.initialId, 'location': location, 'quantity': 1},
  ];
  // ▸ saving = กำลังบันทึก
  bool saving = false;
  // ▸ error = ข้อความผิดพลาด
  String? error;

  // ▸ placeError = ข้อความผิดพลาดเรื่องที่เก็บ
  /// Why the place of the whole receipt could not be changed (said at the
  /// place buttons).
  String? placeError;

  // ▸ restored = จำนวนบรรทัดที่นำกลับมาจากร่างในเครื่อง
  /// How many lines were put back from the draft kept on this phone.
  int restored = 0;
  // ▸ _lookedForDraft = ดูร่างในเครื่องแล้ว, _done = บันทึกเสร็จแล้ว
  bool _lookedForDraft = false, _done = false;
  // ▸ _kept = ร่างที่บันทึกลงเครื่องล่าสุด
  String _kept = '';
  // ▸ โหมดรับเข้าหรือไม่ และชื่อย่อของ store
  bool get receive => widget.receive;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;

  // ▸ ชื่อของร่างในเครื่อง (null = ไม่เก็บร่าง)
  /// A list started from the menu is kept on the phone until it is saved. One
  /// opened for a single product (from its page) is short and is not.
  String? get _draft =>
      widget.initialId != null ? null : (receive ? 'receive' : 'transfer');
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    // What is typed around the list is part of the draft as well.
    invoice.addListener(_keep);
    _bringBack();
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    invoice.dispose();
    for (final c in [...costs.values, ...modelCosts.values]) {
      c.dispose();
    }
    super.dispose();
  }

  // ▸ นำรายการที่ทำค้างไว้กลับมาจากร่างในเครื่อง
  // ▸ ↳ เรียกเมื่อ: เปิดหน้า | บรรทัดที่สินค้าถูกลบไปแล้วจะไม่ถูกนำกลับมา
  /// Puts back the list that was being typed when the app was closed. Lines
  /// whose product is gone are left out.
  Future<void> _bringBack() async {
    if (_draft == null) return;
    final draft = await s.savedDraft(_draft!);
    _lookedForDraft = true;
    if (!mounted || draft is! Map || lines.isNotEmpty) return;
    final back = [
      for (final l in (draft['lines'] as List? ?? []))
        if (l is Map &&
            s.products.any((p) => p['id'] == l['id']) &&
            (l['location'] == 'shelf' || l['location'] == 'box') &&
            l['quantity'] is int)
          <String, dynamic>{
            'id': l['id'],
            'location': l['location'],
            'quantity': l['quantity'],
          },
    ];
    if (back.isEmpty) return;
    setState(() {
      if (draft['location'] == 'shelf' || draft['location'] == 'box') {
        location = draft['location'];
      }
      invoice.text = '${draft['invoice'] ?? ''}';
      if (draft['supplier'] is Map) {
        supplier = Map<String, dynamic>.from(draft['supplier'] as Map);
      }
      lines.addAll(back);
      for (final e in ((draft['costs'] as Map?) ?? const {}).entries) {
        if (back.any((l) => l['id'] == e.key)) {
          costOf('${e.key}').text = '${e.value}';
        }
      }
      restored = back.length;
    });
  }

  // ▸ บันทึกรายการที่ทำอยู่ลงเครื่องเมื่อมีการเปลี่ยน
  /// Keeps the list on the phone whenever it changes (after the old one was
  /// read, and not once it has been saved).
  void _keep() {
    if (_draft == null || !_lookedForDraft || _done) return;
    final value = lines.isEmpty
        ? null
        : {
            'location': location,
            if (receive) 'supplier': supplier,
            if (receive) 'invoice': invoice.text,
            if (receive)
              'costs': {for (final e in costs.entries) e.key: e.value.text},
            'lines': lines,
          };
    final now = jsonEncode(value);
    if (now == _kept) return;
    _kept = now;
    unawaited(s.saveDraft(_draft!, value));
  }

  // ▸ เพิ่มสินค้าลงในเอกสาร (เปิดตัวเลือกสินค้า)
  Future<void> add() async {
    // Close the keyboard first. Otherwise it returns with the quantity field
    // that was being typed and hides the item that was just added.
    FocusManager.instance.primaryFocus?.unfocus();
    final p = await pickSku(
      context,
      s,
      sourceLocation: receive ? null : location,
    );
    if (p == null || !mounted) return;
    final at = lines.indexWhere(
      (l) => l['id'] == p['id'] && (!receive || l['location'] == location),
    );
    if (at >= 0) {
      return toast(context, 'มีสินค้านี้ในรายการแล้ว แก้จำนวนได้เลย');
    }
    if (lines.length >= maxLines) {
      return toast(context, 'บันทึกได้ไม่เกิน $maxLines รายการต่อครั้ง');
    }
    setState(() {
      lines.add({'id': p['id'], 'location': location, 'quantity': 1});
      error = null;
    });
  }

  // ▸ ย้ายบรรทัดหนึ่งของใบรับไปอีกที่เก็บ
  /// Stores one receipt line at the other place.
  void movePlace(Json l) {
    final other = l['location'] == 'box' ? 'shelf' : 'box';
    if (lines.any((x) => x['id'] == l['id'] && x['location'] == other)) {
      return toast(context, 'มีสินค้านี้ที่${place(other)}ในรายการแล้ว');
    }
    setState(() => l['location'] = other);
  }

  // ▸ เปลี่ยนที่เก็บ/ต้นทางของทั้งเอกสาร
  /// The place chosen at the top is for the whole receipt. Two lines of one
  /// product (one for the box, one for the shelf) become a single line that
  /// holds both quantities: nothing that was typed is dropped, and the page
  /// says which lines were joined.
  void changePlace(String to) {
    if (!receive) return setState(() => location = to);
    // Two lines of one product would become one. A line holds 9,999 at most,
    // and a number that was typed is never made smaller for the person: when
    // the two do not fit, nothing is changed and the page says why.
    final sums = <String, int>{};
    for (final l in lines) {
      sums['${l['id']}'] = (sums['${l['id']}'] ?? 0) + (l['quantity'] as int);
    }
    final over = sums.entries.where((e) => e.value > 9999).toList();
    if (over.isNotEmpty) {
      return setState(
        () => placeError =
            'ยังเปลี่ยนที่เก็บไม่ได้: ${over.map((e) => '${productLabel(s.product(e.key))} มีสองรายการ รวม ${grouped(e.value)} ชิ้น').join(' · ')} '
            'เกิน 9,999 ชิ้นต่อรายการ จำนวนที่กรอกไว้ยังอยู่ครบ แก้จำนวนหรือลบรายการหนึ่งก่อน แล้วรับส่วนที่เหลืออีกครั้ง',
      );
    }
    final joined = <String>[];
    setState(() {
      location = to;
      placeError = null;
      final kept = <String, Json>{};
      for (final l in lines) {
        final first = kept['${l['id']}'];
        if (first == null) {
          kept['${l['id']}'] = {...l, 'location': to};
        } else {
          first['quantity'] =
              (first['quantity'] as int) + (l['quantity'] as int);
          joined.add(
            '${productLabel(s.product(l['id']))} รวมเป็น ${grouped(first['quantity'] as int)} ชิ้น',
          );
        }
      }
      lines
        ..clear()
        ..addAll(kept.values);
    });
    if (joined.isNotEmpty) {
      toast(context, 'รวมรายการที่ซ้ำกันให้แล้ว: ${joined.join(' · ')}');
    }
  }

  // ▸ ราคาซื้อต่อชิ้นของสินค้าเป็นสตางค์ (null = ยังพิมพ์ไม่ได้)
  // ▸ ↳ รับ: รหัสสินค้า | คืน: สตางค์ หรือ null | 0 ถือเป็นราคา (ของที่ได้ฟรี)
  /// What one piece of this product was bought for, in satang; null while
  /// nothing usable is typed. 0 is a price: goods given free.
  int? unitCost(String id) {
    final typed = costOf(id).text.trim();
    return typed.isEmpty ? null : parseMoney(typed);
  }

  // ▸ ราคาซื้อรวมของทั้งใบ (เมื่อทุกบรรทัดมีราคา)
  /// What the whole receipt cost, when every line has its price.
  int? get totalCost {
    var sum = 0;
    for (final l in taken) {
      final c = unitCost('${l['id']}');
      if (c == null) return null;
      sum += c * (l['quantity'] as int);
    }
    return sum;
  }

  // ▸ เหตุผลที่บรรทัดนี้ยังบันทึกไม่ได้ (null = ได้)
  // ▸ ↳ รับ: บรรทัดของเอกสาร | คืน: ข้อความเหตุผล หรือ null
  /// Why a line cannot be saved yet, or null.
  String? problem(Json l) {
    final q = l['quantity'] as int;
    // A receipt line left at 0 is a size that did not come this time: it is
    // left out when saving, and needs no price.
    if (receive && q == 0) return null;
    if (q < 1) return 'ใส่จำนวน 1–9,999';
    if (!receive && q > (s.product(l['id'])[location] as int)) {
      return '${place(location)}มีแค่ ${s.product(l['id'])[location]} ชิ้น';
    }
    if (receive && unitCost('${l['id']}') == null) {
      return 'ใส่ราคาซื้อต่อชิ้น';
    }
    return null;
  }

  // ▸ จำนวนบรรทัดสูงสุดต่อเอกสาร: ใบรับของหนึ่งเดือนอยู่ในใบเดียวได้ การย้ายครั้งละไม่เกิน 100
  /// Lines a document may hold: a month's delivery is one receipt; a move is
  /// at most 100 lines.
  int get maxLines => receive ? 1000 : 100;

  // ▸ บรรทัดที่จะบันทึก: ใบรับข้ามบรรทัดที่จำนวนเป็น 0 (ไซซ์ที่ไม่ได้มารอบนี้)
  /// The lines that are saved: a receipt leaves out those left at 0.
  List<Json> get taken => [
    for (final l in lines)
      if (!receive || (l['quantity'] as int) > 0) l,
  ];

  // ▸ เพิ่มทุกสี/ไซซ์ของรุ่นที่เลือกในครั้งเดียว จำนวนเริ่มที่ 0
  // ▸ ↳ เรียกเมื่อ: กดปุ่ม "เพิ่มทั้งรุ่น" | ไซซ์ที่มีในรายการแล้วไม่เพิ่มซ้ำ
  /// Every colour and size of the chosen product at once, at 0 each, to type
  /// what came of each: a delivery is mostly whole size runs.
  Future<void> addModel() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final p = await pickSku(context, s, title: 'เลือกรุ่นที่รับเข้า');
    if (p == null || !mounted) return;
    final all = [
      for (final x in s.products)
        if (x['id'] == p['id'] ||
            (p['model_id'] != null && x['model_id'] == p['model_id']))
          x,
    ]..sort(compareVariants);
    var added = 0, full = false;
    setState(() {
      for (final x in all) {
        if (lines.any((l) => l['id'] == x['id'] && l['location'] == location)) {
          continue;
        }
        if (lines.length >= maxLines) {
          full = true;
          break;
        }
        lines.add({'id': x['id'], 'location': location, 'quantity': 0});
        added++;
      }
      error = null;
    });
    toast(
      context,
      full
          ? 'เพิ่มได้ $added ไซซ์ ใบรับหนึ่งใบมีได้ไม่เกิน $maxLines รายการ บันทึกใบนี้ก่อนแล้วรับที่เหลือในใบใหม่'
          : added == 0
          ? 'ทุกไซซ์ของรุ่นนี้อยู่ในรายการแล้ว'
          : 'เพิ่ม $added ไซซ์แล้ว ใส่จำนวนที่รับจริงของแต่ละไซซ์ ไซซ์ที่ไม่ได้มาปล่อยเป็น 0',
    );
  }

  // ▸ สแกนรับของทีละชิ้น: ทุกครั้งที่สแกน จำนวนของสินค้านั้นเพิ่ม 1
  /// Receiving by scanning one piece after another: each scan adds one of
  /// that product at the place chosen at the top.
  Future<void> scanIn() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await scanMany(
      context,
      hint: 'สแกนป้ายทีละชิ้น ทุกครั้งที่สแกนจะนับเพิ่ม 1 ชิ้น',
      onCode: (code) async {
        final p = s.scannedProduct(code);
        if (p == null) {
          return (message: 'ไม่พบสินค้าของป้ายนี้', ok: false);
        }
        var line = lines
            .where((l) => l['id'] == p['id'] && l['location'] == location)
            .firstOrNull;
        if (line == null && lines.length >= maxLines) {
          return (
            message: 'ใบรับหนึ่งใบมีได้ไม่เกิน $maxLines รายการ',
            ok: false,
          );
        }
        if (line != null && (line['quantity'] as int) >= 9999) {
          return (message: 'รายการหนึ่งรับได้ไม่เกิน 9,999 ชิ้น', ok: false);
        }
        final l = line ?? {'id': p['id'], 'location': location, 'quantity': 0};
        setState(() {
          if (line == null) lines.add(l);
          l['quantity'] = (l['quantity'] as int) + 1;
          error = null;
        });
        return (
          message: '${productLabel(p)} · รับ ${l['quantity']} ชิ้น',
          ok: true,
        );
      },
    );
  }

  // ▸ เริ่มจากใบรับครั้งก่อนของผู้ขายนี้: สินค้า ที่เก็บ และราคาซื้อ (จำนวนเริ่มที่ 0)
  /// Starts from the supplier's last receipt: its products, places and
  /// purchase prices. The quantities start at 0: what arrived is counted anew.
  Future<void> fromLast() async {
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final last = await s.read('/api/stock/receipts/last', {
        'supplier': supplier!['id'],
      });
      if (!mounted) return;
      final items = (last['items'] as List).cast<Map>();
      if (items.isEmpty) {
        return toast(context, 'ยังไม่เคยรับสินค้าจาก${supplier!['name']}');
      }
      var added = 0, full = false;
      setState(() {
        for (final i in items) {
          if (!s.products.any((p) => p['id'] == i['id'])) continue;
          if (lines.any(
            (l) => l['id'] == i['id'] && l['location'] == i['location'],
          )) {
            continue;
          }
          if (lines.length >= maxLines) {
            full = true;
            break;
          }
          lines.add({'id': i['id'], 'location': i['location'], 'quantity': 0});
          // What this supplier charged last time, to type over if it changed.
          if (i['unit_cost'] is int) {
            costOf('${i['id']}').text = money(i['unit_cost'] as int);
          }
          added++;
        }
        error = null;
      });
      toast(
        context,
        full
            ? 'เพิ่มได้ $added รายการ ใบรับหนึ่งใบมีได้ไม่เกิน $maxLines รายการ'
            : 'เพิ่ม $added รายการจาก ${(last['receipt'] as Map)['number']} แล้ว ใส่จำนวนที่รับจริง สิ่งที่ไม่ได้มาปล่อยเป็น 0',
      );
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ เลือกผู้ขายของใบรับ
  Future<void> chooseSupplier() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final chosen = await pickSupplier(context, s);
    if (chosen == null || !mounted) return;
    setState(() {
      supplier = {
        'id': chosen['id'],
        'code': chosen['code'],
        'name': chosen['name'],
      };
      error = null;
    });
  }

  // ▸ บันทึกเอกสาร (รับเข้าหรือย้าย)
  // ▸ ↳ ขั้นตอน: ตรวจทุกบรรทัด → รับเข้าเรียก store.receiveStock, ย้ายเรียก store.transferStock
  Future<void> save() async {
    // A price of 0 is taken only for goods given free: a forgotten price would
    // make the profit look higher than it is.
    final free = receive
        ? {
            for (final l in taken)
              if (unitCost('${l['id']}') == 0) '${l['id']}',
          }
        : const <String>{};
    if (free.isNotEmpty &&
        !await confirmAction(
          context,
          'ราคาซื้อ 0 บาท เป็นของแถมใช่ไหม?',
          '${free.map((id) => productLabel(s.product(id))).join('\n')}\n\n'
              'ถ้าเป็นของที่ซื้อมา ให้กลับไปใส่ราคาซื้อ ของแถมจะไม่เปลี่ยนต้นทุนล่าสุดของสินค้า',
          action: 'ใช่ เป็นของแถม',
          back: 'กลับไปใส่ราคา',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final saved = receive
          ? await s.receiveStock(
              [
                for (final l in taken)
                  {
                    ...l,
                    'unit_cost': unitCost('${l['id']}'),
                    if (free.contains('${l['id']}')) 'free': true,
                  },
              ],
              '${supplier!['id']}',
              invoice.text.trim(),
            )
          : await s.transferStock([
              for (final l in lines) {'id': l['id'], 'quantity': l['quantity']},
            ], location);
      // Saved: the draft has done its job.
      _done = true;
      if (_draft != null) unawaited(s.saveDraft(_draft!, null));
      if (mounted) {
        final number = saved['number'] == null ? '' : ' ${saved['number']}';
        toast(
          context,
          !receive
              ? 'ย้ายสินค้าแล้ว$number'
              : 'รับสินค้าเข้าแล้ว$number · ราคาซื้อรวม ${baht((saved['total_cost'] ?? 0) as int)} ยังไม่ได้จ่าย',
        );
        if (receive) {
          await offerLabels();
        } else {
          Navigator.pop(context);
        }
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  // ▸ หลังรับของ: เสนอพิมพ์ป้ายบาร์โค้ดของร้านติดทุกชิ้นที่รับเข้า
  // ▸ ↳ ของในร้านสแกนได้เฉพาะป้ายที่แอปพิมพ์ ของใหม่จึงต้องมีป้ายก่อนขายหรือนับ
  /// After goods come in: only the labels the app prints are scanned, so the
  /// new pieces are offered their labels, one a piece, before they are sold
  /// or counted.
  Future<void> offerLabels() async {
    final pieces = <String, int>{};
    for (final l in taken) {
      pieces.update(
        '${l['id']}',
        (n) => n + (l['quantity'] as int),
        ifAbsent: () => l['quantity'] as int,
      );
    }
    final total = pieces.values.fold(0, (a, n) => a + n);
    final wanted = await confirmAction(
      context,
      'พิมพ์ป้ายของที่รับเข้าไหม?',
      'ของในร้านสแกนได้เฉพาะป้ายของร้าน ของที่รับเข้า $total ชิ้นต้องติดป้ายบาร์โค้ดก่อนขายหรือนับ '
          'กด “พิมพ์ป้าย” แล้วแอปใส่ป้ายให้ชิ้นละ 1 ป้าย ปรับจำนวนได้ก่อนสร้างไฟล์',
      action: 'พิมพ์ป้าย $total ป้าย',
      back: 'ไว้ทีหลัง',
    );
    if (!mounted) return;
    if (!wanted) {
      Navigator.pop(context);
      return;
    }
    await Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => LabelsPage(store: s, initial: pieces),
      ),
    );
  }

  // ▸ ปุ่มหนึ่งในสี่ทางเพิ่มของเข้าใบรับ: ไอคอนบน คำล่าง ตัดได้สองบรรทัด
  /// One of the four ways to add goods to a receipt: the icon above its words,
  /// which may take two lines.
  Widget _way(Key key, IconData icon, String words, VoidCallback? onTap) =>
      OutlinedButton(
        key: key,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(72),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        ),
        onPressed: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon),
            const SizedBox(height: 4),
            Text(words, textAlign: TextAlign.center),
          ],
        ),
      );

  // ▸ บรรทัดของใบรับ จัดกลุ่มตามรุ่น (ลำดับตามที่เพิ่ม)
  /// The receipt's lines, the sizes of one product together, in the order
  /// they were added.
  List<List<Json>> get groups {
    final by = <String, List<Json>>{};
    for (final l in lines) {
      final p = s.product(l['id']);
      by.putIfAbsent('${p['model_id'] ?? p['id']}', () => []).add(l);
    }
    return by.values.toList();
  }

  // ▸ perSize = รุ่นที่เปิดให้ใส่ราคาซื้อรายไซซ์
  /// Products whose sizes were bought at different prices: each size shows
  /// its own price field.
  final perSize = <String>{};

  // ▸ modelCosts = ช่องราคาซื้อของทั้งรุ่น (ใส่ครั้งเดียวใช้ทุกไซซ์)
  final modelCosts = <String, TextEditingController>{};

  // ▸ แผงของหนึ่งรุ่นในใบรับ: ราคาซื้อครั้งเดียวทั้งรุ่น และจำนวนของแต่ละไซซ์
  /// One product of a receipt: one purchase price for all its sizes (or one
  /// each, when they differ) and the quantity of each size; 0 = did not come.
  Widget _model(List<Json> g) {
    final first = s.product(g.first['id']);
    final key = '${first['model_id'] ?? first['id']}';
    final ids = {for (final l in g) '${l['id']}'};
    final texts = {for (final id in ids) costOf(id).text.trim()};
    final cost = modelCosts.putIfAbsent(
      key,
      () => TextEditingController(text: texts.length == 1 ? texts.single : ''),
    );
    final split = perSize.contains(key) || texts.length > 1;
    final pieces = g.fold<int>(0, (a, l) => a + (l['quantity'] as int));
    return Padding(
      key: ObjectKey(g.first),
      padding: const EdgeInsets.only(bottom: 24),
      child: Panel(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              modelName(first),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            Text(
              '${g.length} ไซซ์ · รับรวม $pieces ชิ้น',
              style: const TextStyle(color: muted),
            ),
            if (!split)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: TextField(
                  key: Key('model-cost-$key'),
                  controller: cost,
                  enabled: !saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (v) => setState(() {
                    for (final id in ids) {
                      costOf(id).text = v;
                    }
                  }),
                  decoration: const InputDecoration(
                    labelText: 'ราคาซื้อต่อชิ้น ทุกไซซ์ (บาท)',
                    prefixText: '฿ ',
                    isDense: true,
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: Key('model-cost-split-$key'),
                onPressed: saving || texts.length > 1
                    ? null
                    : () => setState(
                        () => split ? perSize.remove(key) : perSize.add(key),
                      ),
                child: Text(
                  texts.length > 1
                      ? 'แต่ละไซซ์ราคาซื้อไม่เท่ากัน ใส่ที่แต่ละไซซ์'
                      : split
                      ? 'ใช้ราคาเดียวทุกไซซ์'
                      : 'ราคาซื้อต่างกันตามไซซ์',
                ),
              ),
            ),
            for (final l in g) _sizeRow(l, split),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: Key('remove-model-$key'),
                onPressed: saving
                    ? null
                    : () => setState(() {
                        lines.removeWhere(g.contains);
                        modelCosts.remove(key)?.dispose();
                        perSize.remove(key);
                      }),
                child: const Text('ลบทั้งรุ่น'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ▸ แถวของหนึ่งไซซ์ในแผงรุ่น: ไซซ์ ที่เก็บ จำนวน (และราคาซื้อเมื่อแยกราคา)
  Widget _sizeRow(Json l, bool split) {
    final p = s.product(l['id']);
    final issue = problem(l);
    return Padding(
      key: ObjectKey(l),
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  variantOrName(p),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              QuantityPill(
                fieldKey: Key('qty-${l['id']}'),
                value: l['quantity'],
                min: 0,
                enabled: !saving,
                onChanged: (v) => setState(() {
                  l['quantity'] = v;
                  placeError = null;
                }),
              ),
            ],
          ),
          Row(
            children: [
              ActionChip(
                key: Key('line-place-${l['id']}'),
                avatar: const Icon(Icons.swap_horiz, size: 18),
                label: Text('เก็บที่${place(l['location'])}'),
                onPressed: saving ? null : () => movePlace(l),
              ),
              const SizedBox(width: 8),
              if (split)
                Expanded(
                  child: TextField(
                    key: Key('cost-${l['id']}-${l['location']}'),
                    controller: costOf('${l['id']}'),
                    enabled: !saving,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'ราคาซื้อต่อชิ้น',
                      prefixText: '฿ ',
                      isDense: true,
                    ),
                  ),
                ),
            ],
          ),
          if (issue != null) Text(issue, style: const TextStyle(color: amber)),
        ],
      ),
    );
  }

  // ▸ สร้างแถวของสินค้าหนึ่งบรรทัดในเอกสาร
  Widget _line(Json l) {
    final p = s.product(l['id']);
    final issue = problem(l);
    return Padding(
      // One state per line object: a joined or moved line shows its own number.
      key: ObjectKey(l),
      padding: EdgeInsets.only(bottom: receive ? 24 : 10),
      child: Panel(
        padding: receive
            ? const EdgeInsets.all(18)
            : const EdgeInsets.fromLTRB(16, 12, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  modelName(p),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (variantLabel(p).isNotEmpty)
                  Text(variantLabel(p), style: const TextStyle(color: muted)),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    receive ? 'จำนวนที่รับ (ชิ้น)' : 'จำนวนที่ย้าย (ชิ้น)',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                QuantityPill(
                  fieldKey: Key('qty-${l['id']}'),
                  value: l['quantity'],
                  min: receive ? 0 : 1,
                  enabled: !saving,
                  onChanged: (v) => setState(() {
                    l['quantity'] = v;
                    placeError = null;
                  }),
                ),
              ],
            ),
            if (receive)
              Padding(
                padding: const EdgeInsets.only(top: 18, bottom: 12),
                child: TextField(
                  key: Key('cost-${l['id']}-${l['location']}'),
                  controller: costOf('${l['id']}'),
                  enabled: !saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'ราคาซื้อต่อชิ้น (บาท)',
                    prefixText: '฿ ',
                    isDense: true,
                    errorText:
                        costOf('${l['id']}').text.trim().isNotEmpty &&
                            unitCost('${l['id']}') == null
                        ? 'ใส่เป็นตัวเลข เช่น 120 หรือ 120.50'
                        : null,
                  ),
                ),
              ),
            if (receive && issue != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(issue, style: const TextStyle(color: amber)),
              ),
            Row(
              children: [
                // A receipt line can go to the other place than the rest.
                if (receive)
                  ActionChip(
                    key: Key('line-place-${l['id']}'),
                    avatar: const Icon(Icons.swap_horiz, size: 18),
                    label: Text('เก็บที่${place(l['location'])}'),
                    onPressed: saving ? null : () => movePlace(l),
                  ),
                Expanded(
                  child: receive
                      ? const SizedBox.shrink()
                      : Text(
                          issue ??
                              '${place(location)} ${p[location]} → เหลือ ${(p[location] as int) - (l['quantity'] as int)} ชิ้น',
                          style: TextStyle(
                            color: issue == null ? muted : amber,
                          ),
                        ),
                ),
                TextButton(
                  onPressed: saving
                      ? null
                      : () => setState(() => lines.remove(l)),
                  child: const Text('ลบ'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ▸ ListenableBuilder วาดใหม่เมื่อข้อมูลของร้านเปลี่ยน
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (context, _) {
      final ready = taken.isNotEmpty && lines.every((l) => problem(l) == null);
      _keep();
      return PopScope(
        canPop: !saving,
        child: PageFrame(
          busy: saving,
          unsaved: lines.isNotEmpty,
          // A list started from the menu is kept on the phone: leaving says
          // so, and can clear it instead.
          onDiscardDraft: _draft == null
              ? null
              : () {
                  _done = true;
                  unawaited(s.saveDraft(_draft!, null));
                },
          saves: [receive ? '/api/stock/receipts' : '/api/stock/transfers'],
          onPendingSaved: (saved) {
            _done = true;
            if (_draft != null) unawaited(s.saveDraft(_draft!, null));
            Navigator.pop(context);
          },
          title: receive ? 'รับสินค้าเข้า' : 'ย้ายสินค้า',
          help: receive ? 'รับสินค้าเข้า' : 'เติมเชลฟ์จากกล่อง',
          store: s,
          bottom: WhyNot(
            reason: saving
                ? null
                : receive && supplier == null
                ? 'เลือกผู้ขายก่อน'
                : lines.isEmpty
                ? 'เพิ่มสินค้าอย่างน้อยหนึ่งรายการก่อน'
                : taken.isEmpty
                ? 'ใส่จำนวนที่รับอย่างน้อยหนึ่งรายการ'
                : !ready
                ? 'แก้จำนวนก่อน: ${[for (final l in lines)
                    if (problem(l) != null) '${productLabel(s.product(l['id']))} ${problem(l)}'].first}'
                : saveBlocked(s),
            child: FilledButton(
              key: const Key('submit-bulk-transfer'),
              onPressed:
                  saving ||
                      !ready ||
                      !s.online ||
                      s.pending != null ||
                      (receive && supplier == null)
                  ? null
                  : save,
              child: Text(
                saving
                    ? 'กำลังบันทึก…'
                    : lines.isEmpty
                    ? (receive ? 'ยืนยันรับสินค้าเข้า' : 'ยืนยันย้ายสินค้า')
                    : receive
                    ? 'ยืนยันรับเข้า ${taken.length} รายการ'
                    : 'ยืนยันย้าย ${lines.length} รายการ',
              ),
            ),
          ),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (restored > 0 && lines.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Panel(
                    key: const Key('draft-restored'),
                    color: brandTint,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'นำรายการที่ทำค้างไว้กลับมาให้แล้ว $restored รายการ ตรวจอีกครั้งก่อนยืนยัน',
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            key: const Key('discard-draft'),
                            onPressed: saving
                                ? null
                                : () => setState(() {
                                    lines.clear();
                                    invoice.clear();
                                    supplier = null;
                                    costs.clear();
                                    restored = 0;
                                  }),
                            child: const Text('ไม่ใช้ เริ่มรายการใหม่'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Text(
                receive ? 'เก็บสินค้าไว้ที่' : 'ย้ายจาก',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              SegmentedButton<String>(
                key: const Key('stock-location'),
                // Shelf first, box second, on every page that offers the two.
                segments: receive
                    ? const [
                        ButtonSegment(value: 'shelf', label: Text('เชลฟ์')),
                        ButtonSegment(value: 'box', label: Text('กล่อง')),
                      ]
                    : [
                        for (final (from, words) in const [
                          ('box', 'กล่อง → เชลฟ์'),
                          ('shelf', 'เชลฟ์ → กล่อง'),
                        ])
                          ButtonSegment(
                            value: from,
                            label: Text(
                              words,
                              softWrap: false,
                              style: TextStyle(
                                fontWeight: location == from
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                      ],
                // With large text the tick would push the chosen words onto
                // two lines; the chosen side is then the tinted one in bold.
                showSelectedIcon: receive || !largeText(context),
                selected: {location},
                onSelectionChanged: saving ? null : (v) => changePlace(v.first),
              ),
              if (placeError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    placeError!,
                    key: const Key('place-error'),
                    style: formErrorStyle,
                  ),
                ),
              if (receive) ...[
                const SectionLabel('ผู้ขาย'),
                OutlinedButton.icon(
                  key: const Key('choose-supplier'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                    alignment: Alignment.centerLeft,
                  ),
                  onPressed: saving ? null : chooseSupplier,
                  icon: const Icon(Icons.local_shipping_outlined),
                  label: Text(
                    supplier == null
                        ? 'เลือกผู้ขาย'
                        : '${supplier!['name']} (รหัส ${supplier!['code']}) · แตะเพื่อเปลี่ยน',
                  ),
                ),
              ],
              const SectionLabel('สินค้า'),
              // A receipt shows the sizes of one product together, one row
              // each, under one purchase price.
              for (final g
                  in receive
                      ? groups
                      : [
                          for (final l in lines) [l],
                        ])
                g.length == 1 ? _line(g.single) : _model(g),
              if (!receive)
                OutlinedButton.icon(
                  key: const Key('add-line'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                  ),
                  onPressed: saving ? null : add,
                  icon: const Icon(Icons.add),
                  label: Text(lines.isEmpty ? 'เลือกสินค้า' : 'เพิ่มสินค้าอีก'),
                )
              else ...[
                LayoutBuilder(
                  builder: (context, constraints) {
                    final stacked =
                        largeText(context) || constraints.maxWidth < 340;
                    final width = stacked
                        ? constraints.maxWidth
                        : (constraints.maxWidth - 10) / 2;
                    final choices = [
                      _way(
                        const Key('add-line'),
                        Icons.add,
                        lines.isEmpty ? 'เลือกสินค้า' : 'เพิ่มสินค้าอีก',
                        saving ? null : add,
                      ),
                      _way(
                        const Key('add-model'),
                        Icons.grid_view,
                        'เพิ่มทั้งรุ่น (ทุกไซซ์)',
                        saving ? null : addModel,
                      ),
                      _way(
                        const Key('scan-in'),
                        Icons.qr_code_scanner,
                        'สแกนรับทีละชิ้น',
                        saving ? null : scanIn,
                      ),
                      _way(
                        const Key('from-last'),
                        Icons.history,
                        'ดึงจากใบรับครั้งก่อน',
                        saving || supplier == null ? null : fromLast,
                      ),
                    ];
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final choice in choices)
                          SizedBox(width: width, child: choice),
                      ],
                    );
                  },
                ),
                if (supplier == null && !saving)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      'เลือกผู้ขายก่อน แล้วดึงรายการจากใบรับครั้งก่อนได้',
                      style: TextStyle(color: muted, fontSize: 15),
                    ),
                  ),
              ],
              if (receive && lines.isNotEmpty) ...[
                const SizedBox(height: 16),
                TextField(
                  key: const Key('invoice-no'),
                  controller: invoice,
                  enabled: !saving,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: 'เลขที่บิลของผู้ขาย (ถ้ามี)',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  totalCost == null
                      ? 'ใส่ราคาซื้อให้ครบทุกรายการ แล้วระบบจะรวมยอดให้'
                      : 'ราคาซื้อรวมใบนี้ ${baht(totalCost!)}',
                  key: const Key('receipt-total'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                // Receiving moves no money: paying is recorded apart.
                const InfoNote(
                  'การจ่ายเงินผู้ขายบันทึกแยกภายหลัง ที่หน้า “ผู้ขาย” โดยผู้จัดการ',
                ),
              ],
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(error!, style: formErrorStyle),
                ),
            ],
          ),
        ),
      );
    },
  );
}
