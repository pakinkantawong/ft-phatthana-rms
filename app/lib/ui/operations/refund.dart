// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   คืนเงินเมื่อรับเงินมาแล้วแต่บันทึกการขายไม่สำเร็จ
// │ ■ ใครใช้
// │   เปิดจากรายการเงินรับที่ยังไม่ได้นำไปใช้กับบิล
// │ ■ ขั้นตอนหลัก
// │   กรอกยอด วิธีคืน แหล่งเงิน เหตุผล และรูปหลักฐาน → save → POST /api/refunds
// └────────────────────────────────────────────────────────────

// Giving money back when it was taken but the sale was never saved.
part of '../operations.dart';

// ▸ ตัวหน้าจอ ใช้ StatefulWidget เพราะหน้านี้มีค่าที่เปลี่ยนระหว่างใช้งาน (ข้อความที่พิมพ์ ตัวเลือกวิธีคืน สถานะกำลังบันทึก) และต้องวาดจอใหม่เมื่อค่าเปลี่ยน
class FailedSaleRefundPage extends StatefulWidget {
  const FailedSaleRefundPage({super.key, required this.store, this.payment});
  // ▸ store คือตัวกลางของทั้งแอป ใช้เรียก API และเก็บสถานะ หน้าที่เปิดเราส่งมาให้
  final PosStore store;
  // ▸ payment คือเงินรับก้อนที่จะคืน (Json = Map) เป็น null ได้ถ้าเปิดหน้ามาโดยไม่ระบุก้อน
  final Json? payment;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<FailedSaleRefundPage> createState() => _FailedSaleRefundPageState();
}

// ▸ คลาส State ของหน้า เก็บค่าที่เปลี่ยนได้และสร้างหน้าจอ ขีดล่างนำหน้าชื่อ (_) แปลว่าใช้ได้เฉพาะในไลบรารีนี้
class _FailedSaleRefundPageState extends State<FailedSaleRefundPage> {
  // ▸ amount และ reason คือตัวควบคุมช่องกรอก (TextEditingController) ใช้อ่านข้อความที่ผู้ใช้พิมพ์
  final amount = TextEditingController(), reason = TextEditingController();
  // ▸ method = วิธีคืนเงิน ('เงินสด' หรือ 'พร้อมเพย์'), paidFrom = จ่ายจากไหน ('drawer' ร้าน หรือ 'manager' ผู้จัดการสำรองจ่าย)
  String method = 'พร้อมเพย์', paidFrom = 'drawer';
  // ▸ evidenceId = รหัสรูปหลักฐานที่แนบ ยังไม่แนบเป็น null
  String? evidenceId;
  // ▸ saving = true ระหว่างรอผลบันทึก ใช้ปิดปุ่มกันกดซ้ำ
  bool saving = false;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    if (widget.payment != null) {
      amount.text = money(widget.payment!['available']);
      method = widget.payment!['method'];
    }
    // Staff give money back only as cash from the drawer (SRS T02 FR-05).
    if (!widget.store.manager) method = 'เงินสด';
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    amount.dispose();
    reason.dispose();
    super.dispose();
  }

  // ▸ ข้อความผิดพลาดที่แสดงใต้ช่องยอดคืนและช่องเหตุผล (null = ไม่มีข้อผิดพลาด)
  /// What is wrong with the amount and with the reason, said at each field.
  String? amountError, reasonError;

  // ▸ ตรวจช่องกรอกแล้วบันทึกการคืนเงิน
  // ▸ ↳ ขั้นตอน: ตรวจช่องกรอก → store.command('/api/refunds') → แจ้งเลขที่รายการ → ปิดหน้า
  Future<void> save() async {
    final v = parseMoney(amount.text);
    setState(() {
      amountError = v == null || v == 0
          ? 'ใส่ยอดคืนเป็นตัวเลข มากกว่า 0'
          : null;
      reasonError = reason.text.trim().isEmpty ? 'กรอกเหตุผลที่คืนเงิน' : null;
    });
    if (amountError != null || reasonError != null) return;
    setState(() => saving = true);
    try {
      final r = await widget.store.command('/api/refunds', {
        'payment_record_id': ?widget.payment?['id'],
        'amount': v,
        'method': method,
        'paid_from': paidFrom,
        'evidence_id': evidenceId,
        'reason': reason.text.trim(),
      });
      if (mounted) {
        toast(context, 'บันทึกคืนเงิน ${r['number']} แล้ว');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) toast(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  // ▸ ใช้ PageFrame แทน Scaffold ตรง ๆ เพราะเป็นโครงหน้ามาตรฐานของแอป ทุกหน้างานร้านได้หัวเรื่อง ปุ่มล่าง และแถบสถานะการบันทึกเหมือนกัน
  @override
  Widget build(BuildContext context) => PageFrame(
    busy: saving,
    saves: const ['/api/refunds'],
    onPendingSaved: (r) {
      toast(context, 'บันทึกคืนเงิน ${r['number']} แล้ว');
      Navigator.pop(context);
    },
    title: 'คืนเงินเมื่อขายไม่สำเร็จ',
    store: widget.store,
    bottom: FilledButton(
      onPressed: saving ? null : save,
      child: Text(saving ? 'กำลังบันทึก…' : 'บันทึกคืนเงิน'),
    ),
    // ▸ ListView ทำให้เนื้อหาเลื่อนขึ้นลงได้เมื่อจอเล็กหรือแป้นพิมพ์เปิด
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'ใช้เมื่อรับเงินจากลูกค้าแล้ว แต่บันทึกการขายไม่สำเร็จ ตรวจรายการค้างก่อนว่าไม่มีบิลเกิดขึ้นจริง',
          style: TextStyle(color: muted, fontSize: 14),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'ยอดคืน (บาท)',
            prefixText: '฿ ',
            errorText: amountError,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: reason,
          maxLength: 300,
          decoration: InputDecoration(
            labelText: 'เหตุผล',
            errorText: reasonError,
          ),
        ),
        if (!widget.store.manager)
          const InfoNote(
            'พนักงานคืนเงินได้เป็นเงินสดจากลิ้นชักเท่านั้น ถ้าต้องโอนคืนหรือใช้เงินผู้จัดการ ให้ผู้จัดการบันทึก',
          )
        else ...[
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
        ],
        const SizedBox(height: 12),
        if (method == 'พร้อมเพย์')
          const InfoNote(
            'แอปนี้บันทึกการคืนเงินเท่านั้น ไม่ได้โอนเงินให้ โอนคืนจากแอปธนาคารของร้านก่อน แล้วแนบสลิป',
          ),
        EvidenceField(
          store: widget.store,
          label: method == 'พร้อมเพย์'
              ? 'แนบสลิปการโอนคืน (จำเป็น)'
              : 'แนบหลักฐาน (ถ้ามี)',
          onChanged: (id) => evidenceId = id,
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------- Stock counts
