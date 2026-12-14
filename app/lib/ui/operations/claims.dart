// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   เคลมผู้ขาย: ส่งของในใบรับหนึ่งใบคืนผู้ขาย และบันทึกสิ่งที่ผู้ขายให้กลับมาจนครบ
// │ ■ ใครใช้
// │   ทุกคนขอเคลมได้ | อนุมัติและบันทึกผล: ผู้จัดการ
// │ ■ ขั้นตอนหลัก
// │   ขอเคลม (เลือกผู้ขาย → ใบรับ → จำนวน) → ผู้จัดการอนุมัติ → ส่งของ (ตัดสต็อกตอนนี้) → บันทึกผล
// └────────────────────────────────────────────────────────────

// Claims sent to a supplier: goods of one receipt go back, the manager
// approves, the stock is cut when they are really sent, and what the supplier
// gives back is recorded until nothing is left.
part of '../operations.dart';

// ▸ แปลงสถานะของเคลมเป็นคำของร้าน
/// Where a claim stands, in the shop's words.
String claimStatusLabel(Object? status) => switch ('$status') {
  'REQUESTED' => 'รอผู้จัดการอนุมัติ',
  'APPROVED' => 'อนุมัติแล้ว รอส่งของคืน',
  'REJECTED' => 'ไม่อนุมัติ',
  'SHIPPED' => 'ส่งคืนแล้ว รอผลเคลม',
  _ => 'ปิดเคลมแล้ว',
};

// ▸ แปลงชนิดผลเคลมเป็นคำของร้าน
/// What the supplier gave back, in the shop's words.
String claimResultLabel(Object? type) =>
    '$type' == 'DEDUCT_BILL' ? 'หักจากบิลค่าสินค้า' : 'ได้เงินคืน';

// ▸ แปลงช่องทางรับเงินคืนเป็นคำของร้าน
/// How money from a supplier came back, in the shop's words.
String claimChannelLabel(Object? channel) => switch ('$channel') {
  'drawer' => 'เงินสดเข้าลิ้นชัก',
  'transfer' => 'โอนเข้าบัญชีร้าน',
  _ => 'ช่องทางอื่น',
};

// ▸ สร้างบรรทัด ป้าย–ค่า
Widget _claimLine(
  String label,
  String value, {
  bool bold = false,
  Color? color,
  Key? key,
}) => Padding(
  key: key,
  padding: const EdgeInsets.symmetric(vertical: 3),
  child: Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: TextStyle(
            fontSize: 16,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
            color: color,
          ),
        ),
      ),
      Text(
        value,
        style: TextStyle(
          fontSize: bold ? 18 : 16,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          color: color,
        ),
      ),
    ],
  ),
);

// ▸ ━━ ส่วน: หน้ารายการเคลม ━━
// ▸ หน้ารายการเคลมผู้ขาย เป็น StatefulWidget เพราะเก็บตัวกรองและเลขรุ่นสำหรับโหลดใหม่
/// Every claim, newest first; by default only those not finished yet.
class ClaimsPage extends StatefulWidget {
  const ClaimsPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ClaimsPage> createState() => _ClaimsPageState();
}

// ▸ State ของหน้ารายการเคลม
class _ClaimsPageState extends State<ClaimsPage> {
  // ▸ openOnly = แสดงเฉพาะเคลมที่ยังไม่จบ
  bool openOnly = true;
  // ▸ version = เลขรุ่น เพิ่มเพื่อสั่งให้โหลดใหม่
  int version = 0;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ โหลดรายการเคลมใหม่
  void reload() => setState(() => version++);

