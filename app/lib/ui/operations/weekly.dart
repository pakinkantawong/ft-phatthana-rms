// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   สัปดาห์: สรุปยอด ส่งมอบเงินวันเสาร์ สิ่งที่ผู้จัดการทำกับเงินนั้น และเงินทอนเทียบกับ 10,000 บาท
// │ ■ ใครใช้
// │   พนักงานส่งมอบเงิน | ผู้จัดการยืนยัน หักชดเชย นำฝาก และเติมเงินทอน
// │ ■ ขั้นตอนหลัก
// │   ส่งมอบ (handOver) → ผู้จัดการยืนยัน → หักเงินที่ร้านค้างผู้จัดการ (compensate) → นำฝากส่วนที่เหลือ (deposit)
// └────────────────────────────────────────────────────────────

// The week: its summary, handing the money over on Saturday, what the manager
// does with it (takes back what they paid for the shop, deposits the rest),
// and the change fund against 10,000 baht.
part of '../operations.dart';

// ▸ แปลงสถานะของสัปดาห์เป็นคำของร้าน
/// Where a week stands, in the shop's words.
String weekStatusLabel(Object? status) => switch ('$status') {
  'OPEN' => 'สัปดาห์นี้ยังไม่สิ้นสุด',
  'WAITING' => 'รอส่งมอบเงิน',
  'HANDED' => 'ส่งมอบแล้ว รอผู้จัดการยืนยัน',
  _ => 'ผู้จัดการยืนยันรับเงินแล้ว',
};

// ▸ ชื่อสัปดาห์แบบที่ร้านเรียก เช่น อาทิตย์ 4 ต.ค. – เสาร์ 10 ต.ค. 2569
/// A week as the shop says it: "อาทิตย์ 4 ต.ค. – เสาร์ 10 ต.ค. 2569".
String weekLabel(Object? start, Object? end) {
  final a = DateTime.parse('$start'.substring(0, 10));
  return 'อาทิตย์ ${a.day} ${thaiMonths[a.month - 1]} – เสาร์ ${thaiDay('$end')}';
}

// ▸ สร้างบรรทัด ป้าย–ค่า
Widget _weekLine(
  String label,
  String value, {
  bool bold = false,
  Color? color,
  Key? key,
}) => Padding(
  key: key,
  padding: const EdgeInsets.symmetric(vertical: 6),
  child: OverflowBar(
    alignment: MainAxisAlignment.spaceBetween,
    overflowAlignment: OverflowBarAlignment.end,
    spacing: 12,
    overflowSpacing: 2,
    children: [
      Text(
        label,
        style: TextStyle(
          fontSize: 16,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          color: color,
        ),
      ),
      Text(
        value,
        textAlign: TextAlign.right,
        style: TextStyle(
          fontFeatures: AppLayout.numbers,
          fontSize: bold ? 18 : 16,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          color: color,
        ),
      ),
    ],
  ),
);

// ▸ ━━ ส่วน: หน้ารายการสัปดาห์ ━━
// ▸ หน้ารายการสัปดาห์ เป็น StatefulWidget เพราะมีเลขรุ่นสำหรับโหลดใหม่
/// The weeks, newest first, with what each one still waits for.
class WeeksPage extends StatefulWidget {
  const WeeksPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<WeeksPage> createState() => _WeeksPageState();
}

