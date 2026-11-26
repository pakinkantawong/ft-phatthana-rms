// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ยกเลิกบิลทั้งใบที่ขายผิด: รับของคืน และคืนเงินถ้ามี
// │ ■ ใครใช้
// │   ผู้จัดการเท่านั้น
// │ ■ ขั้นตอนหลัก
// │   ใส่เหตุผล → เลือกวิธีคืนเงิน → ถามยืนยัน → ส่งคำสั่งยกเลิก
// └────────────────────────────────────────────────────────────

// The manager cancels a whole bill sold by mistake, with the goods taken back and any refund.
part of '../operations.dart';

// ▸ CancelSalePage เป็น StatefulWidget เพราะเป็นแบบฟอร์มที่ค่าทุกช่องเปลี่ยนได้ (จำนวนรับกลับ ที่เก็บ ยอดคืน วิธีคืน)
class CancelSalePage extends StatefulWidget {
  const CancelSalePage({super.key, required this.store, required this.receipt});
  // ▸ store = ตัวกลางเรียก API
  final PosStore store;
  // ▸ receipt = บิลที่จะยกเลิก (มีรายการสินค้า ยอดรวม วิธีชำระ)
  final Json receipt;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<CancelSalePage> createState() => _CancelSalePageState();
}

// ▸ State ของหน้า เก็บค่าของฟอร์มทั้งหมด
class _CancelSalePageState extends State<CancelSalePage> {
  // ▸ lines = รายการสินค้าในบิล
  late final lines = (widget.receipt['lines'] as List).cast<Json>();
  // ▸ back = จำนวนที่รับกลับของแต่ละสินค้า (รหัสสินค้า → จำนวน) เริ่มต้นเท่ากับที่ขาย
  late final back = {for (final l in lines) l['id'] as String: l['qty'] as int};

  // ▸ ตำแหน่งที่บรรทัดนี้ถูกหยิบ
  /// Where each line was picked from; older bills only know the bill's place.
  String origin(Json l) => '${l['location'] ?? widget.receipt['location']}';
  // ▸ mixed = บิลนี้หยิบของจากทั้งเชลฟ์และกล่องหรือไม่
  late final mixed = lines.map(origin).toSet().length > 1;

  // ▸ location = ที่เก็บของที่รับกลับ: 'origin' (ที่เดิมของแต่ละรายการ) 'shelf' หรือ 'box'
  /// Where returned goods go. 'origin' sends each line back where it came
  /// from, which is the default for a bill picked from both places.
  late String location = mixed ? 'origin' : origin(lines.first);
  // ▸ amount = ตัวควบคุมช่องยอดคืนเงิน เริ่มต้นเท่ายอดบิล
  late final amount = TextEditingController(
    text: money(widget.receipt['total']),
  );
  // ▸ method = วิธีคืนเงิน เริ่มต้นเท่ากับวิธีที่ลูกค้าจ่าย
  late String method = widget.receipt['method'];
  // ▸ reason = ตัวควบคุมช่องเหตุผล
  final reason = TextEditingController();
  // ▸ paidFrom = จ่ายจากร้าน ('drawer') หรือผู้จัดการสำรองจ่าย ('manager')
  String paidFrom = 'drawer';
  // ▸ refund = คืนเงินด้วยหรือไม่, saving = กำลังบันทึกหรือไม่
  bool refund = true, saving = false;
  // ▸ evidenceId = รหัสรูปหลักฐาน, error = ข้อความผิดพลาด
  String? evidenceId, error;

