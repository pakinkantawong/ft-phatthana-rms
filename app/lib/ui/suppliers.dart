// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ผู้ขาย: ร้านซื้อจากใคร รับอะไรมาราคาเท่าไร และจ่ายเงินไปแล้วเท่าไร
// │ ■ ใครใช้
// │   ทุกคนดูและเพิ่มผู้ขายได้ | จ่ายเงินผู้ขายและเลิกใช้ผู้ขาย: ผู้จัดการ
// │ ■ ขั้นตอนหลัก
// │   SuppliersPage (รายการ) → SupplierPage (ใบรับและการจ่าย) → pay → store.paySupplier
// └────────────────────────────────────────────────────────────

// Suppliers: who the shop buys from, what was received from each and what
// it cost, and what the shop has paid. Everyone keeps the list; paying a
// supplier and taking one out of use are the manager's.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../store.dart';
import 'inventory.dart' show BulkTransferPage;
import 'operations.dart';
import 'theme.dart';

// ▸ แปลงสถานะการจ่ายของใบรับเป็นคำของร้าน
/// How a receipt stands, in the shop's words.
String payStatusLabel(Object? status) => switch ('$status') {
  'PAID' => 'จ่ายครบ',
  'PARTIAL' => 'จ่ายบางส่วน',
  _ => 'ยังไม่จ่าย',
};

// ▸ แปลงช่องทางจ่ายเงินผู้ขายเป็นคำของร้าน
/// How a supplier was paid, in the shop's words.
String payChannelLabel(Object? channel) => switch ('$channel') {
  'drawer' => 'เงินสดจากลิ้นชัก',
  'transfer' => 'โอนจากบัญชีร้าน',
  _ => 'ช่องทางอื่น',
};

// ▸ เปิดหน้าเลือกผู้ขาย คืนผู้ขายที่เลือกหรือ null
// ▸ ↳ รับ: context และ store | คืน: ผู้ขายที่เลือก (Json) หรือ null | ค้นได้จากชื่อหรือรหัส
/// A supplier chosen from the list of those in use, or null. Found by typing
/// part of the name or the code.
Future<Json?> pickSupplier(BuildContext context, PosStore store) =>
    Navigator.push<Json>(
      context,
      MaterialPageRoute(
        builder: (_) => SuppliersPage(store: store, pick: true),
      ),
    );

// ▸ ช่องบริษัท (ผู้ขาย) ของสินค้า เป็น StatelessWidget: ค่าที่เลือกเก็บอยู่ที่หน้าที่ใช้
/// The company a product comes from: a tap opens the supplier list, and it
/// can be left unknown. [value] is {id, name} or null.
class SupplierChoice extends StatelessWidget {
  const SupplierChoice({
    super.key,
    required this.store,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });
  final PosStore store;
  final Json? value;
  final ValueChanged<Json?> onChanged;
  final bool enabled;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: OutlinedButton.icon(
          key: const Key('pick-model-supplier'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(56),
            alignment: Alignment.centerLeft,
          ),
          onPressed: !enabled
              ? null
              : () async {
                  final chosen = await pickSupplier(context, store);
                  if (chosen != null) {
                    onChanged({'id': chosen['id'], 'name': chosen['name']});
                  }
                },
          icon: const Icon(Icons.local_shipping_outlined),
          label: Text(
            value == null
                ? 'เลือกบริษัท'
                : enabled
                ? '${value!['name']} · แตะเพื่อเปลี่ยน'
                : '${value!['name']}',
          ),
        ),
      ),
      if (value != null && enabled)
        TextButton(
          key: const Key('clear-model-supplier'),
          onPressed: () => onChanged(null),
          child: const Text('ไม่ระบุ'),
        ),
    ],
  );
}