  // ▸ เริ่มขอเคลม: เปิดหน้าขอเคลม ซึ่งเริ่มจากสแกนหรือค้นหาของที่เสีย
  /// A new claim starts from the damaged goods, not from a receipt.
  Future<void> start() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ClaimRequestPage(store: s)),
    );
    if (mounted) reload();
  }

  // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'เคลมผู้ขาย',
    help: 'เคลมผู้ขาย',
    store: s,
    bottom: FilledButton.icon(
      key: const Key('new-claim'),
      onPressed: start,
      icon: const Icon(Icons.assignment_return_outlined),
      label: const Text('ขอเคลมสินค้า'),
    ),
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: SegmentedButton<bool>(
            key: const Key('claims-filter'),
            segments: const [
              ButtonSegment(value: true, label: Text('ยังไม่เสร็จ')),
              ButtonSegment(value: false, label: Text('ทั้งหมด')),
            ],
            selected: {openOnly},
            onSelectionChanged: (v) => setState(() {
              openOnly = v.first;
              version++;
            }),
          ),
        ),
        Expanded(
          child: Loader<List<Json>>(
            key: ValueKey(version),
            watch: s,
            load: () => s.claims(open: openOnly),
            builder: (context, list, _) => ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (list.isEmpty)
                  EmptyState(
                    openOnly ? 'ไม่มีเคลมที่ค้างอยู่' : 'ยังไม่มีรายการเคลม',
                    'กด “ขอเคลมสินค้า” ด้านล่าง เมื่อมีของต้องส่งคืนผู้ขาย',
                    icon: Icons.assignment_return_outlined,
                  ),
                for (final k in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: ClaimTile(
                      k,
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                ClaimPage(store: s, id: '${k['id']}'),
                          ),
                        );
                        if (mounted) reload();
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

// ▸ การ์ดของหนึ่งเคลมในรายการ เป็น StatelessWidget เพราะแสดงจากข้อมูลที่รับมา
/// One claim in a list: its number, the supplier, what it is worth and where
/// it stands.
class ClaimTile extends StatelessWidget {
  const ClaimTile(this.claim, {super.key, this.onTap});
  // ▸ claim = ข้อมูลเคลม
  final Json claim;
  // ▸ onTap = ฟังก์ชันเมื่อแตะการ์ด
  final VoidCallback? onTap;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final k = claim;
    final waiting = k['status'] != 'CLOSED';
    return Panel(
      padding: EdgeInsets.zero,
      child: InkWell(
        key: Key('claim-${k['number']}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${k['number']} · ${k['supplier_name']}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: StatusTag(
                  claimStatusLabel(k['status']),
                  warning: waiting,
                ),
              ),
              const SizedBox(height: 4),
              Pieces([
                '${k['pieces']} ชิ้น',
                'มูลค่า ${baht(k['total_cost'] as int)}',
                if (k['status'] == 'SHIPPED')
                  'เหลือ ${baht(k['remaining'] as int)}',
              ]),
              Text(
                '${k['reason']}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted, fontSize: 15),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ▸ ━━ ส่วน: หน้าขอเคลม ━━
// ▸ หน้าขอเคลม เริ่มจากของที่เสีย: สแกนหรือค้นหา ระบบหาบริษัทและบิลซื้อเดิมให้เอง
/// Asking for a claim, starting from the damaged goods: each piece is scanned
/// or searched, and the app finds its company and the receipt it came in on
/// (the original purchase bill). Goods with no receipt in the system cannot be
/// claimed (owner, 2026-10-23). One claim is for one company.
class ClaimRequestPage extends StatefulWidget {
  const ClaimRequestPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ClaimRequestPage> createState() => _ClaimRequestPageState();
}

/// Reasons the shop gives most often, one tap each.
const claimReasons = ['ตะเข็บหลุด', 'สีตก', 'ไซซ์ไม่ตรงป้าย', 'ของชำรุด'];

// ▸ State ของหน้าขอเคลม
class _ClaimRequestPageState extends State<ClaimRequestPage> {
  // ▸ lines = ของที่จะเคลม: สินค้า บริษัท บิลซื้อเดิมที่เลือก บิลที่เลือกได้ ที่หยิบ และจำนวน
  final lines = <Json>[];
  // ▸ reason = ตัวควบคุมช่องเหตุผล
  final reason = TextEditingController();
  // ▸ photo = รูปของที่เสียที่แนบ (ถ้ามี)
  String? photo;
  // ▸ looking = กำลังหาข้อมูลของสินค้าที่สแกน
  bool looking = false;
  // ▸ saving = กำลังบันทึก
  bool saving = false;
  // ▸ error = ข้อความผิดพลาด
  String? error;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  // ▸ จำนวนชิ้นที่เคลมรวม
  int get pieces => lines.fold(0, (a, l) => a + (l['quantity'] as int));
  // ▸ บริษัทของคำขอนี้ (จากรายการแรก)
  String? get company => lines.isEmpty ? null : '${lines.first['supplier_id']}';

  // ▸ บิลซื้อเดิมของรายการ
  Json? receiptOf(Json l) => (l['receipts'] as List)
      .cast<Json>()
      .where((r) => r['id'] == l['receipt_id'])
      .firstOrNull;

  // ▸ จำนวนสูงสุดที่เคลมได้: ของที่มีในที่หยิบ และไม่เกินที่บิลนั้นยังเคลมได้
  int maxOf(Json l) {
    final p = l['product'] as Json;
    final have = (p['${l['location']}'] as int?) ?? 0;
    final r = receiptOf(l);
    final left = r == null ? have : (r['claimable'] as int);
    return have < left ? have : left;
  }

  // ▸ สแกนป้ายของที่เสีย
  Future<void> scan() async {
    final scanned = await scanBarcode(
      context,
      hint: 'สแกนป้ายของร้านที่ของที่เสีย',
    );
    if (scanned == null || !mounted) return;
    // Not one of the shop's labels: said as it is, not as a wrong entry.
    final p = s.scannedProduct(scanned);
    if (p == null) {
      return toast(context, 'ไม่พบสินค้าของป้ายนี้ สแกนป้ายของร้าน');
    }
    await addProduct('${p['id']}');
  }

  // ▸ ค้นหาของที่เสียจากชื่อ
  Future<void> search() async {
    final p = await pickSku(
      context,
      s,
      title: 'เลือกของที่เสีย',
      where: (p) => (p['shelf'] as int) > 0 || (p['box'] as int) > 0,
    );
    if (p == null || !mounted) return;
    await addProduct('${p['id']}');
  }

  // ▸ เพิ่มของที่เสีย: ถามระบบว่าเป็นของบริษัทไหน มากับบิลใด แล้วเลือกบิลล่าสุดที่ยังเคลมได้ให้
  Future<void> addProduct(String id) async {
    setState(() => looking = true);
    final Json found;
    try {
      found = await s.claimSource(id);
    } catch (e) {
      if (mounted) toast(context, e);
      return;
    } finally {
      if (mounted) setState(() => looking = false);
    }
    if (!mounted) return;
    final p = found['product'] as Json;
    final receipts = (found['receipts'] as List).cast<Json>();
    final open = receipts.where((r) => (r['claimable'] as int) > 0).toList();
    // SRS T02: one claim names one purchase bill. After the first item, only
    // the bill of the first item is taken.
    final bill = lines.isEmpty ? null : lines.first['receipt_id'];
    final receipt = bill == null
        ? open.firstOrNull
        : open.where((r) => r['id'] == bill).firstOrNull;
    final supplier = (receipt ?? open.firstOrNull)?['supplier_id'];
    final supplierName = (receipt ?? open.firstOrNull)?['supplier_name'];
    String? problem;
    if ((p['shelf'] as int) <= 0 && (p['box'] as int) <= 0) {
      problem = '${skuLabel(p)} ไม่มีของในร้านแล้ว เคลมไม่ได้';
    } else if (receipts.isEmpty) {
      // A claim needs the purchase receipt of the goods (owner, 2026-10-23).
      problem =
          '${skuLabel(p)} ยังไม่มีบิลซื้อ (ใบรับสินค้า) ในระบบ เคลมได้เฉพาะของที่มีบิลซื้อ';
    } else if (open.isEmpty) {
      problem = '${skuLabel(p)} ส่งเคลมครบตามจำนวนในบิลซื้อแล้ว';
    } else if (company != null && company != '$supplier') {
      problem =
          '${skuLabel(p)} เป็นของ $supplierName ส่วนคำขอนี้เป็นของ ${lines.first['supplier_name']} ส่งเคลมแยกตามบริษัท';
    } else if (receipt == null) {
      problem =
          '${skuLabel(p)} ไม่ได้มากับบิลซื้อ ${receiptOf(lines.first)?['number'] ?? ''} ของคำขอนี้ '
          'หนึ่งคำขอเคลมอ้างบิลซื้อได้บิลเดียว ส่งเคลมแยก';
    } else if (lines.any((l) => l['id'] == id)) {
      problem = '${skuLabel(p)} อยู่ในรายการแล้ว เพิ่มจำนวนที่รายการเดิม';
    }
    if (problem != null) return toast(context, problem);
    setState(() {
      error = null;
      lines.add({
        'id': id,
        'product': p,
        'supplier_id': '$supplier',
        'supplier_name': supplierName,
        'receipts': open,
        'receipt_id': receipt!['id'],
        // The piece is taken from where the goods are.
        'location': (p['shelf'] as int) > 0 ? 'shelf' : 'box',
        'quantity': 1,
      });
    });
  }

  // ▸ เปลี่ยนบิลซื้อเดิมของรายการ (เมื่อของมาหลายบิล)
  Future<void> chooseReceipt(Json l) async {
    final picked = await showDialog<Json>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('บิลซื้อเดิมของ ${skuLabel(l['product'] as Json)}'),
        children: [
          for (final r in (l['receipts'] as List).cast<Json>())
            SimpleDialogOption(
              key: Key('claim-receipt-${r['number']}'),
              onPressed: () => Navigator.pop(c, r),
              child: Text(
                '${r['number']} · ${dateLabel('${r['received_at']}')} · เคลมได้อีก ${r['claimable']} ชิ้น',
                style: const TextStyle(fontSize: 17),
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      l['receipt_id'] = picked['id'];
      final most = maxOf(l);
      if ((l['quantity'] as int) > most) l['quantity'] = most < 1 ? 1 : most;
    });
  }

  // ▸ ตรวจข้อมูลแล้วส่งคำขอเคลม
  Future<void> save() async {
    final why = reason.text.trim();
    String? problem;
    if (lines.isEmpty) {
      problem = 'สแกนหรือค้นหาของที่เสียอย่างน้อย 1 ชิ้น';
    } else if (why.isEmpty) {
      problem = 'บอกเหตุผลที่เคลม แตะเหตุผลด้านบน หรือพิมพ์เอง';
    } else {
      for (final l in lines) {
        if ((l['quantity'] as int) > maxOf(l)) {
          final p = l['product'] as Json;
          problem =
              '${skuLabel(p)} ที่${place('${l['location']}')}เคลมได้ไม่เกิน ${maxOf(l)} ชิ้น';
          break;
        }
      }
    }
    if (problem != null) return setState(() => error = problem);
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final made = await s.requestClaim({
        'reason': why,
        'evidence_id': ?photo,
        'items': [
          for (final l in lines)
            {
              'id': l['id'],
              'location': l['location'],
              'quantity': l['quantity'],
              'receipt_id': l['receipt_id'],
            },
        ],
      });
      if (!mounted) return;
      toast(context, 'ส่งคำขอเคลม ${made['number']} แล้ว รอผู้จัดการอนุมัติ');
      Navigator.pop(context, made);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '$e';
        });
      }
    }
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'ขอเคลมสินค้า',
    help: 'เคลมผู้ขาย',
    store: s,
    busy: saving,
    unsavedNow: () => lines.isNotEmpty || reason.text.trim().isNotEmpty,
    saves: const ['/api/claims'],
    onPendingSaved: (r) => Navigator.pop(context, r),
    bottom: FilledButton(
      key: const Key('claim-send'),
      onPressed: saving || looking || s.pending != null ? null : save,
      child: Text(pieces > 0 ? 'ส่งคำขอเคลม $pieces ชิ้น' : 'ส่งคำขอเคลม'),
    ),
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (lines.isEmpty)
          const InfoNote(
            'สแกนป้ายของร้านที่ของที่เสีย หรือค้นหาจากชื่อ ระบบจะหาบริษัทและบิลซื้อเดิมให้ '
            'สต็อกจะถูกตัดเมื่อยืนยันว่าส่งของคืนผู้ขายแล้ว',
          )
        else
          Text(
            '${lines.first['supplier_name']}',
            key: const Key('claim-company'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
        const SizedBox(height: 12),
        for (final (n, l) in lines.indexed) _line(n, l),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                key: const Key('claim-scan'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                ),
                onPressed: saving || looking ? null : scan,
                icon: const Icon(Icons.qr_code_scanner),
                label: Text(lines.isEmpty ? 'สแกนของที่เสีย' : 'สแกนชิ้นต่อไป'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('claim-search'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                ),
                onPressed: saving || looking ? null : search,
                icon: const Icon(Icons.search),
                label: const Text('ค้นหาจากชื่อ'),
              ),
            ),
          ],
        ),
        if (lines.isNotEmpty) ...[
          const SizedBox(height: 16),
          EvidenceField(
            store: s,
            label: 'ถ่ายรูปจุดที่เสีย (ถ้ามี)',
            onChanged: (id) => photo = id,
          ),
          const SectionLabel('เหตุผลที่เคลม'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in claimReasons)
                ChoiceChip(
                  key: Key('claim-why-$r'),
                  label: Text(r, style: const TextStyle(fontSize: 16)),
                  selected: reason.text.trim() == r,
                  onSelected: saving
                      ? null
                      : (_) => setState(() => reason.text = r),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('claim-reason'),
            controller: reason,
            enabled: !saving,
            maxLength: 300,
            maxLines: 2,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'หรือพิมพ์เหตุผลเอง',
              counterText: '',
            ),
          ),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              error!,
              key: const Key('claim-error'),
              style: const TextStyle(color: Colors.red, fontSize: 16),
            ),
          ),
      ],
    ),
  );

  // ▸ แถวของของที่เสียหนึ่งรายการ: บิลซื้อเดิม จำนวน ที่หยิบ และปุ่มเอาออก
  Widget _line(int n, Json l) {
    final p = l['product'] as Json;
    final id = '${l['id']}';
    final r = receiptOf(l);
    final most = maxOf(l);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        key: Key('claim-line-$id'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              skuLabel(p),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            Text(
              'ตอนนี้มีที่เชลฟ์ ${p['shelf']} ชิ้น · กล่อง ${p['box']} ชิ้น',
              style: const TextStyle(color: muted, fontSize: 15),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'บิลซื้อเดิม ${r?['number']} · ${dateLabel('${r?['received_at']}')}',
                    key: Key('claim-bill-$id'),
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
                // The bill is the claim's own: changed only while it has one item.
                if ((l['receipts'] as List).length > 1 && lines.length == 1)
                  TextButton(
                    key: Key('claim-bill-change-$id'),
                    onPressed: saving ? null : () => chooseReceipt(l),
                    child: const Text('เปลี่ยนบิล'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StepperControl(
                  key: Key('claim-qty-$id'),
                  value: l['quantity'] as int,
                  min: 1,
                  max: most < 1 ? 1 : most,
                  enabled: !saving,
                  onChanged: (v) => setState(() => l['quantity'] = v),
                ),
                LocationToggle(
                  key: Key('claim-from-$id'),
                  value: '${l['location']}',
                  onChanged: saving
                      ? null
                      : (v) => setState(() => l['location'] = v),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: saving
                    ? null
                    : () => setState(() => lines.removeAt(n)),
                icon: const Icon(Icons.close),
                label: const Text('เอาออก'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ▸ ━━ ส่วน: หน้ารายละเอียดเคลม — อนุมัติ ส่งของ บันทึกผล ━━
// ▸ หน้ารายละเอียดเคลม เป็น StatefulWidget เพราะโหลดใหม่หลังอนุมัติ ส่งของ หรือบันทึกผล
/// One claim: what was asked, who decided, when the goods left, and what the
/// supplier has given back.
class ClaimPage extends StatefulWidget {
  const ClaimPage({super.key, required this.store, required this.id});
  final PosStore store;
  // ▸ id = รหัสของเคลม
  final String id;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ClaimPage> createState() => _ClaimPageState();
}

// ▸ State ของหน้ารายละเอียดเคลม
class _ClaimPageState extends State<ClaimPage> {
  // ▸ version = เลขรุ่นสำหรับโหลดใหม่
  int version = 0;
  // ▸ busy = กำลังส่งคำสั่ง
  bool busy = false;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ โหลดข้อมูลเคลมใหม่
  void reload() => setState(() => version++);

  // ▸ ทำงานหนึ่งอย่างกับเคลม แล้วแจ้งผลและโหลดใหม่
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

  // ▸ ไม่อนุมัติเคลม (ถามเหตุผล)
  Future<void> reject(Json k) async {
    final why = await askReason(
      context,
      'ไม่อนุมัติเคลม ${k['number']}',
      action: 'ไม่อนุมัติ',
    );
    if (why == null || !mounted) return;
    await run(
      () => s.claimStep(widget.id, 'reject', {'reason': why}),
      'บันทึกว่าไม่อนุมัติเคลม ${k['number']} แล้ว',
    );
  }

  // ▸ ยืนยันว่าส่งของคืนผู้ขายแล้ว (สต็อกถูกตัดตอนนี้)
  // ▸ ↳ สต็อกถูกตัดในขั้นนี้ (เมื่อส่งของจริง) ไม่ใช่ตอนขอหรือตอนอนุมัติ
  Future<void> ship(Json k) async {
    final items = (k['items'] as List).cast<Json>();
    final ok = await confirmAction(
      context,
      'ส่งของคืนผู้ขายแล้วใช่ไหม',
      'ระบบจะตัดสต็อก ${k['pieces']} ชิ้น ตามนี้\n'
          '${items.map((i) => '• ${skuLabel(i)} จาก${place('${i['location']}')} ${i['quantity']} ชิ้น').join('\n')}',
      action: 'ยืนยันว่าส่งคืนแล้ว',
    );
    if (!ok || !mounted) return;
    await run(
      () => s.claimStep(widget.id, 'ship'),
      'ตัดสต็อกของเคลม ${k['number']} แล้ว',
    );
  }

  // ▸ บันทึกผลเคลม
  // ▸ ↳ รับ: เคลม | โหลดข้อมูลผู้ขาย → เปิดกล่องบันทึกผลเคลม → บันทึก
  Future<void> settle(Json k) async {
    final Json page;
    try {
      page = await s.supplier('${k['supplier_id']}');
    } catch (e) {
      if (mounted) toast(context, e);
      return;
    }
    if (!mounted) return;
    final body = await showDialog<Json>(
      context: context,
      builder: (_) => _ClaimResultDialog(
        claim: k,
        receipts: [
          for (final r in (page['receipts'] as List).cast<Json>())
            if (r['cancelled'] != true && (r['unpaid'] as int) > 0) r,
        ],
        today: s.roundDay ?? bangkokDay(),
        manager: s.manager,
      ),
    );
    if (body == null || !mounted) return;
    setState(() => busy = true);
    try {
      final r = await s.settleClaim(widget.id, body);
      if (!mounted) return;
      toast(
        context,
        r['status'] == 'CLOSED'
            ? 'บันทึกผลเคลมแล้ว · ได้คืนครบ ปิดเคลม ${k['number']}'
            : 'บันทึกผลเคลมแล้ว · เหลือ ${baht(r['remaining'] as int)}',
      );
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

  // ▸ ยกเลิกผลเคลม (ถามเหตุผล)
  Future<void> cancelResult(Json x) async {
    final why = await askReason(
      context,
      'ยกเลิกผลเคลม ${x['number']}',
      action: 'ยกเลิกรายการนี้',
      back: 'ไม่ยกเลิก',
    );
    if (why == null || !mounted) return;
    await run(
      () => s.cancelClaimSettlement('${x['id']}', why),
      'ยกเลิกผลเคลม ${x['number']} แล้ว',
    );
  }

  // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'เคลมผู้ขาย',
    store: s,
    busy: busy,
    saves: const ['/api/claims/'],
    onPendingSaved: (_) => reload(),
    child: Loader<Json>(
      key: ValueKey(version),
      watch: s,
      load: () => s.claim(widget.id),
      builder: (context, k, _) {
        final items = (k['items'] as List).cast<Json>();
        final results = (k['settlements'] as List).cast<Json>();
        final status = '${k['status']}';
        final idle = !busy && s.pending == null;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${k['number']}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: StatusTag(
                      claimStatusLabel(status),
                      key: const Key('claim-status'),
                      warning: status != 'CLOSED',
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${k['supplier_name']}',
                    style: const TextStyle(fontSize: 16),
                  ),
                  Text(
                    'เหตุผล: ${k['reason']}',
                    style: const TextStyle(fontSize: 16),
                  ),
                  if (k['evidence_id'] != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('claim-photo'),
                        onPressed: () =>
                            showEvidence(context, s, '${k['evidence_id']}'),
                        icon: const Icon(Icons.photo_outlined),
                        label: const Text('ดูรูปของที่เสีย'),
                      ),
                    ),
                  const Divider(height: 24),
                  Text(
                    'ขอโดย ${k['requested_by']} · ${dateLabel('${k['requested_at']}')}',
                    style: const TextStyle(color: muted, fontSize: 15),
                  ),
                  if (k['decided_at'] != null)
                    Text(
                      '${status == 'REJECTED' ? 'ไม่อนุมัติ' : 'อนุมัติ'}โดย ${k['decided_by']} · ${dateLabel('${k['decided_at']}')}'
                      '${k['decision_reason'] == null ? '' : '\nเหตุผล: ${k['decision_reason']}'}',
                      style: const TextStyle(color: muted, fontSize: 15),
                    ),
                  if (k['shipped_at'] != null)
                    Text(
                      'ส่งของคืนโดย ${k['shipped_by']} · ${dateLabel('${k['shipped_at']}')}',
                      style: const TextStyle(color: muted, fontSize: 15),
                    ),
                  if (k['closed_at'] != null)
                    Text(
                      'ปิดเคลมเมื่อ ${dateLabel('${k['closed_at']}')}',
                      style: const TextStyle(color: muted, fontSize: 15),
                    ),
                ],
              ),
            ),
            const SectionLabel('สินค้าที่เคลม'),
            for (final i in items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  skuLabel(i),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  'บิลซื้อเดิม ${i['receipt']}'
                  '${'${i['supplier_invoice_no'] ?? ''}'.isEmpty ? '' : ' (บิลผู้ขาย ${i['supplier_invoice_no']})'}'
                  ' · จาก${place('${i['location']}')} · ${i['quantity']} ชิ้น × ${baht(i['unit_cost'] as int)}',
                ),
                trailing: Text(
                  baht(i['amount'] as int),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            const Divider(height: 24),
            _claimLine('มูลค่าที่เคลม', baht(k['total_cost'] as int)),
            if (status == 'SHIPPED' || status == 'CLOSED') ...[
              _claimLine('ได้คืนแล้ว', baht(k['settled'] as int)),
              _claimLine(
                (k['remaining'] as int) > 0 ? 'ยอดคงเหลือ' : 'ได้คืนครบแล้ว',
                (k['remaining'] as int) > 0 ? baht(k['remaining'] as int) : '',
                bold: true,
                color: (k['remaining'] as int) > 0 ? amber : green,
                key: const Key('claim-remaining'),
              ),
            ],
            const SizedBox(height: 12),
            if (status == 'REQUESTED')
              if (s.manager)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('claim-reject'),
                        onPressed: idle ? () => reject(k) : null,
                        child: const Text('ไม่อนุมัติ'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        key: const Key('claim-approve'),
                        onPressed: idle
                            ? () => run(
                                () => s.claimStep(widget.id, 'approve'),
                                'อนุมัติเคลม ${k['number']} แล้ว',
                              )
                            : null,
                        child: const Text('อนุมัติ'),
                      ),
                    ),
                  ],
                )
              else
                const InfoNote('รอผู้จัดการอนุมัติ ยังไม่ต้องส่งของคืน'),
            if (status == 'APPROVED') ...[
              const InfoNote(
                'เมื่อส่งของคืนผู้ขายจริงแล้ว กดปุ่มด้านล่าง ระบบจะตัดสต็อกให้',
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('claim-ship'),
                onPressed: idle ? () => ship(k) : null,
                icon: const Icon(Icons.local_shipping_outlined),
                label: const Text('ยืนยันว่าส่งของคืนผู้ขายแล้ว'),
              ),
              if (s.manager) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  key: const Key('claim-reject'),
                  onPressed: idle ? () => reject(k) : null,
                  child: const Text('เปลี่ยนเป็นไม่อนุมัติ'),
                ),
              ],
            ],
            if (status == 'SHIPPED')
              FilledButton.icon(
                key: const Key('claim-settle'),
                onPressed: idle ? () => settle(k) : null,
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('บันทึกผลเคลม'),
              ),
            if (results.isNotEmpty) const SectionLabel('ผลเคลมที่บันทึกแล้ว'),
            for (final x in results)
              ListTile(
                key: Key('result-${x['number']}'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${x['number']} · ${claimResultLabel(x['type'])} ${baht(x['amount'] as int)}'
                  '${x['cancelled'] == true ? ' · ยกเลิกแล้ว' : ''}',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    decoration: x['cancelled'] == true
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                subtitle: Text(
                  '${x['type'] == 'DEDUCT_BILL' ? 'หักจากใบรับ ${x['deduct_receipt']}' : claimChannelLabel(x['channel'])}'
                  '${'${x['ref_doc_no']}'.isEmpty ? '' : ' · เอกสาร ${x['ref_doc_no']}'}\n'
                  '${thaiDay('${x['settled_on']}')} · ${x['actor']}'
                  '${'${x['note']}'.isEmpty ? '' : ' · ${x['note']}'}'
                  '${x['cancelled'] == true ? '\nเหตุผลที่ยกเลิก: ${x['cancel_reason']}' : ''}',
                ),
                isThreeLine: true,
                trailing: s.manager && x['cancelled'] != true
                    ? TextButton(
                        key: Key('cancel-${x['number']}'),
                        onPressed: idle ? () => cancelResult(x) : null,
                        child: const Text('ยกเลิก'),
                      )
                    : null,
              ),
          ],
        );
      },
    ),
  );
}

