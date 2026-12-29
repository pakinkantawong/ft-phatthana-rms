// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   แท็บบิล: รายการบิล (ค้นหา กรองวิธีชำระและวันที่) และยอดขายของวันนี้
// │ ■ ใครใช้
// │   พนักงานและผู้จัดการ
// │ ■ ขั้นตอนหลัก
// │   load → store.history (ทีละหน้า) → แตะบิลเพื่อดูใบเสร็จ
// └────────────────────────────────────────────────────────────

// The bills tab: the list of bills and today's sales.
import 'dart:async';

import 'package:flutter/material.dart';

import '../store.dart';
import 'theme.dart';
import 'checkout.dart';
import 'operations.dart' show thaiDay;

// ▸ ━━ ส่วน: รายการบิล ━━
// ▸ HistoryView เป็น StatefulWidget เพราะเก็บคำค้น ตัวกรอง รายการที่โหลดมา และสถานะกำลังโหลด
class HistoryView extends StatefulWidget {
  const HistoryView({super.key, required this.store, this.scrollController});
  final ScrollController? scrollController;
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<HistoryView> createState() => _HistoryViewState();
}

// ▸ State ของรายการบิล
class _HistoryViewState extends State<HistoryView> {
  // ▸ query = คำค้นหา, method = ตัวกรองวิธีชำระ ('ทั้งหมด' 'เงินสด' 'พร้อมเพย์')
  String query = '', method = 'ทั้งหมด';
  // ▸ search = ตัวควบคุมช่องค้นหา
  final search = TextEditingController();