// ▸ ━━ ส่วน: หน้ารายการผู้ขาย (ใช้เป็นตัวเลือกผู้ขายได้ด้วย) ━━
// ▸ หน้ารายการผู้ขาย เป็น StatefulWidget เพราะเก็บงานโหลดรายการและคำค้นหา
class SuppliersPage extends StatefulWidget {
  const SuppliersPage({super.key, required this.store, this.pick = false});
  // ▸ store = ตัวกลางเรียก API ของแอป
  final PosStore store;

  // ▸ pick = true เมื่อเปิดมาเพื่อ "เลือก" ผู้ขายให้ใบรับสินค้า
  /// Choosing a supplier for a receipt: only those in use, and a tap picks.
  final bool pick;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<SuppliersPage> createState() => _SuppliersPageState();
}

// ▸ State ของหน้ารายการผู้ขาย
class _SuppliersPageState extends State<SuppliersPage> {
  // ▸ rows = งานโหลดรายการผู้ขาย (Future)
  late Future<List<Json>> rows = widget.store.suppliers();
  // ▸ query = คำค้นหา
  String query = '';
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;

  // ▸ โหลดรายการผู้ขายใหม่
  void reload() => setState(() {
    rows = s.suppliers();
  });

  // ▸ seen = ข้อมูลร้านชุดที่หน้านี้โหลดตามแล้ว
  Json? seen;
  @override
  void initState() {
    super.initState();
    seen = s.data;
    s.addListener(changed);
  }

  // ▸ เครื่องอื่นรับของหรือจ่ายเงิน: ยอดค้างจ่ายขึ้นเอง
  /// What is owed changes as goods come in or are paid for on another device.
  void changed() {
    if (!mounted || identical(seen, s.data)) return;
    seen = s.data;
    reload();
  }

  @override
  void dispose() {
    s.removeListener(changed);
    super.dispose();
  }

  // ▸ เปิดแบบฟอร์มเพิ่มผู้ขาย
  Future<void> add() async {
    final made = await Navigator.push<Json>(
      context,
      MaterialPageRoute(builder: (_) => SupplierEditor(store: s)),
    );
    if (!mounted) return;
    // A supplier added while choosing one for a receipt is the one chosen.
    if (made != null && widget.pick) return Navigator.pop(context, made);
    reload();
  }