// ▸ ━━ ส่วน: กล่องบันทึกผลเคลม ━━
// ▸ กล่องบันทึกผลเคลม เป็น StatefulWidget เพราะมีช่องกรอกและตัวเลือกชนิดผล
/// What the supplier gave back for a claim: an amount taken off a bill the
/// shop still owes, or money returned. Nothing is assumed: the amount starts
/// empty and the kind is chosen.
class _ClaimResultDialog extends StatefulWidget {
  const _ClaimResultDialog({
    required this.claim,
    required this.receipts,
    required this.today,
    this.manager = false,
  });
  // ▸ manager = ผู้จัดการหรือไม่ (เงินเข้าลิ้นชักบันทึกได้เฉพาะผู้จัดการ)
  /// Money into the drawer is the manager's to record.
  final bool manager;
  // ▸ claim = เคลมที่บันทึกผล
  final Json claim;

  // ▸ receipts = ใบรับของผู้ขายรายนี้ที่ร้านยังค้างจ่าย (ใช้เมื่อผลคือหักบิล)
  /// The supplier's receipts that the shop still owes money for.
  final List<Json> receipts;
  // ▸ today = วันนี้ (ค่าเริ่มต้นของวันที่)
  final String today;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<_ClaimResultDialog> createState() => _ClaimResultDialogState();
}

