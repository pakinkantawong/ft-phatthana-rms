// What was typed and not sent yet survives closing the app: the numbers of a
// stock count and a list of goods being moved. Each page here is opened anew
// on the same store, which is what reopening the app does.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/operations.dart';

import 'v2_test.dart' show Fake, show;

void main() {
  Map<String, dynamic> count() => {
    'id': 'k1',
    'number': 'SC-00001',
    'location': 'shelf',
    'status': 'counting',
    'created_by': 'me',
    'created_name': 'Tester',
    'created_at': '2026-09-28T03:00:00Z',
    'items': [
      for (final (id, size) in [('A', 'M'), ('B', 'L')])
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
  String typed(WidgetTester t, String key) =>
      t.widget<TextField>(find.byKey(Key(key))).controller!.text;

  testWidgets('the numbers of a stock count come back after the app closes', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/counts/k1/submit'] = (r) => {
      ...count(),
      'status': 'submitted',
      'items': [
        for (final i in count()['items'] as List)
          {...i as Map, 'counted': (r.data['counted'] as Map)[i['id']]},
      ],
    };
    await show(t, CountPage(key: UniqueKey(), store: f.store, count: count()));
    expect(find.byKey(const Key('count-restored')), findsNothing);
    await t.enterText(find.byKey(const Key('count-A')), '7');
    await t.pumpAndSettle();
    expect(await f.store.savedDraft('count_k1'), {'A': '7'});

    await show(t, CountPage(key: UniqueKey(), store: f.store, count: count()));
    expect(typed(t, 'count-A'), '7');
    expect(typed(t, 'count-B'), '');
    expect(find.byKey(const Key('count-restored')), findsOneWidget);

    // Somebody else on this phone gets none of it.
    f.store.user = {'id': 'other', 'role': 'staff', 'name': 'Other'};
    expect(await f.store.savedDraft('count_k1'), isNull);
    f.store.user = {'id': 'me', 'role': 'staff', 'name': 'Tester'};

    // Sent: nothing is kept.
    await t.enterText(find.byKey(const Key('count-B')), '5');
    await t.tap(find.byKey(const Key('submit-count')));
    await t.pumpAndSettle();
    expect(f.posts.single.data['counted'], {'A': 7, 'B': 5});
    expect(await f.store.savedDraft('count_k1'), isNull);
  });

  testWidgets('a list of goods being moved comes back after the app closes', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    Future<void> add(String id, String quantity) async {
      await t.tap(find.byKey(const Key('add-line')));
      await t.pumpAndSettle();
      await t.tap(find.text('$id · กล่อง 5 · เชลฟ์ 5'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(Key('qty-$id')), quantity);
      await t.pumpAndSettle();
    }

    await show(t, BulkTransferPage(key: UniqueKey(), store: f.store));
    expect(find.byKey(const Key('draft-restored')), findsNothing);
    await add('A', '2');

    await show(t, BulkTransferPage(key: UniqueKey(), store: f.store));
    expect(find.byKey(const Key('draft-restored')), findsOneWidget);
    expect(typed(t, 'qty-A'), '2');

    // A list opened for one product from its page neither reads the draft
    // nor replaces it.
    await show(
      t,
      BulkTransferPage(key: UniqueKey(), store: f.store, initialId: 'B'),
    );
    expect(find.byKey(const Key('draft-restored')), findsNothing);
    expect(find.byKey(const Key('qty-A')), findsNothing);
    expect(await f.store.savedDraft('transfer'), isNotNull);

    // "Start anew" empties the list, and the draft goes with it.
    await show(t, BulkTransferPage(key: UniqueKey(), store: f.store));
    expect(typed(t, 'qty-A'), '2');
    await t.tap(find.byKey(const Key('discard-draft')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('qty-A')), findsNothing);
    expect(await f.store.savedDraft('transfer'), isNull);

    // Saved: nothing is kept.
    await add('A', '3');
    expect(await f.store.savedDraft('transfer'), isNotNull);
    await t.tap(find.byKey(const Key('submit-bulk-transfer')));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/stock/transfers');
    expect(await f.store.savedDraft('transfer'), isNull);
    // A receipt keeps its own draft, apart from a transfer.
    expect(await f.store.savedDraft('receive'), isNull);
  });
}
