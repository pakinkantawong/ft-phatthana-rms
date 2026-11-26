// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   รายงานยอดขาย (วัน สัปดาห์ เดือน ปี), หน้าตรวจว่าบิล เงิน และสต็อกตรงกัน, และหน้ารวมวิธีทำ
// │ ■ ใครใช้
// │   รายงานและหน้าตรวจข้อมูล: ผู้จัดการ | หน้าวิธีทำ: ทุกคน
// │ ■ ขั้นตอนหลัก
// │   เลือกชนิดช่วง → store.salesReport(from, to) → รวมยอดเป็นกลุ่ม → แสดงยอด กำไร และสินค้าขายดี
// └────────────────────────────────────────────────────────────

// The sales report, the records check, and the how-to guide.
import 'package:flutter/material.dart';

import '../store.dart';
import 'operations.dart';
import 'guide.dart';
import 'theme.dart';

// ▸ enum ReportKind = ชนิดข้อมูลที่มีค่าได้แค่ 4 แบบ ปลอดภัยกว่าการใช้ข้อความ
/// The reports of a day, a week, a month and a year (SE02 v.3 FR-31). Every
/// figure is taken by the day each bill belongs to, so a week that runs
/// across the end of a month is split between the two months.
enum ReportKind { day, week, month, year }

