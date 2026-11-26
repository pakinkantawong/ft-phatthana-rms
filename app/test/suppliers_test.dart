import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/insights.dart';
import 'package:ft_rms/ui/suppliers.dart';

import 'v2_test.dart' show Fake, show;

Json supplierRow(
  String id,
  String code,
  String name, {
  bool active = true,
  int received = 0,
  int paid = 0,
  String phone = '',
}) => {
  'id': id,
  'code': code,
  'name': name,
  'contact_name': '',
  'phone': phone,
  'address': '',
  'active': active,
  'version': 3,
  'receipts': received > 0 ? 1 : 0,
  'received': received,
  'paid': paid,
  'unpaid': received - paid,
};

/// One supplier with a receipt of 900 baht, 300 of it paid from the drawer.
Json detail() => {
  'supplier': supplierRow(
    's-bc',
    'BC',
    'BCS สปอร์ต',
    received: 90000,
    paid: 30000,
  ),
  'receipts': [
    {
      'id': 'r1',
      'number': 'GR-00007',
      'supplier_invoice_no': 'INV-77',
      'received_at': '2026-10-02T04:20:00Z',
      'total_cost': 90000,
      'cancelled': false,
      'actor': 'สมศรี',
      'pieces': 7,
      'paid': 30000,
      'status': 'PARTIAL',
      'unpaid': 60000,
    },
  ],
  'payments': [
    {
      'id': 'p1',
      'number': 'SP-00001',
      'amount': 30000,
      'channel': 'drawer',
      'reference_no': '',
      'note': '',
      'paid_at': '2026-10-02T05:00:00Z',
      'cancelled': false,
      'cancel_reason': null,
      'actor': 'ผู้จัดการร้าน',
      'receipt': 'GR-00007',
    },
  ],
};

TextField field(WidgetTester t, String key) =>
    t.widget<TextField>(find.byKey(Key(key)));