  // ▸ day = วันที่ที่กรอง (yyyy-mm-dd); null = ทุกวัน
  /// Only the bills of this day (yyyy-mm-dd); null lists every day.
  String? day;
  // ▸ next = ตัวชี้หน้าถัดไปของรายการ, error = ข้อความผิดพลาด
  String? next, error;
  // ▸ loading = กำลังโหลดหรือไม่
  bool loading = false;
  // ▸ generation = เลขรุ่นของคำขอ ใช้ทิ้งผลของคำขอเก่าที่มาถึงช้ากว่าคำขอใหม่
  int generation = 0;
  // ▸ rows = บิลที่โหลดมาแล้ว
  List<Json> rows = [];
  // ▸ debounce = ตัวจับเวลาหน่วงการค้นหา (รอให้หยุดพิมพ์ 0.35 วินาทีก่อนค่อยค้น)
  Timer? debounce;
  // ▸ snapshot = ข้อมูลของร้านชุดที่เห็นล่าสุด ใช้รู้ว่ามีข้อมูลใหม่มาหรือยัง
  Json? snapshot;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    snapshot = widget.store.data;
    load();
  }

  // ▸ didUpdateWidget: ถูกเรียกเมื่อ widget แม่ส่งค่าใหม่มา
  @override
  void didUpdateWidget(covariant HistoryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(snapshot, widget.store.data)) {
      snapshot = widget.store.data;
      debounce?.cancel();
      load();
    }
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    debounce?.cancel();
    generation++;
    search.dispose();
    super.dispose();
  }

  // ▸ แปลงวันที่เป็นข้อความ yyyy-mm-dd
  static String _iso(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  // ▸ วันและเวลาปัจจุบันตามเวลาไทย
  DateTime get _today => DateTime.now().toUtc().add(const Duration(hours: 7));

  // ▸ เปลี่ยนวันที่ที่กรอง แล้วโหลดรายการบิลใหม่
  void showDay(String? value) {
    debounce?.cancel();
    setState(() => day = value);
    load();
  }

  // ▸ เปิดกล่องเลือกวันที่ของบิล
  Future<void> pickDay() async {
    final now = _today;
    // After the 17:00 close, new bills belong to the next business day
    // (SE02 v.3 FR-27). That round must also be available in the filter.
    final open = widget.store.roundDay;
    final newest = open != null && open.compareTo(_iso(now)) > 0
        ? DateTime.parse(open)
        : now;
    final picked = await pickShopDate(
      context,
      title: 'เลือกวันที่ของบิล',
      initial: day == null ? newest : DateTime.parse(day!),
      first: DateTime(now.year - 2),
      last: newest,
      confirm: 'ดูบิลของวันนี้',
    );
    if (picked != null && mounted) showDay(_iso(picked));
  }

  // ▸ โหลดรายการบิล (more = โหลดบิลก่อนหน้ามาต่อท้าย)
  // ▸ ↳ more = true: โหลดบิลที่เก่ากว่ามาต่อท้าย | false: เริ่มรายการใหม่ตามตัวกรอง
  Future<void> load({bool more = false}) async {
    if (more && (loading || next == null)) return;
    final request = ++generation;
    setState(() {
      loading = true;
      error = null;
      if (!more) {
        rows = [];
        next = null;
      }
    });
    try {
      final result = await widget.store.history(
        query: query,
        method: method == 'ทั้งหมด' ? null : method,
        before: more ? next : null,
        day: day,
      );
      if (!mounted || request != generation) return;
      setState(() {
        rows = [
          if (more) ...rows,
          ...(result['rows'] as List).map((r) => Map<String, dynamic>.from(r)),
        ];
        next = result['next']?.toString();
      });
    } catch (e) {
      if (mounted && request == generation) {
        // What the app itself refuses is said in its own words (a backend
        // too old to list one day's bills); anything else is a failed load.
        setState(
          () => error = e is PosError
              ? e.message
              : 'เปิดรายการบิลไม่สำเร็จ กรุณาลองใหม่',
        );
      }
    } finally {
      if (mounted && request == generation) setState(() => loading = false);
    }
  }

  // ▸ คืน Column ตรง ๆ ไม่ใช้ PageFrame/Scaffold เพราะ widget นี้เป็น "เนื้อหาของแท็บ" ที่หน้าหลักมีโครงหน้าอยู่แล้ว
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: TextField(
          controller: search,
          decoration: InputDecoration(
            hintText: 'ค้นหาเลขบิล หรือพนักงาน',
            prefixIcon: const Icon(Icons.search, size: 22),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    key: const Key('clear-bill-search'),
                    tooltip: 'ล้างคำค้น',
                    onPressed: () {
                      search.clear();
                      debounce?.cancel();
                      setState(() => query = '');
                      load();
                    },
                    icon: const Icon(Icons.close),
                  ),
          ),
          onChanged: (v) {
            setState(() => query = v.trim());
            generation++;
            debounce?.cancel();
            debounce = Timer(const Duration(milliseconds: 350), () => load());
          },
        ),
      ),
      Expanded(
        // ▸ RefreshIndicator ทำให้ลากลงเพื่อโหลดใหม่ได้
        child: RefreshIndicator(
          onRefresh: () => load(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            controller: widget.scrollController,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: MediaQuery.sizeOf(context).width < 600
                ? const EdgeInsets.fromLTRB(12, 0, 12, 24)
                : const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              const SizedBox(height: 6),
              // Which day's bills: every day, today, yesterday, or a date.
              Wrap(
                spacing: 5,
                runSpacing: 0,
                children: [
                  for (final (label, value) in [
                    ('ทุกวัน', null),
                    ('วันนี้', _iso(_today)),
                    (
                      'เมื่อวาน',
                      _iso(_today.subtract(const Duration(days: 1))),
                    ),
                  ])
                    ChoiceChip(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 5),
                      key: Key('bills-$label'),
                      label: Text(label),
                      selected: day == value,
                      showCheckmark: false,
                      selectedColor: brand,
                      labelStyle: TextStyle(
                        color: day == value ? Colors.white : ink,
                      ),
                      onSelected: (_) => showDay(value),
                    ),
                  ActionChip(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 5),
                    key: const Key('bills-pick-day'),
                    avatar: const Icon(Icons.event, size: 18),
                    label: Text(
                      day != null &&
                              day != _iso(_today) &&
                              day !=
                                  _iso(_today.subtract(const Duration(days: 1)))
                          ? thaiDay(day!)
                          : 'เลือกวันที่',
                    ),
                    onPressed: pickDay,
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Wrap(
                spacing: 5,
                children: [
                  for (final v in ['ทั้งหมด', 'เงินสด', 'พร้อมเพย์'])
                    ChoiceChip(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 5),
                      label: Text(v),
                      selected: method == v,
                      showCheckmark: false,
                      selectedColor: brand,
                      labelStyle: TextStyle(
                        color: method == v ? Colors.white : ink,
                      ),
                      onSelected: (_) {
                        debounce?.cancel();
                        setState(() => method = v);
                        load();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (loading) const LinearProgressIndicator(minHeight: 2),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          error!,
                          style: const TextStyle(color: amber),
                        ),
                      ),
                      TextButton(
                        key: const Key('retry-load'),
                        onPressed: loading
                            ? null
                            : () => load(more: rows.isNotEmpty),
                        child: const Text('ลองใหม่'),
                      ),
                    ],
                  ),
                ),
              if (rows.isEmpty && !loading && error == null)
                EmptyState(
                  query.isEmpty && day == null && method == 'ทั้งหมด'
                      ? 'ยังไม่มีบิลขาย'
                      : 'ไม่พบบิลที่ตรงกับเงื่อนไข',
                  '',
                  icon: Icons.receipt_long_outlined,
                ),
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Panel(
                    padding: EdgeInsets.zero,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              ReceiptPage(store: widget.store, receipt: r),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 10,
                              runSpacing: 6,
                              children: [
                                Text(
                                  r['id'],
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (r['status'] == 'cancelled')
                                  const StatusTag(
                                    'ยกเลิกแล้ว',
                                    cancelled: true,
                                  ),
                                Text(
                                  baht(r['total']),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '${dateLabel(r['date'])} · ${r['method']} · ${r['actor']}',
                              style: const TextStyle(
                                fontSize: 16,
                                color: muted,
                              ),
                            ),
                            const SizedBox(height: 10),
                            const Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'ดูรายละเอียดบิล',
                                    style: TextStyle(
                                      color: actionBlue,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                                Icon(Icons.chevron_right, color: actionBlue),
                              ],
                            ),
                            if (r['uuid'] != null) ...[
                              const SizedBox(height: 12),
                              ReceiptPdfButton(
                                key: ValueKey('pdf-${r['uuid']}'),
                                store: widget.store,
                                bill: r,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (next != null)
                OutlinedButton(
                  onPressed: loading ? null : () => load(more: true),
                  child: const Text('ดูบิลก่อนหน้า'),
                ),
            ],
          ),
        ),
      ),
    ],
  );
}

