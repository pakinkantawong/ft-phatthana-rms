// Every tap shows what it did, and a wrong tap is put right where it was made:
// the size picker, the product card, the cart, an unanswered sale, a stock count.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/main.dart';
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/theme.dart' show Pieces;
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/reports.dart';
import 'package:ft_rms/ui/theme.dart' show baht, personName;

import 'helpers/fakes.dart';
import 'ui_flow_test.dart' show ShopFixture, screen;
import 'v2_test.dart' show Fake, show;

Finder inside(String key, String tooltip) => find.descendant(
  of: find.byKey(Key(key)),
  matching: find.byTooltip(tooltip),
);

String shown(WidgetTester t, String key) => t
    .widgetList<Text>(
      find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)),
    )
    .map((w) => w.data ?? '')
    .join(' | ');

Future<ShopFixture> selling(WidgetTester t) async {
  final f = ShopFixture();
  addTearDown(f.store.dispose);
  await t.runAsync(() => f.store.login('staff', 'pw'));
  await screen(t, PosApp(store: f.store));
  return f;
}

void main() {
  testWidgets('a size is added only with its +, and taken back with its −', (
    t,
  ) async {
    await selling(t);
    await t.tap(find.text('เสื้อนักเรียนชาย แขนสั้น'));
    await t.pumpAndSettle();
    expect(
      find.text('กด + เพื่อเพิ่มทีละชิ้น กด − เพื่อเอาออก'),
      findsOneWidget,
    );
    // Touching the size itself does nothing.
    await t.tap(find.byKey(const Key('size-SHIRT40')));
    await t.pumpAndSettle();
    expect(find.text('ปิด'), findsOneWidget);
    expect(shown(t, 'size-SHIRT40'), contains('เชลฟ์เหลือ'));

    await t.tap(inside('size-SHIRT40', 'เพิ่มจำนวน'));
    await t.pumpAndSettle();
    await t.tap(inside('size-SHIRT40', 'เพิ่มจำนวน'));
    await t.pumpAndSettle();
    expect(shown(t, 'size-SHIRT40'), contains('| 2'));
    expect(find.text('เสร็จ · ตะกร้า 2 ชิ้น'), findsOneWidget);
    // One too many: the − on the same row takes it back.
    await t.tap(inside('size-SHIRT40', 'ลดจำนวน'));
    await t.pumpAndSettle();
    expect(shown(t, 'size-SHIRT40'), contains('| 1'));
    expect(find.text('เสร็จ · ตะกร้า 1 ชิ้น'), findsOneWidget);
    await t.tap(inside('size-SHIRT40', 'ลดจำนวน'));
    await t.pumpAndSettle();
    expect(find.text('ปิด'), findsOneWidget);
  });

  testWidgets(
    'the card counts the shelf, shows the box, and adds by its button',
    (t) async {
      await selling(t);
      await t.enterText(find.byType(TextField), 'SHIRT38');
      await t.pumpAndSettle();
      expect(find.text('เพิ่ม'), findsOneWidget);
      expect(
        t.widget<Pieces>(find.byKey(const Key('shelf-SHIRT38'))).text,
        startsWith('เชลฟ์เหลือ'),
      );
      expect(
        t.widget<Text>(find.byKey(const Key('box-SHIRT38'))).data,
        startsWith('ในกล่อง'),
      );
      // The card itself is not a button: only the worded button adds.
      await t.tap(find.text('เสื้อนักเรียนชาย แขนสั้น'));
      await t.pumpAndSettle();
      expect(find.text('ยังไม่ได้เลือกสินค้า'), findsOneWidget);

      await t.tap(find.byTooltip('เพิ่ม SHIRT38'));
      await t.pumpAndSettle();
      expect(find.text('ตะกร้า · 1 ชิ้น'), findsOneWidget);
      expect(
        t.widget<Pieces>(find.byKey(const Key('shelf-SHIRT38'))).text,
        contains('ในตะกร้า 1'),
      );
      // In the bill, the card carries − number +: a piece too many goes back here.
      await t.tap(inside('card-qty-SHIRT38', 'เพิ่มจำนวน'));
      await t.pumpAndSettle();
      expect(find.text('ตะกร้า · 2 ชิ้น'), findsOneWidget);
      await t.tap(inside('card-qty-SHIRT38', 'ลดจำนวน'));
      await t.pumpAndSettle();
      await t.tap(inside('card-qty-SHIRT38', 'ลดจำนวน'));
      await t.pumpAndSettle();
      expect(find.text('ยังไม่ได้เลือกสินค้า'), findsOneWidget);
      expect(find.text('เพิ่ม'), findsOneWidget);
      // The cart is opened by a button that says so, shown only when there is a cart.
      expect(find.byKey(const Key('open-cart')), findsNothing);
    },
  );

  testWidgets('a line taken out of the cart can be put back; clearing asks', (
    t,
  ) async {
    await selling(t);
    await t.enterText(find.byType(TextField), 'SHIRT38');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('เพิ่ม SHIRT38'));
    await t.pumpAndSettle();
    await t.tap(inside('card-qty-SHIRT38', 'เพิ่มจำนวน'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('open-cart')));
    await t.pumpAndSettle();

    // Down to none: the line goes, and stays listed as taken out.
    await t.tap(find.byTooltip('ลดจำนวน').last);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('ลดจำนวน').last);
    await t.pumpAndSettle();
    expect(find.text('ตะกร้าว่าง'), findsOneWidget);
    expect(find.textContaining('เอาออกแล้ว:'), findsOneWidget);
    await t.tap(find.byKey(const Key('undo-SHIRT38')));
    await t.pumpAndSettle();
    expect(find.text('ตะกร้าว่าง'), findsNothing);
    expect(find.textContaining('เอาออกแล้ว:'), findsNothing);
    expect(find.textContaining('สีขาว · ไซซ์ 38'), findsWidgets);

    // Clearing everything asks first, and says how much goes.
    await t.tap(find.byKey(const Key('clear-cart')));
    await t.pumpAndSettle();
    expect(find.text('ล้างตะกร้า?'), findsOneWidget);
    expect(find.textContaining('1 รายการ รวม 1 ชิ้น'), findsOneWidget);
    // The way out of a dialog says what it leaves alone, never "ยกเลิก".
    expect(find.text('ยกเลิก'), findsNothing);
    await t.tap(find.text('ไม่ล้าง'));
    await t.pumpAndSettle();
    expect(find.textContaining('สีขาว · ไซซ์ 38'), findsWidgets);
    await t.tap(find.byKey(const Key('clear-cart')));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'ล้างตะกร้า'));
    await t.pumpAndSettle();
    expect(find.text('ยังไม่ได้เลือกสินค้า'), findsOneWidget);
  });

  testWidgets('who is signed in is in the top bar, not on a line of its own', (
    t,
  ) async {
    await selling(t);
    expect(
      t.widget<Text>(find.byKey(const Key('signed-in'))).data,
      'คุณสมศรี · พนักงาน',
    );
  });

  test('a name is called คุณ once, also when the account already says it', () {
    expect(personName('สมศรี'), 'คุณสมศรี');
    expect(personName('คุณวรวัฒน์'), 'คุณวรวัฒน์');
    expect(personName(' คุณ วรวัฒน์ '), 'คุณ วรวัฒน์');
    expect(personName(null), '');
  });

  testWidgets('an unanswered sale is checked on the payment page itself', (
    t,
  ) async {
    var attempts = 0;
    final keys = <String>[];
    const receipt = {'id': 'FT-00007', 'total': 18000, 'change': 2000};
    final store = PosStore(
      vault: MemoryVault(),
      realtime: false,
      client: Dio()
        ..httpClientAdapter = Adapter((r) async {
          if (r.path == '/api/auth/login') {
            return reply({'csrf_token': 'token', 'user': user});
          }
          if (r.path == '/api/state') {
            return reply({
              'products': [
                {
                  'id': 'SKU1',
                  'name': 'เสื้อนักเรียน',
                  'color': 'ขาว',
                  'size': 'M',
                  'price': 18000,
                  'box': 10,
                  'shelf': 3,
                },
              ],
              'sales': [],
              'movements': [],
            });
          }
          if (r.path == '/api/sales') {
            keys.add(r.headers['Idempotency-Key'] as String);
            if (++attempts == 1) {
              throw DioException(
                requestOptions: r,
                type: DioExceptionType.receiveTimeout,
              );
            }
            return reply(receipt, 201);
          }
          return reply({'status': 'ok', 'api': '1.13.0'});
        }),
    );
    addTearDown(store.dispose);
    await t.runAsync(() => store.login('07', '482913'));

    Json? result;
    await show(
      t,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => result = await Navigator.push<Json>(
              context,
              MaterialPageRoute(
                builder: (_) => CheckoutPage(
                  store: store,
                  cart: const {'SKU1': 1},
                  location: 'shelf',
                  locations: const {'SKU1': 'shelf'},
                ),
              ),
            ),
            child: const Text('pay'),
          ),
        ),
      ),
    );
    await t.tap(find.text('pay'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('pending-panel')), findsNothing);
    await t.enterText(find.byType(TextField).first, '200');
    await t.tap(find.byKey(const Key('confirm-sale')));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await t.pumpAndSettle();

    // The answer never came: the page says so and offers the check itself.
    expect(find.text('ยังไม่รู้ว่าบิลนี้บันทึกแล้วหรือยัง'), findsOneWidget);
    expect(
      t.widget<FilledButton>(find.byKey(const Key('confirm-sale'))).onPressed,
      isNull,
    );
    await t.ensureVisible(find.byKey(const Key('check-pending')));
    await t.tap(find.byKey(const Key('check-pending')));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await t.pumpAndSettle();

    // Same request, same key: one bill, and the page closes with its receipt.
    expect(keys.length, 2);
    expect(keys.toSet().length, 1);
    expect(result?['id'], 'FT-00007');
    expect(store.pending, isNull);
    expect(find.byKey(const Key('confirm-sale')), findsNothing);
  });

  testWidgets(
    'changing the place of a receipt adds the two lines of a product',
    (t) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      await t.runAsync(() => f.store.login('staff', 'pw'));
      await show(
        t,
        BulkTransferPage(store: f.store, receive: true, initialId: 'SHIRT38'),
      );
      final place = find.byKey(const Key('stock-location'));
      // Shelf first, box second, as on every page.
      final segments = t.widget<SegmentedButton<String>>(place).segments;
      expect([for (final s in segments) s.value], ['shelf', 'box']);

      // The same shirt twice: 5 for the shelf, 3 for the box.
      await t.enterText(find.byKey(const Key('qty-SHIRT38')), '5');
      await t.pump();
      await t.tap(find.byKey(const Key('line-place-SHIRT38')));
      await t.pumpAndSettle();
      expect(find.text('เก็บที่เชลฟ์'), findsOneWidget);
      await t.tap(find.byKey(const Key('add-line')));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('SHIRT38').last);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('qty-SHIRT38')), findsNWidgets(2));
      await t.enterText(find.byKey(const Key('qty-SHIRT38')).last, '3');
      await t.pump();

      // The whole receipt goes to the shelf: one line, 8 pieces, and the page says so.
      await t.tap(find.descendant(of: place, matching: find.text('เชลฟ์')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('qty-SHIRT38')), findsOneWidget);
      expect(
        t
            .widget<TextField>(find.byKey(const Key('qty-SHIRT38')))
            .controller!
            .text,
        '8',
      );
      expect(find.textContaining('รวมเป็น 8 ชิ้น'), findsOneWidget);
      expect(find.text('เก็บที่เชลฟ์'), findsOneWidget);
    },
  );

  testWidgets('the unpaid cart comes back after the app was closed', (t) async {
    final f = await selling(t);
    await t.enterText(find.byType(TextField), 'SHIRT38');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('เพิ่ม SHIRT38'));
    await t.pumpAndSettle();
    await t.tap(inside('card-qty-SHIRT38', 'เพิ่มจำนวน'));
    await t.pumpAndSettle();
    expect(find.text('ตะกร้า · 2 ชิ้น'), findsOneWidget);
    expect(await f.store.savedCart(), {'SHIRT38': 2});

    // The app is closed and opened again by the same person.
    await t.pumpWidget(const SizedBox.shrink());
    await screen(t, PosApp(store: f.store));
    await t.pumpAndSettle();
    expect(find.text('ตะกร้า · 2 ชิ้น'), findsOneWidget);
    expect(
      find.textContaining('นำตะกร้าที่ทำค้างไว้กลับมาให้ครบ 1 รายการ'),
      findsOneWidget,
    );
    await t.tap(find.byKey(const Key('notices-seen')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cart-notices')), findsNothing);

    // Somebody else on this phone does not get it.
    f.store.user = {'id': 'another', 'role': 'staff', 'name': 'อีกคน'};
    expect(await f.store.savedCart(), isEmpty);
  });

  testWidgets(
    'a price changed or a product deleted elsewhere is said, not hidden',
    (t) async {
      final f = await selling(t);
      await t.enterText(find.byType(TextField), 'SHIRT38');
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('เพิ่ม SHIRT38'));
      await t.pumpAndSettle();
      final shirt = f.products.firstWhere((p) => p['id'] == 'SHIRT38');
      final before = shirt['price'] as int;

      shirt['price'] = before + 2000;
      await t.runAsync(f.store.refresh);
      await t.pumpAndSettle();
      expect(
        find.textContaining(
          'เปลี่ยนจาก ${baht(before)} เป็น ${baht(before + 2000)}',
        ),
        findsOneWidget,
      );
      expect(find.text(baht(before + 2000)), findsWidgets);

      f.products.remove(shirt);
      await t.runAsync(f.store.refresh);
      await t.pumpAndSettle();
      expect(
        find.textContaining('ถูกนำออกจากตะกร้า เพราะสินค้านี้ถูกลบแล้ว'),
        findsOneWidget,
      );
      expect(find.text('ยังไม่ได้เลือกสินค้า'), findsOneWidget);
    },
  );

  testWidgets('bills are narrowed to a day; a search is cleared with one tap', (
    t,
  ) async {
    final f = Fake();
    final asked = <Map<String, dynamic>>[];
    f.routes['/api/sales'] = (r) {
      asked.add(Map.of(r.queryParameters));
      return {'rows': [], 'next': null};
    };
    await show(t, Scaffold(body: HistoryView(store: f.store)));
    expect(asked.last.containsKey('day'), false);
    final now = DateTime.now().toUtc().add(const Duration(hours: 7));
    String iso(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    await t.tap(find.byKey(const Key('bills-วันนี้')));
    await t.pumpAndSettle();
    expect(asked.last['day'], iso(now));
    await t.tap(find.byKey(const Key('bills-เมื่อวาน')));
    await t.pumpAndSettle();
    expect(asked.last['day'], iso(now.subtract(const Duration(days: 1))));
    await t.tap(find.byKey(const Key('bills-ทุกวัน')));
    await t.pumpAndSettle();
    expect(asked.last.containsKey('day'), false);
    expect(find.byKey(const Key('bills-pick-day')), findsOneWidget);

    // What was typed goes with one tap on the ×, and the list is asked again.
    expect(find.byKey(const Key('clear-bill-search')), findsNothing);
    await t.enterText(find.byType(TextField), 'FT-0001');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(asked.last['q'], 'FT-0001');
    await t.tap(find.byKey(const Key('clear-bill-search')));
    await t.pumpAndSettle();
    expect(asked.last['q'], '');
    expect(find.byKey(const Key('clear-bill-search')), findsNothing);
  });

  testWidgets('the product search on the selling page has a clear button', (
    t,
  ) async {
    await selling(t);
    expect(find.byKey(const Key('clear-search')), findsNothing);
    await t.enterText(find.byType(TextField), 'ไม่มีสินค้านี้');
    await t.pumpAndSettle();
    expect(find.text('ไม่พบสินค้า'), findsOneWidget);
    await t.tap(find.byKey(const Key('clear-search')));
    await t.pumpAndSettle();
    expect(find.text('ไม่พบสินค้า'), findsNothing);
    expect(find.text('เสื้อนักเรียนชาย แขนสั้น'), findsOneWidget);
  });

  testWidgets('a greyed button says, just above it, what is missing', (
    t,
  ) async {
    String? why() => find.byKey(const Key('why-not')).evaluate().isEmpty
        ? null
        : t.widget<Text>(find.byKey(const Key('why-not'))).data;
    final f = Fake();
    addTearDown(f.store.dispose);

    // Nothing chosen to move yet.
    await show(t, BulkTransferPage(store: f.store));
    expect(why(), 'เพิ่มสินค้าอย่างน้อยหนึ่งรายการก่อน');

    // More than the box holds: the reason names the item and the number.
    await show(
      t,
      BulkTransferPage(key: UniqueKey(), store: f.store, initialId: 'A'),
    );
    expect(why(), isNull);
    await t.enterText(find.byKey(const Key('qty-A')), '9');
    await t.pumpAndSettle();
    expect(why(), contains('กล่องมีแค่ 5 ชิ้น'));
    await t.enterText(find.byKey(const Key('qty-A')), '2');
    await t.pumpAndSettle();
    expect(why(), isNull);

    // No connection: every save button says so.
    f.store.online = false;
    f.store.notifyListeners();
    await t.pumpAndSettle();
    expect(why(), contains('ยังไม่เชื่อมต่อ'));
    f.store.online = true;

    // Nothing picked to count.
    await show(t, CountStartPage(store: f.store));
    expect(why(), contains('แตะเลือกสินค้าที่จะนับก่อน'));
    await t.tap(find.byKey(const Key('pick-all')));
    await t.pumpAndSettle();
    expect(why(), isNull);
  });

  testWidgets('cancelling a bill and a refund say a mistake at its field', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    String? at(Finder field) =>
        t.widget<TextField>(field).decoration!.errorText;
    await show(
      t,
      CancelSalePage(
        store: f.store,
        receipt: {
          'id': 'FT-00009',
          'uuid': 'sale-uuid',
          'location': 'shelf',
          'method': 'พร้อมเพย์',
          'total': 36000,
          'lines': [
            {
              'id': 'A',
              'name': 'Shirt',
              'color': 'White',
              'size': 'M',
              'qty': 1,
            },
          ],
        },
      ),
    );
    final reason = find.byKey(const Key('cancel-reason'));
    await t.tap(find.byKey(const Key('confirm-cancel')));
    await t.pumpAndSettle();
    expect(at(reason), 'กรอกเหตุผลที่ยกเลิกบิลนี้');
    await t.enterText(reason, 'คิดเงินผิด');
    await t.tap(find.byKey(const Key('confirm-cancel')));
    await t.pumpAndSettle();
    // A PromptPay refund needs its slip: said right at the slip.
    expect(at(reason), isNull);
    expect(
      t.widget<Text>(find.byKey(const Key('evidence-error'))).data,
      'คืนเงินพร้อมเพย์ต้องแนบสลิปการโอนคืนก่อน',
    );
    expect(f.posts, isEmpty);

    await show(t, FailedSaleRefundPage(store: f.store));
    await t.tap(find.text('บันทึกคืนเงิน'));
    await t.pumpAndSettle();
    expect(find.text('ใส่ยอดคืนเป็นตัวเลข มากกว่า 0'), findsOneWidget);
    expect(find.text('กรอกเหตุผลที่คืนเงิน'), findsOneWidget);
    expect(f.posts, isEmpty);
  });

  testWidgets('the page of a job opens its own steps, and goes back to work', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    await show(t, BulkTransferPage(store: f.store, receive: true));
    expect(find.text('วิธีทำ'), findsOneWidget);
    await t.tap(find.byKey(const Key('page-help')));
    await t.pumpAndSettle();
    final sheet = find.byKey(const Key('help-sheet'));
    expect(
      find.descendant(of: sheet, matching: find.text('วิธีทำ: รับสินค้าเข้า')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: sheet,
        matching: find.textContaining('ยืนยันรับเข้า'),
      ),
      findsOneWidget,
    );
    await t.tap(find.byKey(const Key('help-close')));
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(find.byKey(const Key('submit-bulk-transfer')), findsOneWidget);
  });
}
