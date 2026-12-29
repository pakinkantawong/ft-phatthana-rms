import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/theme.dart';

import 'v2_test.dart' show Fake, show;
import 'ui_flow_test.dart' show screen, preview, loadPreviewFonts;

void main() {
  setUpAll(loadPreviewFonts);
  testWidgets(
    'checkout blocks an unconfirmed price refreshed from another device',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      final cart = {'A': 1, 'B': 1};
      await show(
        t,
        CheckoutPage(store: f.store, cart: cart, location: 'shelf'),
      );
      f.store.product('A')['price_confirmed'] = false;
      f.store.notifyListeners();
      await t.pumpAndSettle();
      expect(
        t.widget<FilledButton>(find.byKey(const Key('confirm-sale'))).onPressed,
        isNull,
      );
      expect(find.byKey(const Key('gone-panel')), findsOneWidget);
      expect(f.posts, isEmpty);
      await t.ensureVisible(find.byKey(const Key('drop-gone')));
      await t.tap(find.byKey(const Key('drop-gone')));
      await t.pumpAndSettle();
      expect(cart, {'B': 1});
      expect(find.byKey(const Key('gone-panel')), findsNothing);
      expect(
        t.widget<FilledButton>(find.byKey(const Key('confirm-sale'))).onPressed,
        isNotNull,
      );
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'searching an empty size does not label the whole model sold out',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.product('A')
        ..['shelf'] = 0
        ..['box'] = 0;
      await show(t, Scaffold(body: InventoryView(store: f.store)));
      expect(find.byKey(const Key('low-pending')), findsNothing);
      expect(find.byKey(const Key('inventory-result-count')), findsNothing);
      await t.enterText(find.byKey(const Key('inventory-search')), ' M');
      await t.pumpAndSettle();
      expect(find.byKey(const Key('inventory-result-count')), findsOneWidget);
      expect(find.text('สี/ไซซ์ที่แสดงหมด'), findsOneWidget);
      expect(find.text('สินค้าหมด'), findsNothing);
      expect(find.text('เฉพาะสี/ไซซ์ที่แสดง'), findsOneWidget);
      expect(
        t.widget<Pieces>(find.byKey(const Key('stock-split-M1'))).text,
        'ในกล่อง 0',
      );
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('pending approval is readable on a phone with enlarged text', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.product('A')
      ..['price_confirmed'] = false
      ..['name'] = 'เสื้อนักเรียน';
    await screen(
      t,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: posTheme(),
        home: Scaffold(body: InventoryView(store: f.store)),
      ),
      size: const Size(390, 844),
      scale: 1.3,
    );
    await t.tap(find.byKey(const Key('filter-สถานะสต็อก')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('รอยืนยันราคา').last);
    await t.pumpAndSettle();
    expect(find.text('แสดง 1 รุ่น · 1 สี/ไซซ์'), findsOneWidget);
    expect(find.textContaining('รอผู้จัดการยืนยันราคา'), findsOneWidget);
    expect(find.textContaining('เปิดสินค้า แล้วกดแก้ไข'), findsOneWidget);
    expect(t.takeException(), isNull);
    await preview(t, 'inventory-pending-272');
  });
}
