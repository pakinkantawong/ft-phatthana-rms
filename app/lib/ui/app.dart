// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   โครงของแอป: หน้าเข้าสู่ระบบ แท็บหลักสี่แท็บ และหน้า "งานร้าน" ที่รวมเมนูของงานอื่น
// │ ■ ใครใช้
// │   ทุกคน เมนูบางรายการแสดงเฉพาะผู้จัดการ
// │ ■ ขั้นตอนหลัก
// │   PosApp เลือกหน้า: ยังไม่เข้าสู่ระบบ → LoginPage, เข้าแล้ว → Workspace (แท็บ)
// │   Workspace ฟังการเปลี่ยนของ store และสถานะแอป (ด้านหน้า/พับ) เพื่อต่อหรือหยุดการเชื่อมต่อสด
// └────────────────────────────────────────────────────────────

// The frame of the app: the sign-in page, the four tabs, and the shop-jobs page.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';

import '../store.dart';
import 'suppliers.dart';
import 'theme.dart';
import 'selling.dart';
import 'inventory.dart';
import 'checkout.dart';
import 'reports.dart';
import 'admin.dart';
import 'operations.dart';
import 'labels.dart';
import 'qr_pay.dart';
import 'insights.dart';

// ▸ ━━ ส่วน: ตัวแอป (เลือกหน้าเข้าสู่ระบบหรือหน้าร้าน) ━━
// ▸ widget รากของแอป เป็น StatelessWidget เพราะสถานะทั้งหมดอยู่ใน store ไม่ได้เก็บเอง
class PosApp extends StatelessWidget {
  const PosApp({super.key, required this.store});
  // ▸ store = สถานะของทั้งแอปและตัวเรียก API
  final PosStore store;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: systemName,
    debugShowCheckedModeBanner: false,
    theme: posTheme(),
    builder: (context, child) => Listener(
      onPointerDown: (_) => store.noteActivity(),
      onPointerSignal: (_) => store.noteActivity(),
      child: Focus(
        onKeyEvent: (_, event) {
          store.noteActivity();
          return KeyEventResult.ignored;
        },
        child: readableText(context, child),
      ),
    ),
    // Thai for the parts Flutter draws itself (the calendar, the buttons of
    // its dialogs, what a screen reader says), like the words the app writes.
    locale: const Locale('th', 'TH'),
    supportedLocales: const [Locale('th', 'TH')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Workspace(store: store),
  );
}

// ▸ ━━ ส่วน: หน้าร้าน — แท็บหลักและแถบสถานะ ━━
// ▸ พื้นที่ทำงานหลังเข้าสู่ระบบ (แท็บ ขาย / สต็อก / บิล / งานร้าน) เป็น StatefulWidget เพราะจำแท็บที่เปิดอยู่
class Workspace extends StatefulWidget {
  const Workspace({super.key, required this.store});
  final PosStore store;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<Workspace> createState() => _WorkspaceState();
}

// ▸ State ของพื้นที่ทำงาน; WidgetsBindingObserver ทำให้รู้เมื่อแอปถูกพับหรือกลับมา
class _WorkspaceState extends State<Workspace> with WidgetsBindingObserver {
  // ▸ tab = ลำดับของแท็บที่เปิดอยู่
  int tab = 0;
  // ▸ แต่ละแท็บมีตำแหน่งเลื่อนของตัวเอง กดเมนูล่างเพื่อกลับไปบนสุด
  final tabScrolls = List.generate(4, (_) => ScrollController());
  // ▸ selling = กุญแจเข้าถึง State ของหน้าขาย (ใช้สั่งงานหน้าขายจากข้างนอก)
  final selling = GlobalKey<SellingViewState>();
  // ▸ ชื่อย่อของ widget.store
  PosStore get s => widget.store;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    s.slipArrivals.addListener(slipArrived);
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    for (final controller in tabScrolls) {
      controller.dispose();
    }
    s.slipArrivals.removeListener(slipArrived);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // ▸ ตัวเลขงานที่รอบนไอคอนแท็บ "งานร้าน" (ตัวเลขขนาด 14 อ่านง่าย)
  Widget _waiting(Widget icon) => Badge(
    key: const Key('hub-waiting'),
    isLabelVisible: s.waitingWork > 0,
    label: Text('${s.waitingWork}'),
    textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
    largeSize: 22,
    backgroundColor: amber,
    child: icon,
  );