// ▸ State ของกล่องผลเคลม
class _ClaimResultDialogState extends State<_ClaimResultDialog> {
  // ▸ ตัวควบคุมช่องจำนวนเงินและช่องอื่นของกล่อง
  final amount = TextEditingController(),
      document = TextEditingController(),
      note = TextEditingController();
  // ▸ day = วันที่ของผลเคลม
  late String day = widget.today;
  // ▸ type = ชนิดผล, channel = ช่องทางรับเงิน, receipt = ใบรับที่หัก, error = ข้อความผิดพลาด
  String? type, channel, receipt, error;
  // ▸ มูลค่าของเคลมที่ยังไม่ได้ผล
  int get left => widget.claim['remaining'] as int;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    amount.dispose();
    document.dispose();
    note.dispose();
    super.dispose();
  }

  // ▸ ตรวจช่องกรอกแล้วปิดกล่องพร้อมผลเคลม
  void save() {
    final value = parseMoney(amount.text);
    final bill = widget.receipts.where((r) => r['id'] == receipt).firstOrNull;
    final problem = type == null
        ? 'เลือกว่าผู้ขายหักจากบิล หรือคืนเป็นเงิน'
        : value == null || value <= 0
        ? 'ใส่จำนวนเงินที่ได้คืน เช่น 360'
        : value > left
        ? 'เคลมนี้เหลือ ${baht(left)} บันทึกเกินนั้นไม่ได้'
        : type == 'DEDUCT_BILL' && bill == null
        ? 'เลือกใบรับที่ผู้ขายหักยอดให้'
        : type == 'DEDUCT_BILL' && value > (bill!['unpaid'] as int)
        ? 'ใบรับ ${bill['number']} ค้างจ่าย ${baht(bill['unpaid'] as int)} หักเกินนั้นไม่ได้'
        : type == 'CASH_REFUND' && channel == null
        ? 'เลือกว่าเงินคืนเข้ามาทางไหน'
        : null;
    if (problem != null) return setState(() => error = problem);
    Navigator.pop<Json>(context, {
      'type': type,
      'amount': value,
      'settled_on': day,
      'ref_doc_no': document.text.trim(),
      'note': note.text.trim(),
      if (type == 'DEDUCT_BILL') 'deduct_receipt_id': receipt,
      if (type == 'CASH_REFUND') 'channel': channel,
    });
  }

  // ▸ เปลี่ยนวันที่ของผลเคลม
  Future<void> changeDay() async {
    final now = DateTime.parse(widget.today);
    final picked = await pickShopDate(
      context,
      title: 'วันที่ได้รับผลเคลม',
      initial: DateTime.parse(day),
      first: now.subtract(const Duration(days: 366)),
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
    title: Text('ผลเคลม ${widget.claim['number']}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'ยอดคงเหลือ ${baht(left)}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          const Text(
            'ผู้ขายให้อย่างไร',
            style: TextStyle(fontSize: 15, color: muted),
          ),
          for (final t in const ['DEDUCT_BILL', 'CASH_REFUND'])
            RadioListTile<String>(
              key: Key('result-$t'),
              contentPadding: EdgeInsets.zero,
              value: t,
              // ignore: deprecated_member_use
              groupValue: type,
              // ignore: deprecated_member_use
              onChanged: (v) => setState(() => type = v),
              title: Text(claimResultLabel(t)),
              subtitle: Text(
                t == 'DEDUCT_BILL'
                    ? 'ร้านจ่ายค่าสินค้าใบนั้นน้อยลง'
                    : 'ผู้ขายคืนเงินให้ร้าน',
              ),
            ),
          TextField(
            key: const Key('result-amount'),
            controller: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'จำนวนเงิน (บาท)',
              prefixText: '฿ ',
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('result-all'),
              onPressed: () => setState(() => amount.text = money(left)),
              child: const Text('ทั้งหมดที่เหลือ'),
            ),
          ),
          if (type == 'DEDUCT_BILL') ...[
            const Text(
              'หักจากใบรับใบไหน',
              style: TextStyle(fontSize: 15, color: muted),
            ),
            if (widget.receipts.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'ไม่มีใบรับของผู้ขายรายนี้ที่ยังค้างจ่าย จึงหักจากบิลไม่ได้',
                  style: TextStyle(fontSize: 16),
                ),
              ),
            for (final r in widget.receipts)
              RadioListTile<String>(
                key: Key('result-bill-${r['number']}'),
                contentPadding: EdgeInsets.zero,
                value: '${r['id']}',
                // ignore: deprecated_member_use
                groupValue: receipt,
                // ignore: deprecated_member_use
                onChanged: (v) => setState(() => receipt = v),
                title: Text('${r['number']}'),
                subtitle: Text('ค้างจ่าย ${baht(r['unpaid'] as int)}'),
              ),
          ],
          if (type == 'CASH_REFUND') ...[
            const Text(
              'เงินคืนเข้ามาทางไหน',
              style: TextStyle(fontSize: 15, color: muted),
            ),
            for (final c in [if (widget.manager) 'drawer', 'transfer', 'other'])
              RadioListTile<String>(
                key: Key('result-$c'),
                contentPadding: EdgeInsets.zero,
                value: c,
                // ignore: deprecated_member_use
                groupValue: channel,
                // ignore: deprecated_member_use
                onChanged: (v) => setState(() => channel = v),
                title: Text(claimChannelLabel(c)),
                subtitle: c == 'drawer'
                    ? const Text('ระบบบันทึกเงินเข้าลิ้นชักให้')
                    : null,
              ),
          ],
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  'วันที่ได้รับ ${thaiDay(day)}',
                  key: const Key('result-day'),
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              TextButton(onPressed: changeDay, child: const Text('เปลี่ยนวัน')),
            ],
          ),
          TextField(
            key: const Key('result-document'),
            controller: document,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'เลขเอกสารของผู้ขาย (ถ้ามี)',
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('result-note'),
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
                key: const Key('result-error'),
                style: const TextStyle(color: Colors.red, fontSize: 15),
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
        key: const Key('result-save'),
        onPressed: save,
        child: const Text('บันทึกผลเคลม'),
      ),
    ],
  );
}