// ▸ State ของหน้ารายการสัปดาห์
class _WeeksPageState extends State<WeeksPage> {
  // ▸ version = เลขรุ่นสำหรับโหลดใหม่
  int version = 0;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'สรุปสัปดาห์และส่งมอบเงิน',
    store: s,
    child: Loader<Json>(
      watch: s,
      key: ValueKey(version),
      load: s.weeks,
      builder: (context, d, _) {
        final rows = (d['rows'] as List).cast<Json>();
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const InfoNote(
              'สัปดาห์ของร้านคือวันอาทิตย์ถึงวันเสาร์ หลังปิดรอบวันเสาร์ 17:00 น. '
              'และนับเงินแล้ว เก็บเงินทอนไว้ในลิ้นชัก 10,000 บาท ส่วนที่เกินส่งมอบให้ผู้จัดการ',
            ),
            const SizedBox(height: 12),
            for (final w in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Panel(
                  padding: EdgeInsets.zero,
                  child: InkWell(
                    key: Key('week-${w['week_start']}'),
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              WeekPage(store: s, start: '${w['week_start']}'),
                        ),
                      );
                      if (mounted) setState(() => version++);
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            weekLabel(w['week_start'], w['week_end']),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: StatusTag(
                              weekStatusLabel(w['status']),
                              warning:
                                  w['status'] == 'WAITING' ||
                                  w['status'] == 'HANDED',
                            ),
                          ),
                          const SizedBox(height: 4),
                          Pieces([
                            'ยอดขาย ${baht(w['total'] as int)}',
                            '${w['bills']} บิล',
                            if (w['handover'] != null)
                              'ส่งมอบ ${baht((w['handover'] as Map)['handed_amount'] as int)}',
                          ]),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

// ▸ ━━ ส่วน: หน้าสัปดาห์ — ส่งมอบ ยืนยัน หักชดเชย นำฝาก ━━
// ▸ หน้าสรุปหนึ่งสัปดาห์ (ส่งมอบเงิน ยืนยัน นำฝาก หักชดเชย) เป็น StatefulWidget เพราะโหลดใหม่หลังแต่ละขั้น
/// One week: what was sold, and the money of that week from the drawer to the
/// manager and on to the bank.
class WeekPage extends StatefulWidget {
  const WeekPage({super.key, required this.store, required this.start});
  final PosStore store;
  // ▸ start = วันอาทิตย์ที่เริ่มสัปดาห์ (yyyy-mm-dd)
  final String start;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<WeekPage> createState() => _WeekPageState();
}

// ▸ State ของหน้าสรุปสัปดาห์
class _WeekPageState extends State<WeekPage> {
  // ▸ version = เลขรุ่นสำหรับโหลดใหม่
  int version = 0;
  // ▸ busy = กำลังส่งคำสั่ง
  bool busy = false;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;

  // ▸ ทำงานหนึ่งอย่างกับสัปดาห์ แล้วแจ้งผลและโหลดใหม่
  Future<void> run(Future<Json> Function() action, String done) async {
    setState(() => busy = true);
    try {
      await action();
      if (mounted) toast(context, done);
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) {
      setState(() {
        busy = false;
        version++;
      });
    }
  }

  // ▸ บันทึกส่งมอบเงินให้ผู้จัดการ
  // ▸ ↳ รับ: ข้อมูลสัปดาห์ | เปิดกล่องส่งมอบ → store.weekStep(..., 'handover')
  Future<void> handOver(Json w) async {
    final body = await showDialog<Json>(
      context: context,
      builder: (_) => _HandoverDialog(week: w),
    );
    if (body == null || !mounted) return;
    await run(
      () => s.weekStep(widget.start, 'handover', {
        ...body,
        'drawer_cash': w['drawer_cash'],
      }),
      'บันทึกส่งมอบเงิน ${baht(body['amount'] as int)} แล้ว รอผู้จัดการยืนยัน',
    );
  }

  // ▸ ยกเลิกรายการส่งมอบที่บันทึกผิด
  Future<void> cancelHandover(Json h) async {
    final why = await askReason(
      context,
      'ยกเลิกรายการส่งมอบ ${h['number']}',
      action: 'ยกเลิกรายการส่งมอบ',
      back: 'ไม่ยกเลิก',
    );
    if (why == null || !mounted) return;
    await run(
      () => s.weekStep(widget.start, 'handover/cancel', {'reason': why}),
      'ยกเลิกรายการส่งมอบ ${h['number']} แล้ว เงินกลับเข้าลิ้นชักตามระบบ',
    );
  }

  // ▸ หักเงินที่ร้านค้างผู้จัดการออกจากเงินส่งมอบ
  // ▸ ↳ รับ: รายการส่งมอบ และรายการที่ร้านค้างผู้จัดการ | ยอดเริ่มต้น = ค่าที่น้อยกว่าระหว่างยอดค้างกับเงินที่เหลือนำฝาก
  Future<void> compensate(Json h, Json advance) async {
    final owed = advance['owed'] as int, left = h['to_deposit'] as int;
    final most = owed < left ? owed : left;
    final r = await askMoney(
      context,
      'หักชดเชย ${advance['number']} (ค้าง ${baht(owed)})',
      initial: most,
      needReason: false,
      reasonLabel: 'หมายเหตุ',
    );
    if (r == null || !mounted) return;
    await run(
      () => s.weekStep(widget.start, 'compensations', {
        // What is owed is a refund the manager paid, or money of their own
        // put into the drawer.
        if (advance['kind'] == 'top_up')
          'top_up_id': int.parse('${advance['id']}')
        else
          'refund_id': advance['id'],
        'amount': r.$1,
        'note': r.$2,
      }),
      'หักชดเชยผู้จัดการ ${baht(r.$1)} จากเงินส่งมอบแล้ว',
    );
  }

  // ▸ บันทึกนำฝากธนาคาร
  // ▸ ↳ รับ: รายการส่งมอบ | เปิดกล่องนำฝาก (ยอดที่เหลือนำฝาก และวันของรอบ) → บันทึก
  Future<void> deposit(Json h) async {
    final body = await showDialog<Json>(
      context: context,
      builder: (_) => _DepositDialog(
        left: h['to_deposit'] as int,
        today: s.roundDay ?? bangkokDay(),
      ),
    );
    if (body == null || !mounted) return;
    await run(
      () => s.weekStep(widget.start, 'deposits', body),
      'บันทึกนำฝาก ${baht(body['amount'] as int)} แล้ว',
    );
  }

  // ▸ ยกเลิกรายการนำฝาก
  Future<void> cancelDeposit(Json d) async {
    final why = await askReason(
      context,
      'ยกเลิกรายการนำฝาก ${d['number']}',
      action: 'ยกเลิกรายการนี้',
      back: 'ไม่ยกเลิก',
    );
    if (why == null || !mounted) return;
    await run(
      () => s.cancelDeposit('${d['id']}', why),
      'ยกเลิกรายการนำฝาก ${d['number']} แล้ว',
    );
  }

  // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'สรุปสัปดาห์',
    store: s,
    busy: busy,
    saves: const ['/api/weeks/'],
    onPendingSaved: (_) => setState(() => version++),
    child: Loader<Json>(
      watch: s,
      key: ValueKey(version),
      load: () => s.week(widget.start),
      builder: (context, w, _) {
        final status = '${w['status']}';
        final h = w['handover'] == null
            ? null
            : Map<String, dynamic>.from(w['handover'] as Map);
        final days = (w['days'] as List).cast<Json>();
        final deposits = (w['deposits'] as List).cast<Json>();
        final comps = (w['compensations'] as List).cast<Json>();
        final advances = (w['advances'] as List).cast<Json>();
        final uncounted = ((w['uncounted'] as List?) ?? const [])
            .map((d) => '$d')
            .toList();
        final idle = !busy && s.pending == null;
        final unknown = w['sales_without_cost'] as int;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    weekLabel(w['week_start'], w['week_end']),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: StatusTag(
                      weekStatusLabel(status),
                      key: const Key('week-status'),
                      warning: status == 'WAITING' || status == 'HANDED',
                    ),
                  ),
                  const Divider(height: 24),
                  _weekLine(
                    'ยอดขาย ${w['bills']} บิล',
                    baht(w['total'] as int),
                    bold: true,
                    key: const Key('week-total'),
                  ),
                  _weekLine('เงินสด', baht(w['cash'] as int)),
                  _weekLine('สแกน QR', baht(w['qr'] as int)),
                  _weekLine('ต้นทุนสินค้าที่ขาย', baht(w['cost'] as int)),
                  _weekLine('กำไรขั้นต้น', baht(w['gross'] as int)),
                  if (unknown > 0)
                    Text(
                      'ยังไม่รวมยอดขาย ${baht(unknown)} ของสินค้าที่ยังไม่มีราคาซื้อในระบบ',
                      style: const TextStyle(fontSize: 15, color: amber),
                    ),
                ],
              ),
            ),
            const SectionLabel('ยอดขายแต่ละวัน'),
            Panel(
              child: Column(
                children: [
                  for (final d in days)
                    _weekLine(
                      thaiDay('${d['date']}'),
                      (d['bills'] as int) == 0
                          ? 'ไม่มีการขาย'
                          : '${d['bills']} บิล · ${baht(d['total'] as int)}',
                    ),
                ],
              ),
            ),
            const SectionLabel('ส่งมอบเงิน'),
            if (status == 'OPEN')
              const InfoNote(
                'ส่งมอบเงินได้หลังปิดรอบวันเสาร์ 17:00 น. และนับเงินครบทุกรอบของสัปดาห์แล้ว',
              ),
            // Every round of the week is counted before the money is handed over.
            if (status == 'WAITING' && uncounted.isNotEmpty)
              Panel(
                key: const Key('week-count-first'),
                color: warningTint,
                child: Text(
                  'นับเงินปิดรอบให้ครบทุกวันของสัปดาห์ก่อน แล้วจึงส่งมอบเงินได้\n'
                  'ยังไม่ได้นับ: ${uncounted.map(thaiDay).join(' · ')}\n'
                  'นับได้ที่หน้า “เงินลิ้นชักและปิดรอบ”',
                  style: const TextStyle(fontSize: 16, height: 1.5),
                ),
              )
            else if (status == 'WAITING' && w['drawer_cash'] == null)
              Panel(
                key: const Key('week-count-first'),
                color: warningTint,
                child: Text(
                  'นับเงินปิดรอบวันที่ ${thaiDay('${w['count_first']}')} ก่อน แล้วจึงส่งมอบเงินได้',
                  style: const TextStyle(fontSize: 16),
                ),
              )
            else if (status == 'WAITING')
              Panel(
                key: const Key('week-waiting'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _weekLine(
                      'เงินสดในลิ้นชักตามระบบ',
                      baht(w['drawer_cash'] as int),
                    ),
                    _weekLine(
                      'เก็บไว้เป็นเงินทอน',
                      baht(w['change_fund'] as int),
                    ),
                    _weekLine(
                      'ควรส่งมอบ',
                      baht(w['expected_handover'] as int),
                      bold: true,
                      key: const Key('week-expected'),
                    ),
                    if ((w['top_up_needed'] as int) > 0)
                      Text(
                        'ลิ้นชักมีน้อยกว่าเงินทอน 10,000 บาทอยู่ ${baht(w['top_up_needed'] as int)} ให้ผู้จัดการเติมเงินทอน',
                        style: const TextStyle(fontSize: 15, color: amber),
                      ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: const Key('week-hand'),
                      onPressed: idle ? () => handOver(w) : null,
                      icon: const Icon(Icons.handshake_outlined),
                      label: const Text('บันทึกส่งมอบเงิน'),
                    ),
                  ],
                ),
              ),
            if (h != null)
              Panel(
                key: const Key('week-handed'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _weekLine(
                      'ส่งมอบแล้ว (${h['number']})',
                      baht(h['handed_amount'] as int),
                      bold: true,
                    ),
                    if (h['handed_amount'] != h['expected_handover'])
                      Text(
                        'ยอดที่ควรส่งมอบตอนนั้นคือ ${baht(h['expected_handover'] as int)}',
                        style: const TextStyle(fontSize: 15, color: amber),
                      ),
                    Text(
                      'ผู้ส่งมอบ ${h['handed_by']} · ผู้รับ ${h['receiver_name']} · ${dateLabel('${h['handed_at']}')}'
                      '${'${h['note']}'.isEmpty ? '' : '\n${h['note']}'}',
                      style: const TextStyle(color: muted, fontSize: 15),
                    ),
                    if (h['confirmed_at'] != null)
                      Text(
                        'ยืนยันรับเงินโดย ${h['confirmed_by']} · ${dateLabel('${h['confirmed_at']}')}',
                        style: const TextStyle(color: muted, fontSize: 15),
                      ),
                    if (status == 'HANDED') ...[
                      const SizedBox(height: 10),
                      if (s.manager) ...[
                        FilledButton(
                          key: const Key('week-confirm'),
                          onPressed: idle
                              ? () => run(
                                  () => s.weekStep(widget.start, 'confirm'),
                                  'ยืนยันรับเงินส่งมอบแล้ว',
                                )
                              : null,
                          child: Text(
                            'ยืนยันว่ารับเงิน ${baht(h['handed_amount'] as int)} แล้ว',
                          ),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          key: const Key('week-cancel-handover'),
                          onPressed: idle ? () => cancelHandover(h) : null,
                          child: const Text('ยกเลิกรายการส่งมอบ (บันทึกผิด)'),
                        ),
                      ] else
                        const InfoNote('รอผู้จัดการยืนยันว่ารับเงินแล้ว'),
                    ],
                  ],
                ),
              ),
            // What became of the handed money: the manager's part.
            if (h != null && status == 'CONFIRMED') ...[
              const SectionLabel('เงินที่รับมอบไปไหน'),
              Panel(
                key: const Key('week-money'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _weekLine('รับมอบ', baht(h['handed_amount'] as int)),
                    _weekLine(
                      'หักชดเชยผู้จัดการ',
                      baht(h['compensated'] as int),
                    ),
                    _weekLine('นำฝากธนาคารแล้ว', baht(h['deposited'] as int)),
                    _weekLine(
                      (h['to_deposit'] as int) > 0
                          ? 'ยังไม่ได้นำฝาก'
                          : 'นำฝากครบแล้ว',
                      (h['to_deposit'] as int) > 0
                          ? baht(h['to_deposit'] as int)
                          : '',
                      bold: true,
                      color: (h['to_deposit'] as int) > 0 ? amber : green,
                      key: const Key('week-left'),
                    ),
                    if (s.manager && (h['to_deposit'] as int) > 0) ...[
                      const SizedBox(height: 10),
                      FilledButton(
                        key: const Key('week-deposit'),
                        onPressed: idle ? () => deposit(h) : null,
                        child: const Text('บันทึกนำฝากธนาคาร'),
                      ),
                    ],
                  ],
                ),
              ),
              if (s.manager &&
                  advances.isNotEmpty &&
                  (h['to_deposit'] as int) > 0) ...[
                const SectionLabel(
                  'เงินที่ร้านค้างคืนผู้จัดการ (ยังไม่ได้ชดเชย)',
                ),
                const Text(
                  'หักคืนจากเงินที่รับมอบได้ ไม่แตะเงินในลิ้นชัก และไม่บันทึกคืนเงินลูกค้าซ้ำ',
                  style: TextStyle(color: muted, fontSize: 15),
                ),
                for (final a in advances)
                  ListTile(
                    key: Key('advance-${a['number']}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${a['number']} · ค้างชดเชย ${baht(a['owed'] as int)}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${a['reason']}\n${a['actor']} · ${dateLabel('${a['created_at']}')}',
                    ),
                    isThreeLine: true,
                    trailing: TextButton(
                      key: Key('compensate-${a['number']}'),
                      onPressed: idle ? () => compensate(h, a) : null,
                      child: const Text('หักชดเชย'),
                    ),
                  ),
              ],
              if (comps.isNotEmpty) const SectionLabel('รายการหักชดเชย'),
              for (final k in comps)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${k['refund']} · ${baht(k['amount'] as int)}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${k['reason']}\n${dateLabel('${k['created_at']}')} · ${k['actor']}',
                  ),
                  isThreeLine: true,
                ),
              if (deposits.isNotEmpty) const SectionLabel('รายการนำฝาก'),
              for (final d in deposits)
                ListTile(
                  key: Key('deposit-${d['number']}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${d['number']} · ${baht(d['amount'] as int)}'
                    '${d['cancelled'] == true ? ' · ยกเลิกแล้ว' : ''}',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      decoration: d['cancelled'] == true
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                  ),
                  subtitle: Text(
                    'ฝากวันที่ ${thaiDay('${d['deposited_on']}')}'
                    '${'${d['reference_no']}'.isEmpty ? '' : ' · อ้างอิง ${d['reference_no']}'}'
                    ' · ${d['actor']}'
                    '${'${d['note']}'.isEmpty ? '' : '\n${d['note']}'}'
                    '${d['cancelled'] == true ? '\nเหตุผลที่ยกเลิก: ${d['cancel_reason']}' : ''}',
                  ),
                  trailing: s.manager && d['cancelled'] != true
                      ? TextButton(
                          key: Key('cancel-${d['number']}'),
                          onPressed: idle ? () => cancelDeposit(d) : null,
                          child: const Text('ยกเลิก'),
                        )
                      : null,
                ),
            ],
          ],
        );
      },
    ),
  );
}

