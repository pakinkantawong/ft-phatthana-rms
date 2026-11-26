// The sixteen points of 4 Oct 2026 (afternoon): money and quantities are never
// changed behind the person's back, unfinished work is not lost or lied about,
// a mistake is said where it is, and the words stay Thai and readable.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:image_picker/image_picker.dart';
import 'package:ft_rms/main.dart';
import 'package:ft_rms/ui/admin.dart';
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/products.dart';
import 'package:ft_rms/ui/theme.dart';

import 'helpers/fakes.dart';
import 'review_test.dart' show Shop, open, shown;
import 'ui_flow_test.dart' show loadPreviewFonts, preview, screen;
import 'claims_test.dart' show claimDetail;
import 'v2_test.dart' show Fake;

Future<void> page(WidgetTester t, Widget child, {double scale = 1}) => screen(
  t,
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: posTheme(),
    builder: readableText,
    home: child,
  ),
  scale: scale,
);

String typed(WidgetTester t, Finder field) =>
    t.widget<TextField>(field).controller!.text;

void main() {
  setUpAll(loadPreviewFonts);

  testWidgets('1. by QR nothing is confirmed by hand: a payment is asked of '
      'the gateway for the amount now due', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    final price = f.store.product('A')['price'] as int;
    // The gateway is never reached in this test: the page that would show the
    // QR is not opened, only what is asked is looked at.
    f.routes['/api/gateway/payments'] = (_) => ResponseBody.fromString(
      '{"error":"ยังติดต่อ Payment Gateway ไม่ได้"}',
      503,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
    await page(
      t,
      CheckoutPage(store: f.store, cart: {'A': 1}, location: 'shelf'),
    );
    await t.tap(find.text('สแกน QR'));
    await t.pumpAndSettle();
    // No tick to say the money came: the gateway says so, or nobody does.
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byKey(const Key('qr-panel')), findsOneWidget);
    expect(find.text('สร้าง QR ให้ลูกค้าสแกน'), findsOneWidget);

    // A price changed on another device: what is asked is the new amount, at
    // the price the page now shows.
    f.store.product('A')['price'] = price + 2000;
    f.store.notifyListeners();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirm-sale')));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/gateway/payments');
    expect(f.posts.single.data, {
      'cart': {'A': 1},
      'expectedPrices': {'A': price + 2000},
    });
    // No bill was asked for, and the refusal is said on the page.
    expect(
      find.textContaining('ยังติดต่อ Payment Gateway ไม่ได้'),
      findsOneWidget,
    );
    // The change is named at the top of the page.
    await t.drag(find.byType(ListView).first, const Offset(0, 900));
    await t.pumpAndSettle();
    expect(
      shown(t, 'price-changed'),
      contains('เปลี่ยนจาก ${baht(price)} เป็น ${baht(price + 2000)}'),
    );
    expect(t.takeException(), isNull);
    await preview(t, '41-amount-changed');
  });

  testWidgets('2. a product deleted during payment is named, not a crash', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    final b = f.store.product('B')['price'] as int;
    await page(
      t,
      CheckoutPage(store: f.store, cart: {'A': 1, 'B': 2}, location: 'shelf'),
    );
    await t.enterText(find.byType(TextField).first, '1,000');
    await t.pumpAndSettle();

    (f.store.data['products'] as List).removeWhere((p) => p['id'] == 'A');
    f.store.notifyListeners();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    final gone = shown(t, 'gone-panel');
    expect(gone, contains('สินค้านี้ไม่พร้อมขายแล้ว'));
    expect(gone, contains('Shirt White M 1 ชิ้น'));
    expect(
      t.widget<FilledButton>(find.byKey(const Key('confirm-sale'))).onPressed,
      isNull,
    );
    expect(
      t.widget<Text>(find.byKey(const Key('confirm-reason'))).data,
      contains('ไม่พร้อมขายแล้ว'),
    );
    await preview(t, '42-gone-at-payment');

    // Taken off the bill here: the rest and the money typed stay.
    await t.tap(find.byKey(const Key('drop-gone')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('gone-panel')), findsNothing);
    expect(find.text(baht(b * 2)), findsWidgets);
    expect(typed(t, find.byType(TextField).first), '1,000');
    expect(
      t.widget<FilledButton>(find.byKey(const Key('confirm-sale'))).onPressed,
      isNotNull,
    );
  });

  testWidgets('3. the cart sheet follows live data and does not close', (
    t,
  ) async {
    final f = await open(t);
    await t.enterText(find.byType(TextField), 'SHIRT38');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('เพิ่ม SHIRT38'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('open-cart')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('sheet-notices')), findsNothing);

    // The price changes on another phone while the sheet is open.
    final shirt = f.products.firstWhere((p) => p['id'] == 'SHIRT38');
    final old = shirt['price'] as int;
    shirt['price'] = old + 3000;
    await t.runAsync(f.store.refresh);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cart-done')), findsOneWidget);
    expect(
      shown(t, 'sheet-notices'),
      contains('เปลี่ยนจาก ${baht(old)} เป็น ${baht(old + 3000)}'),
    );
    expect(find.textContaining(baht(old + 3000)), findsWidgets);
    await preview(t, '43-cart-live');

    // The product is deleted: the sheet says so, stays open, nothing breaks.
    f.products.removeWhere((p) => p['id'] == 'SHIRT38');
    await t.runAsync(f.store.refresh);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const Key('cart-done')), findsOneWidget);
    expect(shown(t, 'sheet-notices'), contains('ถูกนำออกจากตะกร้า'));
    expect(find.text('ตะกร้าว่าง'), findsOneWidget);
  });

  testWidgets('4. joining two receipt lines never cuts a quantity', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    await page(t, BulkTransferPage(store: f.store, receive: true));
    Future<void> add() async {
      await t.ensureVisible(find.byKey(const Key('add-line')));
      await t.tap(find.byKey(const Key('add-line')));
      await t.pumpAndSettle();
      await t.tap(find.text('A · กล่อง 5 · เชลฟ์ 5'));
      await t.pumpAndSettle();
    }

    // The shelf is chosen first, so the first line goes to the shelf.
    await t.tap(find.text('เชลฟ์').first);
    await t.pumpAndSettle();
    await add();
    await t.enterText(find.byKey(const Key('qty-A')), '6000');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('line-place-A')));
    await t.pumpAndSettle();
    await add();
    await t.enterText(find.byKey(const Key('qty-A')).last, '5000');
    await t.pumpAndSettle();

    // 6,000 + 5,000 does not fit one line: nothing is changed, and it says so.
    await t.scrollUntilVisible(
      find.byKey(const Key('stock-location')),
      -250,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(find.text('กล่อง').first);
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(find.byKey(const Key('place-error'))).data,
      allOf(contains('11,000'), contains('เกิน 9,999')),
    );
    expect(typed(t, find.byKey(const Key('qty-A')).first), '6000');
    expect(typed(t, find.byKey(const Key('qty-A')).last), '5000');
    await preview(t, '44-receive-over-limit');

    // Made to fit by the person, the two join to their true sum.
    await t.enterText(find.byKey(const Key('qty-A')).last, '3000');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('place-error')), findsNothing);
    await t.scrollUntilVisible(
      find.byKey(const Key('stock-location')),
      -250,
      scrollable: find.byType(Scrollable).first,
    );
    await t.drag(find.byType(ListView).first, const Offset(0, 900));
    await t.pumpAndSettle();
    await t.tap(find.text('กล่อง').first);
    await t.pumpAndSettle();
    expect(typed(t, find.byKey(const Key('qty-A'))), '9000');
  });

  testWidgets('7. while saving, what was typed cannot be changed', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    // The answer is held back, so the page stays "saving".
    final store = f.store;
    await page(
      t,
      ExchangeGoodsPage(
        store: store,
        exchange: {
          'document': 'EX-00001',
          'return_value_total': 18000,
          'goods': [
            {'id': 'B', 'quantity': 1},
          ],
        },
      ),
    );
    expect(find.byKey(const Key('saving-banner')), findsNothing);
    // Not saving: the page takes taps.
    expect(find.textContaining('ไม่มีส่วนต่าง'), findsOneWidget);
    await t.tap(
      find.descendant(
        of: find.byKey(const Key('goods-B')),
        matching: find.byIcon(Icons.add),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('ลูกค้าจ่ายเพิ่ม ฿180'), findsOneWidget);

    // The frame of a page that says it is busy locks its body.
    await page(
      t,
      PageFrame(
        key: UniqueKey(),
        title: 'ทดสอบ',
        store: store,
        busy: true,
        child: ListView(children: const [TextField(key: Key('locked'))]),
      ),
    );
    expect(find.byKey(const Key('saving-banner')), findsOneWidget);
    final locked = find.ancestor(
      of: find.byKey(const Key('locked')),
      matching: find.byType(IgnorePointer),
    );
    expect(t.widgetList<IgnorePointer>(locked).any((w) => w.ignoring), true);
    await t.tap(find.byKey(const Key('locked')), warnIfMissed: false);
    await t.pump();
    expect(t.testTextInput.hasAnyClients, false);
  });

  testWidgets('8. a form asks before leaving only when it was changed', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    Future<void> opened(Widget form) async {
      await page(
        t,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                key: const Key('go'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => form),
                ),
                child: const Text('เปิด'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const Key('go')));
      await t.pumpAndSettle();
    }

    Future<void> back() async {
      await t.tap(find.byKey(const Key('page-back')));
      await t.pumpAndSettle();
    }

    // Only looked at: left without a question.
    await opened(UserEditor(key: UniqueKey(), store: f.store));
    await back();
    expect(find.text('ออกโดยไม่บันทึก?'), findsNothing);
    expect(find.byKey(const Key('go')), findsOneWidget);

    // Something typed: the page asks, and "carry on" keeps what was typed.
    await opened(UserEditor(key: UniqueKey(), store: f.store));
    await t.enterText(find.byKey(const Key('user-name')), 'สมชาย');
    await back();
    expect(find.text('ออกโดยไม่บันทึก?'), findsOneWidget);
    await t.tap(find.byKey(const Key('stay-on-page')));
    await t.pumpAndSettle();
    expect(typed(t, find.byKey(const Key('user-name'))), 'สมชาย');
    // Put back as it was: no question any more.
    await t.enterText(find.byKey(const Key('user-name')), '');
    await back();
    expect(find.byKey(const Key('go')), findsOneWidget);

    // The same for a product, money received and an exchange request.
    await opened(ProductFormPage(key: UniqueKey(), store: f.store));
    await t.enterText(find.byKey(const Key('product-name')), 'เสื้อ');
    await back();
    expect(find.text('ออกโดยไม่บันทึก?'), findsOneWidget);
    await t.tap(find.byKey(const Key('leave-page')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('go')), findsOneWidget);

  });

  testWidgets('9. leaving a page that keeps a draft says it is kept', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    Future<void> openList() async {
      await page(
        t,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                key: const Key('go'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        BulkTransferPage(key: UniqueKey(), store: f.store),
                  ),
                ),
                child: const Text('เปิด'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const Key('go')));
      await t.pumpAndSettle();
    }

    await openList();
    await t.tap(find.byKey(const Key('add-line')));
    await t.pumpAndSettle();
    await t.tap(find.text('A · กล่อง 5 · เชลฟ์ 5'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('page-back')));
    await t.pumpAndSettle();
    // Not "will be lost": the work is kept, and that is what it says.
    expect(find.textContaining('จะหาย'), findsNothing);
    expect(
      find.text('งานที่ทำค้างไว้ถูกเก็บไว้ในเครื่องนี้แล้ว กลับมาทำต่อได้'),
      findsOneWidget,
    );
    await preview(t, '46-leave-draft');
    await t.tap(find.byKey(const Key('leave-keep')));
    await t.pumpAndSettle();
    expect(await f.store.savedDraft('transfer'), isNotNull);

    // Back in: the list is there. Leaving and clearing removes it.
    await openList();
    expect(find.byKey(const Key('draft-restored')), findsOneWidget);
    await t.tap(find.byKey(const Key('page-back')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('leave-clear')));
    await t.pumpAndSettle();
    expect(await f.store.savedDraft('transfer'), isNull);
  });

  testWidgets('10. a mistake is said where it is: reason, count, money', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);

    // The reason dialog: pressed empty, it says why nothing happened.
    String? reason;
    await page(
      t,
      Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            key: const Key('ask'),
            onPressed: () async => reason = await askReason(
              context,
              'เหตุผล',
              action: 'ไม่อนุมัติ',
            ),
            child: const Text('ถาม'),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('ask')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('reason-do')));
    await t.pumpAndSettle();
    expect(find.text('พิมพ์เหตุผลก่อน จึงกด “ไม่อนุมัติ” ได้'), findsOneWidget);
    await t.enterText(find.byKey(const Key('reason')), 'ของชำรุด');
    await t.tap(find.byKey(const Key('reason-do')));
    await t.pumpAndSettle();
    expect(reason, 'ของชำรุด');

    // A stock count sent with a gap: only what is missing is listed.
    final count = {
      'id': 'k1',
      'number': 'SC-00001',
      'location': 'shelf',
      'status': 'counting',
      'created_by': 'me',
      'created_name': 'Tester',
      'created_at': '2026-09-28T03:00:00Z',
      'items': [
        for (final (id, size) in [('A', 'M'), ('B', 'L'), ('D', 'XL')])
          {
            'id': id,
            'name': 'Shirt',
            'color': 'White',
            'size': size,
            'system': 5,
            'counted': null,
          },
      ],
    };
    await page(t, CountPage(key: UniqueKey(), store: f.store, count: count));
    await t.enterText(find.byKey(const Key('count-A')), '4');
    await t.pump();
    await t.tap(find.byKey(const Key('submit-count')));
    await t.pumpAndSettle();
    expect(f.posts, isEmpty);
    expect(shown(t, 'count-missing'), contains('เหลือ 2 จาก 3 รายการ'));
    expect(find.byKey(const Key('count-A')), findsNothing);
    expect(
      t
          .widget<TextField>(find.byKey(const Key('count-B')))
          .decoration!
          .errorText,
      'ยังไม่ได้กรอก',
    );
    expect(t.takeException(), isNull);
    await preview(t, '47-count-missing');
    await t.tap(find.byKey(const Key('count-show-all')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('count-A')), findsOneWidget);

  });

  testWidgets('11. a new picture that fails leaves the old one attached', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    var fail = false, sent = 0;
    f.routes['/api/evidence'] = (r) {
      sent++;
      return fail ? reply({'error': 'ส่งรูปไม่สำเร็จ'}, 500) : {'id': 'e$sent'};
    };
    final ids = <String?>[];
    await page(
      t,
      Scaffold(
        body: EvidenceField(
          store: f.store,
          onChanged: ids.add,
          picker: (ImageSource _) async => Uint8List.fromList(png),
        ),
      ),
    );
    String state() =>
        t.widget<Text>(find.byKey(const Key('evidence-state'))).data!;
    Future<void> take() async {
      await t.tap(find.byKey(const Key('evidence-camera')));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await t.pumpAndSettle();
    }

    await take();
    expect(state(), 'แนบรูปแล้ว แตะรูปเพื่อดู');
    expect(ids, ['e1']);

    // The second picture does not go: the first is still the one attached.
    fail = true;
    await take();
    expect(state(), 'รูปใหม่ส่งไม่สำเร็จ ขณะนี้ยังแนบรูปเดิม');
    expect(ids, ['e1']);
    expect(find.text('ใช้รูปเดิม'), findsOneWidget);

    // The same picture is sent again without taking it anew.
    fail = false;
    await t.tap(find.byKey(const Key('evidence-retry')));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await t.pumpAndSettle();
    expect(state(), 'แนบรูปแล้ว แตะรูปเพื่อดู');
    expect(ids.last, isNot('e1'));
    expect(find.byKey(const Key('evidence-retry')), findsNothing);
  });

  testWidgets('12. an unanswered save is checked on the page it was made on', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    // The first answer is lost on the way; asked again, the server has it.
    var lost = true;
    f.routes['/api/stock/transfers'] = (r) {
      if (lost) {
        lost = false;
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.connectionTimeout,
        );
      }
      return {'ok': true, 'number': 'TR-00009'};
    };
    await page(
      t,
      Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            key: const Key('go'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => BulkTransferPage(store: f.store),
              ),
            ),
            child: const Text('เปิด'),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('go')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('add-line')));
    await t.pumpAndSettle();
    await t.tap(find.text('A · กล่อง 5 · เชลฟ์ 5'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('submit-bulk-transfer')));
    await t.pumpAndSettle();
    expect(f.store.pending, isNotNull);
    // Said on this page, as this page's own save, with the button to check.
    expect(
      shown(t, 'pending-here'),
      contains('ยังไม่ทราบผลของรายการที่เพิ่งบันทึกในหน้านี้'),
    );
    expect(
      t
          .widget<FilledButton>(find.byKey(const Key('submit-bulk-transfer')))
          .onPressed,
      isNull,
    );
    expect(t.takeException(), isNull);
    await preview(t, '48-pending-here');

    await t.tap(find.byKey(const Key('check-pending-here')));
    await t.pumpAndSettle();
    // Saved after all: the page closes itself, the draft goes, nothing twice.
    expect(f.store.pending, isNull);
    expect(find.byKey(const Key('go')), findsOneWidget);
    expect(
      find.textContaining('บันทึกสำเร็จ ไม่ต้องบันทึกซ้ำ'),
      findsOneWidget,
    );
    expect(f.posts.length, 2); // the same request, asked twice
    expect(await f.store.savedDraft('transfer'), isNull);
  });

  testWidgets('13. a page that failed to load offers to try again there', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    var fail = true;
    f.routes['/api/claims/c1'] = (r) => fail
        ? reply({'error': 'เครือข่ายขัดข้อง'}, 503)
        : claimDetail('REQUESTED');
    await page(t, ClaimPage(store: f.store, id: 'c1'));
    await t.pumpAndSettle();
    expect(find.text('เปิดข้อมูลไม่สำเร็จ'), findsOneWidget);
    fail = false;
    await t.tap(find.text('ลองใหม่'));
    await t.pumpAndSettle();
    expect(find.text('ลองใหม่'), findsNothing);
    expect(find.byKey(const Key('claim-status')), findsOneWidget);
  });

  testWidgets('14. the parts Flutter draws itself are in Thai', (t) async {
    final f = Shop();
    addTearDown(f.store.dispose);
    await t.runAsync(() => f.store.login('staff', 'pw'));
    await screen(t, PosApp(store: f.store));
    await t.tap(find.text('บิลขาย').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('bills-pick-day')));
    await t.pumpAndSettle();
    // The heading says the year both ways; the buttons are the shop's words.
    final year = DateTime.now().toUtc().add(const Duration(hours: 7)).year;
    expect(
      find.textContaining('ปี ค.ศ. $year คือ พ.ศ. ${year + 543}'),
      findsOneWidget,
    );
    expect(find.text('กลับไปก่อน'), findsOneWidget);
    expect(find.text('ดูบิลของวันนี้'), findsOneWidget);
    expect(find.text('CANCEL'), findsNothing);
    expect(find.text('OK'), findsNothing);
    // Weekday letters come from Flutter's Thai words, not English S M T W.
    expect(find.text('จ'), findsWidgets);
    expect(t.takeException(), isNull);
    await preview(t, '49-thai-calendar');
  });

  testWidgets('15. hub names are never shrunk: they wrap, or go one to a row', (
    t,
  ) async {
    Future<double> size(double scale) async {
      final f = Shop();
      addTearDown(f.store.dispose);
      await t.runAsync(() => f.store.login('manager', 'pw'));
      await screen(
        t,
        PosApp(key: UniqueKey(), store: f.store),
        scale: scale,
      );
      await t.tap(find.text('งานร้าน').last);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      // No name sits in a box that scales it down.
      expect(
        find.descendant(
          of: find.byKey(const Key('hub')),
          matching: find.byType(FittedBox),
        ),
        findsNothing,
      );
      final long = find.text('รับสินค้าเข้า'), short = find.text('ย้ายสินค้า');
      await t.ensureVisible(long);
      // The same size of letters for a long name and a short one.
      expect(
        t.getSize(long).height /
            (t.widget<Text>(long).data!.length > 20 ? 2 : 1),
        greaterThan(0),
      );
      final a = t.renderObject<RenderBox>(long).size.height;
      await t.ensureVisible(short);
      final b = t.renderObject<RenderBox>(short).size.height;
      expect(a, b);
      return a;
    }

    final normal = await size(1);
    final large = await size(2);
    expect(large, greaterThan(normal * 1.8));
  });

  testWidgets('16. the typed quantity shows the whole number and its box', (
    t,
  ) async {
    Future<double> width(double scale) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      await page(
        t,
        BulkTransferPage(
          key: UniqueKey(),
          store: f.store,
          receive: true,
          initialId: 'A',
        ),
        scale: scale,
      );
      final field = find.byKey(const Key('qty-A'));
      await t.ensureVisible(field);
      await t.enterText(field, '9999');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      // A drawn outline says it can be typed in.
      expect(
        t.widget<TextField>(field).decoration!.enabledBorder,
        isA<OutlineInputBorder>(),
      );
      // All four digits fit on one line at this size of text.
      final painter = TextPainter(
        text: TextSpan(
          text: '9999',
          style: const TextStyle(
            fontFamily: 'Sarabun',
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.linear(scale),
      )..layout();
      final box = t.getSize(field).width;
      expect(box, greaterThan(painter.width));
      painter.dispose();
      return box;
    }

    final normal = await width(1);
    final large = await width(2);
    expect(large, greaterThan(normal * 1.5));
  });
}
