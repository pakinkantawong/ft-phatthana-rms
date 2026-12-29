// Fewer taps for staff (2.17.3): what the usability trial of 8 Dec 2026 found
// cost an extra press or a wrong one.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/main.dart';
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/ui/qr_pay.dart';
import 'package:ft_rms/ui/selling.dart';
import 'package:ft_rms/ui/theme.dart';

import 'ui_flow_test.dart' show ShopFixture, screen, loadPreviewFonts;

void main() {
  setUpAll(loadPreviewFonts);

  testWidgets('after a sale the search starts empty for the next customer', (
    t,
  ) async {
    final f = ShopFixture();
    addTearDown(f.store.dispose);
    await t.runAsync(() => f.store.login('staff', 'pw'));
    await screen(t, PosApp(store: f.store));
    final field = find.widgetWithText(TextField, 'ค้นหาสินค้า');
    await t.enterText(field, 'ฟ้า M');
    await t.pumpAndSettle();
    t.state<SellingViewState>(find.byType(SellingView)).clear();
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '');
    expect(find.byKey(const Key('clear-search')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'no shop QR yet: said before QR is chosen, and the QR button cannot be pressed',
    (t) async {
      final f = ShopFixture()
        ..transfers = {
          'qr': false,
          'follow': 0,
          'review': 0,
          'adjustments': 0,
        };
      addTearDown(f.store.dispose);
      await t.runAsync(() => f.store.login('staff', 'pw'));
      await screen(
        t,
        MaterialApp(
          theme: posTheme(),
          home: CheckoutPage(
            store: f.store,
            cart: const {'SHIRT38': 1},
            location: 'shelf',
          ),
        ),
      );
      expect(find.byKey(const Key('qr-missing')), findsOneWidget);
      // Cash is untouched by it.
      final sale = find.byKey(const Key('confirm-sale'));
      expect(find.text('ยืนยันขาย'), findsOneWidget);
      await t.tap(find.text('สแกน QR'));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(sale).onPressed, isNull);
      expect(find.text('ยังรับโอนไม่ได้ ร้านยังไม่ได้ตั้ง QR'), findsOneWidget);
      // The manager sets it on another device: the page follows.
      f.transfers = {'qr': true, 'follow': 0, 'review': 0, 'adjustments': 0};
      await t.runAsync(f.store.refresh);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('qr-missing')), findsNothing);
      expect(t.widget<FilledButton>(sale).onPressed, isNotNull);
      expect(find.text('แสดง QR ร้านให้ลูกค้าโอน'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('an old server that says nothing about the QR is not blocked', (
    t,
  ) async {
    final f = ShopFixture();
    addTearDown(f.store.dispose);
    await t.runAsync(() => f.store.login('staff', 'pw'));
    expect(f.store.storeQrMissing, isFalse);
  });

  testWidgets(
    'a tap on the employee number selects it whole, so the next person types over it',
    (t) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      await screen(t, PosApp(store: f.store));
      final field = find.byKey(const Key('username'));
      await t.enterText(field, '02');
      await t.pump();
      await t.tap(field);
      await t.pump();
      final c = t.widget<TextField>(field).controller!;
      expect(c.selection.start, 0);
      expect(c.selection.end, 2);
    },
  );

  testWidgets('no new-slip notice over an open transfer page', (t) async {
    final f = ShopFixture()
      ..transfers = {'qr': true, 'follow': 1, 'review': 0, 'adjustments': 0};
    addTearDown(f.store.dispose);
    await t.runAsync(() => f.store.login('staff', 'pw'));
    await screen(t, PosApp(store: f.store));
    QrPages.open++;
    addTearDown(() => QrPages.open--);
    f.transfers = {'qr': true, 'follow': 2, 'review': 1, 'adjustments': 0};
    await t.runAsync(f.store.refresh);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(f.store.slipArrivals.value, 1);
    expect(find.byKey(const Key('slip-arrived')), findsNothing);
  });

  test('a transfer reads the same on the receipt as on the button', () {
    expect(methodLabel('พร้อมเพย์'), 'โอน QR');
    expect(methodLabel('เงินสด'), 'เงินสด');
  });
}
