// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ลิ้นชักเงินสดและการปิดรอบ: เงินออก นับเงินต้น นับเงินของรอบที่ปิด และยืนยันยอด
// │ ■ ใครใช้
// │   พนักงานบันทึกรายจ่ายทั่วไปได้ | เติมเงินส่วนตัวและยืนยันยอด: ผู้จัดการ (เงินที่ผู้จัดการเติม ร้านค้างคืน)
// │ ■ ขั้นตอนหลัก
// │   ระบบปิดรอบเอง 17:00 → นับเงินของรอบ (count) → ผู้จัดการยืนยัน (confirm)
// │   รายการที่บันทึกผิดไม่ถูกลบ แต่ยกเลิกด้วยรายการตรงข้าม (reverse)
// └────────────────────────────────────────────────────────────

// The cash drawer and the day close: money in and out, starting a day, closing it.
part of '../operations.dart';

// ▸ categoryLabel = คำแปลภาษาไทยของหมวดรายการเงิน
const categoryLabel = {
  'sales': 'ยอดขาย',
  'cancelled': 'บิลที่ยกเลิก',
  'refund_drawer': 'คืนเงินจากร้าน',
  'refund_manager': 'คืนเงิน (ผู้จัดการสำรอง)',
  'cash_prepaid_adjustment': 'เงินที่รับไว้ก่อนออกบิล',
  'cash_opening': 'เงินต้น (นับไว้วันนี้)',
  'cash_carried': 'เงินต้น (ยกมาจากวันก่อน)',
  'cash_in': 'เงินเข้าลิ้นชัก',
  'cash_out': 'เงินออกลิ้นชัก',
  'settlement_drawer': 'จ่ายคืนผู้จัดการจากลิ้นชัก',
  'settlement_transfer': 'จ่ายคืนผู้จัดการด้วยการโอน',
  'settlement_handover': 'ชดเชยผู้จัดการจากเงินส่งมอบ',
};

// ▸ ━━ ส่วน: ตัวช่วยเขียนยอดเงินของลิ้นชัก ━━
// ▸ จำนวนเงินที่อาจติดลบ เป็นข้อความ
/// An amount that may be below zero, e.g. cash the records say is missing.
String signedBaht(int v) => '${v < 0 ? '-' : ''}${baht(v.abs())}';

// ▸ ผลเทียบเงินที่นับกับบันทึก เป็นคำของร้าน (ตรง ขาด เกิน)
/// Counted cash against what the records say, in the words the shop uses.
String cashDifference(int diff) => diff == 0
    ? 'เงินตรงกับที่ควรมี'
    : diff > 0
    ? 'เงินเกิน ${baht(diff)}'
    : 'เงินขาด ${baht(-diff)}';

// ▸ ยอดเงินสดของลิ้นชักเป็นบรรทัดอ่านง่าย: เงินต้น ขาย เข้าอื่น ออก
// ▸ ↳ รับ: สรุปของวัน | คืน: Json ของยอด เงินต้น ขาย เข้าอื่น ออก (คำนวณเองถ้าเซิร์ฟเวอร์รุ่นเก่าไม่ส่งมา)
/// The drawer figures of a day in three plain lines. A backend older than
/// 1.8 does not send them, so they are worked out from its summary items.
Json drawerCash(Json summary) {
  final sent = summary['cash'];
  if (sent is Map) return Map<String, dynamic>.from(sent);
  final items = (summary['items'] as List).cast<Json>();
  int sum(String category, [String? method]) => items
      .where(
        (i) =>
            i['category'] == category &&
            (method == null || i['method'] == method),
      )
      .fold(0, (a, i) => a + (i['amount'] as int));
  final opened = items.any((i) => i['category'] == 'cash_opening');
  final sales = sum('sales', 'เงินสด') + sum('cancelled', 'เงินสด');
  final otherIn = sum('cash_in') + sum('cash_prepaid_adjustment');
  final out =
      sum('cash_out') +
      sum('refund_drawer', 'เงินสด') +
      sum('settlement_drawer');
  return {
    'start': sum('cash_opening'),
    'start_source': opened ? 'counted' : 'none',
    'start_from': null,
    'sales': sales,
    'sales_bills': items
        .where(
          (i) =>
              i['method'] == 'เงินสด' &&
              (i['category'] == 'sales' || i['category'] == 'cancelled'),
        )
        .fold(0, (a, i) => a + (i['count'] as int)),
    'other_in': otherIn,
    'out': out,
    'net': sales + otherIn - out,
  };
}