// ▸ ━━ ส่วน: กล่องส่งมอบเงิน ━━
// ▸ กล่องบันทึกส่งมอบเงิน เป็น StatefulWidget เพราะมีช่องกรอก
/// How much is handed over, and to whom. The amount starts empty; one press
/// fills in what the system worked out.
class _HandoverDialog extends StatefulWidget {
  const _HandoverDialog({required this.week});
  // ▸ week = ข้อมูลของสัปดาห์ (ยอดที่ควรส่งมอบ)
  final Json week;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<_HandoverDialog> createState() => _HandoverDialogState();
}

// ▸ State ของกล่องส่งมอบ
class _HandoverDialogState extends State<_HandoverDialog> {
  // ▸ ตัวควบคุมช่องจำนวนเงินและชื่อผู้รับ
  final amount = TextEditingController(),
      receiver = TextEditingController(),
      note = TextEditingController();
  // ▸ error = ข้อความผิดพลาด
  String? error;
  // ▸ ยอดที่ควรส่งมอบ และเงินในลิ้นชักตามระบบ
  int get expected => widget.week['expected_handover'] as int;
  int get drawer => widget.week['drawer_cash'] as int;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    amount.dispose();
    receiver.dispose();
    note.dispose();
    super.dispose();
  }

  // ▸ ตรวจช่องกรอกแล้วปิดกล่องพร้อมข้อมูลส่งมอบ
  void save() {
    final value = parseMoney(amount.text);
    final problem = value == null || value < 0
        ? 'ใส่จำนวนเงินที่ส่งมอบ เช่น 49500 (ถ้าไม่มีเงินเกินเงินทอน ใส่ 0)'
        : value > drawer
        ? 'ในระบบ ลิ้นชักมีเงินสด ${baht(drawer)} ส่งมอบเกินนั้นไม่ได้'
        : receiver.text.trim().isEmpty
        ? 'ใส่ชื่อผู้รับเงิน'
        : null;
    if (problem != null) return setState(() => error = problem);
    Navigator.pop<Json>(context, {
      'amount': value,
      'receiver_name': receiver.text.trim(),
      'note': note.text.trim(),
    });
  }

  // ▸ AlertDialog = กล่องโต้ตอบกลางจอ
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('ส่งมอบเงินประจำสัปดาห์'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'ลิ้นชักมี ${baht(drawer)} · เก็บเงินทอนไว้ ${baht(widget.week['change_fund'] as int)}\n'
            'ควรส่งมอบ ${baht(expected)}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('hand-amount'),
            controller: amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'จำนวนเงินที่ส่งมอบจริง (บาท)',
              prefixText: '฿ ',
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('hand-expected'),
              onPressed: () => setState(() => amount.text = money(expected)),
              child: const Text('ตามยอดที่ควรส่งมอบ'),
            ),
          ),
          TextField(
            key: const Key('hand-receiver'),
            controller: receiver,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: 'ชื่อผู้รับเงิน',
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('hand-note'),
            controller: note,
            maxLength: 300,
            decoration: const InputDecoration(
              labelText: 'หมายเหตุ (ถ้ามี)',
              counterText: '',
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error!,
                key: const Key('hand-error'),
                style: formErrorStyle,
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('กลับไปก่อน'),
      ),
      FilledButton(
        key: const Key('hand-save'),
        onPressed: save,
        child: const Text('บันทึกส่งมอบเงิน'),
      ),
    ],
  );
}