  // ▸ เปิดหน้ารายละเอียดของผู้ขาย (หรือเลือกผู้ขายในโหมดเลือก)
  Future<void> open(Json supplier) async {
    if (widget.pick) return Navigator.pop(context, supplier);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SupplierPage(store: s, id: '${supplier['id']}'),
      ),
    );
    if (mounted) reload();
  }

  // ▸ ใช้ PageFrame โครงหน้ามาตรฐานของแอป แทน Scaffold ตรง ๆ
  @override
  Widget build(BuildContext context) => PageFrame(
    title: widget.pick ? 'เลือกผู้ขาย' : 'ผู้ขาย',
    store: s,
    bottom: OutlinedButton.icon(
      key: const Key('add-supplier'),
      onPressed: add,
      icon: const Icon(Icons.add),
      label: const Text('เพิ่มผู้ขาย'),
    ),
    child: FutureBuilder<List<Json>>(
      future: rows,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: LoadFailed('${snapshot.error}', onRetry: reload),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final q = query.toLowerCase();
        final shown = [
          for (final r in snapshot.data!)
            if ((!widget.pick || r['active'] == true) &&
                (q.isEmpty ||
                    '${r['name']}'.toLowerCase().contains(q) ||
                    '${r['code']}'.toLowerCase().contains(q)))
              r,
        ];
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            TextField(
              key: const Key('supplier-search'),
              onChanged: (v) => setState(() => query = v.trim()),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search, size: 22),
                hintText: 'ค้นหาชื่อหรือรหัสผู้ขาย',
              ),
            ),
            const SizedBox(height: 12),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  snapshot.data!.isEmpty
                      ? 'ยังไม่มีผู้ขาย กด “เพิ่มผู้ขาย” ด้านล่าง'
                      : 'ไม่พบผู้ขายที่ค้นหา',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 17, color: muted),
                ),
              ),
            for (final r in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Panel(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    key: Key('supplier-${r['code']}'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 8,
                    ),
                    title: Text(
                      '${r['name']}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Pieces([
                      'รหัส ${r['code']}',
                      if ('${r['phone']}'.isNotEmpty) 'โทร ${r['phone']}',
                      if (!widget.pick)
                        (r['unpaid'] as int) > 0
                            ? 'ค้างจ่าย ${baht(r['unpaid'] as int)}'
                            : 'ไม่มียอดค้างจ่าย',
                    ]),
                    trailing: r['active'] == true
                        ? null
                        : const StatusTag('ปิดใช้งาน', warning: true),
                    onTap: () => open(r),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

// ▸ ━━ ส่วน: แบบฟอร์มเพิ่ม/แก้ผู้ขาย ━━
// ▸ แบบฟอร์มเพิ่ม/แก้ผู้ขาย เป็น StatefulWidget เพราะมีช่องกรอกและสถานะกำลังบันทึก
class SupplierEditor extends StatefulWidget {
  const SupplierEditor({super.key, required this.store, this.initial});
  final PosStore store;
  // ▸ initial = ผู้ขายที่จะแก้ (null = เพิ่มใหม่)
  final Json? initial;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<SupplierEditor> createState() => _SupplierEditorState();
}

// ▸ State ของแบบฟอร์ม; FormMemory จำค่าตั้งต้นเพื่อรู้ว่ามีการแก้ที่ยังไม่บันทึก
class _SupplierEditorState extends State<SupplierEditor> with FormMemory {
  // ▸ ค่าทั้งหมดของฟอร์มเป็นข้อความเดียว ใช้เทียบว่ามีการแก้ที่ยังไม่บันทึก
  @override
  String get held => [
    code.text,
    name.text,
    contact.text,
    phone.text,
    address.text,
    active,
  ].join('\u0001');

  // ▸ ตัวควบคุมช่องกรอกของแบบฟอร์ม (รหัส ชื่อ และข้อมูลติดต่อ)
  final code = TextEditingController(),
      name = TextEditingController(),
      contact = TextEditingController(),
      phone = TextEditingController(),
      address = TextEditingController();
  // ▸ active = ยังใช้งานผู้ขายนี้, saving = กำลังบันทึก
  bool active = true, saving = false;
  // ▸ error = ข้อความผิดพลาด, errorAt = ผิดที่ช่องไหน
  String? error, errorAt;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    if (i != null) {
      code.text = '${i['code']}';
      name.text = '${i['name']}';
      contact.text = '${i['contact_name'] ?? ''}';
      phone.text = '${i['phone'] ?? ''}';
      address.text = '${i['address'] ?? ''}';
      active = i['active'] == true;
    }
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    for (final c in [code, name, contact, phone, address]) {
      c.dispose();
    }
    super.dispose();
  }

  // ▸ ตรวจช่องกรอกแล้วบันทึกผู้ขาย
  Future<void> save() async {
    final typed = code.text.trim().toUpperCase();
    String? problem, at;
    if (widget.initial == null && !RegExp(r'^[A-Z0-9]{2,6}$').hasMatch(typed)) {
      problem = 'รหัสผู้ขายเป็นตัวอักษรอังกฤษหรือตัวเลข 2–6 ตัว เช่น BC';
      at = 'code';
    } else if (name.text.trim().isEmpty) {
      problem = 'กรอกชื่อผู้ขาย';
      at = 'name';
    }
    if (problem != null) {
      return setState(() {
        error = problem;
        errorAt = at;
      });
    }
    setState(() {
      saving = true;
      error = null;
      errorAt = null;
    });
    try {
      final saved = await widget.store.saveSupplier({
        if (widget.initial == null) 'code': typed,
        'name': name.text.trim(),
        'contact_name': contact.text.trim(),
        'phone': phone.text.trim(),
        'address': address.text.trim(),
        // Only the manager may change whether the supplier is in use.
        if (widget.store.manager) 'active': active,
        if (widget.initial != null) 'version': widget.initial!['version'],
      }, id: widget.initial?['id']);
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '$e';
          errorAt = null;
        });
      }
    }
  }

  // ▸ PopScope กันการย้อนกลับระหว่างกำลังบันทึก
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: PageFrame(
      busy: saving,
      unsavedNow: () => changed,
      title: widget.initial == null ? 'เพิ่มผู้ขาย' : 'แก้ข้อมูลผู้ขาย',
      store: widget.store,
      bottom: WhyNot(
        reason: saving ? null : saveBlocked(widget.store),
        child: FilledButton(
          key: const Key('save-supplier'),
          onPressed: saving || widget.store.pending != null ? null : save,
          child: Text(saving ? 'กำลังบันทึก…' : 'บันทึกผู้ขาย'),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            key: const Key('supplier-name'),
            controller: name,
            enabled: !saving,
            decoration: InputDecoration(
              labelText: 'ชื่อผู้ขาย',
              errorText: errorAt == 'name' ? error : null,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('supplier-code'),
            controller: code,
            // The code starts the codes of that supplier's products: it is
            // given once.
            enabled: !saving && widget.initial == null,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
              LengthLimitingTextInputFormatter(6),
            ],
            decoration: InputDecoration(
              labelText: 'รหัสผู้ขาย',
              helperText: widget.initial == null
                  ? 'ตัวอักษรอังกฤษหรือตัวเลข 2–6 ตัว เช่น BC ตั้งแล้วเปลี่ยนไม่ได้'
                  : 'รหัสผู้ขายเปลี่ยนไม่ได้',
              helperMaxLines: 3,
              errorText: errorAt == 'code' ? error : null,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('supplier-contact'),
            controller: contact,
            enabled: !saving,
            decoration: const InputDecoration(
              labelText: 'ชื่อผู้ติดต่อ (ถ้ามี)',
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('supplier-phone'),
            controller: phone,
            enabled: !saving,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'โทรศัพท์ (ถ้ามี)'),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('supplier-address'),
            controller: address,
            enabled: !saving,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'ที่อยู่ (ถ้ามี)'),
          ),
          if (widget.store.manager && widget.initial != null) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('supplier-active'),
              title: const Text('ใช้งานผู้ขายรายนี้'),
              subtitle: const Text('ปิดเมื่อร้านไม่ได้ซื้อจากรายนี้แล้ว'),
              value: active,
              onChanged: saving ? null : (v) => setState(() => active = v),
            ),
          ],
          if (error != null && errorAt == null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error!,
                key: const Key('supplier-error'),
                style: const TextStyle(color: Colors.red, fontSize: 16),
              ),
            ),
        ],
      ),
    ),
  );
}