// ▸ cashOutReasons = เหตุผลของเงินออกที่ให้แตะเลือก
/// Reasons offered for money taken out of the drawer, so it is tapped
/// instead of typed. "อื่น ๆ" asks for a few words.
///
/// There is no "money in" entry on the page (the owner's rule, 2026-10-10):
/// money comes into the drawer by selling, by money received at the till, and
/// by the manager's top-up, which remembers what the shop owes back.
const cashOutReasons = [
  'ซื้อสินค้าเพิ่ม',
  'บำรุงรักษา / ซ่อมแซม',
  'ค่าใช้จ่ายร้าน',
  'นำเงินไปฝากธนาคาร',
  'ปรับยอดให้ตรงเงินจริง',
  'อื่น ๆ',
];

// ▸ adjustReason = เหตุผล "ปรับยอดให้ตรงเงินจริง" (ใช้ได้เฉพาะผู้จัดการ)
/// The reason that makes the records match the cash really in the drawer.
/// It hides a shortage, so only the manager may use it.
const adjustReason = 'ปรับยอดให้ตรงเงินจริง';

/// Amount, reason and whether it is an adjustment, for money taken out of
/// the drawer.
Future<(int, String, bool)?> askCash(
  BuildContext context, {
  required bool manager,
}) => showDialog<(int, String, bool)>(
  context: context,
  builder: (_) => _CashDialog(manager: manager),
);

// ▸ ━━ ส่วน: กล่องกรอกเงินออก ━━
// ▸ กล่องกรอกเงินออก เป็น StatefulWidget เพราะมีช่องกรอกและเหตุผลที่เลือก
class _CashDialog extends StatefulWidget {
  const _CashDialog({required this.manager});
  // ▸ manager = ผู้ใช้เป็นผู้จัดการหรือไม่ (กำหนดว่าเห็นเหตุผลปรับยอดหรือไม่)
  final bool manager;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<_CashDialog> createState() => _CashDialogState();
}

// ▸ State ของกล่องเงินออก
class _CashDialogState extends State<_CashDialog> {
  // ▸ amount, detail = ตัวควบคุมช่องจำนวนเงินและช่องรายละเอียด
  final amount = TextEditingController(), detail = TextEditingController();
  // ▸ reason = เหตุผลที่เลือก, error = ข้อความผิดพลาด
  String? reason, error;
  // ▸ เลือกเหตุผล "อื่น ๆ" อยู่หรือไม่
  bool get other => reason == 'อื่น ๆ';
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    amount.dispose();
    detail.dispose();
    super.dispose();
  }

  // ▸ ตรวจช่องกรอกแล้วปิดกล่องพร้อมจำนวนเงินและเหตุผล
  void save() {
    final v = parseMoney(amount.text);
    final words = detail.text.trim();
    if (v == null || v <= 0) {
      return setState(() => error = 'กรอกจำนวนเงินให้ถูกต้อง');
    }
    if (reason == null) return setState(() => error = 'เลือกเหตุผล');
    if (other && words.isEmpty) {
      return setState(() => error = 'พิมพ์เหตุผลสั้น ๆ');
    }
    Navigator.pop(context, (
      v,
      other
          ? words
          : words.isEmpty
          ? reason!
          : '$reason · $words',
      reason == adjustReason,
    ));
  }

  // ▸ AlertDialog = กล่องโต้ตอบกลางจอ
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('เงินออกจากลิ้นชัก'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('amount'),
            controller: amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'จำนวนเงิน (บาท)',
              prefixText: '฿ ',
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'เงินออกไปทำอะไร',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in cashOutReasons)
                if (widget.manager || r != adjustReason)
                  ChoiceChip(
                    key: Key('reason-$r'),
                    label: Text(r),
                    selected: reason == r,
                    showCheckmark: false,
                    selectedColor: brand,
                    labelStyle: TextStyle(
                      fontSize: 16,
                      color: reason == r ? Colors.white : ink,
                    ),
                    onSelected: (_) => setState(() {
                      reason = r;
                      error = null;
                    }),
                  ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('cash-detail'),
            controller: detail,
            maxLength: 120,
            decoration: InputDecoration(
              labelText: other ? 'เหตุผล' : 'รายละเอียด (ถ้ามี)',
            ),
          ),
          if (error != null)
            Text(
              error!,
              style: const TextStyle(
                color: dangerInk,
                fontSize: 16,
                fontWeight: FontWeight.w600,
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
        key: const Key('cash-save'),
        onPressed: save,
        child: const Text('บันทึกเงินออก'),
      ),
    ],
  );
}

