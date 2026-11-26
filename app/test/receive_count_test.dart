// A delivery and a stock count without typing one line at a time: a whole
// product at once with one purchase price, scanning one piece after another,
// and starting from the supplier's last receipt. The company a product comes
// from is named before its own name.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/scanner.dart';
import 'package:ft_rms/ui/theme.dart';

import 'v2_test.dart' show Fake, show;

void main() {
  const bcs = {'id': 's-bc', 'code': 'BC', 'name': 'BCS'};
  String typed(WidgetTester t, String key) =>
      t.widget<TextField>(find.byKey(Key(key))).controller!.text;
  double top(WidgetTester t, String key) =>
      t.getTopLeft(find.byKey(Key(key))).dy;

  test('sizes are ordered small to large, a prefix keeping its own run', () {
    Map<String, String> v(String size, [String color = '']) => {
      'size': size,
      'color': color,
    };
    final sizes = [
      v('XL'),
      v('JM'),
      v('40'),
      v('S'),
      v('2XL'),
      v('JS'),
      v('38'),
      v('M'),
      v('ฟรีไซซ์'),
    ]..sort(compareVariants);
    expect(sizes.map((s) => s['size']), [
      '38',
      '40',
      'S',
      'M',
      'XL',
      '2XL',
      'JS',
      'JM',
      'ฟรีไซซ์',
    ]);
    // Colour comes first.
    expect(
      [v('S', 'ขาว'), v('L', 'ดำ'), v('M', 'ขาว')]..sort(compareVariants),
      [v('S', 'ขาว'), v('M', 'ขาว'), v('L', 'ดำ')],
    );
  });

  test('the company is named before the product, when it is known', () {
    expect(modelName({'name': 'L-105', 'supplier': 'ลีก้า'}), 'ลีก้า · L-105');
    expect(modelName({'name': 'Shirt'}), 'Shirt');
    expect(
      productLabel({'name': 'L-105', 'supplier': 'ลีก้า', 'size': 'JS'}),
      'ลีก้า · L-105 JS',
    );
  });

  testWidgets('a whole product comes in at once: one price for its sizes, '
      'the sizes left at 0 are not sent', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/stock/receipts'] = (_) => {
      'ok': true,
      'number': 'GR-00008',
      'total_cost': 79200,
      'status': 'UNPAID',
    };
    await show(
      t,
      BulkTransferPage(store: f.store, receive: true, initialSupplier: bcs),
    );
    await t.tap(find.byKey(const Key('add-model')));
    await t.pumpAndSettle();
    await t.tap(find.text('A · กล่อง 5 · เชลฟ์ 5'));
    await t.pumpAndSettle();
    // A, B and D are sizes M, L and XL of one product; C is another one.
    for (final id in ['A', 'B', 'D']) {
      expect(typed(t, 'qty-$id'), '0');
    }
    expect(find.byKey(const Key('qty-C')), findsNothing);
    expect(top(t, 'qty-A') < top(t, 'qty-B'), isTrue);
    expect(top(t, 'qty-B') < top(t, 'qty-D'), isTrue);
    // Nothing typed yet: nothing to receive.
    await t.ensureVisible(find.byKey(const Key('submit-bulk-transfer')));
    expect(find.text('ใส่จำนวนที่รับอย่างน้อยหนึ่งรายการ'), findsOneWidget);
    // The price paid last time is offered for the whole product.
    expect(typed(t, 'model-cost-M1'), '120.00');
    await t.ensureVisible(find.byKey(const Key('model-cost-M1')));
    await t.enterText(find.byKey(const Key('model-cost-M1')), '99');
    await t.enterText(find.byKey(const Key('qty-A')), '6');
    await t.enterText(find.byKey(const Key('qty-D')), '2');
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('submit-bulk-transfer')));
    expect(find.text('ยืนยันรับเข้า 2 รายการ'), findsOneWidget);
    await t.tap(find.byKey(const Key('submit-bulk-transfer')));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/stock/receipts');
    expect((f.posts.single.data as Map)['items'], [
      {'id': 'A', 'location': 'box', 'quantity': 6, 'unit_cost': 9900},
      {'id': 'D', 'location': 'box', 'quantity': 2, 'unit_cost': 9900},
    ]);
    // Only the shop's labels are scanned: the new pieces are offered theirs,
    // one a piece, ready to make the file.
    expect(find.text('พิมพ์ป้ายของที่รับเข้าไหม?'), findsOneWidget);
    await t.tap(find.text('พิมพ์ป้าย 8 ป้าย'));
    await t.pumpAndSettle();
    expect(find.text('สร้างไฟล์ป้ายเชลฟ์ 8 ป้าย'), findsOneWidget);
  });

  testWidgets('scanning one piece after another adds one each time', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    final said = <ScanResult>[];
    scanManyOverride = (context, onCode) async {
      for (final code in ['A', 'BOX:A', 'C', 'A', 'nothing-like-it']) {
        said.add(await onCode(code));
      }
    };
    addTearDown(() => scanManyOverride = null);
    await show(
      t,
      BulkTransferPage(store: f.store, receive: true, initialSupplier: bcs),
    );
    await t.tap(find.byKey(const Key('scan-in')));
    await t.pumpAndSettle();
    expect(said.map((r) => (r.message, r.ok)), [
      ('Shirt White M · รับ 1 ชิ้น', true),
      // A box label names the same product.
      ('Shirt White M · รับ 2 ชิ้น', true),
      ('Shirt White M · รับ 1 ชิ้น', true),
      ('Shirt White M · รับ 3 ชิ้น', true),
      ('ไม่พบสินค้าของป้ายนี้', false),
    ]);
    expect(typed(t, 'qty-A'), '3');
    expect(typed(t, 'qty-C'), '1');
  });

  testWidgets('a receipt starts from the supplier\'s last one, at 0 each and '
      'at the prices paid then', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/stock/receipts/last'] = (r) {
      expect(r.queryParameters['supplier'], 's-bc');
      return {
        'receipt': {'number': 'GR-00005'},
        'items': [
          {'id': 'C', 'location': 'shelf', 'quantity': 4, 'unit_cost': 15000},
          {'id': 'gone', 'location': 'box', 'quantity': 1, 'unit_cost': 100},
        ],
      };
    };
    // No supplier yet: there is no last receipt to start from.
    await show(t, BulkTransferPage(store: f.store, receive: true));
    final button = find.byKey(const Key('from-last'));
    await t.ensureVisible(button);
    expect(t.widget<OutlinedButton>(button).onPressed, isNull);

    await show(
      t,
      BulkTransferPage(
        key: UniqueKey(),
        store: f.store,
        receive: true,
        initialSupplier: bcs,
      ),
    );
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
    // A product no longer sold is left out.
    expect(typed(t, 'qty-C'), '0');
    expect(typed(t, 'cost-C-shelf'), '150.00');
    expect(find.text('เก็บที่เชลฟ์'), findsOneWidget);
  });

  testWidgets('a count can be made by scanning one piece after another, '
      'with the sizes of one product together', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.store.product('A')['supplier'] = 'ลีก้า';
    final count = {
      'id': 'k9',
      'number': 'SC-00009',
      'location': 'shelf',
      'status': 'counting',
      'created_by': 'me',
      'created_name': 'Tester',
      'created_at': '2026-09-28T03:00:00Z',
      'items': [
        for (final (id, size) in [('D', 'XL'), ('A', 'M'), ('C', 'M')])
          {
            'id': id,
            'name': 'Shirt',
            'color': 'White',
            'size': size,
            'system': null,
            'counted': null,
          },
      ],
    };
    final said = <ScanResult>[];
    scanManyOverride = (context, onCode) async {
      for (final code in ['A', 'A', 'B', 'D']) {
        said.add(await onCode(code));
      }
    };
    addTearDown(() => scanManyOverride = null);
    await show(t, CountPage(store: f.store, count: count));
    // A and D are one product, under its name with its company, M before XL.
    expect(find.byKey(const Key('count-model-A')), findsOneWidget);
    expect(find.text('ลีก้า · Shirt'), findsOneWidget);
    expect(top(t, 'count-A') < top(t, 'count-D'), isTrue);
    await t.tap(find.byKey(const Key('count-scan')));
    await t.pumpAndSettle();
    expect(said.map((r) => r.ok), [true, true, false, true]);
    expect(said[2].message, 'สินค้านี้ไม่อยู่ในรอบนับนี้');
    expect(typed(t, 'count-A'), '2');
    expect(typed(t, 'count-D'), '1');
    expect(typed(t, 'count-C'), '');
  });

  Json part(String id, String label, String status, {String? claimedBy}) => {
    'id': id,
    'number': 'SC-0000$id',
    'location': 'shelf',
    'status': status,
    'created_by': 'boss',
    'created_role': 'manager',
    'created_name': 'Boss',
    'created_at': '2026-10-22T03:00:00Z',
    'round_id': 'r1',
    'part_label': label,
    'claimed_by': claimedBy,
    'claimed_name': claimedBy == null
        ? null
        : (claimedBy == 'me' ? 'Tester' : 'สมใจ'),
    'item_count': 1,
    'items': [
      {
        'id': 'A',
        'name': 'Shirt',
        'color': 'White',
        'size': 'M',
        'system': null,
        'counted': null,
      },
    ],
  };

  testWidgets('the manager counts the whole shop: parts by company, one '
      'approval for the round', (t) async {
    final f = Fake(role: 'manager');
    addTearDown(f.store.dispose);
    f.routes['/api/counts'] = (_) => {
      'rows': [
        part('1', 'ลีก้า', 'submitted', claimedBy: 'me'),
        part('2', 'BCS', 'counting', claimedBy: 'x'),
        part('3', 'ไม่ระบุบริษัท', 'counting'),
      ],
    };
    f.routes['/api/counts/round'] = (r) {
      expect(r.data, {'location': 'box'});
      return {
        'round_id': 'r2',
        'parts': [
          {'label': 'ลีก้า', 'items': 3},
          {'label': 'BCS', 'items': 2},
        ],
        'skipped': 0,
      };
    };
    f.routes['/api/counts/round/r1/approve'] = (r) => {
      'round_id': 'r1',
      'approved': ['SC-00001'],
    };
    await show(t, CountsPage(store: f.store));
    expect(find.text('ส่งผลแล้ว 1 จาก 3 กอง'), findsOneWidget);
    expect(find.text('1 รายการ · สมใจ'), findsOneWidget);
    expect(find.text('1 รายการ · ยังไม่มีคนรับ'), findsOneWidget);
    await t.tap(find.byKey(const Key('approve-round-r1')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'นับประจำสัปดาห์');
    await t.tap(find.text('อนุมัติปรับยอด'));
    await t.pumpAndSettle();
    expect(f.posts.last.path, '/api/counts/round/r1/approve');
    expect(f.posts.last.data, {'reason': 'นับประจำสัปดาห์'});
    // The message about the approval goes away first.
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('start-round')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('round-box')));
    await t.pumpAndSettle();
    expect(f.posts.last.path, '/api/counts/round');
    expect(find.textContaining('แบ่งเป็น 2 กอง รวม 5 รายการ'), findsOneWidget);
  });

  testWidgets(
    'a part is taken before it is counted; somebody else\'s is not '
    'counted here; the numbers are sent with how long ago they were counted',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/counts/9'] = (_) => part('9', 'ลีก้า', 'counting');
      f.routes['/api/counts/9/claim'] = (_) =>
          part('9', 'ลีก้า', 'counting', claimedBy: 'me');
      f.routes['/api/counts/9/submit'] = (_) => {
        ...part('9', 'ลีก้า', 'submitted', claimedBy: 'me'),
        'items': [
          {
            'id': 'A',
            'name': 'Shirt',
            'color': 'White',
            'size': 'M',
            'system': 5,
            'counted': 4,
          },
        ],
      };
      await show(
        t,
        CountPage(store: f.store, count: part('9', 'ลีก้า', 'counting')),
      );
      expect(find.text('ลีก้า · เชลฟ์'), findsOneWidget);
      expect(find.byKey(const Key('count-A')), findsNothing);
      await t.tap(find.byKey(const Key('count-claim')));
      await t.pumpAndSettle();
      expect(f.posts.last.path, '/api/counts/9/claim');
      f.routes['/api/counts/9'] = (_) =>
          part('9', 'ลีก้า', 'counting', claimedBy: 'me');
      await t.enterText(find.byKey(const Key('count-A')), '4');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('submit-count')));
      await t.pumpAndSettle();
      final sent = f.posts.last.data as Map;
      expect(sent['counted'], {'A': 4});
      expect((sent['ages'] as Map)['A'], inInclusiveRange(0, 60000));

      // Taken by somebody else: said, and nothing to type.
      f.routes['/api/counts/8'] = (_) =>
          part('8', 'BCS', 'counting', claimedBy: 'x');
      await show(
        t,
        CountPage(
          key: UniqueKey(),
          store: f.store,
          count: part('8', 'BCS', 'counting', claimedBy: 'x'),
        ),
      );
      expect(find.text('สมใจ กำลังนับกองนี้'), findsOneWidget);
      expect(find.byKey(const Key('count-A')), findsNothing);
      expect(find.byKey(const Key('count-claim')), findsNothing);
    },
  );
}