// ▸ ━━ ส่วน: หน้ารายละเอียดผู้ขาย — ใบรับและการจ่ายเงิน ━━
// ▸ หน้ารายละเอียดผู้ขาย (ใบรับสินค้าและยอดค้างจ่าย) เป็น StatefulWidget เพราะโหลดใหม่หลังจ่ายเงินหรือแก้ข้อมูล
/// One supplier: what was received and what it cost, what was paid, and what
/// is still owed.
class SupplierPage extends StatefulWidget {
  const SupplierPage({super.key, required this.store, required this.id});
  final PosStore store;
  // ▸ id = รหัสของผู้ขายที่ดู
  final String id;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<SupplierPage> createState() => _SupplierPageState();
}

// ▸ State ของหน้ารายละเอียดผู้ขาย
class _SupplierPageState extends State<SupplierPage> {
  // ▸ version = เลขรุ่น เพิ่มเพื่อสั่งให้โหลดข้อมูลใหม่
  int version = 0;
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ โหลดข้อมูลของหน้าใหม่ (เพิ่มเลขรุ่น)
  void reload() => setState(() => version++);

  // ▸ เปิดแบบฟอร์มแก้ผู้ขาย
  Future<void> edit(Json supplier) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SupplierEditor(store: s, initial: supplier),
      ),
    );
    if (mounted) reload();
  }

  // ▸ บันทึกจ่ายเงินผู้ขายสำหรับใบรับหนึ่งใบ
  // ▸ ↳ รับ: ใบรับหนึ่งใบ | เปิดกล่องกรอกยอดและช่องทาง → store.paySupplier → โหลดใหม่
  /// The manager's record of money that really went to the supplier, for
  /// one receipt.
  Future<void> pay(Json receipt) async {
    final paid = await showDialog<Json>(
      context: context,
      builder: (_) => _PayDialog(receipt: receipt),
    );
    if (paid == null || !mounted) return;
    try {
      final r = await s.paySupplier({'receipt_id': receipt['id'], ...paid});
      if (!mounted) return;
      toast(
        context,
        'บันทึกจ่ายเงิน ${r['number']} แล้ว · ${payStatusLabel(r['status'])}',
      );
      reload();
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ ยกเลิกรายการจ่ายเงิน (ถามเหตุผลก่อน)
  Future<void> cancelPayment(Json payment) async {
    final reason = await askReason(
      context,
      'ยกเลิกรายการจ่ายเงิน ${payment['number']}',
      action: 'ยกเลิกรายการจ่าย',
      back: 'ไม่ยกเลิก',
    );
    if (reason == null || !mounted) return;
    try {
      await s.cancelSupplierPayment('${payment['id']}', reason);
      if (!mounted) return;
      toast(context, 'ยกเลิกรายการจ่ายเงิน ${payment['number']} แล้ว');
      reload();
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ ใช้ PageFrame โครงหน้ามาตรฐาน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'ผู้ขาย',
    saves: const ['/api/suppliers/'],
    onPendingSaved: (_) => reload(),
    store: s,
    child: Loader<Json>(
      key: ValueKey(version),
      watch: s,
      load: () => s.supplier(widget.id),
      builder: (_, d, _) {
        final supplier = Map<String, dynamic>.from(d['supplier'] as Map);
        final receipts = (d['receipts'] as List).cast<Json>();
        final payments = (d['payments'] as List).cast<Json>();
        final unpaid = supplier['unpaid'] as int;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${supplier['name']}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Pieces([
                    'รหัส ${supplier['code']}',
                    if ('${supplier['contact_name']}'.isNotEmpty)
                      '${supplier['contact_name']}',
                    if ('${supplier['phone']}'.isNotEmpty)
                      'โทร ${supplier['phone']}',
                    if (supplier['active'] != true) 'ปิดใช้งาน',
                  ]),
                  if ('${supplier['address']}'.isNotEmpty)
                    Text(
                      '${supplier['address']}',
                      style: const TextStyle(color: muted, fontSize: 15),
                    ),
                  const Divider(height: 28),
                  _line('รับสินค้ามาแล้ว', baht(supplier['received'] as int)),
                  _line('จ่ายแล้ว', baht(supplier['paid'] as int)),
                  if ((supplier['deducted'] as int? ?? 0) > 0)
                    _line(
                      'ผู้ขายหักให้จากเคลม',
                      baht(supplier['deducted'] as int),
                    ),
                  _line(
                    unpaid > 0 ? 'ค้างจ่าย' : 'ไม่มียอดค้างจ่าย',
                    unpaid > 0 ? baht(unpaid) : '',
                    bold: true,
                    color: unpaid > 0 ? amber : green,
                    key: const Key('supplier-unpaid'),
                  ),
                  const SizedBox(height: 10),
                  if (supplier['active'] == true) ...[
                    FilledButton.icon(
                      key: const Key('receive-from-supplier'),
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => BulkTransferPage(
                              store: s,
                              receive: true,
                              initialSupplier: {
                                'id': supplier['id'],
                                'code': supplier['code'],
                                'name': supplier['name'],
                              },
                            ),
                          ),
                        );
                        if (mounted) reload();
                      },
                      icon: const Icon(Icons.add_box_outlined),
                      label: const Text('รับสินค้าจากผู้ขายรายนี้'),
                    ),
                    const SizedBox(height: 8),
                  ],
                  OutlinedButton(
                    key: const Key('edit-supplier'),
                    onPressed: () => edit(supplier),
                    child: const Text('แก้ข้อมูลผู้ขาย'),
                  ),
                ],
              ),
            ),
            const SectionLabel('ใบรับสินค้า'),
            if (receipts.isEmpty)
              const Text(
                'ยังไม่มีใบรับสินค้าจากผู้ขายรายนี้',
                style: TextStyle(color: muted, fontSize: 16),
              ),
            for (final r in receipts)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Panel(
                  key: Key('receipt-${r['number']}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${r['number']}',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          StatusTag(
                            r['cancelled'] == true
                                ? 'ยกเลิกแล้ว'
                                : payStatusLabel(r['status']),
                            warning:
                                r['cancelled'] == true || r['status'] != 'PAID',
                          ),
                        ],
                      ),
                      Pieces([
                        dateLabel('${r['received_at']}'),
                        '${r['pieces']} ชิ้น',
                        if ('${r['supplier_invoice_no']}'.isNotEmpty)
                          'บิลผู้ขาย ${r['supplier_invoice_no']}',
                      ]),
                      const SizedBox(height: 6),
                      _line('ราคาซื้อรวม', baht(r['total_cost'] as int)),
                      if (r['cancelled'] != true) ...[
                        _line('จ่ายแล้ว', baht(r['paid'] as int)),
                        if ((r['deducted'] as int? ?? 0) > 0)
                          _line(
                            'ผู้ขายหักให้จากเคลม',
                            baht(r['deducted'] as int),
                          ),
                        if ((r['unpaid'] as int) > 0)
                          _line(
                            'ค้างจ่าย',
                            baht(r['unpaid'] as int),
                            bold: true,
                            color: amber,
                          ),
                        // Paying is the manager's record, apart from receiving.
                        if (s.manager && (r['unpaid'] as int) > 0) ...[
                          const SizedBox(height: 8),
                          FilledButton(
                            key: Key('pay-${r['number']}'),
                            onPressed: s.pending != null ? null : () => pay(r),
                            child: const Text('บันทึกจ่ายเงิน'),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            const SectionLabel('รายการจ่ายเงิน'),
            if (payments.isEmpty)
              const Text(
                'ยังไม่มีรายการจ่ายเงิน',
                style: TextStyle(color: muted, fontSize: 16),
              ),
            for (final p in payments)
              ListTile(
                key: Key('payment-${p['number']}'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${p['number']} · ${baht(p['amount'] as int)}'
                  '${p['cancelled'] == true ? ' · ยกเลิกแล้ว' : ''}',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    decoration: p['cancelled'] == true
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                subtitle: Text(
                  'จ่ายสำหรับ ${p['receipt']} · ${payChannelLabel(p['channel'])}'
                  '${'${p['reference_no']}'.isEmpty ? '' : ' · อ้างอิง ${p['reference_no']}'}\n'
                  '${dateLabel('${p['paid_at']}')} · ${p['actor']}'
                  '${'${p['note']}'.isEmpty ? '' : ' · ${p['note']}'}'
                  '${p['cancelled'] == true ? '\nเหตุผลที่ยกเลิก: ${p['cancel_reason']}' : ''}',
                ),
                isThreeLine: true,
                trailing: s.manager && p['cancelled'] != true
                    ? TextButton(
                        key: Key('cancel-${p['number']}'),
                        onPressed: () => cancelPayment(p),
                        child: const Text('ยกเลิก'),
                      )
                    : null,
              ),
          ],
        );
      },
    ),
  );

  // ▸ สร้างบรรทัด ป้าย–ค่า ของหน้ารายละเอียด
  Widget _line(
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
}

