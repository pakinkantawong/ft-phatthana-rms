import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/ui/app.dart';
import 'package:ft_rms/ui/selling.dart';

import 'v2_test.dart' show Fake, sku;
import 'ui_flow_test.dart' show ShopFixture, screen;

void main() {
  testWidgets(
    'bottom tabs return to top on repeat and switch without clearing cart',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.data['products'] = [
        for (var i = 0; i < 60; i++) sku('ITEM$i', model: 'MODEL$i'),
      ];
      final receipt = ShopFixture().receipt;
      f.routes['/api/sales'] = (_) => {
        'rows': [
          for (var i = 0; i < 40; i++) {...receipt, 'id': 'BILL$i'},
        ],
        'next': null,
      };
      await screen(t, PosApp(store: f.store));
      final sale = t.state<SellingViewState>(find.byType(SellingView));
      sale.cart['ITEM0'] = 2;
      const labels = ['ขายสินค้า', 'สต็อก', 'บิลขาย', 'งานร้าน'];
      Finder tab(int i) => find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(labels[i]),
      );
      for (var i = 0; i < labels.length; i++) {
        await t.tap(tab(i));
        await t.pumpAndSettle();
        final list = find.byType(ListView).first;
        final controller = t.widget<ListView>(list).controller!;
        await t.drag(list, const Offset(0, -450));
        await t.pumpAndSettle();
        expect(controller.offset, greaterThan(0), reason: labels[i]);
        await t.tap(tab(i));
        await t.pumpAndSettle();
        expect(controller.offset, 0, reason: 'repeat ${labels[i]}');
        await t.drag(list, const Offset(0, -450));
        await t.pumpAndSettle();
        await t.tap(tab((i + 1) % 4));
        await t.pumpAndSettle();
        await t.tap(tab(i));
        await t.pumpAndSettle();
        expect(controller.offset, 0, reason: 'return ${labels[i]}');
      }
      expect(sale.cart, {'ITEM0': 2});
      expect(f.posts, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('each tab refreshes by pulling down even with a short list', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    var stateReads = 0;
    var billReads = 0;
    f.routes['/api/state'] = (_) {
      stateReads++;
      return f.store.data;
    };
    f.routes['/api/sales'] = (_) {
      billReads++;
      return {'rows': [], 'next': null};
    };
    f.routes['/api/auth/login'] = (_) => {
      'csrf_token': 'test-token',
      'user': f.store.user,
    };
    await t.runAsync(() => f.store.login('01', 'test-password'));
    await screen(t, PosApp(store: f.store));
    expect(find.byKey(const Key('refresh-shop')), findsNothing);
    for (final name in ['ขายสินค้า', 'สต็อก', 'บิลขาย', 'งานร้าน']) {
      await t.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(name),
        ),
      );
      await t.pumpAndSettle();
      final before = name == 'บิลขาย' ? billReads : stateReads;
      await t.drag(find.byType(ListView).first, const Offset(0, 450));
      await t.pumpAndSettle();
      expect(
        name == 'บิลขาย' ? billReads : stateReads,
        greaterThan(before),
        reason: name,
      );
    }
    expect(f.posts.where((r) => r.path != '/api/auth/login'), isEmpty);
    expect(t.takeException(), isNull);
  });
}