  // ▸ มีสลิปใหม่รอตรวจจากเครื่องใดก็ได้: แจ้งทันทีพร้อมปุ่มเปิดดู ไม่ว่าจะอยู่หน้าไหน
  /// A slip waits for its check: said on whatever page is open, with a
  /// worded button that opens the follow-up list.
  void slipArrived() {
    // Already on a transfer page: it shows the slip itself, and the notice
    // would cover its buttons.
    if (!mounted || QrPages.open > 0) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const Key('slip-arrived'),
          duration: const Duration(seconds: 10),
          // Goes by itself; the number on the shop tab stays until it is done.
          persist: false,
          backgroundColor: amber,
          content: Text(
            'มีสลิปใหม่รอตรวจ (รอตรวจทั้งหมด ${s.qrReview} รายการ)',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          action: SnackBarAction(
            label: 'เปิดดู',
            textColor: Colors.white,
            onPressed: () => go(QrFollowPage(store: s)),
          ),
        ),
      );
  }

  // ▸ ถูกเรียกเมื่อแอปเปลี่ยนสถานะ (พับ กลับมา)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      s.foreground(state == AppLifecycleState.resumed);
  // ▸ ออกจากระบบ (ถามยืนยันถ้ามีงานค้าง)
  // ▸ ↳ ถ้าตะกร้ามีสินค้า จะถามก่อนว่าจะเก็บตะกร้าไว้หรือทิ้ง
  Future<void> logout() async {
    // With goods in the cart, two choices only: stay, or go and keep the
    // cart. Emptying it is done on the selling page.
    final lines = selling.currentState?.cart.length ?? 0;
    if (lines > 0) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('ออกจากระบบ?'),
          content: Text(
            'ตะกร้ามีสินค้า $lines รายการที่ยังไม่ได้ชำระเงิน\n\n'
            'ตะกร้าจะเก็บไว้ และกลับมาเมื่อคุณเข้าสู่ระบบในเครื่องนี้อีกครั้ง คนอื่นที่ใช้เครื่องนี้จะไม่เห็น\n\n'
            'ถ้าไม่ต้องการแล้ว กด “ยังไม่ออก” แล้วล้างตะกร้าที่หน้าขายสินค้า',
          ),
          actions: [
            TextButton(
              key: const Key('logout-stay'),
              onPressed: () => Navigator.pop(context),
              child: const Text('ยังไม่ออก'),
            ),
            FilledButton(
              key: const Key('logout-keep'),
              onPressed: () => Navigator.pop(context, 'keep'),
              child: const Text('ออก (เก็บตะกร้าไว้)'),
            ),
          ],
        ),
      );
      if (choice == null) return;
    }
    try {
      await s.logout(keepCart: true);
      if (mounted) setState(() => tab = 0);
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ ลองเชื่อมต่อและโหลดข้อมูลใหม่
  Future<void> retry() async {
    final sale = s.pending?['path'] == '/api/sales';
    try {
      final result = await s.retryPending();
      if (!mounted) return;
      if (sale) {
        selling.currentState?.clear();
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                ReceiptPage(store: s, receipt: result, justSold: true),
          ),
        );
      } else {
        toast(context, 'ตรวจแล้ว รายการล่าสุดเรียบร้อย');
      }
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  void selectTab(int value) {
    setState(() => tab = value);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || tab != value) return;
      final controller = tabScrolls[value];
      if (!controller.hasClients) return;
      final duration = AppLayout.motion(context, 240);
      if (duration == Duration.zero) {
        controller.jumpTo(0);
      } else {
        controller.animateTo(0, duration: duration, curve: Curves.easeOutCubic);
      }
    });
  }

  // ▸ เปิดหน้าใหม่ทับหน้าปัจจุบัน
  void go(Widget page) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  // ▸ เปิดหน้าของใกล้หมด
  void lowStockPage() => go(LowStockPage(store: s));

  // ▸ ━━ ข้อความแจ้งเรื่องข้อมูลส่วนบุคคล (SRS T02 DR-04/DR-05) ━━
  // ▸ ถามครั้งเดียวต่อผู้ใช้ที่เข้าสู่ระบบ ถ้ายังไม่รับทราบฉบับล่าสุด แสดงข้อความให้อ่านและกดรับทราบ
  String? _privacyFor;
  Future<void> checkPrivacy() async {
    Json notice;
    try {
      notice = await s.privacy();
    } catch (_) {
      return; // Asked again at the next sign-in.
    }
    if (!mounted ||
        notice['acknowledged'] != false ||
        notice['version'] is! int) {
      return;
    }
    final agreed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: const Text('ข้อมูลส่วนบุคคลที่ระบบเก็บ'),
        content: SingleChildScrollView(
          child: Text(
            '${notice['body']}',
            key: const Key('privacy-body'),
            style: const TextStyle(fontSize: 16, height: 1.5),
          ),
        ),
        actions: [
          FilledButton(
            key: const Key('privacy-ack'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('อ่านแล้ว รับทราบ'),
          ),
        ],
      ),
    );
    if (agreed != true || !mounted) return;
    try {
      await s.ackPrivacy(notice['version'] as int);
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ โหลดข้อมูลของร้านใหม่
  Future<void> reload() async {
    try {
      await s.refresh();
    } catch (e) {
      if (mounted) toast(context, e);
    }
  }

  // ▸ ListenableBuilder วาดใหม่ทุกครั้งที่ store แจ้งว่าข้อมูลเปลี่ยน
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (_, _) {
      if (s.user == null) {
        _privacyFor = null;
        return LoginPage(store: s, onLogin: () => setState(() => tab = 0));
      }
      final who = '${s.user?['id'] ?? s.user?['name']}';
      if (_privacyFor != who) {
        _privacyFor = who;
        WidgetsBinding.instance.addPostFrameCallback((_) => checkPrivacy());
      }
      return Scaffold(
        appBar: AppBar(
          centerTitle: false,
          titleSpacing: 20,
          title: Row(
            children: [
              const BrandLogo(width: 44),
              const SizedBox(width: 10),
              // Flexible, so a large system font shortens the name instead
              // of pushing the status tag and buttons off the bar.
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      shopName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    // Who is signed in, where the shop's second name used to
                    // be: one line less above the products.
                    Text(
                      '${personName(s.user?['name'])} · ${s.role}',
                      key: const Key('signed-in'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        color: muted,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [OnlineBadge(s, showTime: true), const SizedBox(width: 4)],
        ),
        body: PageBackdrop(
          child: SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: Column(
                  children: [
                    if (!s.online || s.notice != null)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        color: warningTint,
                        child: Row(
                          children: [
                            const Icon(Icons.wifi_off, size: 19, color: amber),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                s.notice ?? 'ยังไม่เชื่อมต่อ ตรวจอินเทอร์เน็ตแล้วกด “ลองใหม่”',
                                style: const TextStyle(
                                  color: amber,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            TextButton(
                              key: const Key('reconnect'),
                              onPressed: s.refreshing || s.busy ? null : reload,
                              child: const Text('ลองใหม่'),
                            ),
                          ],
                        ),
                      ),
                    // The data loads, but other phones' changes no longer
                    // arrive by themselves: said in words, with the time of
                    // the data, and without stopping any work.
                    if (s.online && s.notice == null && s.liveBehind)
                      Material(
                        key: const Key('live-behind'),
                        color: warningTint,
                        // With large text a button beside the words would
                        // leave them a sliver: the whole strip is then the
                        // button, and says so.
                        child: InkWell(
                          key: const Key('refresh-strip'),
                          onTap: largeText(context) && !s.refreshing && !s.busy
                              ? reload
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.sync_problem,
                                  size: 19,
                                  color: amber,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    // Shorter at large text, where every
                                    // line costs the product list a row.
                                    largeText(context)
                                        ? '${s.syncedAt == null ? '' : 'ข้อมูลเมื่อ ${clock(s.syncedAt!)} '}'
                                              'รายการจากเครื่องอื่นยังไม่ขึ้นเอง ขายได้ตามปกติ แตะแถบนี้เพื่อดึงข้อมูล'
                                        : '${s.syncedAt == null ? '' : 'ข้อมูลล่าสุด ${clock(s.syncedAt!)} '}'
                                              'รายการจากเครื่องอื่นยังไม่ขึ้นเอง ขายและบันทึกได้ตามปกติ',
                                    style: const TextStyle(
                                      color: amber,
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                if (!largeText(context))
                                  TextButton(
                                    key: const Key('refresh-now'),
                                    onPressed: s.refreshing || s.busy
                                        ? null
                                        : reload,
                                    child: const Text('ดึงข้อมูล'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (s.pending != null)
                      Container(
                        color: warningTint,
                        child: ListTile(
                          title: Text(
                            s.pendingDescription,
                            style: const TextStyle(fontSize: 15, color: amber),
                          ),
                          trailing: TextButton(
                            onPressed: s.busy ? null : retry,
                            child: const Text('ตรวจผลรายการ'),
                          ),
                        ),
                      ),
                    if (s.busy || s.refreshing)
                      const LinearProgressIndicator(minHeight: 2),
                    Expanded(
                      child: IndexedStack(
                        index: tab,
                        children: [
                          SellingView(
                            key: selling,
                            store: s,
                            scrollController: tabScrolls[0],
                          ),
                          InventoryView(
                            store: s,
                            scrollController: tabScrolls[1],
                          ),
                          HistoryView(
                            store: s,
                            scrollController: tabScrolls[2],
                          ),
                          _hub(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: line)),
          ),
          child: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: selectTab,
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.point_of_sale_outlined),
                selectedIcon: Icon(Icons.point_of_sale),
                label: 'ขายสินค้า',
              ),
              const NavigationDestination(
                icon: Icon(Icons.inventory_2_outlined),
                selectedIcon: Icon(Icons.inventory_2),
                label: 'สต็อก',
              ),
              const NavigationDestination(
                icon: Icon(Icons.receipt_long_outlined),
                selectedIcon: Icon(Icons.receipt_long),
                label: 'บิลขาย',
              ),
              // Work waiting for someone shows on this tab from every page.
              NavigationDestination(
                key: const Key('hub-tab'),
                icon: _waiting(const Icon(Icons.grid_view_outlined)),
                selectedIcon: _waiting(const Icon(Icons.grid_view_rounded)),
                label: 'งานร้าน',
              ),
            ],
          ),
        ),
      );
    },
  );

  // ▸ ━━ ส่วน: หน้า "งานร้าน" — เมนูของงานทั้งหมด ━━
  // ▸ สร้างปุ่มเมนูหนึ่งปุ่มของหน้างานร้าน (ไอคอน ชื่อ และตัวเลขแจ้งเตือน)
  /// One job in the shop hub: a large tile with an icon. [count] > 0 shows a
  /// small number on the icon.
  /// A job of the shop. Its name is never shrunk to fit: it wraps onto a
  /// second line, and with large text the tiles go one to a row with the
  /// name beside the icon, at the size the person chose.
  Widget _tile(
    String title,
    IconData icon,
    VoidCallback? onTap, {
    int count = 0,
  }) {
    final wide = largeText(context);
    final mark = Container(
      width: 48,
      height: 48,
      decoration: const BoxDecoration(color: brandTint, shape: BoxShape.circle),
      child: Icon(icon, color: brand, size: 25),
    );
    final badge = Badge(
      isLabelVisible: count > 0,
      label: Text('$count'),
      textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      largeSize: 22,
      backgroundColor: amber,
      child: mark,
    );
    final name = Text(
      title,
      textAlign: wide ? TextAlign.start : TextAlign.center,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: wide
              ? const EdgeInsets.fromLTRB(14, 12, 10, 12)
              : const EdgeInsets.fromLTRB(8, 16, 8, 14),
          child: wide
              ? Row(
                  children: [
                    mark,
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          name,
                          if (count > 0)
                            Text(
                              '$count รายการ',
                              key: ValueKey('hub-count-$title'),
                              style: const TextStyle(
                                color: amber,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: brand),
                  ],
                )
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [badge, const SizedBox(height: 10), name],
                ),
        ),
      ),
    );
  }

  // ▸ จัดปุ่มเมนูเป็นตาราง (ตัวอักษรใหญ่ใช้คอลัมน์เดียว)
  Widget _grid(List<Widget> tiles) => largeText(context)
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final tile in tiles)
              Padding(padding: const EdgeInsets.only(bottom: 10), child: tile),
          ],
        )
      : Column(
          children: [
            for (var i = 0; i < tiles.length; i += 2)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: tiles[i]),
                      const SizedBox(width: 10),
                      Expanded(
                        child: i + 1 < tiles.length
                            ? tiles[i + 1]
                            : const SizedBox(),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );

  // ▸ สร้างหน้า "งานร้าน": เมนูของงานทั้งหมดและแถวแจ้งเตือน
  // ▸ ↳ คืน: Widget ของหน้า | เมนูของผู้จัดการ (อนุมัติ เงินทอน บัญชี ประวัติ รายงาน ตรวจข้อมูล) แสดงเมื่อ store.manager เป็นจริง
  Widget _hub() {
    final low = s.products.where(lowStock).length;
    return RefreshIndicator(
      onRefresh: s.refresh,
      child: ListView(
        key: const Key('hub'),
        physics: const AlwaysScrollableScrollPhysics(),
        controller: tabScrolls[3],
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        children: [
          if (s.manager) ...[
            const SectionLabel('งานของผู้จัดการ'),
            _grid([
              _tile(
                'รออนุมัติ',
                Icons.pending_actions,
                () => go(ApprovalsPage(store: s)),
                count: s.approvalCount,
              ),
              _tile(
                'บัญชีพนักงาน',
                Icons.manage_accounts_outlined,
                () => go(UsersPage(store: s)),
              ),
              _tile(
                'ข้อความข้อมูลส่วนบุคคล',
                Icons.privacy_tip_outlined,
                () => go(PrivacyNoticePage(store: s)),
              ),
              _tile(
                'ประวัติรายการ',
                Icons.history,
                () => go(ActivityPage(store: s)),
              ),
              _tile(
                'รายงานยอดขาย',
                Icons.insights_outlined,
                () => go(SalesReportPage(store: s)),
              ),
            ]),
          ],
          if (s.manager && s.approvalCount > 0) ...[
            Panel(
              color: warningTint,
              padding: EdgeInsets.zero,
              child: ActionRow(
                'รออนุมัติ ${s.approvalCount} รายการ',
                Icons.pending_actions,
                () => go(ApprovalsPage(store: s)),
                color: amber,
              ),
            ),
            const SizedBox(height: 12),
          ],
          // A transfer with a slip to attach or check, or confirmed money
          // without a bill: said to everyone, only while something waits.
          if (s.qrFollow > 0) ...[
            Panel(
              color: warningTint,
              padding: EdgeInsets.zero,
              child: ActionRow(
                key: const Key('qr-follow-alert'),
                'รายการโอนต้องทำต่อ ${s.qrFollow} รายการ',
                Icons.qr_code_2,
                () => go(QrFollowPage(store: s)),
                color: amber,
              ),
            ),
            const SizedBox(height: 12),
          ],
          // Transfers confirmed after their round closed: the manager approves.
          if (s.manager && s.closeAdjustmentsPending > 0) ...[
            Panel(
              color: warningTint,
              padding: EdgeInsets.zero,
              child: ActionRow(
                key: const Key('close-adjustment-alert'),
                'ปรับปรุงรอบที่ปิดแล้ว รออนุมัติ ${s.closeAdjustmentsPending} รายการ',
                Icons.fact_check_outlined,
                () => go(CloseAdjustmentsPage(store: s)),
                color: amber,
              ),
            ),
            const SizedBox(height: 12),
          ],
          // An exchange the manager has approved waits for the cashier to choose
          // the new goods and settle the difference: said while it waits.
          if (s.exchangesApproved > 0) ...[
            Panel(
              color: warningTint,
              padding: EdgeInsets.zero,
              child: ActionRow(
                key: const Key('exchange-alert'),
                'เปลี่ยนสินค้าที่อนุมัติแล้ว รอทำต่อ ${s.exchangesApproved} รายการ',
                Icons.published_with_changes,
                () => go(ExchangePage(store: s)),
                color: amber,
              ),
            ),
            const SizedBox(height: 12),
          ],
          // A week that has ended with its money still in the drawer, or a
          // handover the manager has not confirmed: said while it waits.
          if (s.weeksWaiting > 0 || (s.manager && s.weeksToConfirm > 0)) ...[
            Panel(
              color: warningTint,
              padding: EdgeInsets.zero,
              child: ActionRow(
                key: const Key('week-alert'),
                s.weeksWaiting > 0
                    ? 'สัปดาห์ที่ผ่านมารอส่งมอบเงิน'
                    : 'มีเงินส่งมอบรอผู้จัดการยืนยัน',
                Icons.handshake_outlined,
                () => go(WeeksPage(store: s)),
                color: amber,
              ),
            ),
            const SizedBox(height: 12),
          ],
          // Everyday jobs first; the same for staff and manager.
          SectionLabel(s.manager ? 'งานประจำวัน' : 'งานของฉัน'),
          _grid([
            _tile(
              'รับสินค้าเข้า',
              Icons.add_box_outlined,
              () => go(BulkTransferPage(store: s, receive: true)),
            ),
            _tile(
              'ย้ายสินค้า',
              Icons.swap_horiz,
              () => go(BulkTransferPage(store: s)),
            ),
            _tile(
              'เปลี่ยนสินค้า',
              Icons.published_with_changes,
              () => go(ExchangePage(store: s)),
            ),
            _tile(
              'เงินลิ้นชักและปิดรอบ',
              Icons.point_of_sale_outlined,
              () => go(DrawerPage(store: s)),
            ),
            // Transfers are everyday work: here, not at the bottom.
            _tile(
              'ติดตามรายการโอน',
              Icons.qr_code_2,
              () => go(QrFollowPage(store: s)),
              count: s.qrFollow,
            ),
          ]),
          Column(
            key: const Key('inventory-jobs'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionLabel('งานสินค้า'),
              if (low > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'สินค้าใกล้หมด $low รายการ',
                    style: const TextStyle(fontSize: 15, color: muted),
                  ),
                ),
              _grid([
                _tile(
                  'สินค้าใกล้หมด',
                  Icons.warning_amber_rounded,
                  lowStockPage,
                  count: low,
                ),
                _tile(
                  'ตรวจนับสินค้า',
                  Icons.fact_check_outlined,
                  () => go(CountsPage(store: s)),
                ),
                _tile(
                  'เคลมผู้ขาย',
                  Icons.assignment_return_outlined,
                  () => go(ClaimsPage(store: s)),
                ),
                _tile(
                  'ผู้ขาย',
                  Icons.local_shipping_outlined,
                  () => go(SuppliersPage(store: s)),
                ),
                _tile(
                  'พิมพ์ป้ายสินค้า',
                  Icons.qr_code_scanner,
                  () => go(LabelsPage(store: s)),
                ),
              ]),
            ],
          ),
          const SizedBox(height: 4),
          // Not every day: the manager's approvals for closed rounds.
          if (s.manager)
            Column(
              key: const Key('more-jobs'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionLabel('เพิ่มเติม'),
                _grid([
                  _tile(
                    'ปรับปรุงรอบที่ปิดแล้ว',
                    Icons.fact_check_outlined,
                    () => go(CloseAdjustmentsPage(store: s)),
                    count: s.closeAdjustmentsPending,
                  ),
                ]),
              ],
            ),
          const SizedBox(height: 8),
          Panel(
            padding: EdgeInsets.zero,
            child: ActionRow(
              'วิธีใช้แอป',
              Icons.help_outline,
              () => go(GuidePage(store: s)),
            ),
          ),
          const SizedBox(height: 12),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: brandTint,
                      child: Icon(
                        s.manager
                            ? Icons.admin_panel_settings_outlined
                            : Icons.person_outline,
                        color: brand,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.user?['name'] ?? '',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 18,
                            ),
                          ),
                          Text(
                            s.role ?? '',
                            style: const TextStyle(fontSize: 15, color: muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: s.busy ? null : logout,
                  child: const Text('ออกจากระบบ'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ▸ ━━ ส่วน: หน้าเข้าสู่ระบบ ━━
// ▸ หน้าเข้าสู่ระบบ เป็น StatefulWidget เพราะมีช่องกรอกและข้อความผิดพลาด
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.store, required this.onLogin});
  final PosStore store;
  // ▸ onLogin = ฟังก์ชันที่เรียกเมื่อเข้าสู่ระบบสำเร็จ
  final VoidCallback onLogin;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<LoginPage> createState() => _LoginPageState();
}

// ▸ State ของหน้าเข้าสู่ระบบ
class _LoginPageState extends State<LoginPage> {
  // ▸ username, password = ตัวควบคุมช่องรหัสพนักงานและรหัสผ่าน
  final username = TextEditingController(), password = TextEditingController();
  // ▸ visible = แสดงรหัสผ่านให้เห็นหรือไม่
  bool visible = false;
  // ▸ error = ข้อความเมื่อเข้าสู่ระบบไม่สำเร็จ
  String? error;
  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    // Start waking the server while the number and the password are typed.
    widget.store.wake();
    // The number last used on this device is filled in; the password never is.
    // (Something kept that is not a number is left out: it could not be
    // corrected on the number pad.)
    final saved = widget.store.savedName ?? '';
    username.text = usernameRule.hasMatch(saved) ? saved : '';
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    username.dispose();
    password.dispose();
    super.dispose();
  }

  // ▸ ตรวจช่องกรอกแล้วเข้าสู่ระบบ
  // ▸ ↳ ขั้นตอน: ตรวจว่ากรอกครบ → store.login → แสดงข้อผิดพลาดถ้าไม่สำเร็จ
  Future<void> login() async {
    if (!usernameRule.hasMatch(username.text) ||
        password.text.length != passwordDigits) {
      setState(
        () => error = 'กรอกรหัสพนักงาน และรหัสผ่านให้ครบ $passwordDigits หลัก',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => error = null);
    final name = username.text, secret = password.text;
    try {
      await widget.store.login(name, secret);
      if (mounted) {
        password.clear();
        widget.onLogin();
      }
    } catch (e) {
      if (mounted) {
        password.clear();
        setState(() => error = '$e');
      }
    }
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final waiting = widget.store.busy || widget.store.restoring;
    // Both are digits, typed on the number pad and shown large.
    const big = TextStyle(fontSize: 24, letterSpacing: 3, color: ink);
    final digits = [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(6),
    ];
    // ▸ ใช้ Scaffold ตรง ๆ เพราะหน้าเข้าสู่ระบบยังไม่มีผู้ใช้ จึงไม่ใช้โครง PageFrame ของหน้างาน
    return Scaffold(
      body: PageBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 8),
                    const Center(child: BrandLogo(width: 196)),
                    const SizedBox(height: 22),
                    const Text(
                      shopName,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w700,
                        color: ink,
                        height: 1.2,
                      ),
                    ),
                    const Text(
                      'ระบบขายและสินค้าคงคลัง',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 17, color: muted),
                    ),
                    const SizedBox(height: 32),
                    TextField(
                      key: const Key('username'),
                      controller: username,
                      enabled: !waiting,
                      // The last number is remembered for the same person; a
                      // tap selects it whole, so someone else types over it
                      // instead of adding to it ("02" + "01" = "0201").
                      onTap: () => username.selection = TextSelection(
                        baseOffset: 0,
                        extentOffset: username.text.length,
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.next,
                      keyboardType: TextInputType.number,
                      autofillHints: const [AutofillHints.username],
                      inputFormatters: digits,
                      style: big,
                      decoration: const InputDecoration(
                        labelText: 'รหัสพนักงาน',
                        prefixIcon: Icon(Icons.badge_outlined, size: 20),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      key: const Key('password'),
                      controller: password,
                      enabled: !waiting,
                      obscureText: !visible,
                      autocorrect: false,
                      enableSuggestions: false,
                      keyboardType: TextInputType.number,
                      autofillHints: const [AutofillHints.password],
                      inputFormatters: digits,
                      style: big,
                      onSubmitted: (_) {
                        if (!waiting) login();
                      },
                      decoration: InputDecoration(
                        labelText: 'รหัสผ่าน $passwordDigits หลัก',
                        prefixIcon: const Icon(Icons.key_outlined, size: 20),
                        // Worded, not an eye to guess at.
                        suffixIcon: TextButton(
                          key: const Key('password-show'),
                          onPressed: () => setState(() => visible = !visible),
                          child: Text(visible ? 'ซ่อน' : 'แสดง'),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    FilledButton(
                      key: const Key('login'),
                      onPressed: waiting ? null : login,
                      child: Text(waiting ? 'กำลังเชื่อมต่อ…' : 'เข้าสู่ระบบ'),
                    ),
                    if (error != null || widget.store.notice != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text(
                          error ?? widget.store.notice!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 20),
                    if (waiting)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Text(
                          'กำลังเชื่อมต่อกับระบบของร้าน รอสักครู่ ไม่ต้องกดซ้ำ',
                          key: Key('login-waiting'),
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 15, color: amber),
                        ),
                      ),
                    const Text(
                      'ลืมรหัสผ่าน: แจ้งผู้จัดการให้ตั้งรหัสใหม่ให้',
                      key: Key('login-forgot'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 15, color: muted, height: 1.7),
                    ),
                    const Text(
                      'เปิดระบบครั้งแรกของวันอาจต้องรอ 1–2 นาที',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: muted, height: 1.7),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'รุ่น $appVersion',
                      key: Key('app-version'),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