// ▸ _kindLabel = ป้ายภาษาไทยของแต่ละช่วง
const _kindLabel = {
  ReportKind.day: 'วัน',
  ReportKind.week: 'สัปดาห์',
  ReportKind.month: 'เดือน',
  ReportKind.year: 'ปี',
};
// ▸ _fullMonths = ชื่อเดือนเต็มภาษาไทย
const _fullMonths = [
  'มกราคม',
  'กุมภาพันธ์',
  'มีนาคม',
  'เมษายน',
  'พฤษภาคม',
  'มิถุนายน',
  'กรกฎาคม',
  'สิงหาคม',
  'กันยายน',
  'ตุลาคม',
  'พฤศจิกายน',
  'ธันวาคม',
];
// ▸ แปลงวันที่เป็นข้อความ yyyy-mm-dd
String _iso(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
// ▸ แปลงข้อความ yyyy-mm-dd เป็นวันที่
DateTime _dayOf(String iso) =>
    DateTime.parse('${iso.substring(0, 10)}T00:00:00Z');

/// The first and last day of the period of [kind] that holds [day]. A week
/// runs from Sunday to Saturday: the shop closes its week on Saturday.
(DateTime, DateTime) reportPeriod(ReportKind kind, DateTime day) =>
    switch (kind) {
      ReportKind.day => (day, day),
      ReportKind.week => (
        day.subtract(Duration(days: day.weekday % 7)),
        day.add(Duration(days: 6 - day.weekday % 7)),
      ),
      ReportKind.month => (
        DateTime.utc(day.year, day.month),
        DateTime.utc(day.year, day.month + 1, 0),
      ),
      ReportKind.year => (
        DateTime.utc(day.year),
        DateTime.utc(day.year, 12, 31),
      ),
    };

// ▸ ชื่อของช่วงรายงานเป็นคำของร้าน
/// The period in the shop's words: "อาทิตย์ 4 ต.ค. – เสาร์ 10 ต.ค. 2569",
/// "ตุลาคม 2569", "ปี 2569".
String reportPeriodLabel(
  ReportKind kind,
  DateTime first,
  DateTime last,
) => switch (kind) {
  ReportKind.day => thaiDay(_iso(first)),
  ReportKind.week =>
    'อาทิตย์ ${first.day} ${thaiMonths[first.month - 1]} – เสาร์ ${thaiDay(_iso(last))}',
  ReportKind.month => '${_fullMonths[first.month - 1]} ${first.year + 543}',
  ReportKind.year => 'ปี ${first.year + 543}',
};

// ▸ ━━ ส่วน: หน้ารายงานยอดขาย ━━
// ▸ SalesReportPage เป็น StatefulWidget เพราะเก็บช่วงที่เลือก (kind) และวันที่ที่ยึด (anchor) ซึ่งเปลี่ยนเมื่อกดปุ่ม
class SalesReportPage extends StatefulWidget {
  const SalesReportPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<SalesReportPage> createState() => _SalesReportPageState();
}

// ▸ State ของหน้ารายงาน
class _SalesReportPageState extends State<SalesReportPage> {
  // ▸ kind = ช่วงของรายงานที่เลือก เริ่มที่สัปดาห์
  ReportKind kind = ReportKind.week;
  // ▸ anchor = วันที่หนึ่งวันในช่วงที่กำลังดู ใช้หาวันแรกและวันสุดท้ายของช่วง
  late DateTime anchor = _dayOf(newest);

  // ▸ วันล่าสุดที่มียอดขายได้ (รอบที่กำลังขาย หรือวันนี้)
  /// The newest day there can be sales for: the round being traded in when
  /// it runs ahead of the calendar (after 17:00), else today.
  String get newest {
    final open = '${widget.store.businessDay?['open'] ?? ''}';
    final today = bangkokDay();
    return open.compareTo(today) > 0 ? open : today;
  }

  (DateTime, DateTime) get period => reportPeriod(kind, anchor);
  // ▸ ช่วงที่ดูถึงวันล่าสุดแล้วหรือไม่
  bool get atNewest => !period.$2.isBefore(_dayOf(newest));

  // ▸ เลื่อนช่วงรายงานไปข้างหน้าหรือย้อนหลัง n ช่วง
  // ▸ ↳ รับ: n (ลบ = ย้อนหลัง, บวก = ไปข้างหน้า) | ไปได้ไม่เกินวันล่าสุดที่มียอดขาย
  void step(int n) => setState(() {
    anchor = switch (kind) {
      ReportKind.day => anchor.add(Duration(days: n)),
      ReportKind.week => anchor.add(Duration(days: 7 * n)),
      ReportKind.month => DateTime.utc(anchor.year, anchor.month + n),
      ReportKind.year => DateTime.utc(anchor.year + n),
    };
  });

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final (first, last) = period;
    // Days that have not come yet are not asked for.
    final end = last.isAfter(_dayOf(newest)) ? _dayOf(newest) : last;
    final from = _iso(first), to = _iso(end);
    // ▸ PageFrame = โครงหน้ามาตรฐานของแอป
    return PageFrame(
      title: 'รายงานยอดขาย',
      store: widget.store,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: SegmentedButton<ReportKind>(
              key: const Key('report-range'),
              showSelectedIcon: false,
              segments: [
                for (final k in ReportKind.values)
                  ButtonSegment(value: k, label: Text(_kindLabel[k]!)),
              ],
              selected: {kind},
              onSelectionChanged: (v) => setState(() => kind = v.first),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(
              reportPeriodLabel(kind, first, last),
              key: const Key('report-period'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('report-prev'),
                    onPressed: () => step(-1),
                    icon: const Icon(Icons.chevron_left),
                    label: const Text('ก่อนหน้า'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('report-next'),
                    onPressed: atNewest ? null : () => step(1),
                    icon: const Icon(Icons.chevron_right),
                    iconAlignment: IconAlignment.end,
                    label: const Text('ถัดไป'),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            // ▸ Loader<Json> โหลดรายงานของช่วงที่เลือก และโหลดใหม่เองเมื่อ key เปลี่ยน
            child: Loader<Json>(
              key: ValueKey('${kind.name}$from$to'),
              load: () => widget.store.salesReport(from, to),
              builder: (_, r, _) => _SalesReport(report: r, kind: kind),
            ),
          ),
        ],
      ),
    );
  }
}

// ▸ _Group เป็นคลาสธรรมดา (ไม่ใช่ widget) ใช้รวมยอดของหลายวันเป็นหนึ่งบรรทัด (สัปดาห์หรือเดือน)
/// Days added up into one line of the report: a week or a month.
class _Group {
  _Group(this.first) : last = first;
  // ▸ first, last = วันแรกและวันสุดท้ายของกลุ่ม
  final DateTime first;
  DateTime last;
  // ▸ bills = จำนวนบิล, total = ยอดขาย, cost = ต้นทุน, costed = ยอดขายส่วนที่รู้ต้นทุน
  int bills = 0, total = 0, cost = 0, costed = 0;
}

// ▸ _SalesReport เป็น StatelessWidget: วาดรายงานจากข้อมูลที่โหลดมาแล้ว
class _SalesReport extends StatelessWidget {
  const _SalesReport({required this.report, required this.kind});
  // ▸ report = ข้อมูลรายงานจากเซิร์ฟเวอร์
  final Json report;
  final ReportKind kind;

  // ▸ รวมยอดรายวันเข้ากลุ่ม (สัปดาห์หรือเดือน) ตามคีย์ที่กำหนด
  // ▸ ↳ รับ: ยอดรายวัน และฟังก์ชันบอกว่าวันนั้นอยู่กลุ่มใด | คืน: กลุ่ม เรียงใหม่สุดก่อน
  /// The days of the report added up by [keyOf], newest group first.
  List<_Group> _groups(Iterable<Map> days, String Function(DateTime) keyOf) {
    final out = <String, _Group>{};
    for (final d in days) {
      final at = _dayOf('${d['date']}');
      final g = out.putIfAbsent(keyOf(at), () => _Group(at));
      if (at.isBefore(g.first)) continue;
      if (at.isAfter(g.last)) g.last = at;
      g.bills += d['bills'] as int;
      g.total += d['total'] as int;
      g.cost += (d['cost'] as int?) ?? 0;
      g.costed += (d['costed'] as int?) ?? 0;
    }
    return out.values.toList().reversed.toList();
  }

  // ▸ วาดแถวของแต่ละกลุ่มพร้อมแถบเปรียบเทียบ
  Widget _groupRows(List<_Group> groups, String Function(_Group) label) {
    final best = groups.fold<int>(0, (a, g) => g.total > a ? g.total : a);
    return Panel(
      child: Column(
        children: [
          for (final g in groups)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          label(g),
                          style: const TextStyle(fontSize: 17),
                        ),
                      ),
                      Text(
                        g.bills == 0
                            ? 'ไม่มีการขาย'
                            : '${g.bills} บิล · ${baht(g.total)}',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: g.bills == 0 ? muted : ink,
                        ),
                      ),
                    ],
                  ),
                  if (g.costed > 0)
                    Text(
                      'ต้นทุน ${baht(g.cost)} · กำไรขั้นต้น ${baht(g.costed - g.cost)}',
                      style: const TextStyle(fontSize: 15, color: muted),
                    ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: best == 0 ? 0 : g.total / best,
                      minHeight: 8,
                      color: brand,
                      backgroundColor: line,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final days = (report['days'] as List)
        .cast<Map>()
        .toList()
        .reversed
        .toList();
    final top = (report['top'] as List).cast<Map>();
    final total = report['total'] as int, bills = report['bills'] as int;
    final best = days.fold<int>(0, (a, d) => d['total'] > a ? d['total'] : a);
    final sold = days.where((d) => (d['bills'] as int) > 0).length;
    Widget figure(String label, String value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 17))),
          Text(
            value,
            style: TextStyle(
              fontSize: 17,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                report['from'] == report['to']
                    ? 'ยอดขาย ${thaiDay('${report['from']}')}'
                    : 'ยอดขาย ${thaiDay('${report['from']}')} – ${thaiDay('${report['to']}')}',
                style: const TextStyle(color: muted, fontSize: 16),
              ),
              Text(
                baht(total),
                key: const Key('report-total'),
                style: const TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  height: 1.25,
                ),
              ),
              Text(
                days.length == 1
                    ? '$bills บิล'
                    : '$bills บิล · ขายได้ $sold จาก ${days.length} วัน',
                style: const TextStyle(color: muted, fontSize: 16),
              ),
              const Divider(height: 28),
              figure('เงินสด', baht(report['cash'])),
              figure('พร้อมเพย์', baht(report['promptpay'])),
              if (days.length > 1)
                figure(
                  'เฉลี่ยต่อวันที่ขายได้',
                  baht(sold == 0 ? 0 : (total / sold).round()),
                ),
            ],
          ),
        ),
        // Gross profit, from what each piece had cost when it was sold. Pieces
        // sold while no purchase price was known are said apart: no profit is
        // made up for them.
        if (report['omise_transfers'] is Map) ...[
          const SectionLabel('ข้อมูลรับเงินและยอดโอนจาก Omise'),
          Panel(
            key: const Key('omise-automatic-report'),
            child: Builder(
              builder: (_) {
                final t = Map<String, dynamic>.from(report['omise_transfers']);
                final sync = Map<String, dynamic>.from(t['sync'] ?? {});
                final fees = Map<String, dynamic>.from(t['charge_fees'] ?? {});
                int n(Map values, String key) =>
                    int.parse('${values[key] ?? 0}');
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (sync['enabled'] != true)
                      const Text(
                        'ยังใช้โหมดจำลอง QR · ข้อมูลยอดโอนและค่าธรรมเนียมจริงจะแสดงเมื่อเปิด Omise Live',
                      )
                    else ...[
                      Text(
                        sync['mode'] == 'TEST'
                            ? 'ข้อมูล Omise ทดสอบ ไม่ใช่เงินจริง'
                            : 'บันทึกอัตโนมัติจาก Omise ไม่ต้องกรอกเอง',
                      ),
                      if (sync['last_success_at'] != null)
                        Text(
                          'ตรวจสำเร็จล่าสุด ${dateLabel(sync['last_success_at'].toString())}',
                        )
                      else
                        const Text(
                          'กำลังรอข้อมูลจาก Omise ยังไม่ถือว่าข้อมูลครบ',
                        ),
                      if (sync['backfilling'] == true)
                        const InfoNote('กำลังดึงประวัติ ตัวเลขยังไม่ครบ'),
                      if (sync['last_error'] != null)
                        const InfoNote(
                          'ดึงข้อมูลล่าสุดไม่สำเร็จ แสดงข้อมูลที่ตรวจได้ครั้งก่อน ระบบจะตรวจซ้ำอัตโนมัติ',
                        ),
                      if ((t['pending_transfers'] ?? 0) > 0)
                        Text(
                          'ยังมีรายการรอโอนทั้งหมด ${t['pending_transfers']} รายการ',
                        ),
                      if ((t['failed_transfers'] ?? 0) > 0)
                        Text(
                          'Omise แจ้งโอนไม่สำเร็จ ${t['failed_transfers']} รายการ',
                        ),
                      if ((t['waiting_fees'] ?? 0) > 0)
                        Text(
                          'รอข้อมูลค่าธรรมเนียม ${t['waiting_fees']} รายการ',
                        ),
                      const SizedBox(height: 8),
                      if ((fees['count'] ?? 0) == 0 &&
                          ((t['waiting_fees'] ?? 0) > 0 ||
                              sync['last_success_at'] == null))
                        const Text(
                          'ยังไม่ทราบยอดค่าธรรมเนียม กำลังรอข้อมูล Omise',
                        )
                      else ...[
                        Text(
                          'ค่าธรรมเนียมรับชำระ เฉพาะ ${fees['count'] ?? 0} รายการที่ตรวจได้ (รวม VAT) ตามวันรับชำระ',
                        ),
                        figure('ยอดรับผ่าน Omise', baht(n(fees, 'gross'))),
                        figure('ค่าธรรมเนียมรับชำระ', baht(n(fees, 'fee'))),
                        figure('ยอดสุทธิใน Omise', baht(n(fees, 'net'))),
                      ],
                      const Divider(),
                      Text(
                        'ยอดโอนสำเร็จ ${t['count']} รายการ ตามวันที่ Omise ยืนยัน',
                      ),
                      if ((t['count'] ?? 0) == 0 &&
                          (sync['last_success_at'] == null ||
                              sync['backfilling'] == true))
                        const Text('กำลังตรวจยอดโอน ยังไม่ถือว่ายอดเป็นศูนย์')
                      else ...[
                        figure('ยอดก่อนหักค่าโอน', baht(n(t, 'gross'))),
                        figure('ค่าธรรมเนียมโอน (รวม VAT)', baht(n(t, 'fee'))),
                        figure('ยอดโอนเข้าบัญชีร้าน', baht(n(t, 'deposited'))),
                      ],
                      const Text(
                        'แยกจากยอดขายและกำไรขั้นต้น ไม่บันทึกยอดขายหรือเงินลิ้นชักซ้ำ',
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
        if (report['profit'] is Map) ...[
          const SectionLabel('กำไรขั้นต้น'),
          Panel(
            key: const Key('report-profit'),
            child: Builder(
              builder: (_) {
                final p = Map<String, dynamic>.from(report['profit'] as Map);
                final unknown = p['pieces_without_cost'] as int;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    figure('ยอดขายที่รู้ต้นทุน', baht(p['sales'] as int)),
                    figure('ต้นทุนสินค้าที่ขาย', baht(p['cost'] as int)),
                    const Divider(height: 20),
                    figure('กำไรขั้นต้น', baht(p['gross'] as int)),
                    if (unknown > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          'ยังไม่รวม $unknown ชิ้น ยอดขาย ${baht(p['sales_without_cost'] as int)} '
                          'ที่ขายตอนยังไม่มีราคาซื้อในระบบ (สินค้าที่ยังไม่เคยบันทึกรับเข้าพร้อมราคาซื้อ)',
                          key: const Key('profit-unknown'),
                          style: const TextStyle(fontSize: 15, color: amber),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
        // Exchanges finished in the period (FR-18, FR-19). The money is already
        // in the figures above where it was received or given back.
        if (report['exchanges'] is Map) ...[
          const SectionLabel('การเปลี่ยนสินค้า'),
          Panel(
            key: const Key('report-exchanges'),
            child: Builder(
              builder: (_) {
                final x = Map<String, dynamic>.from(report['exchanges'] as Map);
                if ((x['count'] as int) == 0) {
                  return const Text(
                    'ไม่มีการเปลี่ยนสินค้าในช่วงนี้',
                    style: TextStyle(color: muted, fontSize: 16),
                  );
                }
                final byManager = x['refunded_by_manager'] as int;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    figure('เปลี่ยนสินค้าเสร็จ', '${x['count']} รายการ'),
                    figure(
                      'ลูกค้าจ่ายส่วนต่าง เงินสด',
                      baht(x['received_cash'] as int),
                    ),
                    figure(
                      'ลูกค้าจ่ายส่วนต่าง QR',
                      baht(x['received_qr'] as int),
                    ),
                    figure('ร้านคืนส่วนต่าง', baht(x['refunded'] as int)),
                    if (byManager > 0)
                      figure('ในนั้นผู้จัดการจ่ายแทน', baht(byManager)),
                    const Divider(height: 20),
                    figure(
                      'ต้นทุนของที่รับคืน',
                      baht((x['cost_back'] ?? 0) as int),
                    ),
                    figure(
                      'ต้นทุนของที่ให้ไปใหม่',
                      baht((x['cost_out'] ?? 0) as int),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
        const SectionLabel('สินค้าขายดี'),
        Panel(
          child: top.isEmpty
              ? const Text(
                  'ยังไม่มีการขายในช่วงนี้',
                  style: TextStyle(color: muted, fontSize: 16),
                )
              : Column(
                  children: [
                    for (final (i, t) in top.indexed)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 30,
                              child: Text(
                                '${i + 1}.',
                                style: const TextStyle(
                                  fontSize: 17,
                                  color: muted,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                productLabel(t),
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '${t['quantity']} ชิ้น',
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  baht(t['amount']),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: muted,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        // A year by its months; a month by its weeks, each week cut at the
        // month's own first and last day.
        if (kind == ReportKind.year) ...[
          const SectionLabel('ยอดขายแต่ละเดือน'),
          // ▸ KeyedSubtree ใส่ key ให้ส่วนหนึ่งของหน้า เพื่อให้ชุดทดสอบหาเจอ
          KeyedSubtree(
            key: const Key('report-months'),
            child: _groupRows(
              _groups(
                report['days'].cast<Map>(),
                (d) => '${d.year}-${d.month}',
              ),
              (g) => '${_fullMonths[g.first.month - 1]} ${g.first.year + 543}',
            ),
          ),
        ],
        if (kind == ReportKind.month) ...[
          const SectionLabel('ยอดขายแต่ละสัปดาห์ (นับเฉพาะวันในเดือนนี้)'),
          KeyedSubtree(
            key: const Key('report-weeks'),
            child: _groupRows(
              _groups(
                report['days'].cast<Map>(),
                (d) => _iso(d.subtract(Duration(days: d.weekday % 7))),
              ),
              (g) => g.first == g.last
                  ? '${g.first.day} ${thaiMonths[g.first.month - 1]}'
                  : '${g.first.day}–${g.last.day} ${thaiMonths[g.first.month - 1]}',
            ),
          ),
        ],
        if (kind == ReportKind.week || kind == ReportKind.month)
          const SectionLabel('ยอดขายแต่ละวัน'),
        if (kind == ReportKind.week || kind == ReportKind.month)
          Panel(
            child: Column(
              children: [
                for (final d in days)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                thaiDay('${d['date']}'),
                                style: const TextStyle(fontSize: 17),
                              ),
                            ),
                            Text(
                              (d['bills'] as int) == 0
                                  ? 'ไม่มีการขาย'
                                  : '${d['bills']} บิล · ${baht(d['total'])}',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: (d['bills'] as int) == 0 ? muted : ink,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: best == 0 ? 0 : (d['total'] as int) / best,
                            minHeight: 8,
                            color: brand,
                            backgroundColor: line,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

// ▸ ━━ ส่วน: หน้ารวมวิธีทำ ━━
// ▸ GuidePage เป็น StatelessWidget: รายการหัวข้อคู่มือเป็นค่าคงที่
/// One page of how the shop's day goes in the app: short numbered steps,
/// opened one topic at a time.
class GuidePage extends StatelessWidget {
  const GuidePage({super.key, required this.store});
  final PosStore store;

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final topics = [...guideForEveryone, if (store.manager) ...guideForManager];
    return PageFrame(
      title: 'วิธีใช้',
      store: store,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        children: [
          const Text(
            'แตะหัวข้อเพื่อดูขั้นตอน',
            style: TextStyle(fontSize: 16, color: muted),
          ),
          const SizedBox(height: 8),
          for (final (title, icon, steps) in topics)
            Card(
              clipBehavior: Clip.antiAlias,
              margin: const EdgeInsets.only(bottom: 10),
              child: Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  key: Key('guide-$title'),
                  leading: Icon(icon, color: brand, size: 28),
                  title: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                  children: [GuideSteps(steps)],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