// ▸ ━━ ส่วน: หน้าลิ้นชัก ━━
// ▸ หน้า "เงินลิ้นชักและปิดรอบ" เป็น StatefulWidget เพราะจำวันที่ดูอยู่และโหลดใหม่หลังบันทึก
/// The drawer and the day close. The drawer is counted once, on the first
/// day; after that each day starts with what the last count left. The page
/// reads top to bottom as one sum: start + money in - money out = what
/// should be in the drawer, then the list of what happened, then the close.
class DrawerPage extends StatefulWidget {
  const DrawerPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<DrawerPage> createState() => _DrawerPageState();
}

// ▸ State ของหน้าเงินลิ้นชัก
class _DrawerPageState extends State<DrawerPage> {
  // ▸ day = วันของรอบที่กำลังดู (ผู้จัดการย้อนดูวันก่อนได้)
  // The round being traded in; the manager may look at an earlier one.
  late String day = widget.store.roundDay ?? bangkokDay();
  // ▸ version = เลขรุ่น เพิ่มเพื่อสั่งให้โหลดข้อมูลใหม่
  int version = 0;
  bool waitingExpanded = false;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;

  // ▸ วันที่ดูอยู่คือรอบที่กำลังขายตอนนี้หรือไม่
  /// The day shown is the round money and bills are booked to right now.
  bool get isToday => day == (s.roundDay ?? bangkokDay());

  // ▸ โหลดข้อมูลของหน้าใหม่
  void reload() => setState(() => version++);

  // ▸ ยกเลิกรายการเงินที่บันทึกผิดด้วยรายการตรงข้าม
  // ▸ ↳ รับ: รายการเงินหนึ่งรายการ | รายการเดิมยังอยู่ในประวัติ
  /// A wrong entry is cancelled by an opposite one; the original stays.
  Future<void> reverse(Json e) async {
    if (!await confirmAction(
      context,
      'ยกเลิกรายการนี้?',
      '${e['note']}\n${signedBaht(e['amount'] as int)}\n\nระบบจะบันทึกรายการตรงข้ามให้ รายการเดิมยังอยู่ในประวัติ',
      action: 'ยกเลิกรายการ',
      back: 'ไม่ยกเลิกรายการ',
    )) {
      return;
    }
    try {
      await s.command('/api/cash/${e['id']}/reverse', {});
      if (mounted) {
        toast(context, 'ยกเลิกรายการแล้ว');
        reload();
      }
    } catch (err) {
      if (mounted) toast(context, err);
    }
  }

  // ▸ ยกเลิกใบรับสินค้าที่บันทึกผิด
  /// A goods receipt entered by mistake: the goods leave the stock again and
  /// money paid for it comes back to the drawer.
  Future<void> cancelReceipt(Map r) async {
    final reason = await askReason(
      context,
      'ยกเลิกใบรับ ${r['number']}',
      action: 'ยกเลิกใบรับ',
      back: 'ไม่ยกเลิก',
    );
    if (reason == null || !mounted) return;
    try {
      await s.command('/api/stock/receipts/${r['id']}/cancel', {
        'reason': reason,
      });
      if (mounted) {
        toast(context, 'ยกเลิกใบรับ ${r['number']} แล้ว');
        reload();
      }
    } catch (err) {
      if (mounted) toast(context, err);
    }
  }

