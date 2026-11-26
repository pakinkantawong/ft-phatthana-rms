import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/products.dart';

import 'v2_test.dart' show Fake, show;
import 'review_followup_test.dart' show CountingShop;

void main() {
  testWidgets('saleable shelf count excludes reserved and unpriced stock', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.product('A')['reserved'] = 2;
    f.store.product('B')['price_confirmed'] = false;
    await show(t, ProductPage(store: f.store, modelId: 'M1'));
    expect(
      t.widget<Text>(find.byKey(const Key('model-sellable'))).data,
      'ขายได้จากเชลฟ์ 8 ชิ้น',
    );
    expect(t.widget<Text>(find.byKey(const Key('sellable-A'))).data, '3 ชิ้น');
    expect(t.widget<Text>(find.byKey(const Key('sellable-B'))).data, '0 ชิ้น');
    expect(t.widget<Text>(find.byKey(const Key('sellable-D'))).data, '5 ชิ้น');
    expect(f.store.products.map((p) => p['shelf']), [5, 5, 5, 5]);
  });

  for (final source in ['box', 'shelf']) {
    testWidgets('transfer picker filters $source stock and allows viewing all', (
      t,
    ) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.product('A')['box'] = 0;
      f.store.product('B')['shelf'] = 0;
      await show(t, BulkTransferPage(store: f.store, receive: false));
      if (source == 'shelf') {
        await t.tap(find.text('เชลฟ์ → กล่อง'));
        await t.pumpAndSettle();
      }
      await t.tap(find.byKey(const Key('add-line')));
      await t.pumpAndSettle();
      final hidden = source == 'box' ? 'A' : 'B';
      String label(String id) =>
          '${f.store.product(id)['id']} · กล่อง ${f.store.product(id)['box']} · เชลฟ์ ${f.store.product(id)['shelf']}';
      expect(find.text(label(hidden)), findsNothing);
      expect(find.text(label(source == 'box' ? 'B' : 'A')), findsOneWidget);
      await t.tap(find.byKey(const Key('sku-source-all')));
      await t.pumpAndSettle();
      expect(find.text(label(hidden)), findsOneWidget);
      await t.tap(find.byKey(const Key('sku-source-only')));
      await t.pumpAndSettle();
      expect(find.text(label(hidden)), findsNothing);
      expect(f.posts, isEmpty);
    });
  }

  testWidgets(
    'drawer starts with its cash and keeps old rounds folded but actionable',
    (t) async {
      final f = CountingShop();
      f.routes['/api/cash'] = (_) => {
        'expected_cash': 106000,
        'rows': [],
        'opening_needed': false,
      };
      addTearDown(f.store.dispose);
      await show(t, DrawerPage(store: f.store), expandRounds: false);
      final waiting = find.byKey(const Key('rounds-waiting'));
      expect(waiting, findsOneWidget);
      expect(find.byKey(Key('count-${f.closed}')), findsNothing);
      expect(
        t.getTopLeft(find.byKey(const Key('drawer-cash'))).dy,
        lessThan(t.getTopLeft(waiting).dy),
      );
      await t.ensureVisible(waiting);
      await t.tap(find.textContaining('รอบที่รอนับหรือยืนยัน').first);
      await t.pumpAndSettle();
      final count = find.byKey(Key('count-${f.closed}'));
      expect(count, findsOneWidget);
      await t.ensureVisible(count);
      await t.tap(count);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('counted-cash')), findsOneWidget);
      expect(f.posts, isEmpty);
    },
  );
}
