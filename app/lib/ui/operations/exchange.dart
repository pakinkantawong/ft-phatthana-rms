// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   เปลี่ยนสินค้า: ลูกค้านำของมาเปลี่ยนภายในสิทธิ์ของบิล จ่ายหรือรับส่วนต่าง แล้วบันทึกคู่กับบิลเดิม
// │ ■ ใครใช้
// │   พนักงานขอและทำให้เสร็จ | ผู้จัดการอนุมัติ
// │ ■ ขั้นตอนหลัก
// │   ค้นบิล → เลือกของที่คืน → ส่งคำขอ → ผู้จัดการอนุมัติ → เลือกของใหม่ (กันไว้บนเชลฟ์)
// │   → ส่วนต่าง: ลูกค้าจ่ายเพิ่ม (เงินสด/QR) หรือร้านคืนเงิน หรือเท่ากัน → บันทึกการเปลี่ยน
// └────────────────────────────────────────────────────────────

// A customer brings goods back to exchange (SE02 v.3 FR-15 to FR-20): the bill is found and the
// goods checked, the manager approves, the new goods are chosen and kept aside on the shelf, the
// difference is paid or given back, and the exchange is recorded with the bill it came from.
part of '../operations.dart';

// ▸ แปลงสถานะการเปลี่ยนสินค้าเป็นคำของขั้นถัดไป
/// Where an exchange stands, in the words of its next step.
String exchangeStatusLabel(Json x) => switch ('${x['status']}') {
  'pending' => 'รอผู้จัดการอนุมัติ',
  'approved' =>
    ((x['goods'] as List?) ?? const []).isEmpty
        ? 'อนุมัติแล้ว · รอเลือกสินค้าใหม่'
        : 'กันสินค้าใหม่แล้ว · รอจัดการส่วนต่าง',
  'rejected' => 'ไม่อนุมัติ',
  'completed' => 'เปลี่ยนเสร็จแล้ว',
  'cancelled' => 'ยกเลิกแล้ว',
  final other => other,
};

// ▸ ข้อความของส่วนต่าง: ลูกค้าจ่ายเพิ่ม ร้านคืนเงิน หรือเท่ากัน
/// New goods less the goods brought back: who pays whom.
String differenceLabel(int difference) => difference > 0
    ? 'ลูกค้าจ่ายเพิ่ม ${baht(difference)}'
    : difference < 0
    ? 'ร้านคืนเงินลูกค้า ${baht(-difference)}'
    : 'ราคาเท่ากัน ไม่มีส่วนต่าง';

// ---------------------------------------------------------------- start: the bill and the goods

// ▸ ━━ ส่วน: หน้าขอเปลี่ยนสินค้า (ค้นบิล เลือกของที่คืน) ━━
// ▸ หน้าเริ่มขอเปลี่ยนสินค้า (ค้นบิล เลือกชิ้นที่คืน) เป็น StatefulWidget เพราะเป็นแบบฟอร์ม
class ExchangePage extends StatefulWidget {
  const ExchangePage({super.key, required this.store, this.document});
  final PosStore store;
  // ▸ document = เลขที่บิลที่ส่งมาตอนเปิด (ถ้ามี)
  final String? document;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ExchangePage> createState() => _ExchangePageState();
}

// ▸ State ของหน้าขอเปลี่ยนสินค้า
class _ExchangePageState extends State<ExchangePage> {
  // ▸ doc = ตัวควบคุมช่องเลขที่บิล
  late final doc = TextEditingController(text: widget.document ?? '');
  // ▸ reason = ตัวควบคุมช่องหมายเหตุ
  final reason = TextEditingController();

  // ▸ source = บิลที่ค้นเจอ พร้อมชิ้นที่ยังเปลี่ยนได้
  /// The bill that was found, with what can still be exchanged from it.
  Json? source;
  // ▸ error = ข้อความผิดพลาด
  String? error;
  // ▸ loading = กำลังค้นบิล, sending = กำลังส่งคำขอ
  bool loading = false, sending = false;

  // ▸ clean = พนักงานยืนยันว่าตรวจทุกชิ้นแล้วไม่มีตำหนิ
  /// The cashier's word that every piece was looked at and has no defect.
  bool clean = false;

