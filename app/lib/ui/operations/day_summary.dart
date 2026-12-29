// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   สิ่งที่หน้าลิ้นชักแสดงของหนึ่งวัน: รายการเงิน ของออกเทียบกับบิล ของเข้า และยอดสรุป
// │ ■ ใครใช้
// │   เป็นชิ้นส่วนของหน้าลิ้นชัก (drawer.dart) ไม่ได้เปิดเป็นหน้าเอง
// └────────────────────────────────────────────────────────────

// What the drawer page shows for one day: its entries, goods out against the bills, goods in, and the sums.
part of '../operations.dart';

// ▸ ━━ ส่วน: รายการเงินเข้าออกของวัน ━━
// ▸ _EntryList เป็น StatelessWidget: แสดงรายการเงินเข้า–ออกจากข้อมูลที่รับมา ไม่มีค่าของตัวเอง
/// What put cash into the drawer or took it out, oldest first: who, when,
/// why and how much. Money in is green with a plus, money out red with a
/// minus; a count of the float is neither.
class _EntryList extends StatelessWidget {
  const _EntryList({
    required this.entries,
    this.salesBills = 0,
    this.sales = 0,
    this.onReverse,
  });
  // ▸ entries = รายการเงินเข้า–ออกของวัน เรียงจากเก่าไปใหม่
  final List<Json> entries;

  // ▸ onReverse = ฟังก์ชันยกเลิกรายการที่บันทึกผิด (null = ไม่ให้ยกเลิก)
  /// Cancels a wrong money-in or money-out entry (manager, open day only).
  final void Function(Json entry)? onReverse;

  // ▸ salesBills = จำนวนบิลเงินสดของวัน, sales = ยอดขายเงินสดรวม (แสดงเป็นบรรทัดเดียว)
  /// Cash bills of the day as one line; they are listed under "บิลขาย".
  final int salesBills, sales;
  // ▸ _label = คำแปลของชนิดรายการเงิน
  static const _label = {
    'cash_opening': 'นับเงินต้น',
    'cash_in': 'เงินเข้า',
    'cash_out': 'เงินออก',
    'refund': 'คืนเงินลูกค้า',
    'settlement': 'จ่ายคืนผู้จัดการ',
    'received': 'รับเงินก่อนออกบิล',
  };
  // ▸ สร้างหนึ่งแถวของรายการเงิน
  Widget _row(String title, String sub, String value, Color color) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (sub.isNotEmpty)
                Text(sub, style: const TextStyle(fontSize: 15, color: muted)),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontFeatures: AppLayout.numbers,
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    ),
  );

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    String time(Object? at) {
      final d = bangkok('$at');
      return '${two(d.hour)}:${two(d.minute)}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (entries.isEmpty && sales == 0 && salesBills == 0)
          const Text('ยังไม่มีรายการ', style: TextStyle(color: muted)),
        if (sales != 0 || salesBills != 0)
          _row(
            'ขายเงินสด $salesBills บิล',
            'ดูแต่ละบิลได้ที่ “บิลขาย”',
            '+${baht(sales)}',
            green,
          ),
        for (final e in entries) ...[
          _row(
            dotted([_label[e['kind']] ?? e['kind'], e['note']]),
            dotted([
              time(e['at']),
              e['actor'],
              e['reference'],
              if (e['reversed'] == true) 'ยกเลิกแล้ว',
            ]),
            e['kind'] == 'cash_opening'
                ? baht(e['amount'] as int)
                : '${(e['amount'] as int) < 0 ? '−' : '+'}${baht((e['amount'] as int).abs())}',
            e['kind'] == 'cash_opening'
                ? ink
                : (e['amount'] as int) < 0
                ? brand
                : green,
          ),
          // Only a plain money-in or money-out entry that still stands: one
          // that belongs to a document is cancelled with that document.
          if (onReverse != null &&
              (e['kind'] == 'cash_in' || e['kind'] == 'cash_out') &&
              e['id'] != null &&
              e['reversed'] != true &&
              e['reverses'] == null &&
              '${e['reference'] ?? ''}'.isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: Key('reverse-${e['id']}'),
                onPressed: () => onReverse!(e),
                child: const Text('ยกเลิกรายการนี้'),
              ),
            ),
        ],
      ],
    );
  }
}