// ▸ ━━ ส่วน: กล่องนำฝากธนาคาร ━━
// ▸ กล่องบันทึกนำฝากธนาคาร เป็น StatefulWidget เพราะมีช่องกรอกและวันที่
/// A deposit of handed money: how much, on which day, and the slip's number.
class _DepositDialog extends StatefulWidget {
  const _DepositDialog({required this.left, required this.today});
  // ▸ left = เงินส่งมอบที่ยังไม่ได้นำฝาก
  final int left;
  // ▸ today = วันนี้
  final String today;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<_DepositDialog> createState() => _DepositDialogState();
}

// ▸ State ของกล่องนำฝาก
class _DepositDialogState extends State<_DepositDialog> {
  // ▸ ตัวควบคุมช่องจำนวนเงินและเลขที่ใบนำฝาก
  final amount = TextEditingController(),
      reference = TextEditingController(),
      note = TextEditingController();
  // ▸ day = วันที่นำฝาก
  late String day = widget.today;
  // ▸ error = ข้อความผิดพลาด
  String? error;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    amount.dispose();
    reference.dispose();
    note.dispose();
    super.dispose();
  }

  // ▸ ตรวจช่องกรอกแล้วปิดกล่องพร้อมข้อมูลนำฝาก
  void save() {
    final value = parseMoney(amount.text);
    final problem = value == null || value <= 0
        ? 'ใส่จำนวนเงินที่นำฝาก เช่น 49000'
        : value > widget.left
        ? 'เงินที่ยังไม่ได้นำฝากมี ${baht(widget.left)} ฝากเกินนั้นไม่ได้'
        : null;
    if (problem != null) return setState(() => error = problem);
    Navigator.pop<Json>(context, {
      'amount': value,
      'deposited_on': day,
      'reference_no': reference.text.trim(),
      'note': note.text.trim(),
    });
  }

  // ▸ เปลี่ยนวันที่นำฝาก
  Future<void> changeDay() async {
    final now = DateTime.parse(widget.today);
    final picked = await pickShopDate(
      context,
      title: 'วันที่นำฝาก',
      initial: DateTime.parse(day),
      first: now.subtract(const Duration(days: 60)),
      last: now,
    );
    if (picked != null && mounted) {
      setState(
        () => day = '${picked.year}-${two(picked.month)}-${two(picked.day)}',
      );
    }
  }

  // ▸ AlertDialog = กล่องโต้ตอบกลางจอ
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('นำฝากธนาคาร'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'ยังไม่ได้นำฝาก ${baht(widget.left)}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('deposit-amount'),
            controller: amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'จำนวนเงินที่นำฝาก (บาท)',
              prefixText: '฿ ',
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('deposit-all'),
              onPressed: () => setState(() => amount.text = money(widget.left)),
              child: const Text('ทั้งหมดที่ยังไม่ได้ฝาก'),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  'วันที่นำฝาก ${thaiDay(day)}',
                  key: const Key('deposit-day'),
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              TextButton(onPressed: changeDay, child: const Text('เปลี่ยนวัน')),
            ],
          ),
          TextField(
            key: const Key('deposit-reference'),
            controller: reference,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'เลขที่ใบนำฝาก (ถ้ามี)',
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('deposit-note'),
            controller: note,
            maxLength: 300,
            decoration: const InputDecoration(
              labelText: 'หมายเหตุ (ถ้ามี)',
              counterText: '',
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error!,
                key: const Key('deposit-error'),
                style: formErrorStyle,
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('กลับไปก่อน'),
      ),
      FilledButton(
        key: const Key('deposit-save'),
        onPressed: save,
        child: const Text('บันทึกนำฝาก'),
      ),
    ],
  );
}