  // ▸ back = จำนวนชิ้นที่คืน แยกตามบรรทัดของบิล
  /// Pieces to bring back, by the line they come from.
  final Map<int, int> back = {};
  // ▸ version = เลขรุ่นสำหรับโหลดรายการใหม่
  int version = 0;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;

  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    if (widget.document != null) find();
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    doc.dispose();
    reason.dispose();
    super.dispose();
  }

  // ▸ ค้นบิลตามเลขที่ที่พิมพ์
  Future<void> find() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final r = await s.exchangeSource(doc.text);
      if (mounted) {
        setState(() {
          source = r;
          back.clear();
          clean = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          source = null;
        });
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  // ▸ เปิดหน้ารายละเอียดของรายการเปลี่ยน
  Future<void> open(String id) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ExchangeDetailPage(store: s, id: id),
      ),
    );
    if (mounted) setState(() => version++);
  }

  // ▸ ส่งคำขอเปลี่ยนสินค้า
  // ▸ ↳ ส่งบิล ของที่คืน (เฉพาะที่ใส่จำนวน) และเหตุผล ผ่าน store.requestExchange
  Future<void> send() async {
    final sale = source!['sale'] as Map;
    setState(() => sending = true);
    try {
      final x = await s.requestExchange({
        'sale_id': sale['id'],
        'items': [
          for (final e in back.entries)
            if (e.value > 0)
              {'holding_id': e.key, 'quantity': e.value, 'condition': 'pass'},
        ],
        'note': reason.text.trim(),
      });
      if (!mounted) return;
      setState(() {
        sending = false;
        source = null;
        back.clear();
        clean = false;
        reason.clear();
        doc.clear();
      });
      await open('${x['id']}');
    } catch (e) {
      if (mounted) {
        toast(context, e);
        setState(() => sending = false);
      }
    }
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final sale = source?['sale'] as Map?;
    final rows = ((source?['rows'] as List?) ?? []).cast<Json>();
    final pieces = back.values.fold(0, (a, v) => a + v);
    final allowed =
        sale != null && sale['within'] == true && sale['status'] == 'active';
    // Bills this phone already knows, newest first, so the number rarely
    // has to be typed.
    final recent = s.sales.reversed
        .where((b) => b['status'] != 'cancelled')
        .take(6)
        .toList();
    // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
    return PageFrame(
      title: 'เปลี่ยนสินค้า',
      help: 'ลูกค้าขอเปลี่ยนสินค้า',
      store: s,
      busy: sending,
      saves: const ['/api/exchanges'],
      onPendingSaved: (r) => r['id'] == null ? null : open('${r['id']}'),
      bottom: source == null
          ? null
          : FilledButton(
              key: const Key('send-exchange'),
              onPressed: allowed && pieces > 0 && clean && !sending
                  ? send
                  : null,
              child: Text(
                sending
                    ? 'กำลังส่งคำขอ…'
                    : pieces == 0
                    ? 'เลือกจำนวนชิ้นที่ลูกค้านำมาเปลี่ยน'
                    : 'ส่งคำขอเปลี่ยน $pieces ชิ้น ให้ผู้จัดการ',
              ),
            ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('document'),
                  controller: doc,
                  textCapitalization: TextCapitalization.characters,
                  onSubmitted: (_) => find(),
                  decoration: const InputDecoration(
                    labelText: 'เลขบิลของลูกค้า',
                    hintText: 'เช่น FT-00012',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'ค้นหาบิล',
                style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
                onPressed: loading ? null : find,
                icon: const Icon(Icons.search),
              ),
            ],
          ),
          if (loading) const LinearProgressIndicator(minHeight: 2),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error!,
                key: const Key('exchange-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (sale == null && !loading && recent.isNotEmpty) ...[
            const SectionLabel('หรือเลือกจากบิลล่าสุด'),
            for (final b in recent)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    title: Text(
                      '${b['id']}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      '${dateLabel(b['date'])} · ${baht(b['total'])}',
                      style: const TextStyle(fontSize: 15, color: muted),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: brand,
                    ),
                    onTap: () {
                      doc.text = '${b['id']}';
                      find();
                    },
                  ),
                ),
              ),
          ],
          if (sale != null) ...[
            const SizedBox(height: 12),
            Panel(
              key: const Key('exchange-bill'),
              color: allowed ? null : warningTint,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'บิล ${sale['document']}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'ซื้อวันที่ ${thaiDay('${sale['bought_on']}')} · เปลี่ยนได้ถึงวันที่ ${thaiDay('${sale['last_day']}')}',
                    key: const Key('exchange-window'),
                    style: const TextStyle(fontSize: 16),
                  ),
                  if (sale['status'] != 'active')
                    const Text(
                      'บิลนี้ยกเลิกแล้ว เปลี่ยนสินค้าไม่ได้',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  else if (sale['within'] != true)
                    Text(
                      'เกินกำหนดเปลี่ยนสินค้าแล้ว (เปลี่ยนได้ภายใน ${sale['days']} วันนับจากวันซื้อ)',
                      key: const Key('exchange-late'),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
            ),
            const SectionLabel('สินค้าที่ลูกค้านำมาเปลี่ยน'),
            if (rows.isEmpty)
              const Text(
                'บิลนี้ไม่มีสินค้าเหลือให้เปลี่ยนแล้ว',
                style: TextStyle(color: muted, fontSize: 16),
              ),
            for (final h in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Panel(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              skuLabel(h),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'เปลี่ยนได้ ${h['free']} ชิ้น · ซื้อมาชิ้นละ ${baht(h['unit_price'] as int)}',
                              style: const TextStyle(
                                color: muted,
                                fontSize: 15,
                              ),
                            ),
                            if (h['from_exchange'] != null)
                              Text(
                                'ได้จากใบเปลี่ยน ${h['from_exchange']}',
                                style: const TextStyle(
                                  color: muted,
                                  fontSize: 15,
                                ),
                              ),
                            if ((h['pending'] as int) > 0)
                              Text(
                                'อยู่ในรายการเปลี่ยนที่ยังไม่เสร็จ ${h['pending']} ชิ้น',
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
                        key: Key('back-${h['id']}'),
                        value: back[h['id']] ?? 0,
                        min: 0,
                        max: h['free'] as int,
                        enabled: allowed && !sending,
                        onChanged: (v) =>
                            setState(() => back[h['id'] as int] = v),
                      ),
                    ],
                  ),
                ),
              ),
            if (allowed && rows.isNotEmpty) ...[
              CheckboxListTile(
                key: const Key('no-defect'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: clean,
                onChanged: sending
                    ? null
                    : (v) => setState(() => clean = v == true),
                title: const Text(
                  'ตรวจสภาพแล้ว ทุกชิ้นไม่มีตำหนิ',
                  style: TextStyle(fontSize: 17),
                ),
                subtitle: const Text(
                  'สินค้าที่มีตำหนิเปลี่ยนไม่ได้',
                  style: TextStyle(fontSize: 15),
                ),
              ),
              TextField(
                key: const Key('exchange-reason'),
                controller: reason,
                maxLength: 300,
                enabled: !sending,
                decoration: const InputDecoration(
                  labelText: 'หมายเหตุ (ถ้ามี)',
                  counterText: '',
                ),
              ),
              const InfoNote(
                'ขั้นต่อไป: ผู้จัดการอนุมัติ แล้วจึงเลือกสินค้าใหม่และรับหรือคืนส่วนต่าง',
              ),
            ],
          ],
          const SectionLabel('รายการเปลี่ยนสินค้า'),
          ListenableBuilder(
            listenable: s,
            builder: (context, _) => Loader<List<Json>>(
              key: ValueKey(
                '$version-${s.exchangesPending}-${s.exchangesApproved}',
              ),
              load: () => s.exchanges(),
              builder: (_, list, _) {
                bool open(Json x) =>
                    x['status'] == 'pending' || x['status'] == 'approved';
                final shown = [
                  ...list.where(open),
                  ...list.where((x) => !open(x)).take(10),
                ];
                return Column(
                  children: [
                    if (shown.isEmpty)
                      const Text(
                        'ยังไม่มีรายการเปลี่ยนสินค้า',
                        style: TextStyle(color: muted),
                      ),
                    for (final x in shown)
                      ExchangeTile(x, onTap: () => this.open('${x['id']}')),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ▸ การ์ดของหนึ่งรายการเปลี่ยนสินค้า เป็น StatelessWidget เพราะแสดงจากข้อมูลที่รับมา
/// One exchange in a list: its number, the bill, what comes back and what goes out.
class ExchangeTile extends StatelessWidget {
  const ExchangeTile(this.x, {super.key, this.trailing, this.onTap});
  // ▸ x = ข้อมูลรายการเปลี่ยน
  final Json x;
  // ▸ trailing = widget เสริมใต้การ์ด (เช่น ปุ่มอนุมัติ)
  final Widget? trailing;
  // ▸ onTap = ฟังก์ชันเมื่อแตะการ์ด
  final VoidCallback? onTap;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final returns = ((x['returns'] as List?) ?? const []).cast<Map>();
    final goods = ((x['goods'] as List?) ?? const []).cast<Map>();
    String line(Map i) =>
        '${skuLabel(Map<String, dynamic>.from(i))} ${i['quantity']} ชิ้น';
    final status = '${x['status']}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        padding: EdgeInsets.zero,
        child: InkWell(
          key: Key('exchange-${x['document']}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${x['document']} · บิล ${x['sale'] ?? '-'}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                StatusTag(
                  exchangeStatusLabel(x),
                  warning: status == 'pending' || status == 'approved',
                ),
                const SizedBox(height: 6),
                Text('คืน: ${returns.map(line).join(', ')}'),
                if (goods.isNotEmpty)
                  Text('รับใหม่: ${goods.map(line).join(', ')}'),
                if (x['difference'] != null && goods.isNotEmpty)
                  Text(
                    differenceLabel(x['difference'] as int),
                    style: const TextStyle(fontSize: 15),
                  ),
                Text(
                  'ขอโดย ${x['requested_by']} · ${dateLabel('${x['requested_at']}')}',
                  style: const TextStyle(color: muted, fontSize: 14),
                ),
                if (x['decision_reason'] != null)
                  Text(
                    'เหตุผลที่ไม่อนุมัติ: ${x['decision_reason']}',
                    style: const TextStyle(fontSize: 15),
                  ),
                if (trailing != null) ...[const SizedBox(height: 8), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- one exchange, step by step

// ▸ ━━ ส่วน: หน้ารายละเอียดการเปลี่ยน — อนุมัติ เลือกของ ชำระส่วนต่าง ━━
// ▸ หน้ารายละเอียดการเปลี่ยนสินค้า เป็น StatefulWidget เพราะโหลดใหม่หลังแต่ละขั้น
class ExchangeDetailPage extends StatefulWidget {
  const ExchangeDetailPage({super.key, required this.store, required this.id});
  final PosStore store;
  // ▸ id = รหัสของรายการเปลี่ยน
  final String id;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ExchangeDetailPage> createState() => _ExchangeDetailPageState();
}

// ▸ State ของหน้ารายละเอียด
class _ExchangeDetailPageState extends State<ExchangeDetailPage> {
  // ▸ version = เลขรุ่นสำหรับโหลดใหม่
  int version = 0;
  // ▸ busy = กำลังส่งคำสั่ง
  bool busy = false;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ โหลดข้อมูลรายการเปลี่ยนใหม่
  void reload() => setState(() => version++);

  // ▸ ทำงานหนึ่งอย่างกับรายการเปลี่ยน แล้วแจ้งผลและโหลดใหม่
  Future<void> run(Future<Json> Function() action, String done) async {
    setState(() => busy = true);
    try {
      await action();
      if (!mounted) return;
      toast(context, done);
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

  // ▸ ไม่อนุมัติ (ถามเหตุผล)
  Future<void> reject(Json x) async {
    final why = await askReason(
      context,
      'ไม่อนุมัติการเปลี่ยน ${x['document']}',
      action: 'ไม่อนุมัติ',
    );
    if (why == null || !mounted) return;
    await run(
      () => s.exchangeStep(widget.id, 'reject', {'reason': why}),
      'บันทึกว่าไม่อนุมัติ ${x['document']} แล้ว',
    );
  }

  // ▸ ยกเลิกการเปลี่ยน (ปล่อยของที่กันไว้)
  Future<void> cancel(Json x) async {
    final ok = await confirmAction(
      context,
      'ยกเลิกการเปลี่ยน ${x['document']} ใช่ไหม',
      'สินค้าใหม่ที่กันไว้จะกลับไปขายได้ตามปกติ สินค้าเดิมยังเป็นของลูกค้า',
      action: 'ยกเลิกการเปลี่ยนนี้',
      back: 'ไม่ยกเลิก',
    );
    if (!ok || !mounted) return;
    await run(
      () => s.exchangeStep(widget.id, 'cancel', {'reason': ''}),
      'ยกเลิกการเปลี่ยน ${x['document']} แล้ว',
    );
  }

  // ▸ เปิดหน้าเลือกสินค้าใหม่
  Future<void> choose(Json x) async {
    final items = await Navigator.push<List<Json>>(
      context,
      MaterialPageRoute(
        builder: (_) => ExchangeGoodsPage(store: s, exchange: x),
      ),
    );
    if (items == null || !mounted) return;
    await run(
      () => s.exchangeStep(widget.id, 'items', {'items': items}),
      'กันสินค้าใหม่ไว้บนเชลฟ์แล้ว',
    );
  }

  // ▸ ลูกค้าจ่ายส่วนต่างเป็นเงินสด แล้วบันทึกการเปลี่ยน
  // ▸ ↳ รับ: รายการเปลี่ยน | ถามเงินสดที่รับ (ต้องไม่น้อยกว่าส่วนต่าง) → คิดเงินทอน → ทำขั้น complete
  Future<void> payCash(Json x) async {
    final difference = x['difference'] as int;
    final got = await askMoney(
      context,
      'รับเงินสดส่วนต่าง ${baht(difference)}',
      needReason: false,
      initial: difference,
    );
    if (got == null || !mounted) return;
    if (got.$1 < difference) {
      return toast(context, 'เงินที่รับน้อยกว่าส่วนต่าง ${baht(difference)}');
    }
    final change = got.$1 - difference;
    await run(
      () => s.exchangeStep(widget.id, 'complete', {
        'difference': difference,
        'cash': {'received': got.$1},
      }),
      change > 0
          ? 'บันทึกการเปลี่ยนแล้ว · ทอนเงิน ${baht(change)}'
          : 'บันทึกการเปลี่ยนแล้ว',
    );
  }

  // ▸ เปิดหน้า QR ของส่วนต่าง
  Future<void> openQr(Json payment) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => QrPaymentPage(store: s, payment: payment),
      ),
    );
    if (mounted) reload();
  }

  // ▸ สร้าง QR ให้ลูกค้าจ่ายส่วนต่าง
  Future<void> payQr(Json x) async {
    setState(() => busy = true);
    Json? asked;
    try {
      asked = await s.askQrForExchange(widget.id, x['difference'] as int);
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (asked != null) await openQr(asked);
  }

  // ▸ เปิดดู QR ที่ยังค้างอยู่
  Future<void> seeQr(Json open) async {
    setState(() => busy = true);
    Json? payment;
    try {
      payment = await s.qrPayment('${open['id']}');
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (!mounted) return;
    setState(() => busy = false);
    if (payment != null) await openQr(payment);
  }

  // ▸ ใช้เงินโอนที่ยืนยันแล้วบันทึกการเปลี่ยน
  Future<void> useQrMoney(Json x) => run(
    () => s.exchangeStep(widget.id, 'complete', {
      'difference': x['difference'],
      'payment_record_id': (x['qr_money'] as Map)['payment_record_id'],
    }),
    'บันทึกการเปลี่ยนด้วยเงิน QR ที่เข้าแล้ว',
  );

  // ▸ ร้านคืนส่วนต่างให้ลูกค้า (จากลิ้นชัก หรือผู้จัดการจ่ายแทน)
  // ▸ ↳ รับ: รายการเปลี่ยน และแหล่งเงิน (ลิ้นชัก หรือผู้จัดการจ่ายแทน ซึ่งร้านค้างคืน)
  Future<void> refund(Json x, String from) async {
    final amount = -(x['difference'] as int);
    final ok = await confirmAction(
      context,
      'คืนเงินลูกค้า ${baht(amount)}',
      from == 'drawer'
          ? 'จ่ายเงินสดจากลิ้นชัก ยอดเงินในลิ้นชักจะลดลง ${baht(amount)}'
          : 'ผู้จัดการจ่ายเงินแทนร้าน ยอดเงินในลิ้นชักไม่เปลี่ยน ร้านค้างคืนผู้จัดการ ${baht(amount)}',
      action: from == 'drawer' ? 'คืนจากลิ้นชัก' : 'ผู้จัดการจ่ายแทน',
    );
    if (!ok || !mounted) return;
    await run(
      () => s.exchangeStep(widget.id, 'complete', {
        'difference': x['difference'],
        'refund': {'method': 'เงินสด', 'paid_from': from},
      }),
      'บันทึกการเปลี่ยนและการคืนเงินแล้ว',
    );
  }

  // ▸ บันทึกการเปลี่ยนที่ไม่มีส่วนต่าง
  Future<void> finishLevel(Json x) => run(
    () => s.exchangeStep(widget.id, 'complete', {'difference': 0}),
    'บันทึกการเปลี่ยนแล้ว',
  );

  // ▸ สร้างรายการสินค้าพร้อมยอด (ของที่คืน หรือของใหม่)
  Widget _lines(String title, List<Map> items, String amountKey) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionLabel(title),
      for (final i in items)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${skuLabel(Map<String, dynamic>.from(i))} × ${i['quantity']}',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
              Text(
                baht(i[amountKey] as int),
                style: const TextStyle(fontSize: 17),
              ),
            ],
          ),
        ),
    ],
  );

  // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'เปลี่ยนสินค้า',
    help: 'ลูกค้าขอเปลี่ยนสินค้า',
    store: s,
    busy: busy,
    saves: const ['/api/exchanges/', '/api/transfers'],
    onPendingSaved: (_) => reload(),
    child: ListenableBuilder(
      listenable: s,
      builder: (context, _) => Loader<Json>(
        // Asked again when somebody else moved an exchange on (the manager approved).
        key: ValueKey('$version-${s.exchangesPending}-${s.exchangesApproved}'),
        load: () => s.exchange(widget.id),
        // Anything saved on another device (a slip confirmed, goods chosen)
        // shows here by itself.
        watch: s,
        builder: (context, x, _) {
          final status = '${x['status']}';
          final returns = (x['returns'] as List).cast<Map>();
          final goods = (x['goods'] as List).cast<Map>();
          final difference = x['difference'] as int?;
          final idle = !busy && s.pending == null;
          final qrOpen = x['qr_open'] as Map?;
          final qrMoney = x['qr_money'] as Map?;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Panel(
                key: status == 'completed' ? const Key('exchange-slip') : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      status == 'completed'
                          ? 'ใบเปลี่ยนสินค้า ${x['document']}'
                          : '${x['document']}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: StatusTag(
                        exchangeStatusLabel(x),
                        key: const Key('exchange-status'),
                        warning: status == 'pending' || status == 'approved',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'อ้างอิงบิล ${x['sale'] ?? '-'}'
                      '${x['bought_on'] == null ? '' : ' · ซื้อวันที่ ${thaiDay('${x['bought_on']}')}'}'
                      '${x['previous'] == null ? '' : ' · ต่อจากใบเปลี่ยน ${x['previous']}'}',
                      style: const TextStyle(fontSize: 16),
                    ),
                    if ('${x['note'] ?? ''}'.isNotEmpty)
                      Text(
                        'หมายเหตุ: ${x['note']}',
                        style: const TextStyle(fontSize: 16),
                      ),
                    const Divider(height: 24),
                    Text(
                      'ขอและตรวจสภาพโดย ${x['requested_by']} · ${dateLabel('${x['requested_at']}')}',
                      style: const TextStyle(color: muted, fontSize: 15),
                    ),
                    if (x['decided_at'] != null)
                      Text(
                        '${status == 'rejected' ? 'ไม่อนุมัติ' : 'อนุมัติ'}โดย ${x['decided_by']} · ${dateLabel('${x['decided_at']}')}'
                        '${x['decision_reason'] == null ? '' : '\nเหตุผล: ${x['decision_reason']}'}',
                        style: const TextStyle(color: muted, fontSize: 15),
                      ),
                    if (x['completed_at'] != null)
                      Text(
                        'บันทึกการเปลี่ยนโดย ${x['completed_by']} · ${dateLabel('${x['completed_at']}')}',
                        style: const TextStyle(color: muted, fontSize: 15),
                      ),
                    if (x['cancelled_at'] != null)
                      Text(
                        'ยกเลิก${x['cancelled_by'] == null ? '' : 'โดย ${x['cancelled_by']}'} · ${dateLabel('${x['cancelled_at']}')}'
                        '${'${x['cancel_reason'] ?? ''}'.isEmpty ? '' : '\nเหตุผล: ${x['cancel_reason']}'}',
                        style: const TextStyle(color: muted, fontSize: 15),
                      ),
                  ],
                ),
              ),
              _lines(
                'สินค้าที่ลูกค้านำมาเปลี่ยน (มูลค่าตอนซื้อ)',
                returns,
                'value',
              ),
              if (goods.isNotEmpty)
                _lines(
                  status == 'completed'
                      ? 'สินค้าใหม่ที่ลูกค้ารับไป'
                      : 'สินค้าใหม่ (กันไว้บนเชลฟ์แล้ว)',
                  goods,
                  'amount',
                ),
              if (goods.isNotEmpty && difference != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Panel(
                    key: const Key('exchange-difference'),
                    color: status == 'completed' ? null : warningTint,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'สินค้าเดิม ${baht(x['return_value_total'] as int)} · สินค้าใหม่ ${baht(x['new_value_total'] as int)}',
                          style: const TextStyle(fontSize: 16),
                        ),
                        Text(
                          differenceLabel(difference),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (status == 'completed' && difference > 0)
                          Text(
                            x['difference_method'] == 'เงินสด'
                                ? 'รับเงินสด ${baht(x['received'] as int)} · ทอน ${baht((x['received'] as int) - difference)}'
                                : 'รับโอนผ่าน QR (ตรวจสลิปและยืนยันแล้ว)',
                            style: const TextStyle(fontSize: 16),
                          ),
                        if (status == 'completed' && difference < 0)
                          Text(
                            '${x['refund_from'] == 'manager' ? 'ผู้จัดการจ่ายแทน' : 'คืนจากลิ้นชัก'} · ${x['refund']}',
                            style: const TextStyle(fontSize: 16),
                          ),
                      ],
                    ),
                  ),
                ),
              // ---- what can be done now
              if (status == 'pending') ...[
                if (!s.manager)
                  const InfoNote(
                    'รอผู้จัดการอนุมัติ เมื่ออนุมัติแล้วหน้านี้จะให้เลือกสินค้าใหม่',
                  ),
                if (s.manager) ...[
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('exchange-approve'),
                    onPressed: idle
                        ? () => run(
                            () => s.exchangeStep(widget.id, 'approve'),
                            'อนุมัติ ${x['document']} แล้ว',
                          )
                        : null,
                    child: const Text('อนุมัติให้เปลี่ยน'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    key: const Key('exchange-reject'),
                    onPressed: idle ? () => reject(x) : null,
                    child: const Text('ไม่อนุมัติ'),
                  ),
                ],
              ],
              if (status == 'approved') ...[
                const SizedBox(height: 12),
                if (qrOpen != null)
                  Panel(
                    color: warningTint,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'มีรายการโอน ${qrOpen['internal_ref']} ที่ยังไม่เสร็จ (${qrStatusLabel(qrOpen['status'])}) อย่าเก็บเงินลูกค้าซ้ำ',
                          style: const TextStyle(fontSize: 17),
                        ),
                        const SizedBox(height: 8),
                        FilledButton(
                          key: const Key('exchange-qr-open'),
                          onPressed: idle
                              ? () => seeQr(Map<String, dynamic>.from(qrOpen))
                              : null,
                          child: const Text('เปิดรายการโอนเพื่อแนบหรือตรวจสลิป'),
                        ),
                      ],
                    ),
                  )
                else ...[
                  if (goods.isEmpty)
                    const InfoNote(
                      'ผู้จัดการอนุมัติแล้ว ให้ลูกค้าเลือกสินค้าใหม่ ระบบจะกันสินค้านั้นไว้บนเชลฟ์',
                    ),
                  OutlinedButton.icon(
                    key: const Key('exchange-choose'),
                    onPressed: idle ? () => choose(x) : null,
                    icon: const Icon(Icons.search),
                    label: Text(
                      goods.isEmpty
                          ? 'เลือกสินค้าใหม่'
                          : 'เปลี่ยนสินค้าใหม่ที่เลือก',
                    ),
                  ),
                  if (goods.isNotEmpty && difference != null) ...[
                    const SizedBox(height: 12),
                    if (difference > 0) ...[
                      if (qrMoney != null)
                        FilledButton(
                          key: const Key('exchange-use-qr'),
                          onPressed: idle ? () => useQrMoney(x) : null,
                          child: Text(
                            'ใช้เงินโอนที่ยืนยันแล้ว ${baht(qrMoney['available'] as int)}',
                          ),
                        )
                      else ...[
                        FilledButton(
                          key: const Key('exchange-cash'),
                          onPressed: idle ? () => payCash(x) : null,
                          child: Text('รับเงินสด ${baht(difference)}'),
                        ),
                        const SizedBox(height: 8),
                        // No shop QR yet: said on the button, not after a press fails.
                        OutlinedButton(
                          key: const Key('exchange-qr'),
                          onPressed: idle && !s.storeQrMissing
                              ? () => payQr(x)
                              : null,
                          child: Text(
                            s.storeQrMissing
                                ? 'ยังรับโอนไม่ได้ ร้านยังไม่ได้ตั้ง QR'
                                : 'แสดง QR ร้านให้ลูกค้าโอน',
                          ),
                        ),
                      ],
                    ] else if (difference < 0) ...[
                      FilledButton(
                        key: const Key('exchange-refund-drawer'),
                        onPressed: idle ? () => refund(x, 'drawer') : null,
                        child: Text('คืนเงินจากลิ้นชัก ${baht(-difference)}'),
                      ),
                      const SizedBox(height: 8),
                      // The shop owes this money back, so the manager records it.
                      if (s.manager)
                        OutlinedButton(
                          key: const Key('exchange-refund-manager'),
                          onPressed: idle ? () => refund(x, 'manager') : null,
                          child: const Text('ผู้จัดการจ่ายแทน (ไม่หักลิ้นชัก)'),
                        )
                      else
                        const Text(
                          'ถ้าผู้จัดการจ่ายเงินคืนแทนร้าน ให้ผู้จัดการเป็นผู้บันทึกรายการนี้',
                          key: Key('exchange-refund-manager-note'),
                          style: TextStyle(color: muted, fontSize: 15),
                        ),
                    ] else
                      FilledButton(
                        key: const Key('exchange-finish'),
                        onPressed: idle ? () => finishLevel(x) : null,
                        child: const Text('บันทึกการเปลี่ยน'),
                      ),
                  ],
                ],
              ],
              if ((status == 'pending' || status == 'approved') &&
                  qrOpen == null) ...[
                const SizedBox(height: 8),
                TextButton(
                  key: const Key('exchange-cancel'),
                  onPressed: idle ? () => cancel(x) : null,
                  child: const Text('ยกเลิกการเปลี่ยนนี้'),
                ),
              ],
              if (status == 'completed')
                const InfoNote(
                  'รับสินค้าเดิมเข้าเชลฟ์ และตัดสินค้าใหม่ออกจากเชลฟ์แล้ว',
                  icon: Icons.check_circle_outline,
                ),
            ],
          );
        },
      ),
    ),
  );
}