  // ▸ errorAt = ข้อผิดพลาดเป็นของช่องไหน ('reason' 'amount' 'evidence'); null = มาจากเซิร์ฟเวอร์ แสดงท้ายฟอร์ม
  /// The field [error] is about ('reason', 'amount', 'evidence'): it is shown
  /// there. Null for an answer from the server, shown under the form.
  String? errorAt;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    amount.dispose();
    reason.dispose();
    super.dispose();
  }

  // ▸ ตั้งข้อผิดพลาดและช่องที่ผิด
  void wrong(String at, String text) => setState(() {
    error = text;
    errorAt = at;
  });

  // ▸ ตรวจข้อมูล ถามยืนยัน แล้วส่งคำสั่งยกเลิกบิล
  // ▸ ↳ ขั้นตอน: ตรวจเหตุผล ยอดคืน และสลิป (ช่องที่ผิดชี้ด้วย wrong) → สรุปเป็นตัวเลขให้ยืนยัน → ส่ง
  Future<void> submit() async {
    final value = parseMoney(amount.text);
    if (reason.text.trim().isEmpty) {
      return wrong('reason', 'กรอกเหตุผลที่ยกเลิกบิลนี้');
    }
    if (refund &&
        (value == null || value == 0 || value > widget.receipt['total'])) {
      return wrong(
        'amount',
        'ยอดคืนเงินต้องมากกว่า 0 และไม่เกินยอดบิล ${baht(widget.receipt['total'])}',
      );
    }
    if (refund && method == 'พร้อมเพย์' && evidenceId == null) {
      return wrong('evidence', 'คืนเงินพร้อมเพย์ต้องแนบสลิปการโอนคืนก่อน');
    }
    // Said in figures before it is done: what comes back, what money goes out,
    // by which way and from where. The default is the whole bill, and a refund
    // confirmed without the goods in hand is the mistake this guards against.
    final sold = lines.fold(0, (a, l) => a + (l['qty'] as int));
    final returned = back.values.fold(0, (a, v) => a + v);
    final summary = [
      returned == 0
          ? '• ไม่ได้รับสินค้ากลับ (ขายไป $sold ชิ้น)'
          : '• รับสินค้ากลับ $returned จาก $sold ชิ้น เก็บที่${location == 'origin' ? 'เดิมของแต่ละรายการ' : place(location)}',
      !refund
          ? '• ไม่คืนเงิน'
          : '• คืนเงิน ${baht(value!)} ทาง$method ${paidFrom == 'drawer' ? (method == 'เงินสด' ? 'จ่ายจากลิ้นชัก' : 'โอนจากบัญชีร้าน') : 'ผู้จัดการสำรองจ่าย'}',
      '• ยกเลิกทั้งบิล ยกเลิกแล้วแก้กลับไม่ได้',
    ].join('\n');
    if (!await confirmAction(
      context,
      'ยกเลิกบิล ${widget.receipt['id']}?',
      summary,
      action: 'ยกเลิกบิล',
      back: 'ไม่ยกเลิกบิล',
    )) {
      return;
    }
    setState(() {
      saving = true;
      error = null;
      errorAt = null;
    });
    try {
      final r = await widget.store.command(
        '/api/sales/${widget.receipt['uuid']}/cancel',
        {
          'reason': reason.text.trim(),
          'returns': [
            for (final l in lines)
              if (back[l['id']]! > 0)
                {
                  'id': l['id'],
                  'location': location == 'origin' ? origin(l) : location,
                  'qty': back[l['id']],
                },
          ],
          'refund': refund
              ? {
                  'amount': value,
                  'method': method,
                  'paid_from': paidFrom,
                  'evidence_id': evidenceId,
                }
              : null,
        },
      );
      if (mounted) Navigator.pop(context, r);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          errorAt = null;
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  // ▸ PageFrame = โครงหน้ามาตรฐานของแอป; help บอกหัวข้อคู่มือที่ปุ่ม "วิธีทำ" จะเปิด
  @override
  Widget build(BuildContext context) => PageFrame(
    busy: saving,
    saves: ['/api/sales/${widget.receipt['uuid']}/cancel'],
    onPendingSaved: (r) => Navigator.pop(context, r),
    title: 'ยกเลิกบิล ${widget.receipt['id']}',
    help: 'บันทึกผิด แก้อย่างไร',
    store: widget.store,
    bottom: FilledButton(
      key: const Key('confirm-cancel'),
      style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
      onPressed: saving ? null : submit,
      child: Text(saving ? 'กำลังบันทึก…' : 'ยกเลิกทั้งบิล'),
    ),
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'ใช้เมื่อขายผิดเท่านั้น ไม่ใช่การรับคืนสินค้าทั่วไป ใส่จำนวนสินค้าที่ได้รับคืนจริง',
          style: TextStyle(color: muted, fontSize: 14),
        ),
        const SectionLabel('สินค้าที่รับกลับ'),
        for (final l in lines)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(productLabel(l)),
            subtitle: Text(
              mixed
                  ? 'ขาย ${l['qty']} ชิ้น · หยิบจาก${place(origin(l))}'
                  : 'ขาย ${l['qty']} ชิ้น',
            ),
            // ▸ StepperControl = ปุ่ม − จำนวน + ของแอป ใช้ปรับจำนวนชิ้นที่รับกลับโดยไม่ต้องพิมพ์
            trailing: StepperControl(
              value: back[l['id']]!,
              min: 0,
              max: l['qty'],
              onChanged: (v) => setState(() => back[l['id']] = v),
            ),
          ),
        const SizedBox(height: 8),
        const Text('เก็บสินค้าที่รับกลับที่', style: TextStyle(color: muted)),
        const SizedBox(height: 8),
        if (mixed)
          SegmentedButton<String>(
            key: const Key('return-location'),
            segments: const [
              ButtonSegment(value: 'origin', label: Text('ที่เดิม')),
              ButtonSegment(value: 'shelf', label: Text('เชลฟ์')),
              ButtonSegment(value: 'box', label: Text('กล่อง')),
            ],
            selected: {location},
            onSelectionChanged: (v) => setState(() => location = v.first),
          )
        else
          LocationToggle(
            value: location,
            onChanged: (v) => setState(() => location = v),
          ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('cancel-reason'),
          controller: reason,
          maxLength: 300,
          decoration: InputDecoration(
            labelText: 'เหตุผลที่ยกเลิก',
            errorText: errorAt == 'reason' ? error : null,
          ),
        ),
        // ▸ SwitchListTile = สวิตช์เปิด/ปิดพร้อมคำอธิบาย ใช้เลือกว่าจะคืนเงินด้วยหรือไม่
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: refund,
          onChanged: (v) => setState(() => refund = v),
          title: const Text('คืนเงินให้ลูกค้าด้วย'),
          subtitle: const Text('แอปบันทึกยอดที่คืน ร้านเป็นผู้จ่ายเงินจริง'),
        ),
        if (refund) ...[
          TextField(
            controller: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'ยอดคืนเงิน (บาท)',
              prefixText: '฿ ',
              errorText: errorAt == 'amount' ? error : null,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'เงินสด', label: Text('เงินสด')),
              ButtonSegment(value: 'พร้อมเพย์', label: Text('พร้อมเพย์')),
            ],
            selected: {method},
            onSelectionChanged: (v) => setState(() => method = v.first),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'drawer', label: Text('จ่ายจากร้าน')),
              ButtonSegment(
                value: 'manager',
                label: Text('ผู้จัดการสำรองจ่าย'),
              ),
            ],
            selected: {paidFrom},
            onSelectionChanged: (v) => setState(() => paidFrom = v.first),
          ),
          if (paidFrom == 'manager')
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'ยอดที่ร้านต้องจ่ายคืนผู้จัดการ ดูได้ที่หน้าเงินลิ้นชักและปิดรอบ',
                style: TextStyle(color: muted, fontSize: 14),
              ),
            ),
          const SizedBox(height: 12),
          if (method == 'พร้อมเพย์')
            const InfoNote(
              'แอปนี้บันทึกการคืนเงินเท่านั้น ไม่ได้โอนเงินให้ โอนคืนจากแอปธนาคารของร้านก่อน แล้วแนบสลิป',
            ),
          if (errorAt == 'evidence')
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                error!,
                key: const Key('evidence-error'),
                style: const TextStyle(color: Color(0xFFB3261E)),
              ),
            ),
          EvidenceField(
            store: widget.store,
            label: method == 'พร้อมเพย์'
                ? 'แนบสลิปการโอนคืน (จำเป็น)'
                : 'แนบหลักฐาน (ถ้ามี)',
            onChanged: (id) => evidenceId = id,
          ),
        ],
        if (error != null && errorAt == null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(error!, style: const TextStyle(color: Colors.red)),
          ),
      ],
    ),
  );
}

// ---------------------------------------------------------------- Drawer and day close