// ▸ ━━ ส่วน: หน้าเงินทอน และเงินที่ร้านค้างผู้จัดการ ━━
// ▸ หน้า "เงินทอนและยอดชดเชย" ของผู้จัดการ เป็น StatefulWidget เพราะโหลดใหม่หลังเติมเงินหรือจ่ายคืน
/// The manager's page: the drawer against its change fund of 10,000 baht, the
/// real money put in to bring it back up, and what the shop still owes the
/// manager.
class ChangeFundPage extends StatefulWidget {
  const ChangeFundPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ChangeFundPage> createState() => _ChangeFundPageState();
}

// ▸ State ของหน้าเงินทอน
class _ChangeFundPageState extends State<ChangeFundPage> {
  // ▸ version = เลขรุ่นสำหรับโหลดใหม่
  int version = 0;
  // ▸ busy = กำลังส่งคำสั่ง
  bool busy = false;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;

  // ▸ ผู้จัดการเติมเงินเข้าลิ้นชัก
  Future<void> topUp(Json f) async {
    final need = f['top_up_needed'] as int;
    final limit = topUpLimit(f['drawer_cash'] as int);
    if (limit == 0) return;
    final r = await askMoney(
      context,
      need > 0
          ? 'เติมเงินเข้าลิ้นชัก (เงินทอนขาดอยู่ ${baht(need)})'
          : 'เติมเงินเข้าลิ้นชัก',
      initial: limit,
      maxAmount: limit,
      needReason: false,
      reasonLabel: 'หมายเหตุ',
    );
    if (r == null || !mounted) return;
    setState(() => busy = true);
    try {
      await s.topUpChange(r.$1, r.$2);
      if (mounted) {
        toast(
          context,
          'เติมเงินเข้าลิ้นชัก ${baht(r.$1)} แล้ว · ร้านค้างคืนผู้จัดการยอดนี้',
        );
      }
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) {
      setState(() {
        busy = false;
        version++;
      });
    }
  }