// ▸ ━━ ส่วน: ยอดขายของวันนี้ ━━
// ▸ SalesSummary เป็น StatefulWidget เพราะถืองานโหลดรายงาน (Future) และเปลี่ยนเป็นงานใหม่เมื่อข้อมูลของร้านเปลี่ยน
class SalesSummary extends StatefulWidget {
  const SalesSummary({super.key, required this.store, this.compact = false});
  final PosStore store;
  // ▸ compact = แสดงแบบย่อ (ตัวเลขเล็กลง)
  final bool compact;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<SalesSummary> createState() => _SalesSummaryState();
}

class _SalesSummaryState extends State<SalesSummary> {
  // ▸ report = งานโหลดรายงานยอดขายของวัน
  late Future<List<Json>> report;
  Json? snapshot;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    snapshot = widget.store.data;
    report = widget.store.dayReport();
  }

  // ▸ didUpdateWidget: ถูกเรียกเมื่อ widget แม่ส่งค่าใหม่มา
  @override
  void didUpdateWidget(covariant SalesSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(snapshot, widget.store.data)) {
      snapshot = widget.store.data;
      report = widget.store.dayReport();
    }
  }

  // ▸ FutureBuilder วาดกล่องตามสถานะของงานโหลด: ผิดพลาด / กำลังโหลด / ได้ข้อมูล
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(
    future: report,
    builder: (context, result) {
      if (result.hasError) {
        return Panel(
          child: Column(
            children: [
              const Text('เปิดยอดขายวันนี้ไม่สำเร็จ'),
              TextButton(
                // A block, not an arrow: setState() refuses a callback that
                // hands the request itself back.
                onPressed: () => setState(() {
                  report = widget.store.dayReport();
                }),
                child: const Text('ลองใหม่'),
              ),
            ],
          ),
        );
      }
      if (!result.hasData) {
        return const Panel(
          child: SizedBox(
            height: 140,
            child: Center(child: CircularProgressIndicator()),
          ),
        );
      }
      final rows = result.data!;
      int value(String method) => rows
          .where((r) => r['method'] == method)
          .fold(0, (a, b) => a + int.parse('${b['total']}'));
      final total = value('เงินสด') + value('พร้อมเพย์');
      final bills = rows.fold(0, (a, r) => a + (r['bills'] as int));
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'ยอดขายวันนี้',
              style: TextStyle(color: muted, fontSize: 15),
            ),
            Text(
              baht(total),
              style: TextStyle(
                fontSize: widget.compact ? 34 : 40,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
              ),
            ),
            Text(
              '$bills บิล',
              style: const TextStyle(color: muted, fontSize: 15),
            ),
            const SizedBox(height: 20),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: total == 0 ? 0 : value('เงินสด') / total,
                minHeight: 6,
                color: brand,
                backgroundColor: total == 0
                    ? canvas
                    : green.withValues(alpha: .65),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                for (final method in ['เงินสด', 'พร้อมเพย์'])
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.circle,
                              size: 6,
                              color: method == 'เงินสด' ? brand : green,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              method,
                              style: const TextStyle(
                                fontSize: 15,
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          baht(value(method)),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