// ---------------------------------------------------------------- choosing the new goods

// ▸ ━━ ส่วน: หน้าเลือกสินค้าใหม่ ━━
// ▸ หน้าเลือกสินค้าใหม่ของการเปลี่ยน เป็น StatefulWidget เพราะเก็บชิ้นที่เลือก
/// The new goods of an approved exchange. Pops with `[{id, quantity}]`; the
/// server then keeps them aside on the shelf.
class ExchangeGoodsPage extends StatefulWidget {
  const ExchangeGoodsPage({
    super.key,
    required this.store,
    required this.exchange,
  });
  final PosStore store;
  // ▸ exchange = รายการเปลี่ยนที่กำลังเลือกของ
  final Json exchange;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ExchangeGoodsPage> createState() => _ExchangeGoodsPageState();
}

// ▸ State ของหน้าเลือกสินค้าใหม่
class _ExchangeGoodsPageState extends State<ExchangeGoodsPage> {
  // ▸ chosen = ชิ้นที่เลือก (รหัสสินค้า → จำนวน) เริ่มจากที่กันไว้แล้ว
  /// Pieces chosen, by product; starts with what the exchange already keeps.
  late final Map<String, int> chosen = {
    for (final g in (widget.exchange['goods'] as List).cast<Map>())
      '${g['id']}': g['quantity'] as int,
  };
  // ▸ kept = สำเนาของที่กันไว้ตอนเปิดหน้า ใช้เทียบว่ามีการแก้หรือไม่
  late final Map<String, int> kept = Map.of(chosen);
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;

