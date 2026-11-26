import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/ui/payments.dart';
import 'package:ft_rms/ui/theme.dart';

import 'package:ft_rms/store.dart';

import 'v2_test.dart' show Fake, show;

Json supplierRow(String id, String code, String name, {bool active = true}) => {
  'id': id,
  'code': code,
  'name': name,
  'contact_name': '',
  'phone': '',
  'address': '',
  'active': active,
  'version': 1,
  'receipts': 0,
  'received': 0,
  'paid': 0,
  'unpaid': 0,
};

String typed(WidgetTester t, String key) =>
    t.widget<TextField>(find.byKey(Key(key))).controller!.text;

void main() {
  test('TC-06 the shelf and the box are each warned about at their own point, '
      'including equality and zero', () {
    Json p(int shelf, int box) => {
      'shelf': shelf,
      'box': box,
      'threshold': 5,
      'box_threshold': 20,
    };
    for (final n in [4, 5, 6]) {
      // However much is in the box, a shelf that runs out is reported.
      expect(shelfLow(p(n, 100)), n <= 5);
      expect(boxLow(p(n, 100)), false);
    }
    for (final n in [19, 20, 21]) {
      // A full shelf does not hide a box that needs reordering.
      expect(boxLow(p(50, n)), n <= 20);
      expect(shelfLow(p(50, n)), false);
    }
    expect([lowAt(p(5, 21), 'shelf'), lowAt(p(5, 21), 'box')], [true, false]);
    expect(lowStock(p(6, 21)), false);
    expect(lowStock(p(6, 20)), true);
    // Point 0: only an empty place is reported.
    final zero = {'shelf': 0, 'box': 1, 'threshold': 0, 'box_threshold': 0};
    expect([shelfLow(zero), boxLow(zero)], [true, false]);
    // A backend older than 1.8 sends no point for the box: no box alert.
    expect(boxLow({'shelf': 9, 'box': 0, 'threshold': 5}), false);
  });

  // Products are picked from the search sheet; its rows show the code.
  Future<void> add(WidgetTester t, String id, String quantity) async {
    await t.tap(find.byKey(const Key('add-line')));
    await t.pumpAndSettle();
    await t.tap(find.text('$id · กล่อง 5 · เชลฟ์ 5'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(Key('qty-$id')), quantity);
    await t.pumpAndSettle();
  }

  testWidgets('a transfer sends both products in one request', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    await show(t, BulkTransferPage(store: f.store));
    await add(t, 'A', '2');
    await add(t, 'B', '3');
    await t.tap(find.byKey(const Key('submit-bulk-transfer')));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/stock/transfers');
    expect(f.posts.single.data, {
      'location': 'box',
      'items': [
        {'id': 'A', 'quantity': 2},
        {'id': 'B', 'quantity': 3},
      ],
    });
  });

  testWidgets(
    'a goods receipt names its supplier and what each piece was bought for',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/suppliers'] = (_) => {
        'rows': [
          supplierRow('s-bc', 'BC', 'BCS สปอร์ต'),
          supplierRow('s-lg', 'LG', 'ลีก้า'),
          supplierRow('s-old', 'OLD', 'เลิกซื้อแล้ว', active: false),
        ],
      };
      f.routes['/api/stock/receipts'] = (_) => {
        'ok': true,
        'number': 'GR-00007',
        'total_cost': 189000,
        'status': 'UNPAID',
      };
      await show(t, BulkTransferPage(store: f.store, receive: true));
      await add(t, 'A', '12');
      await add(t, 'B', '3');
      // Two sizes of one product share one purchase price unless told apart.
      expect(find.byKey(const Key('model-cost-M1')), findsOneWidget);
      expect(find.byKey(const Key('cost-A-box')), findsNothing);
      await t.tap(find.byKey(const Key('model-cost-split-M1')));
      await t.pumpAndSettle();
      // The price each was bought for last time is offered, to type over.
      expect(typed(t, 'cost-A-box'), '120.00');
      await t.enterText(find.byKey(const Key('cost-A-box')), '125');
      await t.enterText(find.byKey(const Key('cost-B-box')), '130.50');
      await t.pumpAndSettle();
      // Everything goes to the box unless a line is moved on its own.
      await t.tap(find.byKey(const Key('line-place-B')));
      await t.pumpAndSettle();
      expect(find.text('เก็บที่เชลฟ์'), findsOneWidget);
      // 12 x 125 + 3 x 130.50 baht, added up as the prices are typed.
      await t.ensureVisible(find.byKey(const Key('receipt-total')));
      expect(find.text('ราคาซื้อรวมใบนี้ ฿1,891.50'), findsOneWidget);
      // No supplier yet: the page says so and sends nothing.
      await t.ensureVisible(find.byKey(const Key('submit-bulk-transfer')));
      expect(find.text('เลือกผู้ขายก่อน'), findsOneWidget);
      await t.tap(
        find.byKey(const Key('submit-bulk-transfer')),
        warnIfMissed: false,
      );
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      // The supplier is found by typing; one that is no longer used is not offered.
      await t.ensureVisible(find.byKey(const Key('choose-supplier')));
      await t.tap(find.byKey(const Key('choose-supplier')));
      await t.pumpAndSettle();
      expect(find.text('เลือกผู้ขาย'), findsOneWidget);
      expect(find.byKey(const Key('supplier-OLD')), findsNothing);
      await t.enterText(find.byKey(const Key('supplier-search')), 'ลีก');
      await t.pumpAndSettle();
      expect(find.byKey(const Key('supplier-BC')), findsNothing);
      await t.tap(find.byKey(const Key('supplier-LG')));
      await t.pumpAndSettle();
      expect(find.textContaining('ลีก้า (รหัส LG)'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('invoice-no')));
      await t.enterText(find.byKey(const Key('invoice-no')), ' INV-7781 ');
      await t.ensureVisible(find.byKey(const Key('submit-bulk-transfer')));
      await t.tap(find.byKey(const Key('submit-bulk-transfer')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/stock/receipts');
      expect(f.posts.single.data, {
        'supplier_id': 's-lg',
        'supplier_invoice_no': 'INV-7781',
        'items': [
          {'id': 'A', 'location': 'box', 'quantity': 12, 'unit_cost': 12500},
          {'id': 'B', 'location': 'shelf', 'quantity': 3, 'unit_cost': 13050},
        ],
      });
      // Receiving moves no money, and nothing about paying is sent.
      expect((f.posts.single.data as Map).containsKey('paid_cash'), isFalse);
    },
  );

  testWidgets('a receipt waits for the purchase price of every item', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    // Never received before: nothing is known about what it costs.
    f.store.product('A').remove('unit_cost');
    await show(
      t,
      BulkTransferPage(
        store: f.store,
        receive: true,
        initialSupplier: const {'id': 's-bc', 'code': 'BC', 'name': 'BCS'},
      ),
    );
    await add(t, 'A', '4');
    expect(typed(t, 'cost-A-box'), '');
    await t.ensureVisible(find.byKey(const Key('receipt-total')));
    expect(
      find.text('ใส่ราคาซื้อให้ครบทุกรายการ แล้วระบบจะรวมยอดให้'),
      findsOneWidget,
    );
    await t.ensureVisible(find.byKey(const Key('submit-bulk-transfer')));
    expect(find.textContaining('ใส่ราคาซื้อต่อชิ้น'), findsWidgets);
    await t.tap(
      find.byKey(const Key('submit-bulk-transfer')),
      warnIfMissed: false,
    );
    await t.pumpAndSettle();
    expect(f.posts, isEmpty);
    // Words are not a price; a typed zero is, once it is said to be goods
    // given free.
    await t.enterText(find.byKey(const Key('cost-A-box')), 'ร้อยยี่สิบ');
    await t.pumpAndSettle();
    expect(find.text('ใส่เป็นตัวเลข เช่น 120 หรือ 120.50'), findsOneWidget);
    await t.enterText(find.byKey(const Key('cost-A-box')), '0');
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('submit-bulk-transfer')));
    await t.tap(find.byKey(const Key('submit-bulk-transfer')));
    await t.pumpAndSettle();
    expect(find.text('ราคาซื้อ 0 บาท เป็นของแถมใช่ไหม?'), findsOneWidget);
    await t.tap(find.text('กลับไปใส่ราคา'));
    await t.pumpAndSettle();
    expect(f.posts, isEmpty);
    await t.tap(find.byKey(const Key('submit-bulk-transfer')));
    await t.pumpAndSettle();
    await t.tap(find.text('ใช่ เป็นของแถม'));
    await t.pumpAndSettle();
    expect((f.posts.single.data as Map)['supplier_id'], 's-bc');
    expect(((f.posts.single.data as Map)['items'] as List).single, {
      'id': 'A',
      'location': 'box',
      'quantity': 4,
      'unit_cost': 0,
      'free': true,
    });
  });

  testWidgets(
    'nobody records money by hand: the list is the money a late QR brought in',
    (t) async {
      final f = Fake(role: 'manager');
      addTearDown(f.store.dispose);
      f.routes['/api/payments'] = (_) => {'rows': [], 'next': null};
      await show(t, PaymentsPage(store: f.store));
      expect(find.text('เงิน QR ที่ยังไม่มีบิล'), findsOneWidget);
      expect(find.byKey(const Key('new-payment')), findsNothing);
      expect(find.text('บันทึกเงินที่รับไว้แล้ว'), findsNothing);
    },
  );

  testWidgets(
    'checkout uses previously received money without requesting cash again',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/payments'] = (_) => {
        'rows': [
          {
            'id': 'payment-1',
            'available': 18000,
            'method': 'เงินสด',
            'note': 'waiting customer',
            'actor_name': 'Tester',
            'created_at': '2026-09-28T03:00:00Z',
          },
        ],
        'next': null,
      };
      await show(
        t,
        CheckoutPage(store: f.store, cart: const {'A': 1}, location: 'box'),
      );
      await t.ensureVisible(find.byKey(const Key('choose-payment')));
      await t.tap(find.byKey(const Key('choose-payment')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('payment-payment-1')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('cash-received')), findsNothing);
      await t.tap(find.byKey(const Key('confirm-sale')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/sales');
      expect(f.posts.single.data['payment_record_id'], 'payment-1');
      expect(f.posts.single.data['received'], 18000);
    },
  );
}
