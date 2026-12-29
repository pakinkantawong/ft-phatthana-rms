// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   จัดการบัญชีพนักงาน: ดูรายการ เพิ่ม แก้ชื่อ ตำแหน่ง และรหัสผ่าน
// │ ■ ใครใช้
// │   ผู้จัดการเท่านั้น
// │ ■ ขั้นตอนหลัก
// │   UsersPage แสดงรายการ → UserEditor (แบบฟอร์ม) → store.saveUser → โหลดรายการใหม่
// └────────────────────────────────────────────────────────────

// Manager only: the staff accounts.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../store.dart';
import 'theme.dart';

// ▸ ━━ ส่วน: หน้ารายการบัญชีพนักงาน ━━
// ▸ UsersPage เป็น StatefulWidget เพราะต้องถือ "งานโหลดรายการ" (Future) ไว้ และเปลี่ยนเป็นงานใหม่เมื่อโหลดซ้ำ
class UsersPage extends StatefulWidget {
  const UsersPage({super.key, required this.store});
  // ▸ store = ตัวกลางเรียก API
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<UsersPage> createState() => _UsersPageState();
}

// ▸ State ของหน้ารายการ
class _UsersPageState extends State<UsersPage> {
  // ▸ rows = งานโหลดรายการบัญชีที่กำลังทำหรือทำเสร็จแล้ว (Future) FutureBuilder ใช้ตัวนี้วาดจอ
  late Future<List<Json>> rows;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    rows = widget.store.users();
  }

  // ▸ เปิดแบบฟอร์มบัญชี (ส่ง user = แก้, ไม่ส่ง = เพิ่ม) แล้วโหลดรายการใหม่
  Future<void> edit([Json? user]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserEditor(store: widget.store, initial: user),
      ),
    );
    if (mounted) reload();
  }

  // ▸ โหลดรายการบัญชีใหม่
  /// Reads the list again. The body is a block on purpose: setState() refuses
  /// a callback that hands the request itself back.
  void reload() => setState(() {
    rows = widget.store.users();
  });

  // ▸ PageFrame = โครงหน้ามาตรฐานของแอป
  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'บัญชีพนักงาน',
    store: widget.store,
    bottom: FilledButton.icon(
      onPressed: () => edit(),
      icon: const Icon(Icons.person_add),
      label: const Text('เพิ่มบัญชี'),
    ),
    // ▸ FutureBuilder วาดจอตามสถานะของ Future: กำลังโหลด / ผิดพลาด / ได้ข้อมูล โดยไม่ต้องเขียนตัวแปรสถานะเอง
    child: FutureBuilder<List<Json>>(
      future: rows,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: SingleChildScrollView(
              child: LoadFailed(
                'โหลดรายชื่อพนักงานไม่ได้ กรุณาตรวจสอบการเชื่อมต่อ',
                onRetry: reload,
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            for (final u in snapshot.data!)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Panel(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 8,
                    ),
                    leading: CircleAvatar(
                      radius: 22,
                      backgroundColor: brandTint,
                      child: Icon(
                        u['role'] == 'manager'
                            ? Icons.admin_panel_settings_outlined
                            : Icons.person_outline,
                        color: brand,
                      ),
                    ),
                    title: Text(
                      '${u['name']}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      '${u['role'] == 'manager' ? 'ผู้จัดการ' : 'พนักงาน'} · รหัสพนักงาน ${u['username']}',
                      style: const TextStyle(fontSize: 15, color: muted),
                    ),
                    trailing: StatusTag(
                      u['active'] != true
                          ? 'ปิดบัญชี'
                          : u['locked'] == true
                          ? 'พักชั่วคราว'
                          : 'ใช้งาน',
                      warning: u['active'] != true || u['locked'] == true,
                    ),
                    onTap: () => edit(u),
                  ),
                ),
              ),
            const InfoNote(
              'แตะบัญชีเพื่อแก้ชื่อ ตำแหน่ง รหัสผ่าน หรือปิดบัญชี',
            ),
          ],
        );
      },
    ),
  );
}

// ▸ ━━ ส่วน: แบบฟอร์มเพิ่ม/แก้บัญชี ━━
// ▸ UserEditor เป็น StatefulWidget เพราะเป็นแบบฟอร์ม มีค่าที่พิมพ์ ตัวเลือก และสถานะกำลังบันทึก
class UserEditor extends StatefulWidget {
  const UserEditor({super.key, required this.store, this.initial});
  final PosStore store;
  // ▸ initial = บัญชีที่จะแก้ (null = เพิ่มบัญชีใหม่)
  final Json? initial;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<UserEditor> createState() => _UserEditorState();
}

// ▸ State ของแบบฟอร์ม; with FormMemory จำค่าตั้งต้นเพื่อรู้ว่ามีการแก้ที่ยังไม่บันทึกหรือไม่
class _UserEditorState extends State<UserEditor> with FormMemory {
  // ▸ ค่าทั้งหมดของฟอร์มเป็นข้อความเดียว ใช้เทียบว่ามีการแก้ที่ยังไม่บันทึก
  @override
  String get held =>
      [username.text, name.text, password.text, role, active].join('\u0001');

