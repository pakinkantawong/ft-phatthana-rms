// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ตรวจนับสต็อก: เลือกสิ่งที่จะนับ กรอกจำนวนที่นับได้ แล้วให้ผู้จัดการอนุมัติส่วนต่าง
// │ ■ ใครใช้
// │   พนักงานนับและส่ง | ผู้จัดการอนุมัติ
// │ ■ ขั้นตอนหลัก
// │   เริ่มรอบ (สินค้าที่นับถูกพักไว้) → กรอกจำนวนที่นับได้ → ส่ง → ผู้จัดการอนุมัติส่วนต่าง
// └────────────────────────────────────────────────────────────

// Stock counts: choosing what to count, entering what was found, approving the difference.
part of '../operations.dart';

// ▸ ━━ ส่วน: หน้ารายการรอบนับ ━━
// ▸ CountsPage เป็น StatelessWidget: รายการรอบนับถูกโหลดและเก็บโดย Loader ข้างใน ตัวหน้าไม่ต้องเก็บค่า
class CountsPage extends StatelessWidget {
  const CountsPage({super.key, required this.store});
  final PosStore store;

  // ▸ ผู้จัดการเริ่มนับทั้งร้าน: เลือกที่เก็บ แล้วระบบแบ่งเป็นกองตามบริษัท
  /// The manager counts the whole shop at a place: the system splits it into
  /// parts by company, and each person takes a part.
  Future<void> startRound(BuildContext context) async {
    final where = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('นับทั้งร้านที่ไหน'),
        children: [
          for (final (value, words) in const [
            ('shelf', 'เชลฟ์ (หน้าร้าน)'),
            ('box', 'กล่อง (ห้องเก็บของ)'),
          ])
            SimpleDialogOption(
              key: Key('round-$value'),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              onPressed: () => Navigator.pop(c, value),
              child: Text(words, style: const TextStyle(fontSize: 18)),
            ),
        ],
      ),
    );
    if (where == null || !context.mounted) return;
    try {
      final r = await store.command('/api/counts/round', {'location': where});
      if (!context.mounted) return;
      final parts = (r['parts'] as List).cast<Json>();
      final items = parts.fold<int>(0, (a, p) => a + (p['items'] as int));
      toast(
        context,
        'เริ่มนับทั้งร้านที่${place(where)} แบ่งเป็น ${parts.length} กอง รวม ${grouped(items)} รายการ'
        '${(r['skipped'] as int) > 0 ? ' (ข้าม ${r['skipped']} รายการที่อยู่ในรอบนับอื่น)' : ''}',
      );
    } catch (e) {
      if (context.mounted) toast(context, e);
    }
  }

  // ▸ อนุมัติทุกกองที่ส่งแล้วของรอบนับทั้งร้านด้วยเหตุผลเดียว
  Future<void> approveRound(BuildContext context, String round) async {
    final reason = await askReason(
      context,
      'เหตุผลการปรับยอดทั้งรอบ',
      action: 'อนุมัติปรับยอด',
    );
    if (reason == null || !context.mounted) return;
    try {
      final r = await store.command('/api/counts/round/$round/approve', {
        'reason': reason,
      });
      if (context.mounted) {
        toast(context, 'อนุมัติแล้ว ${(r['approved'] as List).length} กอง');
      }
    } catch (e) {
      if (context.mounted) toast(context, e);
    }
  }

  // ▸ แผงของรอบนับทั้งร้าน: ความคืบหน้า ปุ่มอนุมัติทั้งรอบ และกองทั้งหมด
  Widget _round(BuildContext context, List<Json> parts) {
    final first = parts.first;
    int n(String status) => parts.where((k) => k['status'] == status).length;
    final sent = n('submitted'), done = n('approved');
    return Padding(
      key: Key('round-${first['round_id']}'),
      padding: const EdgeInsets.only(bottom: 16),
      child: Panel(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'นับทั้งร้าน · ${place(first['location'])} · ${dateLabel(first['created_at'])}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            Text(
              'ส่งผลแล้ว ${sent + done} จาก ${parts.length} กอง'
              '${done > 0 ? ' · อนุมัติแล้ว $done กอง' : ''}',
              style: const TextStyle(color: muted),
            ),
            if (store.manager && sent > 0)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: FilledButton(
                  key: Key('approve-round-${first['round_id']}'),
                  onPressed: () =>
                      approveRound(context, '${first['round_id']}'),
                  child: Text('อนุมัติทั้งรอบ (ส่งแล้ว $sent กอง)'),
                ),
              ),
            for (final k in parts)
              ListTile(
                key: Key('part-${k['id']}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text('${k['part_label']}'),
                subtitle: Text(
                  '${k['item_count'] ?? (k['items'] as List).length} รายการ · '
                  '${k['claimed_name'] ?? 'ยังไม่มีคนรับ'}',
                ),
                trailing: StatusChip(k['status']),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CountPage(store: store, count: k),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'ตรวจนับสินค้า',
    store: store,
    bottom: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (store.manager) ...[
          OutlinedButton.icon(
            key: const Key('start-round'),
            onPressed: () => startRound(context),
            icon: const Icon(Icons.storefront_outlined),
            label: const Text('นับทั้งร้าน (แยกกองตามบริษัท)'),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton.icon(
          key: const Key('start-count'),
          onPressed: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => CountStartPage(store: store)),
            );
          },
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('เริ่มนับรอบใหม่'),
        ),
      ],
    ),
    // ▸ ListenableBuilder วาดใหม่ทุกครั้งที่ store แจ้งว่าข้อมูลเปลี่ยน (เช่น มีรอบนับใหม่จากเครื่องอื่น)
    child: ListenableBuilder(
      listenable: store,
      builder: (_, _) => Loader<List<Json>>(
        key: ValueKey(store.data),
        load: () => store.counts(),
        builder: (context, list, _) {
          // The parts of a whole-shop round together, where its newest part
          // would be.
          final rounds = <String, List<Json>>{};
          for (final k in list) {
            if (k['round_id'] != null) {
              rounds.putIfAbsent('${k['round_id']}', () => []).add(k);
            }
          }
          final shown = <String>{};
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                'นับได้ระหว่างเปิดร้าน ขายต่อได้ตามปกติ ระบบเทียบกับยอด ณ เวลาที่กรอกแต่ละรายการ',
                style: TextStyle(color: muted, fontSize: 14),
              ),
              const SizedBox(height: 12),
              if (list.isEmpty)
                const EmptyState(
                  'ยังไม่มีรอบตรวจนับ',
                  'กดเริ่มนับรอบใหม่ด้านล่าง',
                ),
              for (final k in list)
                if (k['round_id'] == null)
                  Card(
                    child: ListTile(
                      title: Text('${k['number']} · ${place(k['location'])}'),
                      subtitle: Text(
                        '${(k['items'] as List).length} รายการ · ${k['created_name']} · ${dateLabel(k['created_at'])}',
                      ),
                      trailing: StatusChip(k['status']),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => CountPage(store: store, count: k),
                        ),
                      ),
                    ),
                  )
                else if (shown.add('${k['round_id']}'))
                  _round(
                    context,
                    [...rounds['${k['round_id']}']!]..sort(
                      (a, b) =>
                          '${a['part_label']}'.compareTo('${b['part_label']}'),
                    ),
                  ),
            ],
          );
        },
      ),
    ),
  );
}