  // ▸ จ่ายคืนผู้จัดการหนึ่งรายการ
  // ▸ ↳ รับ: รายการที่ร้านค้างหนึ่งรายการ | ผ่าน store.settleAdvance
  /// Giving the manager back one amount they paid for the shop.
  Future<void> settle(Json a) async {
    final from = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('จ่ายคืนผู้จัดการ ${a['number']}'),
        children: [
          SimpleDialogOption(
            key: const Key('settle-drawer'),
            onPressed: () => Navigator.pop(c, 'drawer'),
            child: const Text('จ่ายเงินสดจากลิ้นชัก'),
          ),
          SimpleDialogOption(
            key: const Key('settle-transfer'),
            onPressed: () => Navigator.pop(c, 'transfer'),
            child: const Text('โอนจากบัญชีร้าน'),
          ),
        ],
      ),
    );
    if (from == null || !mounted) return;
    final m = await askMoney(
      context,
      'ยอดที่จ่ายคืน (ค้างอยู่ ${baht(a['owed'] as int)})',
      initial: a['owed'] as int,
      needReason: false,
      reasonLabel: 'หมายเหตุ',
    );
    if (m == null || !mounted) return;
    setState(() => busy = true);
    try {
      await s.settleAdvance(a, m.$1, from, m.$2);
      if (mounted) toast(context, 'บันทึกจ่ายคืน ${baht(m.$1)} แล้ว');
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) {
      setState(() {
        busy = false;
        version++;
      });
    }
  }

  // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'เงินทอนและยอดชดเชย',
    store: s,
    busy: busy,
    saves: const ['/api/change-fund/', '/api/refunds/'],
    onPendingSaved: (_) => setState(() => version++),
    child: Loader<Json>(
      watch: s,
      key: ValueKey(version),
      load: s.changeFund,
      builder: (context, f, _) {
        final need = f['top_up_needed'] as int;
        final over = (f['drawer_cash'] as int) - (f['change_fund'] as int);
        final advances = (f['advances'] as List).cast<Json>();
        final topUps = (f['top_ups'] as List).cast<Json>();
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Panel(
              key: const Key('fund-panel'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _weekLine(
                    'เงินสดในลิ้นชักตามระบบ',
                    baht(f['drawer_cash'] as int),
                  ),
                  _weekLine('เงินทอนที่ต้องมี', baht(f['change_fund'] as int)),
                  _weekLine(
                    need > 0
                        ? 'ต้องเติมเงินทอน'
                        : over > 0
                        ? 'เกินเงินทอน (รอส่งมอบ)'
                        : 'เงินทอนครบพอดี',
                    need > 0
                        ? baht(need)
                        : over > 0
                        ? baht(over)
                        : '',
                    bold: true,
                    color: need > 0 ? amber : green,
                    key: const Key('fund-need'),
                  ),
                  const SizedBox(height: 10),
                  FilledButton(
                    key: const Key('fund-top-up'),
                    onPressed:
                        busy ||
                            s.pending != null ||
                            topUpLimit(f['drawer_cash'] as int) == 0
                        ? null
                        : () => topUp(f),
                    child: const Text('ผู้จัดการเติมเงินเข้าลิ้นชัก'),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'ระบบบันทึกยอดที่ร้านต้องคืนผู้จัดการ หักคืนได้จากเงินส่งมอบวันเสาร์',
                    style: TextStyle(color: muted, fontSize: 15),
                  ),
                ],
              ),
            ),
            const SectionLabel('เงินที่ร้านค้างคืนผู้จัดการ'),
            Panel(
              key: const Key('fund-owed'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _weekLine(
                    advances.isEmpty ? 'ไม่มียอดค้างชดเชย' : 'ค้างชดเชยรวม',
                    advances.isEmpty ? '' : baht(f['owed'] as int),
                    bold: true,
                    color: advances.isEmpty ? green : amber,
                  ),
                  // One list for both kinds: a refund paid for the shop, and
                  // money put into the drawer. Who paid is named.
                  for (final a in advances)
                    ListTile(
                      key: Key('owed-${a['number']}'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${a['number']} · ค้างคืน ${baht(a['owed'] as int)}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '${a['reason']}\n'
                        '${a['kind'] == 'top_up' ? 'เติมเข้าลิ้นชักโดย' : 'จ่ายแทนร้านโดย'} ${a['actor']} · ${dateLabel('${a['created_at']}')}',
                      ),
                      isThreeLine: true,
                      trailing: TextButton(
                        key: Key('settle-${a['number']}'),
                        onPressed: busy || s.pending != null
                            ? null
                            : () => settle(a),
                        child: const Text('จ่ายคืน'),
                      ),
                    ),
                  if (advances.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'จ่ายคืนได้ 3 ทาง: เงินสดจากลิ้นชัก โอนจากบัญชีร้าน '
                        'หรือหักจากเงินส่งมอบวันเสาร์ที่หน้า “สรุปสัปดาห์”',
                        style: TextStyle(color: muted, fontSize: 15),
                      ),
                    ),
                ],
              ),
            ),
            OutlinedButton(
              key: const Key('fund-weeks'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => WeeksPage(store: s)),
              ),
              child: const Text('เปิดสรุปสัปดาห์และส่งมอบเงิน'),
            ),
            if (topUps.isNotEmpty)
              const SectionLabel('เงินที่เติมเข้าลิ้นชักล่าสุด'),
            for (final t in topUps)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${baht(t['amount'] as int)}'
                  '${t['reversed'] == true
                      ? ' · ยกเลิกแล้ว'
                      : t['owed_to_manager'] != true
                      ? ''
                      : (t['settled'] as int? ?? 0) >= (t['amount'] as int)
                      ? ' · หักคืนครบแล้ว'
                      : ' · ค้างคืน ${baht((t['amount'] as int) - (t['settled'] as int? ?? 0))}'}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${t['reason']} · ${dateLabel('${t['created_at']}')} · ${t['actor']}',
                ),
              ),
          ],
        );
      },
    ),
  );
}