// ▸ ━━ ส่วน: ของออก (เทียบกับบิล) ━━
// ▸ _StockOut เป็น StatelessWidget: แสดงของที่ออกจากสต็อกเทียบกับบิล
/// Money in against goods out for the day's bills: how many pieces each bill
/// line says were sold, how many the stock ledger says left that place, and
/// what is left there now. The two are written together, so they agree; a
/// difference is shown in red and needs looking into.
class _StockOut extends StatelessWidget {
  const _StockOut({required this.out});
  // ▸ out = ข้อมูลของที่ออกจากสต็อก (rows, ok, bills, deducted, amount, returned)
  final Json out;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final rows = (out['rows'] as List).cast<Map>();
    final ok = out['ok'] == true;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                ok ? Icons.verified_outlined : Icons.error_outline,
                color: ok ? green : brand,
                size: 24,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rows.isEmpty
                      ? 'วันนี้ยังไม่มีของออก'
                      : ok
                      ? 'ของออกตรงกับบิลทุกรายการ'
                      : 'ของออกไม่ตรงกับบิล ต้องตรวจสอบ',
                  key: const Key('stock-out-state'),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: ok ? green : brand,
                  ),
                ),
              ),
            ],
          ),
          if (rows.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'ขาย ${out['bills']} บิล · ของออก ${out['deducted']} ชิ้น · เงินเข้า ${baht(out['amount'] as int)}'
              '${(out['returned'] as int) > 0 ? '\nรับคืนจากบิลที่ยกเลิก ${out['returned']} ชิ้น' : ''}',
              style: const TextStyle(fontSize: 16, color: muted),
            ),
            const Divider(height: 20),
          ],
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          productLabel(r),
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'ออกจาก${place('${r['location']}')} ${r['deducted']} ชิ้น'
                          '${r['left'] == null ? '' : ' · เหลือ ${r['left']} ชิ้น'}',
                          style: const TextStyle(fontSize: 15, color: muted),
                        ),
                        if (r['billed'] != r['deducted'])
                          Text(
                            'ในบิลขาย ${r['billed']} ชิ้น แต่ตัดสต็อก ${r['deducted']} ชิ้น',
                            style: const TextStyle(
                              fontSize: 15,
                              color: brand,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    baht(r['amount'] as int),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ▸ ━━ ส่วน: ของเข้า ━━
// ▸ _StockIn เป็น StatelessWidget: แสดงใบรับสินค้าของวัน
/// The day's goods receipts: from whom, what each brought in and what it
/// cost. Paying the supplier is recorded apart, so nothing here is money out.
class _StockIn extends StatelessWidget {
  const _StockIn({required this.goods, this.onCancel});
  // ▸ goods = ข้อมูลใบรับสินค้าของวัน
  final Json goods;

  /// Cancels a receipt entered by mistake (manager, open day only).
  final void Function(Map receipt)? onCancel;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final rows = (goods['rows'] as List).cast<Map>();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            rows.isEmpty
                ? 'วันนี้ยังไม่มีของเข้า'
                : 'รับเข้า ${goods['receipts']} ใบ · ${goods['pieces']} ชิ้น · ราคาซื้อรวม ${baht((goods['cost'] ?? 0) as int)}',
            key: const Key('stock-in-state'),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          for (final r in rows) ...[
            const Divider(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dotted([
                          r['number'],
                          r['supplier'],
                          if ('${r['supplier_invoice_no'] ?? ''}'.isNotEmpty)
                            'บิล ${r['supplier_invoice_no']}',
                          if (r['cancelled'] == true) 'ยกเลิกแล้ว',
                        ]),
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: r['cancelled'] == true ? muted : ink,
                        ),
                      ),
                      for (final i in (r['items'] as List? ?? const []))
                        Text(
                          '${productLabel(i as Map)} · เข้า${place('${i['location']}')} ${i['quantity']} ชิ้น',
                          style: const TextStyle(fontSize: 15, color: muted),
                        ),
                      Text(
                        '${dateLabel('${r['at']}')} · ${r['actor']}',
                        style: const TextStyle(fontSize: 15, color: muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  baht((r['total_cost'] ?? 0) as int),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: r['cancelled'] == true ? muted : ink,
                  ),
                ),
              ],
            ),
            if (onCancel != null && r['cancelled'] != true)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: Key('cancel-receipt-${r['number']}'),
                  onPressed: () => onCancel!(r),
                  child: const Text('ยกเลิกใบรับนี้'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// ▸ ━━ ส่วน: ยอดสรุปของวัน ━━
// ▸ _DaySummary เป็น StatelessWidget: รวมทุกส่วนของสรุปวัน ค่าที่เปลี่ยนได้ (วันที่เลือก การโหลดใหม่) อยู่ที่หน้าเงินลิ้นชัก
class _DaySummary extends StatelessWidget {
  const _DaySummary({
    required this.summary,
    required this.onCount,
    required this.onConfirm,
    this.buttons,
    this.onOpening,
    this.onReverse,
    this.onCancelReceipt,
  });
  // ▸ summary = สรุปของวันทั้งก้อนจากเซิร์ฟเวอร์
  final Json summary;

  // ▸ onCount = ฟังก์ชันนับเงินของรอบนี้
  /// Counting this round, once the system has closed it.
  final VoidCallback onCount;

  // ▸ onConfirm = ฟังก์ชันยืนยันยอดของผู้จัดการ
  /// The manager's confirmation of the count shown.
  final void Function(Json round) onConfirm;
  final void Function(Json entry)? onReverse;
  final void Function(Map receipt)? onCancelReceipt;

  // ▸ buttons = ปุ่มเงินออก/เติมเงิน (มีเฉพาะหน้าของวันนี้)
  /// Money in / money out, on today's page only.
  final Widget? buttons;

  // ▸ onOpening = ฟังก์ชันนับเงินต้นครั้งแรก (มีเฉพาะวันนี้)
  /// Counting the float, on today's page only.
  final VoidCallback? onOpening;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final items = (summary['items'] as List).cast<Json>();
    final closes = (summary['closes'] as List).cast<Json>();
    final entries = ((summary['entries'] as List?) ?? const []).cast<Json>();
    final cash = drawerCash(summary);
    final source = '${cash['start_source']}';
    final changed = summary['changed_since_close'] == true;
    final round = Map<String, dynamic>.from(summary['round'] as Map);
    int sum(String category, [String? method]) => items
        .where(
          (i) =>
              i['category'] == category &&
              (method == null || i['method'] == method),
        )
        .fold(0, (a, i) => a + (i['amount'] as int));
    Widget row(
      String label,
      String value, {
      bool bold = false,
      String? note,
      Color? color,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: bold ? 18 : 17,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
                if (note != null)
                  Text(
                    note,
                    style: const TextStyle(fontSize: 15, color: muted),
                  ),
              ],
            ),
          ),
          Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontFeatures: AppLayout.numbers,
              fontSize: bold ? 20 : 18,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
    final net = cash['net'] as int;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // First day with the system: count the drawer once.
        if (source == 'none' && onOpening != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Panel(
              color: warningTint,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'เริ่มใช้ครั้งแรก',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'นับเงินสดในลิ้นชักแล้วกรอกยอดเริ่มต้นครั้งเดียว วันถัดไประบบยกยอดให้เอง',
                    style: TextStyle(fontSize: 16),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('set-opening'),
                    onPressed: onOpening,
                    child: const Text('ใส่เงินต้น'),
                  ),
                ],
              ),
            ),
          ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'เงินสดที่ควรมีในลิ้นชัก',
                style: TextStyle(color: muted, fontSize: 16),
              ),
              Text(
                signedBaht(summary['expected_cash']),
                key: const Key('expected-cash'),
                style: const TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                ),
              ),
              const Divider(height: 24),
              row(
                'เงินต้น',
                baht(cash['start'] as int),
                note: source == 'counted'
                    ? 'นับไว้วันนี้'
                    : source == 'carried'
                    ? 'ยกมาจากวันที่ ${thaiDay('${cash['start_from']}')}'
                    : 'ยังไม่ได้ใส่',
              ),
              row(
                'รับเงินสดจากการขาย',
                '+${baht((cash['sales_received'] ?? cash['sales']) as int)}',
                note: '${cash['sales_bills']} บิล',
                color: green,
              ),
              row(
                'ทอนเงินลูกค้า',
                '−${baht((cash['sales_change'] ?? 0) as int)}',
                color: brand,
              ),
              row(
                'เงินเข้าอื่น',
                '+${baht(cash['other_in'] as int)}',
                color: green,
              ),
              row('เงินออก', '−${baht(cash['out'] as int)}', color: brand),
              const Divider(height: 20),
              row(
                'รวมเงินเข้า–ออกวันนี้',
                '${net < 0 ? '−' : '+'}${baht(net.abs())}',
                bold: true,
                color: net < 0 ? brand : green,
              ),
              // Shown apart: these entries made the records match the cash.
              if (((cash['adjust_in'] ?? 0) as int) > 0 ||
                  ((cash['adjust_out'] ?? 0) as int) > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'ในนี้มีการปรับยอดให้ตรงเงินจริง ${dotted([if ((cash['adjust_in'] as int) > 0) 'เข้า ${baht(cash['adjust_in'] as int)}', if ((cash['adjust_out'] as int) > 0) 'ออก ${baht(cash['adjust_out'] as int)}'], ' · ')}',
                    key: const Key('adjust-note'),
                    style: const TextStyle(color: amber, fontSize: 15),
                  ),
                ),
              if (buttons != null) ...[const SizedBox(height: 12), buttons!],
            ],
          ),
        ),
        Panel(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const Key('cash-entry-details'),
              tilePadding: EdgeInsets.zero,
              title: const Text(
                'รายการเงินเข้า–ออก',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'แตะดูรายละเอียดรายการ',
                style: TextStyle(fontSize: 15, color: muted),
              ),
              children: [
                _EntryList(
                  entries: entries,
                  salesBills: cash['sales_bills'] as int,
                  sales: cash['sales'] as int,
                  onReverse: onReverse,
                ),
              ],
            ),
          ),
        ),
        const SectionLabel('ยอดขาย'),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row('เงินสด', baht(sum('sales', 'เงินสด'))),
              row(
                'พร้อมเพย์',
                baht(sum('sales', 'พร้อมเพย์')),
                note: 'เข้าบัญชีร้าน ไม่อยู่ในลิ้นชัก',
              ),
              const Divider(height: 20),
              row('รวม', baht(summary['net_sales']), bold: true),
              Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                // ▸ ExpansionTile = หัวข้อที่กดแล้วกางเนื้อหาออก ใช้ซ่อนรายละเอียด "ทุกหมวด" ที่ไม่ได้ดูบ่อย
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text(
                    'ดูทุกหมวด',
                    style: TextStyle(fontSize: 16, color: brand),
                  ),
                  children: [
                    for (final i in items)
                      row(
                        '${categoryLabel[i['category']] ?? i['category']}${i['method'] == '-' ? '' : ' · ${i['method']}'} (${i['count']})',
                        signedBaht(i['amount'] as int),
                      ),
                    if (items.isEmpty)
                      const Text(
                        'ยังไม่มีรายการ',
                        style: TextStyle(color: muted),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (summary['stock_out'] is Map) ...[
          const SectionLabel('ของที่ออกจากสต็อก'),
          _StockOut(
            out: Map<String, dynamic>.from(summary['stock_out'] as Map),
          ),
        ],
        if (summary['stock_in'] is Map) ...[
          const SectionLabel('ของที่เข้าสต็อก'),
          _StockIn(
            goods: Map<String, dynamic>.from(summary['stock_in'] as Map),
            onCancel: onCancelReceipt,
          ),
        ],
        if (summary['exchanges'] is Map &&
            ((summary['exchanges'] as Map)['count'] as int) > 0) ...[
          const SectionLabel('การเปลี่ยนสินค้า'),
          Panel(
            key: const Key('day-exchanges'),
            // ▸ Builder ใช้เพื่อประกาศตัวแปรท้องถิ่นกลางรายการ widget ก่อนสร้างเนื้อหา
            child: Builder(
              builder: (_) {
                final x = summary['exchanges'] as Map;
                final byManager = x['refunded_by_manager'] as int;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _weekLine('เปลี่ยนสินค้าเสร็จ', '${x['count']} รายการ'),
                    _weekLine(
                      'ลูกค้าจ่ายส่วนต่าง เงินสด',
                      baht(x['received_cash'] as int),
                    ),
                    _weekLine(
                      'ลูกค้าจ่ายส่วนต่าง QR',
                      baht(x['received_qr'] as int),
                    ),
                    _weekLine('ร้านคืนส่วนต่าง', baht(x['refunded'] as int)),
                    if (byManager > 0)
                      _weekLine('ในนั้นผู้จัดการจ่ายแทน', baht(byManager)),
                    const Text(
                      'เงินส่วนนี้รวมอยู่ในรายการเงินเข้า–ออกด้านบนแล้ว',
                      style: TextStyle(color: muted, fontSize: 15),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
        const SectionLabel('ปิดรอบ'),
        // The round: still open (the system closes it at 17:00), closed and
        // not counted, counted and waiting for the manager, or confirmed.
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            switch ('${round['status']}') {
              'OPEN' => 'รอบนี้ยังเปิดอยู่ ระบบปิดรอบเองเวลา 17:00 น.',
              'AUTO_CLOSED' => 'ระบบปิดรอบแล้วเมื่อ 17:00 น. ยังไม่ได้นับเงิน',
              'COUNTED' =>
                'นับแล้ว เงินสด ${signedBaht(round['counted_cash'] as int)} · รอผู้จัดการยืนยัน',
              _ =>
                'ยืนยันแล้ว เงินสด ${signedBaht(round['counted_cash'] as int)} โดย ${round['confirmed_by']}',
            },
            key: const Key('close-state'),
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: round['status'] == 'CONFIRMED' ? green : amber,
            ),
          ),
        ),
        if (changed)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: InfoNote(
              'มีรายการของรอบนี้เปลี่ยนหลังการนับครั้งล่าสุด (เช่น ยกเลิกบิล) ยอดด้านบนคือยอดล่าสุด',
              key: Key('changed-since'),
            ),
          ),
        if (round['status'] == 'AUTO_CLOSED')
          FilledButton(
            key: const Key('close-day'),
            onPressed: onCount,
            child: const Text('นับเงินรอบนี้'),
          )
        else if (round['status'] == 'COUNTED') ...[
          FilledButton(
            key: const Key('confirm-day'),
            onPressed: () => onConfirm(round),
            child: const Text('ยืนยันยอด'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('close-day'),
            onPressed: onCount,
            child: const Text('นับใหม่'),
          ),
        ],
        for (final c in closes)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              'นับครั้งที่ ${c['revision']} · เงินสด ${signedBaht(c['counted_cash'] as int)}',
            ),
            subtitle: Text(
              '${(c['difference'] as int) == 0 ? 'ตรงกับบันทึก' : 'ควรมี ${signedBaht(c['expected_cash'] as int)} · ${cashDifference(c['difference'] as int)}'}\n'
              'นับเมื่อ ${dateLabel(c['created_at'])} · ${c['actor']}${(c['note'] as String).isEmpty ? '' : ' · ${c['note']}'}'
              '${c['confirmed_at'] == null ? '' : '\nยืนยันเมื่อ ${dateLabel(c['confirmed_at'])} · ${c['confirmed_by']}'}',
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}