// ▸ ━━ ส่วน: กล่องบันทึกจ่ายเงิน ━━
// ▸ กล่องบันทึกจ่ายเงินผู้ขาย เป็น StatefulWidget เพราะมีช่องกรอกและตัวเลือกช่องทางจ่าย
/// How much was paid for a receipt, and how. Nothing is assumed: the amount
/// starts empty and the way of paying is chosen.
class _PayDialog extends StatefulWidget {
  const _PayDialog({required this.receipt});
  // ▸ receipt = ใบรับสินค้าที่จะจ่าย
  final Json receipt;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<_PayDialog> createState() => _PayDialogState();
}

// ▸ State ของกล่องจ่ายเงิน
class _PayDialogState extends State<_PayDialog> {
  // ▸ ตัวควบคุมช่องจำนวนเงินและช่องอื่นของกล่อง
  final amount = TextEditingController(),
      reference = TextEditingController(),
      note = TextEditingController();
  // ▸ channel = ช่องทางจ่ายที่เลือก, error = ข้อความผิดพลาด
  String? channel, error;
  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    amount.dispose();
    reference.dispose();
    note.dispose();
    super.dispose();
  }

  // ▸ ตรวจช่องกรอกแล้วปิดกล่องพร้อมข้อมูลการจ่าย
  void save() {
    final unpaid = widget.receipt['unpaid'] as int;
    final value = parseMoney(amount.text);
    final problem = value == null || value <= 0
        ? 'ใส่จำนวนเงินที่จ่าย เช่น 1500'
        : value > unpaid
        ? 'ใบนี้ค้างจ่าย ${baht(unpaid)} จ่ายเกินนั้นไม่ได้'
        : channel == null
        ? 'เลือกว่าจ่ายทางไหน'
        : null;
    if (problem != null) return setState(() => error = problem);
    Navigator.pop<Json>(context, {
      'amount': value,
      'channel': channel,
      'reference_no': reference.text.trim(),
      'note': note.text.trim(),
    });
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final unpaid = widget.receipt['unpaid'] as int;
    // ▸ AlertDialog = กล่องโต้ตอบกลางจอ ใช้เพราะเป็นงานสั้นที่ไม่ต้องเปิดหน้าใหม่
    return AlertDialog(
      title: Text('จ่ายเงินสำหรับ ${widget.receipt['number']}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'ค้างจ่าย ${baht(unpaid)}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('pay-amount'),
              controller: amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'จำนวนเงินที่จ่าย (บาท)',
                prefixText: '฿ ',
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('pay-all'),
                onPressed: () => setState(() => amount.text = money(unpaid)),
                child: const Text('จ่ายทั้งหมดที่ค้าง'),
              ),
            ),
            const Text(
              'จ่ายทางไหน',
              style: TextStyle(fontSize: 15, color: muted),
            ),
            for (final c in const ['drawer', 'transfer', 'other'])
              RadioListTile<String>(
                key: Key('pay-$c'),
                contentPadding: EdgeInsets.zero,
                value: c,
                // ignore: deprecated_member_use
                groupValue: channel,
                // ignore: deprecated_member_use
                onChanged: (v) => setState(() => channel = v),
                title: Text(payChannelLabel(c)),
                subtitle: c == 'drawer'
                    ? const Text('ระบบบันทึกเงินออกจากลิ้นชักให้')
                    : null,
              ),
            TextField(
              key: const Key('pay-reference'),
              controller: reference,
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'เลขอ้างอิงการโอน (ถ้ามี)',
                counterText: '',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('pay-note'),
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
                  key: const Key('pay-error'),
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
          key: const Key('pay-save'),
          onPressed: save,
          child: const Text('บันทึกจ่ายเงิน'),
        ),
      ],
    );
  }
}