// ▸ ━━ ส่วน: หน้าเริ่มรอบนับ (เลือกสินค้า) ━━
// ▸ CountStartPage เป็น StatefulWidget: เก็บตำแหน่งที่นับ คำค้น และชุดสินค้าที่เลือก
class CountStartPage extends StatefulWidget {
  const CountStartPage({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<CountStartPage> createState() => _CountStartPageState();
}

class _CountStartPageState extends State<CountStartPage> {
  // ▸ location = นับที่เชลฟ์หรือกล่อง, query = คำค้นหาสินค้า
  String location = 'shelf', query = '';
  // ▸ picked = รหัสสินค้าที่เลือกจะนับ (Set ไม่มีตัวซ้ำ)
  final picked = <String>{};
  // ▸ open = รุ่นสินค้าที่กางรายการไซซ์อยู่
  final open = <String>{};
  // ▸ saving = กำลังส่งคำสั่งอยู่หรือไม่
  bool saving = false;

  // ▸ เริ่มรอบนับ
  // ▸ ↳ ส่ง POST /api/counts (ที่เก็บ และสินค้าที่เลือก) → เปิดหน้ารอบนับที่ได้กลับมา
  Future<void> start() async {
    setState(() => saving = true);
    try {
      final k = await widget.store.command('/api/counts', {
        'location': location,
        'items': picked.toList(),
      });
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => CountPage(store: widget.store, count: k),
        ),
      );
    } catch (e) {
      if (mounted) toast(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  // ▸ สร้างการ์ดของหนึ่งรุ่นสินค้า
  Widget _model(String key, List<Json> group) {
    // A SKU in another open count at this place is refused, and named, when
    // the count is started.
    final ids = [for (final p in group) p['id'] as String];
    final n = ids.where(picked.contains).length;
    final expanded = open.contains(key);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Panel(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          children: [
            Row(
              children: [
                // ▸ Checkbox แบบ tristate มีสามสถานะ: ไม่เลือก / เลือกทั้งหมด / เลือกบางไซซ์ (null)
                Checkbox(
                  key: Key('model-$key'),
                  tristate: true,
                  value: n == 0
                      ? false
                      : n == ids.length
                      ? true
                      : null,
                  onChanged: ids.isEmpty
                      ? null
                      : (_) => setState(
                          () => n == ids.length
                              ? picked.removeAll(ids)
                              : picked.addAll(ids),
                        ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        modelName(group.first),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        dotted([
                          if (group.length == 1)
                            variantLabel(group.first, word: false)
                          else if (n == 0)
                            '${group.length} สี/ไซซ์'
                          else
                            'เลือก $n จาก ${group.length} สี/ไซซ์',
                        ]),
                        style: const TextStyle(color: muted, fontSize: 15),
                      ),
                    ],
                  ),
                ),
                if (group.length > 1)
                  TextButton.icon(
                    onPressed: () => setState(
                      () => expanded ? open.remove(key) : open.add(key),
                    ),
                    icon: Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                    ),
                    label: Text(expanded ? 'ซ่อนไซซ์' : 'เลือกบางไซซ์'),
                  ),
              ],
            ),
            if (expanded)
              for (final p in group)
                CheckboxListTile(
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: const EdgeInsets.only(left: 24),
                  value: picked.contains(p['id']),
                  onChanged: (v) => setState(
                    () => v == true
                        ? picked.add(p['id'])
                        : picked.remove(p['id']),
                  ),
                  title: Text(variantOrName(p)),
                ),
          ],
        ),
      ),
    );
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final groups = <String, List<Json>>{};
    for (final p in widget.store.products) {
      if ('${p['id']} ${p['name']} ${p['supplier'] ?? ''} ${p['color']} ${p['size']}'
          .toLowerCase()
          .contains(query.toLowerCase())) {
        groups.putIfAbsent('${p['model_id'] ?? p['name']}', () => []).add(p);
      }
    }
    final shown = [
      for (final g in groups.values)
        for (final p in g) p['id'] as String,
    ];
    return PageFrame(
      busy: saving,
      title: 'เลือกสินค้าที่จะนับ',
      help: 'ตรวจนับสินค้า',
      store: widget.store,
      bottom: WhyNot(
        reason: !saving && picked.isEmpty
            ? 'แตะเลือกสินค้าที่จะนับก่อน อย่างน้อยหนึ่งรายการ'
            : null,
        child: FilledButton(
          key: const Key('begin-count'),
          onPressed: saving || picked.isEmpty ? null : start,
          child: Text('เริ่มนับ ${picked.length} รายการที่${place(location)}'),
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: SizedBox(
              width: double.infinity,
              child: LocationToggle(
                value: location,
                onChanged: (v) => setState(() => location = v),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              onChanged: (v) => setState(() => query = v.trim()),
              decoration: const InputDecoration(
                hintText: 'ค้นหาสินค้า',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                TextButton(
                  key: const Key('pick-all'),
                  onPressed: shown.isEmpty
                      ? null
                      : () => setState(() => picked.addAll(shown)),
                  child: const Text('เลือกทั้งหมด'),
                ),
                TextButton(
                  onPressed: picked.isEmpty
                      ? null
                      : () => setState(picked.clear),
                  child: const Text('ล้าง'),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 12),
              children: [
                for (final g in groups.entries) _model(g.key, g.value),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ▸ ━━ ส่วน: หน้ารอบนับ — กรอก ส่ง อนุมัติ ━━
// ▸ CountPage เป็น StatefulWidget: เก็บช่องกรอกของทุกสินค้า สถานะการส่ง และร่างที่จำไว้ในเครื่อง
class CountPage extends StatefulWidget {
  const CountPage({super.key, required this.store, required this.count});
  final PosStore store;
  final Json count;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<CountPage> createState() => _CountPageState();
}

class _CountPageState extends State<CountPage> {
  // ▸ k = ข้อมูลของรอบนับนี้ (อัปเดตทุกครั้งที่เซิร์ฟเวอร์ตอบ)
  late Json k = widget.count;
  // ▸ inputs = ตัวควบคุมช่องกรอกของแต่ละสินค้า (รหัสสินค้า → ช่องกรอก)
  late final inputs = {
    for (final i in (k['items'] as List).cast<Json>())
      i['id'] as String: TextEditingController(
        text: i['counted'] == null ? '' : '${i['counted']}',
      ),
  };
  bool saving = false;

  // ▸ restored = จำนวนช่องที่เติมกลับจากร่างที่จำไว้ในเครื่อง
  /// How many numbers were put back from the draft kept on this phone.
  int restored = 0;

  // ▸ asked = เคยกดส่งทั้งที่ยังกรอกไม่ครบหรือยัง (จากนั้นช่องที่ผิดจะแสดงข้อความ)
  /// Sending was tried with something missing: from then on every field that
  /// is empty or not a number says so.
  bool asked = false;

  // ▸ only = ให้แสดงเฉพาะสินค้าชุดนี้ (ที่ยังไม่กรอก); null = แสดงทั้งหมด
  /// After such a try, only these items are listed, so the ones still to
  /// fill are not looked for among the rest; null lists them all.
  Set<String>? only;
  // ▸ scroll = ตัวควบคุมการเลื่อนของรายการ ใช้เลื่อนกลับขึ้นบนสุด
  final scroll = ScrollController();
  // ▸ _discarded = ผู้ใช้เลือกทิ้งร่างแล้ว, _lookedForDraft = ดูร่างในเครื่องแล้ว, _kept = ร่างที่บันทึกล่าสุด (กันบันทึกซ้ำ)
  bool _discarded = false;
  bool _lookedForDraft = false;
  String _kept = '{}';
  // ▸ ชื่อของร่างรอบนับนี้ในเครื่อง
  String get _draft => 'count_${k['id']}';
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ รอบนี้เป็นของเราหรือไม่ (เราเริ่ม หรือเป็นผู้จัดการ)
  bool get mine => k['created_by'] == s.user?['id'] || s.manager;
  // คำขอที่ผู้จัดการเริ่ม พนักงานทุกคนส่งผลนับได้
  // A part of a whole-shop round is counted by whoever took it.
  bool get canCount =>
      (mine || k['created_role'] == 'manager') &&
      (k['round_id'] == null || k['claimed_by'] == s.user?['id']);

  // ▸ กองของรอบนับทั้งร้านที่ยังไม่มีคนรับ
  bool get unclaimed =>
      k['round_id'] != null &&
      k['claimed_by'] == null &&
      k['status'] == 'counting';

  // ▸ countedAt = เวลาที่กรอกตัวเลขของแต่ละรายการล่าสุด (มิลลิวินาที)
  /// When each number was last typed or scanned. The system compares it
  /// with what it held at that moment, so goods sold after they were counted
  /// are not taken as missing.
  final countedAt = <String, int>{};
  void _touched(String id) {
    countedAt[id] = DateTime.now().millisecondsSinceEpoch;
    _keepTimes();
  }

  String get _timesDraft => 'count_${k['id']}_at';
  void _keepTimes() {
    if (_discarded || k['status'] != 'counting') return;
    unawaited(
      s.saveDraft(_timesDraft, countedAt.isEmpty ? null : {...countedAt}),
    );
  }

  Json? _snapshot;
  int _latestGeneration = 0;
  String? _syncProblem;
  void _shopChanged() {
    if (identical(_snapshot, s.data)) return;
    _snapshot = s.data;
    unawaited(_loadLatest());
  }

  Future<void> _loadLatest() async {
    if (!mounted || s.user == null) return;
    final generation = ++_latestGeneration;
    final owner = s.user?['id'];
    try {
      final latest = await s.read('/api/counts/${k['id']}');
      if (!mounted ||
          generation != _latestGeneration ||
          owner != s.user?['id'] ||
          latest['id'] != k['id']) {
        return;
      }
      setState(() {
        k = latest;
        _syncProblem = null;
        if (k['status'] != 'counting') {
          for (final item in (k['items'] as List).cast<Json>()) {
            if (item['counted'] != null) {
              inputs[item['id']]?.text = '${item['counted']}';
            }
          }
        }
      });
      if (k['status'] != 'counting') unawaited(s.saveDraft(_draft, null));
    } catch (e) {
      if (mounted &&
          generation == _latestGeneration &&
          owner == s.user?['id']) {
        setState(() => _syncProblem = '$e');
      }
    }
  }

  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    _snapshot = s.data;
    s.addListener(_shopChanged);
    _bringBack();
    unawaited(_loadLatest());
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    s.removeListener(_shopChanged);
    _latestGeneration++;
    for (final c in inputs.values) {
      c.dispose();
    }
    scroll.dispose();
    super.dispose();
  }

  // ▸ เหตุผลที่สินค้านี้ยังส่งไม่ได้ (null = ได้)
  /// Why this item cannot be sent yet, or null.
  String? wrong(String id) {
    final text = inputs[id]!.text.trim();
    if (text.isEmpty) return 'ยังไม่ได้กรอก';
    final v = int.tryParse(text);
    if (v == null || v < 0) return 'ใส่ตัวเลข 0 ขึ้นไป';
    return v > 99999 ? 'นับได้สูงสุด 99,999 ชิ้น' : null;
  }

  // ▸ รหัสของสินค้าที่ยังกรอกไม่ถูก
  List<String> get missing => [
    for (final id in inputs.keys)
      if (wrong(id) != null) id,
  ];

  // ▸ เติมตัวเลขจากร่างในเครื่องลงในช่องที่ยังว่าง
  // ▸ ↳ เรียกเมื่อ: เปิดหน้า | รอบที่ไม่ได้เปิดอยู่แล้วจะไม่มีร่าง
  /// Puts back the numbers typed before the app was closed, into the fields
  /// that are still empty. A count that is no longer open keeps no draft.
  Future<void> _bringBack() async {
    if (k['status'] != 'counting') {
      _lookedForDraft = true;
      return s.saveDraft(_draft, null);
    }
    final draft = await s.savedDraft(_draft);
    final times = await s.savedDraft(_timesDraft);
    if (times is Map) {
      for (final e in times.entries) {
        if (e.value is int) countedAt['${e.key}'] = e.value as int;
      }
    }
    _lookedForDraft = true;
    if (!mounted || k['status'] != 'counting' || draft is! Map) return;
    var back = 0;
    for (final e in draft.entries) {
      final field = inputs['${e.key}'];
      if (field != null && field.text.trim().isEmpty && '${e.value}' != '') {
        field.text = '${e.value}';
        back++;
      }
    }
    if (back > 0) setState(() => restored = back);
  }

  // ▸ บันทึกสิ่งที่พิมพ์ลงเครื่องเมื่อมีการเปลี่ยน
  /// Keeps what is typed so far on the phone, whenever it changes.
  void _keep() {
    if (!_lookedForDraft || _discarded || k['status'] != 'counting') return;
    final typed = {
      for (final e in inputs.entries)
        if (e.value.text.trim().isNotEmpty) e.key: e.value.text.trim(),
    };
    final now = jsonEncode(typed);
    if (now == _kept) return;
    _kept = now;
    unawaited(s.saveDraft(_draft, typed.isEmpty ? null : typed));
  }

  // ▸ ส่งคำสั่งของรอบนับ แล้วอัปเดตข้อมูลรอบ
  Future<void> run(String path, [Json body = const {}]) async {
    setState(() => saving = true);
    try {
      final r = await s.command(path, body);
      // Sent or cancelled: the draft has done its job.
      if (r['status'] != 'counting') {
        unawaited(s.saveDraft(_draft, null));
        unawaited(s.saveDraft(_timesDraft, null));
      }
      if (mounted) {
        _latestGeneration++;
        setState(() => k = r);
      }
    } catch (e) {
      if (mounted) toast(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  // ▸ ส่งผลนับให้ผู้จัดการ
  // ▸ ↳ ถ้ายังกรอกไม่ครบ จะไม่ส่ง แต่แสดงเฉพาะรายการที่ขาดจากด้านบนของหน้า
  Future<void> submit() async {
    // Not everything is counted: the page lists what is missing, from the
    // top, instead of leaving the person to look for it.
    if (missing.isNotEmpty) {
      setState(() {
        asked = true;
        only = missing.toSet();
      });
      if (scroll.hasClients) scroll.jumpTo(0);
      return;
    }
    final counted = {
      for (final e in inputs.entries) e.key: int.parse(e.value.text.trim()),
    };
    final now = DateTime.now().millisecondsSinceEpoch;
    await run('/api/counts/${k['id']}/submit', {
      'counted': counted,
      'ages': {
        for (final e in countedAt.entries)
          if (inputs.containsKey(e.key))
            e.key: (now - e.value).clamp(0, 7 * 24 * 3600 * 1000),
      },
    });
  }

  // ▸ สินค้าในร้านของรายการนับ (null ถ้าสินค้าถูกลบไปแล้ว)
  Json? _productOf(Json i) =>
      s.products.where((p) => p['id'] == i['id']).firstOrNull;

  // ▸ รายการที่แสดง จัดกลุ่มตามรุ่น เรียงไซซ์จากเล็กไปใหญ่
  /// The items shown, the sizes of one product together, small to large.
  List<List<Json>> _groups(List<Json> items, String status) {
    final by = <String, List<Json>>{};
    for (final i in items) {
      if (status == 'counting' &&
          only != null &&
          missing.isNotEmpty &&
          !only!.contains(i['id'])) {
        continue;
      }
      by
          .putIfAbsent('${_productOf(i)?['model_id'] ?? i['id']}', () => [])
          .add(i);
    }
    return [for (final g in by.values) g..sort(compareVariants)];
  }

  // ▸ สแกนนับทีละชิ้น: ทุกครั้งที่สแกน ช่องของสินค้านั้นเพิ่ม 1 (ไม่แสดงยอดในระบบ)
  /// Counting by scanning one piece after another: each scan adds one to
  /// that item's number. What the system holds stays hidden, as when typing.
  Future<void> scanCount() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await scanMany(
      context,
      hint: 'สแกนป้ายทีละชิ้น ทุกครั้งที่สแกนจะนับเพิ่ม 1 ชิ้น',
      onCode: (code) async {
        final chosen = s.scannedProduct(code);
        if (chosen == null || !inputs.containsKey(chosen['id'])) {
          return (
            message: chosen == null
                ? 'ไม่พบสินค้าของป้ายนี้'
                : 'สินค้านี้ไม่อยู่ในรอบนับนี้',
            ok: false,
          );
        }
        final id = '${chosen['id']}';
        final field = inputs[id]!;
        final now = (int.tryParse(field.text.trim()) ?? 0) + 1;
        if (now > 99999) {
          return (message: 'นับได้สูงสุด 99,999 ชิ้น', ok: false);
        }
        setState(() => field.text = '$now');
        _touched(id);
        return (
          message: '${productLabel(chosen)} · นับได้ $now ชิ้น',
          ok: true,
        );
      },
    );
  }

  // ▸ แถวของสินค้าหนึ่งรายการในรอบนับ (ในกลุ่มรุ่นแสดงแค่สี/ไซซ์)
  /// One item of the count; under its product's heading it is named by
  /// its colour and size alone.
  Widget _item(Json i, String status, bool inGroup) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Panel(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  inGroup ? variantOrName(i) : skuLabel(i),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (status != 'counting')
                  Text(
                    'ในระบบ ${i['system']} · นับได้ ${i['counted']} · ต่างกัน ${_signed((i['counted'] as int) - (i['system'] as int))}',
                    style: const TextStyle(color: muted, fontSize: 14),
                  ),
                // Not filled in and "counted none" are different
                // answers; say which one this line is.
                if (status == 'counting' && canCount)
                  Text(
                    inputs[i['id']]!.text.trim().isEmpty
                        ? 'ยังไม่ได้กรอก'
                        : 'นับได้ ${inputs[i['id']]!.text.trim()} ชิ้น',
                    key: Key('count-state-${i['id']}'),
                    style: TextStyle(
                      fontSize: 14,
                      color: inputs[i['id']]!.text.trim().isEmpty
                          ? amber
                          : green,
                    ),
                  ),
              ],
            ),
          ),
          if (status == 'counting' && canCount)
            SizedBox(
              width: 132,
              child: TextField(
                key: Key('count-${i['id']}'),
                controller: inputs[i['id']],
                keyboardType: TextInputType.number,
                textInputAction: i == (k['items'] as List).last
                    ? TextInputAction.done
                    : TextInputAction.next,
                textAlign: TextAlign.center,
                onChanged: (_) {
                  _touched('${i['id']}');
                  setState(() {});
                },
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
                // A drawn box, a label and a unit: on a white card
                // the plain field looked like a line of text.
                decoration: InputDecoration(
                  labelText: 'จำนวนที่นับได้',
                  errorText: asked ? wrong('${i['id']}') : null,
                  suffixText: 'ชิ้น',
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final items = (k['items'] as List).cast<Json>();
    final status = k['status'] as String;
    _keep();
    // ▸ PageFrame พร้อมตัวเลือก unsaved/onDiscardDraft/step: เตือนก่อนออกเมื่อมีตัวเลขที่ยังไม่ส่ง และแสดงขั้นของงาน
    return PageFrame(
      busy: saving,
      unsaved:
          inputs.values.any((c) => c.text.trim().isNotEmpty) &&
          status == 'counting' &&
          canCount,
      // The numbers typed are kept on this phone until they are sent.
      onDiscardDraft: status == 'counting' && canCount
          ? () {
              _discarded = true;
              unawaited(s.saveDraft(_draft, null));
              unawaited(s.saveDraft(_timesDraft, null));
            }
          : null,
      saves: ['/api/counts/${k['id']}/'],
      onPendingSaved: (r) {
        if (r['status'] != 'counting') {
          unawaited(s.saveDraft(_draft, null));
          unawaited(s.saveDraft(_timesDraft, null));
        }
        _latestGeneration++;
        setState(() => k = r);
      },
      title: k['part_label'] != null
          ? '${k['part_label']} · ${place(k['location'])}'
          : '${k['number']} · ${place(k['location'])}',
      help: 'ตรวจนับสินค้า',
      store: s,
      step: const {'counting': 0, 'submitted': 1, 'approved': 2}[status],
      bottom: status == 'counting' && canCount
          ? Row(
              children: [
                if (mine)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: saving
                          ? null
                          : () async {
                              if (await confirmAction(
                                context,
                                'ยกเลิกรอบนับ?',
                                'สินค้าจะกลับมาขายได้ ยอดในระบบไม่เปลี่ยน',
                                action: 'ยกเลิกรอบนับ',
                                back: 'ไม่ยกเลิก นับต่อ',
                              )) {
                                await run('/api/counts/${k['id']}/cancel');
                              }
                            },
                      child: const Text('ยกเลิกรอบ'),
                    ),
                  ),
                if (mine) const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const Key('submit-count'),
                    onPressed: saving ? null : submit,
                    child: Text(
                      'ส่งผลนับ ${inputs.values.where((c) => c.text.trim().isNotEmpty).length}/${inputs.length}',
                    ),
                  ),
                ),
              ],
            )
          : status == 'submitted' && s.manager
          ? Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: saving
                        ? null
                        : () async {
                            final r = await askReason(
                              context,
                              'ไม่อนุมัติการปรับยอด',
                              action: 'ไม่อนุมัติ',
                            );
                            if (r != null) {
                              await run('/api/counts/${k['id']}/reject', {
                                'reason': r,
                              });
                            }
                          },
                    child: const Text('ไม่อนุมัติ'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    key: const Key('approve-count'),
                    onPressed: saving
                        ? null
                        : () async {
                            final r = await askReason(
                              context,
                              'เหตุผลการปรับยอด',
                              action: 'อนุมัติปรับยอด',
                            );
                            if (r != null) {
                              await run('/api/counts/${k['id']}/approve', {
                                'reason': r,
                              });
                            }
                          },
                    child: const Text('อนุมัติปรับยอด'),
                  ),
                ),
              ],
            )
          : null,
      child: ListView(
        controller: scroll,
        padding: const EdgeInsets.all(20),
        children: [
          if (_syncProblem != null) ...[
            InfoNote('อัปเดตรอบนับไม่สำเร็จ: $_syncProblem'),
            TextButton(
              onPressed: _loadLatest,
              child: const Text('โหลดรอบนับใหม่'),
            ),
          ],
          if (status != 'counting')
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Panel(
                key: const Key('count-discrepancy'),
                child: Text(
                  countDiscrepancy((k['items'] as List?) ?? const []),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          if (status == 'counting' && asked && missing.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Panel(
                key: const Key('count-missing'),
                color: warningTint,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ยังส่งผลนับไม่ได้: เหลือ ${missing.length} จาก ${inputs.length} รายการที่ยังไม่ได้กรอกหรือกรอกผิด',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      only == null
                          ? 'ช่องที่ต้องแก้มีข้อความสีแดงกำกับ'
                          : 'ด้านล่างแสดงเฉพาะรายการที่ต้องกรอก ของหมดให้ใส่ 0',
                      style: const TextStyle(fontSize: 15),
                    ),
                    TextButton(
                      key: Key(
                        only == null ? 'count-show-missing' : 'count-show-all',
                      ),
                      onPressed: () => setState(
                        () => only = only == null ? missing.toSet() : null,
                      ),
                      child: Text(
                        only == null ? 'ดูรายการที่ยังไม่กรอก' : 'ดูทุกรายการ',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${k['created_name']} · ${dateLabel(k['created_at'])}',
                  style: const TextStyle(color: muted),
                ),
              ),
              StatusChip(status),
            ],
          ),
          if (k['decision_reason'] != null)
            Text('เหตุผล: ${k['decision_reason']}'),
          const SizedBox(height: 12),
          if (status == 'counting')
            const Text(
              'นับของจริงแล้วกรอกจำนวนที่นับได้ให้ครบทุกรายการ ตัวเลขที่กรอกจะเก็บไว้ในเครื่องนี้จนกว่าจะส่ง',
              style: TextStyle(color: muted, fontSize: 14),
            ),
          if (status == 'counting' && restored > 0)
            InfoNote(
              'นำตัวเลขที่กรอกค้างไว้กลับมาให้แล้ว $restored รายการ ตรวจอีกครั้งก่อนส่ง',
              key: const Key('count-restored'),
              icon: Icons.restore,
            ),
          if (unclaimed)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: FilledButton.icon(
                key: const Key('count-claim'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                ),
                onPressed: saving
                    ? null
                    : () => run('/api/counts/${k['id']}/claim'),
                icon: const Icon(Icons.pan_tool_alt_outlined),
                label: const Text('รับนับกองนี้'),
              ),
            )
          else if (k['round_id'] != null &&
              status == 'counting' &&
              k['claimed_by'] != s.user?['id'])
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: InfoNote(
                '${k['claimed_name']} กำลังนับกองนี้',
                key: const Key('count-claimed'),
              ),
            ),
          if (status == 'counting' && canCount)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: OutlinedButton.icon(
                key: const Key('count-scan'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                ),
                onPressed: saving ? null : scanCount,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('สแกนนับทีละชิ้น (+1)'),
              ),
            ),
          for (final g in _groups(items, status)) ...[
            // The sizes of one product under one heading, small to large.
            if (g.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: Text(
                  modelName(_productOf(g.first) ?? g.first),
                  key: Key('count-model-${g.first['id']}'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            for (final i in g) _item(i, status, g.length > 1),
          ],
        ],
      ),
    );
  }
}

// ▸ จำนวนพร้อมเครื่องหมาย + เมื่อเป็นบวก
String _signed(int v) => v > 0 ? '+$v' : '$v';

// ▸ ความคลาดเคลื่อนของรอบนับ (SRS T02 FR-03.08)
// ▸ ↳ ผลรวมของ |นับได้ − ในระบบ| ÷ ผลรวมที่นับได้ × 100 ถ้านับได้รวม 0 ชิ้น ไม่มีตัวหาร จึงบอกเป็นจำนวนชิ้น
/// How far a count is from the records (FR-03.08): the sum of the
/// differences over the sum counted, as a percentage. With nothing counted
/// there is no divisor, so the difference is said in pieces.
String countDiscrepancy(List items) {
  var off = 0, counted = 0;
  for (final i in items.cast<Map>()) {
    final c = i['counted'], sys = i['system'];
    if (c is! int || sys is! int) continue;
    off += (c - sys).abs();
    counted += c;
  }
  if (counted == 0) {
    return off == 0
        ? 'คลาดเคลื่อน 0 ชิ้น'
        : 'นับได้รวม 0 ชิ้น คิดเป็นร้อยละไม่ได้ · ต่างจากระบบ $off ชิ้น';
  }
  return 'คลาดเคลื่อน ${(off * 100 / counted).toStringAsFixed(1)}% (ต่างกัน $off ชิ้น จากที่นับได้ $counted ชิ้น)';
}

// ---------------------------------------------------------------- Approvals