  // ▸ username, name, password = ตัวควบคุมช่องรหัสพนักงาน ชื่อ และรหัสผ่าน
  final username = TextEditingController(),
      name = TextEditingController(),
      password = TextEditingController();
  // ▸ role = ตำแหน่ง: 'staff' หรือ 'manager'
  String role = 'staff';
  // ▸ active = บัญชีใช้งานได้หรือไม่, saving = กำลังบันทึก, visible = แสดงรหัสผ่านเป็นตัวเลขให้เห็นหรือไม่
  bool active = true, saving = false, visible = false;
  // ▸ error = ข้อความผิดพลาด
  String? error;

  // ▸ errorAt = ข้อผิดพลาดเป็นของช่องไหน ('name' 'username' 'password'); null = จากเซิร์ฟเวอร์
  /// The field [error] is about ('name', 'username', 'password'): it is shown
  /// at that field. Null for an answer from the server, shown under the form.
  String? errorAt;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    final u = widget.initial;
    if (u != null) {
      username.text = u['username'];
      name.text = u['name'];
      role = u['role'];
      active = u['active'];
    }
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    username.dispose();
    name.dispose();
    password.dispose();
    super.dispose();
  }

  // ▸ ตรวจช่องกรอกแล้วบันทึกบัญชี
  // ▸ ↳ ขั้นตอน: ตรวจช่องกรอก → store.saveUser → ปิดหน้า
  Future<void> save() async {
    final login = cleanUsername(username.text), secret = password.text;
    String? problem, at;
    if (name.text.trim().isEmpty) {
      problem = 'กรอกชื่อที่แสดงในบิล';
      at = 'name';
    } else if (!usernameRule.hasMatch(login)) {
      problem = usernameText;
      at = 'username';
    } else if (widget.initial == null || secret.isNotEmpty) {
      problem = passwordProblem(secret, login, role == 'manager');
      at = 'password';
    }
    if (problem == null &&
        secret.isEmpty &&
        role == 'manager' &&
        widget.initial?['role'] == 'staff') {
      problem =
          'ตั้งรหัสผ่านใหม่ $managerDigits หลักขึ้นไปด้วย เมื่อเปลี่ยนเป็นผู้จัดการ';
      at = 'password';
    }
    if (problem != null) {
      setState(() {
        error = problem;
        errorAt = at;
      });
      return;
    }
    setState(() {
      saving = true;
      error = null;
      errorAt = null;
    });
    try {
      await widget.store.saveUser({
        'username': login,
        'name': name.text.trim(),
        'role': role,
        'active': active,
        if (secret.isNotEmpty) 'password': secret,
        if (widget.initial != null) 'version': widget.initial!['version'],
      }, id: widget.initial?['id']);
      if (mounted) Navigator.pop(context);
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

  // ▸ PopScope กันการกดย้อนกลับระหว่างกำลังบันทึก (canPop เป็น false) ครอบ PageFrame อีกชั้น
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: PageFrame(
      busy: saving,
      unsavedNow: () => changed,
      title: widget.initial == null ? 'เพิ่มบัญชี' : 'แก้บัญชี',
      store: widget.store,
      bottom: WhyNot(
        reason: saving ? null : saveBlocked(widget.store),
        child: FilledButton(
          onPressed: saving || widget.store.pending != null ? null : save,
          child: Text(saving ? 'กำลังบันทึก…' : 'บันทึกบัญชี'),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (widget.initial?['locked'] == true)
            const InfoNote(
              'กดรหัสผ่านผิด 5 ครั้ง รอ 5 นาที หรือตั้งรหัสผ่านใหม่เพื่อใช้บัญชีทันที',
              icon: Icons.lock_clock_outlined,
            ),
          TextField(
            key: const Key('user-name'),
            controller: name,
            enabled: !saving,
            decoration: InputDecoration(
              labelText: 'ชื่อที่แสดงในบิล',
              errorText: errorAt == 'name' ? error : null,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('user-username'),
            controller: username,
            enabled: !saving,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            decoration: InputDecoration(
              labelText: 'รหัสพนักงาน',
              helperText: 'ตัวเลข 2–6 หลัก เช่น 03 ใช้กดตอนเข้าสู่ระบบ',
              helperMaxLines: 3,
              errorText: errorAt == 'username' ? error : null,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('user-password'),
            controller: password,
            enabled: !saving,
            obscureText: !visible,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(maxDigits),
            ],
            decoration: InputDecoration(
              labelText: widget.initial == null
                  ? 'รหัสผ่าน'
                  : 'รหัสผ่านใหม่ (ไม่เปลี่ยนให้เว้นว่าง)',
              helperText:
                  'ตัวเลข ${role == 'manager' ? managerDigits : passwordDigits} หลักขึ้นไป ไม่ใช้เลขเรียงหรือเลขซ้ำ',
              helperMaxLines: 2,
              errorText: errorAt == 'password' ? error : null,
              errorMaxLines: 3,
              suffixIcon: TextButton(
                key: const Key('user-password-show'),
                onPressed: () => setState(() => visible = !visible),
                child: Text(visible ? 'ซ่อน' : 'แสดง'),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('ตำแหน่ง', style: TextStyle(fontSize: 15, color: muted)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            key: const Key('user-role'),
            segments: const [
              ButtonSegment(value: 'staff', label: Text('พนักงาน')),
              ButtonSegment(value: 'manager', label: Text('ผู้จัดการ')),
            ],
            selected: {role},
            onSelectionChanged: saving
                ? null
                : (v) => setState(() => role = v.first),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            title: const Text('ใช้งานบัญชีนี้'),
            subtitle: const Text('ปิดเมื่อคนนี้ไม่ได้ทำงานที่ร้านแล้ว'),
            value: active,
            onChanged: saving ? null : (v) => setState(() => active = v),
          ),
          const Text(
            'ถ้าเปลี่ยนรหัสผ่าน ตำแหน่ง หรือปิดบัญชี คนนั้นต้องเข้าสู่ระบบใหม่',
          ),
          if (error != null && errorAt == null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error!,
                key: const Key('user-error'),
                style: formErrorStyle,
              ),
            ),
        ],
      ),
    ),
  );
}

// ▸ ━━ ส่วน: ข้อความแจ้งเรื่องข้อมูลส่วนบุคคล (ผู้จัดการแก้ได้) ━━
/// The privacy notice (SRS T02 DR-04/DR-05): the text everyone reads once, who
/// has read the newest one, and the manager's new version. Each new version is
/// read again by everyone.
class PrivacyNoticePage extends StatefulWidget {
  const PrivacyNoticePage({super.key, required this.store});
  final PosStore store;
  @override
  State<PrivacyNoticePage> createState() => _PrivacyNoticePageState();
}

class _PrivacyNoticePageState extends State<PrivacyNoticePage> {
  final body = TextEditingController();
  late Future<Json> data = load();
  bool saving = false;

  Future<Json> load() async {
    final d = await widget.store.privacyHistory();
    final rows = (d['rows'] as List).cast<Map>();
    if (rows.isNotEmpty && body.text.isEmpty) {
      body.text = '${rows.first['body']}';
    }
    return d;
  }

  @override
  void dispose() {
    body.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (body.text.trim().length < 20) {
      toast(context, 'พิมพ์ข้อความอย่างน้อย 20 ตัวอักษร');
      return;
    }
    setState(() => saving = true);
    try {
      await widget.store.savePrivacy(body.text.trim());
      if (!mounted) return;
      toast(
        context,
        'บันทึกฉบับใหม่แล้ว ทุกคนจะเห็นข้อความนี้เมื่อเข้าสู่ระบบครั้งถัดไป',
      );
      setState(() => data = load());
    } catch (e) {
      if (mounted) toast(context, e);
    }
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'ข้อความเรื่องข้อมูลส่วนบุคคล',
    store: widget.store,
    busy: saving,
    bottom: FilledButton.icon(
      key: const Key('privacy-save'),
      onPressed: saving ? null : save,
      icon: const Icon(Icons.save_outlined),
      label: const Text('บันทึกเป็นฉบับใหม่'),
    ),
    child: FutureBuilder<Json>(
      future: data,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(
            child: LoadFailed(
              '${snap.error}',
              onRetry: () => setState(() => data = load()),
            ),
          );
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final rows = (snap.data!['rows'] as List).cast<Map>();
        final acks = (snap.data!['acks'] as List).cast<Map>();
        final newest = rows.isEmpty ? null : rows.first['version'];
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const InfoNote(
              'ทุกคนต้องอ่านและกดรับทราบ หากแก้ข้อความ ทุกคนต้องกดรับทราบอีกครั้ง',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('privacy-editor'),
              controller: body,
              minLines: 8,
              maxLines: 20,
              maxLength: 4000,
              decoration: const InputDecoration(labelText: 'ข้อความ'),
            ),
            const SectionLabel('ใครรับทราบฉบับล่าสุดแล้ว'),
            for (final u in acks)
              Text(
                '${u['name']} · '
                '${u['privacy_version'] == newest ? 'รับทราบแล้ว ${dateLabel('${u['privacy_ack_at']}')}' : 'ยังไม่รับทราบฉบับล่าสุด'}',
                style: const TextStyle(fontSize: 16),
              ),
            const SectionLabel('ฉบับก่อนหน้า'),
            for (final r in rows)
              Text(
                'ฉบับที่ ${r['version']} · ${dateLabel('${r['created_at']}')}'
                '${r['created_by'] == null ? ' · ข้อความตั้งต้นของระบบ' : ' · ${r['created_by']}'}',
                style: const TextStyle(fontSize: 15),
              ),
          ],
        );
      },
    ),
  );
}