void main() {
  testWidgets(
    'the list says who is owed money; a supplier is found by typing',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/suppliers'] = (_) => {
        'rows': [
          supplierRow('s-bc', 'BC', 'BCS สปอร์ต', received: 90000, paid: 30000),
          supplierRow('s-lg', 'LG', 'ลีก้า', phone: '053-000000'),
          supplierRow('s-old', 'OLD', 'เลิกซื้อแล้ว', active: false),
        ],
      };
      await show(t, SuppliersPage(store: f.store));
      expect(find.text('BCS สปอร์ต'), findsOneWidget);
      expect(find.textContaining('ค้างจ่าย ฿600'), findsOneWidget);
      expect(find.textContaining('ไม่มียอดค้างจ่าย'), findsNWidgets(2));
      expect(find.textContaining('โทร 053-000000'), findsOneWidget);
      expect(find.text('ปิดใช้งาน'), findsOneWidget);
      await t.enterText(find.byKey(const Key('supplier-search')), 'lg');
      await t.pumpAndSettle();
      expect(find.byKey(const Key('supplier-LG')), findsOneWidget);
      expect(find.byKey(const Key('supplier-BC')), findsNothing);
      await t.enterText(find.byKey(const Key('supplier-search')), 'ไม่มี');
      await t.pumpAndSettle();
      expect(find.text('ไม่พบผู้ขายที่ค้นหา'), findsOneWidget);
    },
  );

  testWidgets('staff add a supplier: a short code and a name are asked for', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    await show(t, SupplierEditor(store: f.store));
    Future<void> save() async {
      await t.tap(find.byKey(const Key('save-supplier')));
      await t.pumpAndSettle();
    }

    await t.enterText(find.byKey(const Key('supplier-name')), 'BCS สปอร์ต');
    await save();
    expect(
      field(t, 'supplier-code').decoration!.errorText,
      contains('2–6 ตัว'),
    );
    // Only Latin letters and digits are taken, at most six.
    await t.enterText(find.byKey(const Key('supplier-code')), 'บี-bc 12345');
    expect(field(t, 'supplier-code').controller!.text, 'bc1234');
    await t.enterText(find.byKey(const Key('supplier-code')), 'bc');
    await t.enterText(find.byKey(const Key('supplier-name')), '');
    await save();
    expect(field(t, 'supplier-name').decoration!.errorText, 'กรอกชื่อผู้ขาย');
    expect(f.posts, isEmpty);
    await t.enterText(find.byKey(const Key('supplier-name')), ' BCS สปอร์ต ');
    await t.enterText(find.byKey(const Key('supplier-phone')), '053-000000');
    await save();
    expect(f.posts.single.path, '/api/suppliers');
    // The code goes in capitals; whether a supplier is in use is not staff's to say.
    expect(f.posts.single.data, {
      'code': 'BC',
      'name': 'BCS สปอร์ต',
      'contact_name': '',
      'phone': '053-000000',
      'address': '',
    });
  });

  testWidgets(
    'the manager takes a supplier out of use; its code stays as given',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      await show(
        t,
        SupplierEditor(
          store: f.store,
          initial: supplierRow('s-bc', 'BC', 'BCS สปอร์ต'),
        ),
      );
      expect(field(t, 'supplier-code').enabled, false);
      await t.tap(find.byKey(const Key('supplier-active')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('save-supplier')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/suppliers/s-bc/update');
      expect(f.posts.single.data, {
        'name': 'BCS สปอร์ต',
        'contact_name': '',
        'phone': '',
        'address': '',
        'active': false,
        'version': 3,
      });
      // Staff are not shown the switch at all.
      final g = Fake(role: 'staff');
      addTearDown(g.store.dispose);
      await t.pumpWidget(const SizedBox.shrink());
      await show(
        t,
        SupplierEditor(
          store: g.store,
          initial: supplierRow('s-bc', 'BC', 'BCS สปอร์ต'),
        ),
      );
      expect(find.byKey(const Key('supplier-active')), findsNothing);
    },
  );

  testWidgets(
    'a supplier page shows what was received, paid and is owed; the manager '
    'records a payment for one receipt',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.routes['/api/suppliers/s-bc'] = (_) => detail();
      f.routes['/api/suppliers/payments'] = (_) => {
        'number': 'SP-00002',
        'status': 'PAID',
      };
      await show(t, SupplierPage(store: f.store, id: 's-bc'));
      expect(find.text('BCS สปอร์ต'), findsOneWidget);
      expect(
        find.text('฿900'),
        findsNWidgets(2),
      ); // received in all, and the receipt
      expect(
        find.text('฿600'),
        findsNWidgets(2),
      ); // owed in all, and on the receipt
      expect(find.text('จ่ายบางส่วน'), findsOneWidget);
      expect(find.textContaining('บิลผู้ขาย INV-77'), findsOneWidget);
      final pay = find.byKey(const Key('pay-GR-00007'));
      await t.scrollUntilVisible(
        pay,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(pay);
      await t.pumpAndSettle();
      expect(find.text('จ่ายเงินสำหรับ GR-00007'), findsOneWidget);
      expect(find.text('ค้างจ่าย ฿600'), findsOneWidget);
      // Nothing is assumed: an amount and a way of paying are asked for.
      await t.tap(find.byKey(const Key('pay-save')));
      await t.pumpAndSettle();
      expect(find.textContaining('ใส่จำนวนเงินที่จ่าย'), findsOneWidget);
      await t.enterText(find.byKey(const Key('pay-amount')), '700');
      await t.tap(find.byKey(const Key('pay-save')));
      await t.pumpAndSettle();
      expect(find.textContaining('จ่ายเกินนั้นไม่ได้'), findsOneWidget);
      await t.tap(find.byKey(const Key('pay-all')));
      await t.pumpAndSettle();
      expect(field(t, 'pay-amount').controller!.text, '600.00');
      await t.ensureVisible(find.byKey(const Key('pay-save')));
      await t.tap(find.byKey(const Key('pay-save')));
      await t.pumpAndSettle();
      expect(find.text('เลือกว่าจ่ายทางไหน'), findsOneWidget);
      expect(f.posts, isEmpty);
      await t.ensureVisible(find.byKey(const Key('pay-transfer')));
      await t.tap(find.byKey(const Key('pay-transfer')));
      await t.enterText(find.byKey(const Key('pay-reference')), 'KB-778899');
      await t.ensureVisible(find.byKey(const Key('pay-save')));
      await t.tap(find.byKey(const Key('pay-save')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/suppliers/payments');
      expect(f.posts.single.data, {
        'receipt_id': 'r1',
        'amount': 60000,
        'channel': 'transfer',
        'reference_no': 'KB-778899',
        'note': '',
      });
    },
  );

  testWidgets('staff see what is owed but record no payment', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/suppliers/s-bc'] = (_) => detail();
    await show(t, SupplierPage(store: f.store, id: 's-bc'));
    expect(find.text('จ่ายบางส่วน'), findsOneWidget);
    await t.scrollUntilVisible(
      find.byKey(const Key('payment-SP-00001')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('pay-GR-00007')), findsNothing);
    expect(find.byKey(const Key('cancel-SP-00001')), findsNothing);
    expect(find.textContaining('เงินสดจากลิ้นชัก'), findsOneWidget);
  });

  testWidgets('a payment recorded by mistake is cancelled with a reason', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/suppliers/s-bc'] = (_) => detail();
    await show(t, SupplierPage(store: f.store, id: 's-bc'));
    final cancel = find.byKey(const Key('cancel-SP-00001'));
    await t.scrollUntilVisible(
      cancel,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(cancel);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('reason')), 'บันทึกผิดใบ');
    await t.tap(find.widgetWithText(FilledButton, 'ยกเลิกรายการจ่าย'));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/suppliers/payments/p1/cancel');
    expect(f.posts.single.data, {'reason': 'บันทึกผิดใบ'});
  });

  testWidgets(
    'the report shows gross profit, and says which sales have no cost yet',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.routes['/api/reports/sales'] = (r) => {
        'from': '${r.queryParameters['from']}',
        'to': '${r.queryParameters['to']}',
        'days': [
          {
            'date': '${r.queryParameters['to']}',
            'bills': 3,
            'total': 90000,
            'cash': 90000,
            'promptpay': 0,
          },
        ],
        'bills': 3,
        'total': 90000,
        'cash': 90000,
        'promptpay': 0,
        'top': [],
        'profit': {
          'sales': 54000,
          'cost': 37000,
          'gross': 17000,
          'sales_without_cost': 36000,
          'pieces_without_cost': 2,
        },
      };
      await show(t, SalesReportPage(store: f.store));
      await t.scrollUntilVisible(
        find.byKey(const Key('report-profit')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text('กำไรขั้นต้น'),
        findsNWidgets(2),
      ); // the heading and the line
      expect(find.text('฿540'), findsOneWidget);
      expect(find.text('฿370'), findsOneWidget);
      expect(find.text('฿170'), findsOneWidget);
      // No profit is made up for what was sold before a purchase price was known.
      expect(
        find.textContaining('ยังไม่รวม 2 ชิ้น ยอดขาย ฿360'),
        findsOneWidget,
      );
    },
  );
}