  // ▸ จำนวนที่เลือกได้ของสินค้า (ของที่กันไว้ให้รายการนี้นับเป็นว่าง)
  /// What of a product this exchange may take: the shelf, less what is kept
  /// aside for others (its own kept pieces count as free).
  int free(Json p) => shelfFree(p) + (kept[p['id']] ?? 0);

  // ▸ เพิ่มสินค้าใหม่ลงในรายการที่เลือก
  // ▸ ↳ เลือกได้ไม่เกินของบนเชลฟ์ที่ว่าง (ของที่กันไว้ให้รายการนี้นับเป็นว่าง)
  Future<void> add() async {
    final p = await pickSku(
      context,
      s,
      where: (p) =>
          priceReady(p) && free(p) > 0 && !chosen.containsKey(p['id']),
      title: 'เลือกสินค้าใหม่ (จากเชลฟ์)',
    );
    if (p != null && mounted) setState(() => chosen['${p['id']}'] = 1);
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final back = widget.exchange['return_value_total'] as int;
    final products = {for (final p in s.products) p['id'] as String: p};
    final fresh = chosen.entries.fold(
      0,
      (a, e) => a + ((products[e.key]?['price'] as int?) ?? 0) * e.value,
    );
    // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
    return PageFrame(
      title: 'เลือกสินค้าใหม่',
      subtitle: 'ใบเปลี่ยน ${widget.exchange['document']}',
      store: s,
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'สินค้าเดิม ${baht(back)} · สินค้าใหม่ ${baht(fresh)}\n'
            '${chosen.isEmpty ? 'ยังไม่ได้เลือกสินค้าใหม่' : differenceLabel(fresh - back)}',
            key: const Key('goods-summary'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('goods-save'),
            onPressed: chosen.isEmpty
                ? null
                : () => Navigator.pop(context, [
                    for (final e in chosen.entries)
                      <String, dynamic>{'id': e.key, 'quantity': e.value},
                  ]),
            child: const Text('กันสินค้าและคำนวณส่วนต่าง'),
          ),
        ],
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const InfoNote(
            'เลือกได้ทุกสินค้าที่มีบนเชลฟ์ ราคาคิดตามราคาวันนี้ '
            'ถ้าของอยู่ในกล่อง ให้ย้ายมาเชลฟ์ก่อน',
          ),
          for (final e in chosen.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Panel(
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            products[e.key] == null
                                ? e.key
                                : skuLabel(products[e.key]!),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          if (products[e.key] != null)
                            Text(
                              'ชิ้นละ ${baht(products[e.key]!['price'] as int)} · บนเชลฟ์เลือกได้ ${free(products[e.key]!)} ชิ้น',
                              style: const TextStyle(
                                color: muted,
                                fontSize: 15,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    StepperControl(
                      key: Key('goods-${e.key}'),
                      value: e.value,
                      min: 0,
                      max: products[e.key] == null
                          ? e.value
                          : free(products[e.key]!),
                      onChanged: (v) => setState(() {
                        if (v == 0) {
                          chosen.remove(e.key);
                        } else {
                          chosen[e.key] = v;
                        }
                      }),
                    ),
                  ],
                ),
              ),
            ),
          OutlinedButton.icon(
            key: const Key('goods-add'),
            onPressed: add,
            icon: const Icon(Icons.add),
            label: Text(
              chosen.isEmpty ? 'เลือกสินค้า' : 'เพิ่มสินค้าอีกรายการ',
            ),
          ),
        ],
      ),
    );
  }
}
