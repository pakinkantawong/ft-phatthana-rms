// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   เงินโอนที่ตรวจสลิปยืนยันแล้วแต่ออกบิลไม่สำเร็จ: เก็บไว้จนกว่าจะนำไปใช้กับบิล หรือคืนลูกค้า
// │   (ไม่มีการบันทึกเงินเองแล้ว เจ้าของร้านตัดออก 24 ต.ค. 2026)
// │ ■ ใครใช้
// │   พนักงานและผู้จัดการ
// │ ■ ขั้นตอนหลัก
// │   PaymentsPage แสดงรายการ → นำไปใช้ที่หน้าชำระเงิน หรือผู้จัดการคืนเงิน
// └────────────────────────────────────────────────────────────

// Money a QR brought in after its sale could not be made (SE02 v.3 FR-39), kept until it is used
// for a bill or given back. Nobody records money here by hand (owner, 2026-10-24).
import 'package:flutter/material.dart';

import '../store.dart';
import 'theme.dart';
import 'operations.dart';

// ▸ ━━ ส่วน: หน้ารายการเงินรับ ━━
// ▸ PaymentsPage เป็น StatefulWidget เพราะต้องเก็บรายการที่โหลดมา สถานะกำลังโหลด และข้อผิดพลาด ซึ่งเปลี่ยนได้ระหว่างเปิดหน้า
class PaymentsPage extends StatefulWidget {
  const PaymentsPage({super.key, required this.store, this.select = false});
  // ▸ store = ตัวกลางเรียก API ของแอป
  final PosStore store;
  // ▸ select = true เมื่อเปิดมาเพื่อ "เลือก" เงินก้อนหนึ่ง (ไม่ใช่แค่ดูรายการ)
  final bool select;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

// ▸ State ของหน้ารายการ
class _PaymentsPageState extends State<PaymentsPage> {
  // ▸ payments = รายการเงินรับที่โหลดมาแล้ว
  final payments = <Json>[];
  // ▸ next = ตัวชี้หน้าถัดไปของรายการ (null = ไม่มีอีกแล้ว), error = ข้อความเมื่อโหลดไม่สำเร็จ
  String? next, error;
  // ▸ loading = กำลังโหลดอยู่หรือไม่
  bool loading = false;
  // ▸ seen = ข้อมูลร้านชุดที่หน้านี้โหลดตามแล้ว
  Json? seen;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    seen = widget.store.data;
    widget.store.addListener(changed);
    load();
  }

  // ▸ เครื่องอื่นบันทึกอะไร: โหลดรายการใหม่เอง
  /// Money recorded or used on another device shows here by itself.
  void changed() {
    if (!mounted || identical(seen, widget.store.data)) return;
    seen = widget.store.data;
    if (!loading) load();
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร
  @override
  void dispose() {
    widget.store.removeListener(changed);
    super.dispose();
  }

  // ▸ โหลดรายการเงินรับ (more = โหลดหน้าถัดไป)
  Future<void> load({bool more = false}) async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await widget.store.read('/api/payments', {
        if (more && next != null) 'before': next,
      });
      if (mounted) {
        setState(() {
          if (!more) {
            payments.clear();
          }
          payments.addAll((result['rows'] as List).cast<Json>());
          next = result['next'];
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  // ▸ PageFrame = โครงหน้ามาตรฐานของแอป (หัวเรื่อง ปุ่มล่าง ปุ่มบนขวา) ใช้แทน Scaffold เพื่อให้ทุกหน้าเหมือนกัน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: widget.select ? 'เลือกเงินที่รับไว้แล้ว' : 'เงิน QR ที่ยังไม่มีบิล',
    store: widget.store,
    actions: [
      TextButton.icon(
        onPressed: loading ? null : load,
        icon: const Icon(Icons.refresh),
        label: const Text('โหลดใหม่'),
      ),
    ],
    child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const InfoNote(
          'เงิน QR ที่ลูกค้าจ่ายแล้วแต่รายการขายไม่สำเร็จ เลือกใช้ตอนชำระเงินของลูกค้าคนนั้น หรือให้ผู้จัดการคืนเงิน',
        ),
        if (loading) const LinearProgressIndicator(),
        if (error != null) LoadFailed(error!, onRetry: loading ? null : load),
        if (!loading && error == null && payments.isEmpty)
          const EmptyState(
            'ไม่มีเงิน QR ค้าง',
            'เงิน QR ที่จ่ายแล้วแต่ยังไม่มีบิลจะแสดงที่นี่',
            icon: Icons.receipt_long_outlined,
          ),
        for (final p in payments)
          Card(
            child: ListTile(
              key: Key('payment-${p['id']}'),
              title: Text(
                '${baht(p['available'])} · ${p['source'] == 'transfer'
                    ? 'โอนผ่าน QR ของร้าน (ตรวจสลิปแล้ว)'
                    : p['source'] == 'gateway'
                    ? 'QR ผ่าน Payment Gateway (ระบบเดิม)'
                    : p['method']}',
              ),
              subtitle: Text(
                '${p['note']}\n${dateLabel(p['created_at'])} · ${p['actor_name']}',
              ),
              isThreeLine: true,
              onTap: widget.select ? () => Navigator.pop(context, p) : null,
              // Staff give money back as cash from the drawer; the manager
              // may also pay it from their own (SRS T02 FR-05).
              trailing: !widget.select
                  ? TextButton(
                      child: const Text('คืนเงิน'),
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => FailedSaleRefundPage(
                              store: widget.store,
                              payment: p,
                            ),
                          ),
                        );
                        if (mounted) await load();
                      },
                    )
                  : widget.select
                  ? const Icon(Icons.chevron_right)
                  : null,
            ),
          ),
        if (next != null)
          TextButton(
            onPressed: loading ? null : () => load(more: true),
            child: const Text('ดูเพิ่ม'),
          ),
      ],
    ),
  );
}

// ▸ ━━ ส่วน: หน้าบันทึกเงินรับ ━━