  // ▸ บันทึกเงินออก หรือนับเงินต้นครั้งแรก
  // ▸ ↳ รับ: type — 'opening' = นับเงินต้นครั้งแรก, นอกนั้น = เงินออก
  Future<void> cash(String type) async {
    final (int, String, bool)? r;
    if (type == 'opening') {
      final counted = await askMoney(
        context,
        'นับเงินสดในลิ้นชัก',
        needReason: false,
        allowZero: true,
        reasonLabel: 'หมายเหตุ',
      );
      r = counted == null ? null : (counted.$1, counted.$2, false);
    } else {
      r = await askCash(context, manager: s.manager);
    }
    if (r == null || !mounted) return;
    try {
      await s.command('/api/cash', {
        'type': type,
        'amount': r.$1,
        'reason': r.$2,
        if (r.$3) 'adjustment': true,
      });
      if (mounted) {
        toast(context, 'บันทึกแล้ว');
        reload();
      }
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ นับเงินของรอบที่ปิดแล้ว (ผู้จัดการนับ = ยืนยันไปด้วย)
  // ▸ ↳ รับ: วันของรอบ | ถามสองขั้น: อ่านตัวเลขของรอบก่อน แล้วจึงบันทึกยอดที่นับ
  // ▸ ↳ นับโดยไม่เห็นยอดที่ระบบคาดไว้ | ผู้จัดการนับเอง = ยืนยันไปพร้อมกัน
  /// Counting a round the system has closed. The cash really in the drawer
  /// is typed; the page says what the records expect and the difference. It
  /// is asked twice: first the figures are read, then the count is saved.
  /// When the manager counts, the count is confirmed with it.
  Future<void> count(String date) async {
    final Json summary;
    try {
      summary = await s.day(date);
    } catch (e) {
      if (mounted) toast(context, e);
      return;
    }
    if (!mounted) return;
    // Staff count without the figure of the records: it is null for them.
    final expected = summary['expected_cash'] as int?;
    // Requests still waiting for a decision are pointed out first.
    final waiting = s.approvals ?? const {};
    final pending = [
      if ((waiting['exchanges'] ?? 0) > 0)
        'เปลี่ยนสินค้า ${waiting['exchanges']}',
      if ((waiting['counts'] ?? 0) > 0) 'ตรวจนับ ${waiting['counts']}',
      if ((waiting['claims'] ?? 0) > 0) 'เคลมผู้ขาย ${waiting['claims']}',
    ];
    // Step 1: the figures, and the cash that was really counted.
    final counted = await showDialog<(int, String)>(
      context: context,
      builder: (_) =>
          _CloseCheck(day: date, summary: summary, pending: pending),
    );
    if (counted == null || !mounted) return;
    final diff = expected == null ? 0 : counted.$1 - expected;
    // Step 2: one final confirmation that says what will be written.
    if (!await confirmAction(
      context,
      s.manager ? 'นับและยืนยันยอดของรอบนี้?' : 'บันทึกการนับเงิน?',
      'รอบวันที่ ${thaiDay(date)}\n'
      'เงินที่นับได้ ${signedBaht(counted.$1)} จะเป็นเงินต้นของรอบถัดไป'
      '${diff == 0 ? '' : '\n${cashDifference(diff)}'}'
      '${s.manager ? '' : '\n\nผู้จัดการจะตรวจและยืนยันยอดนี้อีกขั้น'}',
      action: s.manager ? 'นับและยืนยันยอด' : 'บันทึกการนับ',
      back: 'ยังไม่บันทึก',
    )) {
      return;
    }
    try {
      // The figure that was read goes back with the count: if something was
      // recorded for that round meanwhile, the server refuses and the figures
      // are read again.
      final saved = await s.command('/api/days/$date/count', {
        'counted_cash': counted.$1,
        'expected_cash': ?expected,
        'note': counted.$2,
        if (s.manager) 'confirm': true,
      });
      if (!mounted) return;
      // Only now are staff told how the count stands against the records.
      final result = saved['difference'] as int?;
      toast(
        context,
        s.manager
            ? 'นับและยืนยันยอดแล้ว'
            : 'บันทึกการนับแล้ว${result == null
                  ? ''
                  : result == 0
                  ? ' · ตรงกับบันทึก'
                  : ' · ${cashDifference(result)}'} รอผู้จัดการยืนยัน',
      );
      reload();
    } catch (e) {
      if (!mounted) return;
      toast(
        context,
        s.pending != null
            // No answer came: neither "saved" nor "not saved" may be claimed.
            ? 'ยังไม่ทราบผลของการบันทึก กด “ตรวจผลรายการนี้” ด้านบนก่อน อย่านับซ้ำ'
            : 'ยังไม่ได้บันทึกการนับ: $e',
      );
      reload();
    }
  }

  // ▸ ผู้จัดการยืนยันยอดของรอบที่นับแล้ว
  /// The manager's confirmation of a round that was counted: a record of
  /// its own, apart from the count.
  Future<void> confirm(Json round) async {
    final date = '${round['date']}';
    final diff = round['difference'] as int;
    if (!await confirmAction(
      context,
      'ยืนยันยอดของรอบนี้?',
      'รอบวันที่ ${thaiDay(date)}\n'
          'นับได้ ${signedBaht(round['counted_cash'] as int)} โดย ${round['counted_by']}\n'
          'ตามบันทึกควรมี ${signedBaht(round['expected_cash'] as int)}\n'
          '${diff == 0 ? 'ตรงกัน' : cashDifference(diff)}',
      action: 'ยืนยันยอด',
      back: 'ยังไม่ยืนยัน',
    )) {
      return;
    }
    try {
      await s.command('/api/days/$date/confirm', {
        'revision': round['revision'],
      });
      if (!mounted) return;
      toast(context, 'ยืนยันยอดแล้ว');
      reload();
    } catch (e) {
      if (!mounted) return;
      toast(context, e);
      reload();
    }
  }

  // ▸ สร้างปุ่มเงินออก
  // Money taken out of the drawer. There is no "money in" button beside it:
  // the manager's own money goes in by the top-up button below.
  Widget _cashButtons() => OutlinedButton.icon(
    key: const Key('cash-out'),
    style: OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(56),
      foregroundColor: brand,
      side: const BorderSide(color: brand, width: 1.5),
    ),
    onPressed: () => cash('out'),
    icon: const Icon(Icons.remove),
    // Styled on the text, so the app's Thai font is kept.
    label: const Text(
      'เงินออก',
      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );

  // ▸ ผู้จัดการเติมเงินส่วนตัวเข้าลิ้นชัก (ร้านค้างคืน)
  // ▸ ↳ รับ: เงินในลิ้นชักตอนนี้ (ใช้คำนวณเพดานด้วย topUpLimit) | ร้านค้างคืนผู้จัดการ
  /// The manager puts their own money into the drawer (the weekly change fund,
  /// or more when the drawer runs out): the shop owes it back.
  Future<void> topUp(int cash) async {
    final limit = topUpLimit(cash);
    if (limit == 0) return;
    final r = await askMoney(
      context,
      'ผู้จัดการเติมเงินเข้าลิ้นชัก',
      maxAmount: limit,
      needReason: false,
      reasonLabel: 'หมายเหตุ',
    );
    if (r == null || !mounted) return;
    try {
      await s.topUpChange(r.$1, r.$2);
      if (!mounted) return;
      toast(
        context,
        'เติมเงินเข้าลิ้นชัก ${baht(r.$1)} แล้ว · ร้านค้างคืนผู้จัดการยอดนี้',
      );
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) reload();
  }

  // ▸ สร้างปุ่มเติมเงินของผู้จัดการ
  Widget _topUpButton(int cash) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          key: const Key('cash-top-up'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
          onPressed: topUpLimit(cash) == 0 ? null : () => topUp(cash),
          icon: const Icon(Icons.savings_outlined),
          label: const Text('ผู้จัดการเติมเงินเข้าลิ้นชัก (เงินส่วนตัว)'),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Text(
            'เติมได้ครั้งละไม่เกิน 2,000 บาท และยอดหลังเติมไม่เกิน 10,000 บาท '
            'ระบบบันทึกยอดที่ร้านต้องคืนผู้จัดการ หักคืนได้จากเงินส่งมอบวันเสาร์',
            style: TextStyle(color: muted, fontSize: 15),
          ),
        ),
      ],
    ),
  );

  // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'เงินลิ้นชักและปิดรอบ',
    saves: const ['/api/cash', '/api/days/', '/api/stock/receipts/'],
    onPendingSaved: (_) => reload(),
    store: s,
    actions: [
      if (s.manager)
        TextButton.icon(
          onPressed: () async {
            // After 17:00 the round being traded in carries tomorrow's date.
            final last = DateTime.parse(s.roundDay ?? bangkokDay());
            final d = await showDatePicker(
              context: context,
              firstDate: DateTime(2026),
              lastDate: last,
              initialDate: DateTime.parse(day).isAfter(last)
                  ? last
                  : DateTime.parse(day),
            );
            if (d != null) {
              setState(() => day = '${d.year}-${two(d.month)}-${two(d.day)}');
            }
          },
          icon: const Icon(Icons.calendar_month),
          label: const Text('เลือกวัน'),
        ),
    ],
    child: ListView(
      key: ValueKey('$day$version'),
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          isToday ? 'รอบวันนี้ ${thaiDay(day)}' : 'รอบวันที่ ${thaiDay(day)}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (isToday)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'ระบบปิดรอบเองเวลา 17:00 น. ขายหลังจากนั้นนับเป็นยอดของวันถัดไป',
              key: Key('round-rule'),
              style: TextStyle(fontSize: 15, color: muted),
            ),
          ),
        const SizedBox(height: 12),
        if (s.manager)
          Loader<Json>(
            watch: s,
            load: () => s.day(day),
            builder: (_, d, _) => _DaySummary(
              summary: d,
              buttons: isToday
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _cashButtons(),
                        _topUpButton(d['expected_cash'] as int),
                      ],
                    )
                  : null,
              onOpening: isToday ? () => cash('opening') : null,
              onCount: () => count(day),
              onConfirm: confirm,
              onReverse: isToday ? reverse : null,
              onCancelReceipt: isToday ? cancelReceipt : null,
            ),
          )
        else ...[
          if (isToday) ...[_cashButtons(), const SizedBox(height: 12)],
          // Staff record ordinary expenses and count a closed round.
          // Daily totals and confirmation remain restricted to the manager.
          Loader<Json>(
            watch: s,
            load: () => s.drawer(day),
            builder: (_, drawer, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (drawer['count_first'] != null)
                  Panel(
                    key: const Key('drawer-cash-hidden'),
                    color: warningTint,
                    child: Text(
                      'นับเงินปิดรอบวันที่ ${thaiDay('${drawer['count_first']}')} ก่อน '
                      'แล้วจึงเห็นยอดเงินในลิ้นชัก',
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                if (drawer['expected_cash'] is int)
                  Panel(
                    key: const Key('drawer-cash'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'เงินสดในลิ้นชักตอนนี้ (ตามที่บันทึก)',
                          style: TextStyle(fontSize: 16, color: muted),
                        ),
                        Text(
                          baht(drawer['expected_cash'] as int),
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Text(
                          'พนักงานบันทึกเงินออกได้ การเติมเงินส่วนตัวเป็นของผู้จัดการ',
                          style: TextStyle(fontSize: 15, color: muted),
                        ),
                      ],
                    ),
                  ),
                // The drawer is counted once, when the shop starts using the
                // system. After that it is carried from day to day, and a
                // difference is the manager's adjustment.
                if (isToday && drawer['opening_needed'] == true) ...[
                  const SizedBox(height: 8),
                  OutlinedButton(
                    key: const Key('set-opening'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: () => cash('opening'),
                    child: const Text('นับเงินในลิ้นชักครั้งแรก'),
                  ),
                  const InfoNote(
                    'นับครั้งเดียวตอนเริ่มใช้ระบบ วันต่อไปยอดยกมาเอง',
                  ),
                ],
                const SectionLabel('รายการเงินเข้า–ออกวันนี้'),
                _EntryList(
                  entries: [
                    for (final c in (drawer['rows'] as List).cast<Json>())
                      {
                        'at': c['created_at'],
                        'kind': 'cash_${c['type']}',
                        'amount': c['type'] == 'out'
                            ? -(c['amount'] as int)
                            : c['amount'],
                        'note': c['reason'],
                        'actor': c['actor'],
                        'reference': '',
                      },
                  ],
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        // ▸ ยอดรอบปัจจุบันมาก่อน รอบค้างพับไว้และเปิดดูเพื่อนับ/ยืนยันได้
        Loader<Json>(
          watch: s,
          load: s.rounds,
          builder: (_, r, _) => _RoundsWaiting(
            rows: (r['rows'] as List).cast<Json>(),
            manager: s.manager,
            initiallyExpanded: waitingExpanded,
            onExpansionChanged: (value) => waitingExpanded = value,
            onCount: count,
            onConfirm: confirm,
          ),
        ),
        // The week's handover is made from here too: it is drawer money.
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Panel(
            padding: EdgeInsets.zero,
            child: ActionRow(
              key: const Key('open-weeks'),
              'สรุปสัปดาห์และส่งมอบเงิน',
              Icons.handshake_outlined,
              () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => WeeksPage(store: s)),
                );
                if (mounted) reload();
              },
            ),
          ),
        ),
        if (s.manager)
          // Rarely needed, so out of the way of the daily routine.
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const Key('money-more'),
              tilePadding: EdgeInsets.zero,
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              title: const Text(
                'งานเรื่องเงินอื่น ๆ',
                style: TextStyle(fontSize: 17, color: brand),
              ),
              children: [
                OutlinedButton.icon(
                  key: const Key('open-owed'),
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ChangeFundPage(store: s),
                      ),
                    );
                    if (mounted) reload();
                  },
                  icon: const Icon(Icons.savings_outlined),
                  label: const Text('เงินที่ร้านค้างคืนผู้จัดการ'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => PaymentsPage(store: s)),
                  ),
                  icon: const Icon(Icons.undo),
                  label: const Text('คืนเงินที่รับแล้วแต่ขายไม่สำเร็จ'),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

