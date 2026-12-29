// The review of 4 Oct 2026: what the app says is what it does (signing out
// with a cart, a cart put back, how fresh the data is), help keeps its word
// at large text, and a record of the history opens to what it changed.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/main.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/theme.dart';

import 'helpers/fakes.dart';
import 'ui_flow_test.dart' show ShopFixture, loadPreviewFonts, preview, screen;
import 'v2_test.dart' show Fake;

/// The shop fixture with signing out and a history to read.
class Shop extends ShopFixture {
  List<Map<String, dynamic>> records = [];
  @override
  Future<ResponseBody> handle(RequestOptions r) async {
    if (r.path == '/api/auth/logout') return reply({'ok': true});
    if (r.path == '/api/activity') {
      return reply({'rows': records, 'next': null});
    }
    return super.handle(r);
  }
}

String shown(WidgetTester t, String key) => t
    .widgetList<Text>(
      find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)),
    )
    .map((w) => w.data ?? '')
    .join(' | ');

Future<Shop> open(WidgetTester t, {String who = 'staff'}) async {
  final f = Shop();
  addTearDown(f.store.dispose);
  await t.runAsync(() => f.store.login(who, 'pw'));
  await screen(t, PosApp(store: f.store));
  return f;
}

void main() {
  // The shop's own font, so that widths are the ones a phone would show.
  setUpAll(loadPreviewFonts);
  testWidgets('signing out with goods in the cart does what its button says', (
    t,
  ) async {
    final f = await open(t);
    await t.enterText(find.byType(TextField), 'SHIRT38');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('เพิ่ม SHIRT38'));
    await t.pumpAndSettle();
    expect(find.text('ตะกร้า · 1 ชิ้น'), findsOneWidget);

    Future<void> signOut(String choice) async {
      await t.tap(find.text('งานร้าน').last);
      await t.pumpAndSettle();
      // The button is at the end of the list of jobs.
      await t.scrollUntilVisible(
        find.text('ออกจากระบบ'),
        300,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('hub')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.pumpAndSettle();
      await t.tap(find.text('ออกจากระบบ'));
      await t.pumpAndSettle();
      // The dialog says what is in the cart; it no longer claims the cart
      // "will be cleared" while keeping it.
      expect(find.textContaining('ตะกร้ามีสินค้า 1 รายการ'), findsOneWidget);
      expect(find.textContaining('จะถูกล้าง'), findsNothing);
      expect(t.takeException(), isNull);
      await preview(t, '37-logout-cart');
      expect(find.byKey(const Key('logout-clear')), findsNothing);
      expect(find.byKey(const Key('logout-keep')), findsOneWidget);
      await t.tap(find.byKey(Key(choice)));
      await t.pumpAndSettle();
    }

    Future<void> signIn() async {
      await t.runAsync(() => f.store.login('staff', 'pw'));
      await t.pumpAndSettle();
    }

    await signOut('logout-stay');
    expect(find.byKey(const Key('login')), findsNothing);
    expect(await f.store.savedCart(), {'SHIRT38': 1});

    // Kept: it is there for the same person's next sign-in.
    await signOut('logout-keep');
    expect(find.byKey(const Key('login')), findsOneWidget);
    await signIn();
    expect(find.text('ตะกร้า · 1 ชิ้น'), findsOneWidget);
    expect(
      find.textContaining('กลับมาให้ครบ 1 รายการ จำนวนเท่าเดิม'),
      findsOneWidget,
    );

    // Two choices only: there is no "sign out and empty the cart"; the
    // cart is emptied on the selling page.
  });

  testWidgets('one person\'s kept cart is not replaced by another person', (
    t,
  ) async {
    final f = Shop();
    addTearDown(f.store.dispose);
    await t.runAsync(() => f.store.login('staff', 'pw'));
    await f.store.saveCart({'SHIRT38': 2});
    final me = f.store.user;
    f.store.user = {'id': 'other', 'role': 'staff', 'name': 'อีกคน'};
    expect(await f.store.savedCart(), isEmpty);
    await f.store.saveCart({'PANTS': 1});
    await f.store.saveCart({}); // the other person empties their own cart
    f.store.user = me;
    expect(await f.store.savedCart(), {'SHIRT38': 2});
  });

  testWidgets('a cart put back says, line by line, what is not as it was', (
    t,
  ) async {
    final f = Shop();
    addTearDown(f.store.dispose);
    await t.runAsync(() => f.store.login('staff', 'pw'));
    // 9 shirts were chosen and the shelf now holds 6; size 42 has left the
    // shelf (the box still has 2); the hat was deleted meanwhile.
    await f.store.saveCart(
      {'SHIRT38': 9, 'SHIRT42': 1, 'GONE': 2},
      names: {'GONE': 'หมวกแดง F'},
    );
    f.products.firstWhere((p) => p['id'] == 'SHIRT42')['shelf'] = 0;
    await t.runAsync(f.store.refresh);
    await screen(t, PosApp(store: f.store));
    await t.pumpAndSettle();

    final notes = shown(t, 'cart-notices');
    expect(notes, contains('กลับมาให้ 1 รายการ รายการที่ไม่เหมือนเดิม'));
    expect(notes, contains('ขาว 38: เดิม 9 → เหลือ 6 ชิ้น'));
    expect(
      notes,
      contains(
        'ขาว 42: ไม่ได้นำกลับมา เพราะเชลฟ์หมด (เดิม 1 ชิ้น · ในกล่องมี 2 ชิ้น',
      ),
    );
    expect(
      notes,
      contains(
        'หมวกแดง F: ไม่ได้นำกลับมา เพราะสินค้านี้ถูกลบแล้ว (เดิม 2 ชิ้น)',
      ),
    );
    expect(find.text('ตะกร้า · 6 ชิ้น'), findsOneWidget);
    expect(t.takeException(), isNull);
    await preview(t, '38-cart-restored');
  });

  testWidgets(
    'the tag says how fresh the data is; a broken live channel is said in '
    'words and stops no work',
    (t) async {
      final f = await open(t);
      expect(find.text('เชื่อมต่อแล้ว'), findsOneWidget);
      expect(
        t.widget<Text>(find.byKey(const Key('synced-at'))).data,
        matches(r'^ข้อมูล \d\d:\d\d น\.$'),
      );
      expect(find.byKey(const Key('live-behind')), findsNothing);

      // A break shorter than the grace is not reported.
      f.store.liveLostAt = DateTime.now();
      f.store.notifyListeners();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('live-behind')), findsNothing);
      expect(find.text('เชื่อมต่อแล้ว'), findsOneWidget);

      // Down for two minutes: the tag and a strip say so, with the time of
      // the data, and selling goes on.
      f.store.liveLostAt = DateTime.now().subtract(const Duration(minutes: 2));
      f.store.notifyListeners();
      await t.pumpAndSettle();
      expect(find.text('ข้อมูลอาจเก่า'), findsOneWidget);
      final strip = shown(t, 'live-behind');
      expect(strip, contains('ข้อมูลล่าสุด'));
      expect(strip, contains('ขายและบันทึกได้ตามปกติ'));
      expect(find.textContaining('ยังไม่เชื่อมต่อ'), findsNothing);
      expect(t.takeException(), isNull);
      await preview(t, '39-live-behind');
      await t.enterText(find.byType(TextField), 'SHIRT38');
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('เพิ่ม SHIRT38'));
      await t.pumpAndSettle();
      expect(
        t.widget<FilledButton>(find.byKey(const Key('checkout'))).onPressed,
        isNotNull,
      );
      await t.tap(find.byKey(const Key('refresh-now')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);

      // The channel is back: nothing more to say.
      f.store
        ..live = true
        ..liveLostAt = null;
      f.store.notifyListeners();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('live-behind')), findsNothing);
      expect(find.text('เชื่อมต่อแล้ว'), findsOneWidget);
    },
  );

  testWidgets('at 200% the live-channel strip is itself the button', (t) async {
    final f = Shop();
    addTearDown(f.store.dispose);
    await t.runAsync(() => f.store.login('staff', 'pw'));
    f.store.liveLostAt = DateTime.now().subtract(const Duration(minutes: 2));
    await screen(t, PosApp(store: f.store), scale: 2);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const Key('refresh-now')), findsNothing);
    expect(
      shown(t, 'live-behind'),
      contains('ขายได้ตามปกติ แตะแถบนี้เพื่อดึงข้อมูล'),
    );
    await preview(t, 'large-200-live-behind');
    final before = f.store.syncedAt;
    await t.tap(find.byKey(const Key('refresh-strip')));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pumpAndSettle();
    expect(f.store.syncedAt, isNot(before));
    expect(t.takeException(), isNull);
  });

  testWidgets('with large text the help button keeps its word', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    await screen(
      t,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: posTheme(),
        builder: readableText,
        home: BulkTransferPage(store: f.store, receive: true),
      ),
      scale: 2,
    );
    expect(t.takeException(), isNull);
    // The word is on the screen (below the header), not behind a symbol.
    final help = find.byKey(const Key('page-help'));
    expect(
      find.descendant(of: help, matching: find.text('วิธีทำ')),
      findsOneWidget,
    );
    expect(find.byTooltip('วิธีทำ'), findsNothing);
    await preview(t, 'large-200-วิธีทำ');
    await t.tap(help);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('help-sheet')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a record of the history opens to what it changed', (t) async {
    final f = Shop();
    addTearDown(f.store.dispose);
    await t.runAsync(() => f.store.login('manager', 'pw'));
    Map<String, dynamic> record(
      int id,
      String action,
      String reference,
      Map<String, dynamic> details,
    ) => {
      'id': '$id',
      'kind': 'audit',
      'action': action,
      'reference': reference,
      'details': details,
      'actor': 'วรวัฒน์',
      'date': '2026-10-04T03:00:00Z',
    };
    f.records = [
      record(3, 'product.updated', 'SHIRT38', {
        'before': {'name': 'เสื้อ', 'price': 20000, 'threshold': 5},
        'after': {
          'name': 'เสื้อ',
          'price': 22000,
          'threshold': 5,
          'reason': 'ขึ้นราคา',
        },
      }),
      record(2, 'model.updated', 'SHIRT', {
        'changes': {'price': 25000},
        'products': ['SHIRT38', 'SHIRT40', 'SHIRT42'],
        'before': [
          {'id': 'SHIRT38', 'price': 22000},
          {'id': 'SHIRT40', 'price': 22000},
          {'id': 'SHIRT42', 'price': 24000},
        ],
      }),
      record(1, 'sale.cancelled', 'FT-00128', {
        'reason': 'คิดเงินผิด',
        'returns': [
          {'id': 'SHIRT38', 'location': 'shelf', 'qty': 1},
        ],
        'refund': 'RF-00001',
      }),
    ];
    await screen(
      t,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: posTheme(),
        builder: readableText,
        home: ActivityPage(store: f.store),
      ),
    );
    await t.pumpAndSettle();
    // Every record has a worded way in.
    expect(find.text('ดูรายละเอียด'), findsNWidgets(3));

    Future<String> sheet(int row) async {
      await t.ensureVisible(find.byKey(Key('activity-detail-$row')));
      await t.tap(find.byKey(Key('activity-detail-$row')));
      await t.pumpAndSettle();
      return shown(t, 'activity-sheet');
    }

    Future<void> close() async {
      await t.tap(find.byKey(const Key('activity-close')));
      await t.pumpAndSettle();
    }

    // One size's price: the old value and the new one, and why.
    await preview(t, '13-activity');
    var text = await sheet(0);
    expect(text, contains('ราคา | ฿200 → ฿220'));
    expect(t.takeException(), isNull);
    await preview(t, '13b-activity-detail');
    expect(text, contains('เหตุผล | ขึ้นราคา'));
    expect(text, isNot(contains('ชื่อ |'))); // the name did not change
    expect(find.text('เปิดหน้าสินค้านี้'), findsOneWidget);
    await close();

    // A whole product: every old price that was replaced.
    text = await sheet(1);
    expect(text, contains('ราคา | ฿220, ฿240 → ฿250'));
    expect(text, contains('ใช้กับ | 3 สี/ไซซ์'));
    await close();

    // A cancelled bill: what came back, the refund, and a way to the bill.
    text = await sheet(2);
    expect(text, contains('เหตุผล | คิดเงินผิด'));
    expect(text, contains('1 ชิ้น เข้าเชลฟ์'));
    expect(text, contains('คืนเงิน | RF-00001'));
    await t.tap(find.byKey(const Key('activity-open-bill')));
    await t.pumpAndSettle();
    expect(find.text('ใบเสร็จ'), findsOneWidget);
    expect(find.text('FT-00128'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'the history shows what another device just did, by itself',
    (t) async {
      final f = Shop();
      addTearDown(f.store.dispose);
      await t.runAsync(() => f.store.login('manager', 'pw'));
      Map<String, dynamic> record(int id, String reference) => {
        'id': '$id',
        'kind': 'audit',
        'action': 'sale.cancelled',
        'reference': reference,
        'details': {'reason': 'คิดเงินผิด', 'returns': []},
        'actor': 'วรวัฒน์',
        'date': '2026-10-04T03:00:00Z',
      };
      f.records = [record(1, 'FT-00128')];
      await screen(
        t,
        MaterialApp(
          theme: posTheme(),
          home: ActivityPage(store: f.store),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('ดูรายละเอียด'), findsOneWidget);
      // Somebody saves something on another device: the shop's data comes again.
      f.records = [record(2, 'FT-00129'), record(1, 'FT-00128')];
      await t.runAsync(f.store.refresh);
      for (var i = 0; i < 5; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
      }
      expect(find.text('ดูรายละเอียด'), findsNWidgets(2));
      expect(t.takeException(), isNull);
    },
  );
}