// ▸ ━━ ส่วน: กล่องนับเงินปิดรอบ ━━
// ▸ กล่องนับเงินปิดรอบ เป็น StatefulWidget เพราะคำนวณส่วนต่างตามตัวเลขที่พิมพ์
/// Counting a closed round: what the system worked out, what was really
/// counted, and the difference between the two. Nothing can go on until the
/// counted cash is typed.
class _CloseCheck extends StatefulWidget {
  const _CloseCheck({
    required this.day,
    required this.summary,
    required this.pending,
  });
  // ▸ day = วันของรอบที่นับ
  final String day;
  // ▸ summary = สรุปของรอบจากเซิร์ฟเวอร์
  final Json summary;
  // ▸ pending = รายการที่ยังรออนุมัติ (แจ้งเตือนก่อนนับ)
  final List<String> pending;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<_CloseCheck> createState() => _CloseCheckState();
}

// ▸ State ของกล่องนับเงิน
class _CloseCheckState extends State<_CloseCheck> {
  // ▸ counted, note = ตัวควบคุมช่องเงินที่นับได้และช่องสาเหตุ
  final counted = TextEditingController(), note = TextEditingController();
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    counted.dispose();
    note.dispose();
    super.dispose();
  }

  // ▸ สร้างบรรทัด ป้าย–ค่า ในกล่องนับเงิน
  Widget line(String label, String value, {bool bold = false, Color? color}) =>
      Padding(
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
              ),
            ),
            Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontFeatures: AppLayout.numbers,
                fontSize: bold ? 19 : 16,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
      );

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    // Staff are not shown what the records expect: they type what they counted.
    final blind = summary['blind'] == true;
    final cash = blind ? const <String, dynamic>{} : drawerCash(summary);
    final expected = summary['expected_cash'] as int?;
    final out = summary['stock_out'] as Map?;
    final typed = counted.text.trim();
    final real = parseMoney(typed);
    final diff = real == null || expected == null ? null : real - expected;
    // ▸ AlertDialog = กล่องโต้ตอบกลางจอ
    return AlertDialog(
      title: Text('นับเงินรอบวันที่ ${thaiDay(widget.day)}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (blind)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text(
                  'นับเงินสดทั้งหมดในลิ้นชัก แล้วใส่ยอดที่นับได้ '
                  'ระบบจะบอกว่าตรงกับบันทึกหรือไม่หลังบันทึกการนับ',
                  key: Key('blind-count'),
                  style: TextStyle(fontSize: 16),
                ),
              )
            else ...[
              line('เงินต้น', baht(cash['start'] as int)),
              line(
                'รับเงินสดจากการขาย',
                '+${baht((cash['sales_received'] ?? cash['sales']) as int)}',
              ),
              line(
                'ทอนเงินลูกค้า',
                '−${baht((cash['sales_change'] ?? 0) as int)}',
              ),
              line('เงินเข้าอื่น', '+${baht(cash['other_in'] as int)}'),
              line('เงินออก', '−${baht(cash['out'] as int)}'),
              const Divider(),
              line('เงินสดที่ระบบคำนวณ', signedBaht(expected!), bold: true),
              const SizedBox(height: 10),
            ],
            TextField(
              key: const Key('counted-cash'),
              controller: counted,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
              // With the keyboard open and large text, the dialog shows only
              // a few lines. When the field is brought into sight, room is
              // kept under it for the line that says the difference: that
              // line is what the typing is for.
              scrollPadding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                24 + MediaQuery.textScalerOf(context).scale(72),
              ),
              decoration: InputDecoration(
                labelText: 'เงินสดที่นับได้จริง (บาท)',
                prefixText: '฿ ',
                errorText: typed.isNotEmpty && real == null
                    ? 'ใส่เป็นตัวเลข เช่น 5880 หรือ 5,880'
                    : null,
              ),
            ),
            const SizedBox(height: 6),
            if (!blind)
              line(
                'ส่วนต่าง',
                diff == null ? '–' : cashDifference(diff),
                bold: true,
                color: diff == null
                    ? muted
                    : diff == 0
                    ? green
                    : amber,
              ),
            if (diff != null && diff != 0) ...[
              TextField(
                key: const Key('difference-note'),
                controller: note,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'สาเหตุ (ถ้าทราบ)',
                ),
              ),
              const Text(
                'ตรวจเงินเข้า–ออกอีกครั้ง หากยอดยังไม่ตรง ระบบจะเก็บส่วนต่างไว้ในรอบนี้และเริ่มรอบใหม่ด้วยยอดที่นับได้จริง',
                style: TextStyle(fontSize: 15, color: muted),
              ),
            ],
            if (!blind) ...[
              const Divider(),
              line('ยอดขายรวม', baht(summary['net_sales'])),
            ],
            if (out != null)
              line(
                'ของออกจากสต็อก',
                '${out['deducted']} ชิ้น · ${out['ok'] == true ? 'ตรงกับบิล' : 'ไม่ตรงกับบิล'}',
              ),
            if (widget.pending.isNotEmpty)
              Container(
                key: const Key('close-pending'),
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: warningTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'ยังมีรายการรออนุมัติ: ${widget.pending.join(' · ')}\nควรอนุมัติหรือไม่อนุมัติให้เสร็จก่อนนับ ถ้าอนุมัติทีหลัง ยอดของรอบนี้อาจเปลี่ยน',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: amber,
                    height: 1.5,
                  ),
                ),
              ),
            if (real == null)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  'นับเงินในลิ้นชักแล้วใส่ยอดที่นับได้ จึงจะไปขั้นยืนยันได้',
                  key: Key('close-reason'),
                  style: TextStyle(fontSize: 15, color: amber),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ยังไม่นับ'),
        ),
        FilledButton(
          key: const Key('close-step-1'),
          onPressed: real == null
              ? null
              : () => Navigator.pop(context, (real, note.text.trim())),
          child: const Text('ไปขั้นยืนยัน'),
        ),
      ],
    );
  }
}

// ▸ ━━ ส่วน: รอบที่รอนับหรือรอยืนยัน ━━
// ▸ รายการรอบที่รอนับหรือรอยืนยัน เป็น StatelessWidget เพราะแสดงจากข้อมูลที่รับมา
/// The rounds the system has closed that still wait for someone: to be
/// counted, or for the manager to confirm the count. Oldest first, the order
/// in which they are counted.
class _RoundsWaiting extends StatelessWidget {
  const _RoundsWaiting({
    required this.rows,
    required this.manager,
    required this.onCount,
    required this.onConfirm,
    required this.initiallyExpanded,
    required this.onExpansionChanged,
  });
  final bool initiallyExpanded;
  final ValueChanged<bool> onExpansionChanged;
  // ▸ rows = รอบทั้งหมดพร้อมสถานะ
  final List<Json> rows;
  // ▸ manager = ผู้ใช้เป็นผู้จัดการหรือไม่ (เห็นปุ่มยืนยันยอด)
  final bool manager;
  final void Function(String date) onCount;
  final void Function(Json round) onConfirm;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final waiting = rows
        .where((r) => r['status'] != 'CONFIRMED')
        .toList()
        .reversed
        .toList();
    if (waiting.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      key: const Key('rounds-waiting'),
      initiallyExpanded: initiallyExpanded,
      onExpansionChanged: onExpansionChanged,
      tilePadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: Text(
        'รอบที่รอนับหรือยืนยัน (${waiting.length})',
        style: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: brand,
        ),
      ),
      subtitle: const Text('แตะเพื่อดูรอบค้าง', style: TextStyle(fontSize: 15)),
      children: [
        for (final r in waiting)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Panel(
              key: Key('round-${r['date']}'),
              color: warningTint,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'รอบวันที่ ${thaiDay('${r['date']}')}',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    r['status'] == 'AUTO_CLOSED'
                        ? 'ระบบปิดรอบแล้วเมื่อ 17:00 น. ยังไม่ได้นับเงิน'
                        : 'นับได้ ${signedBaht(r['counted_cash'] as int)} โดย ${r['counted_by']} · '
                              '${(r['difference'] as int) == 0 ? 'ตรงกับบันทึก' : cashDifference(r['difference'] as int)}\n'
                              'รอผู้จัดการยืนยัน',
                    style: const TextStyle(fontSize: 16),
                  ),
                  const SizedBox(height: 12),
                  if (r['status'] == 'AUTO_CLOSED')
                    FilledButton(
                      key: Key('count-${r['date']}'),
                      onPressed: () => onCount('${r['date']}'),
                      child: const Text('นับเงินรอบนี้'),
                    )
                  else ...[
                    if (manager) ...[
                      FilledButton(
                        key: Key('confirm-${r['date']}'),
                        onPressed: () => onConfirm(r),
                        child: const Text('ยืนยันยอด'),
                      ),
                      const SizedBox(height: 8),
                    ],
                    OutlinedButton(
                      key: Key('recount-${r['date']}'),
                      onPressed: () => onCount('${r['date']}'),
                      child: const Text('นับใหม่'),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
