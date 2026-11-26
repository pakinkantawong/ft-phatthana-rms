import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/theme.dart';
import 'package:ft_rms/ui/scanner.dart' show scanOverride;

import 'v2_test.dart' show Fake, show;

/// A claim of 3 shirts at 120 baht from receipt GR-00007 of BCS.
Json claimRow(String status, {int settled = 0}) => {
  'id': 'c1',
  'number': 'CL-00001',
  'status': status,
  'reason': 'ตะเข็บหลุด',
  'total_cost': 36000,
  'supplier_id': 's-bc',
  'supplier_code': 'BC',
  'supplier_name': 'BCS สปอร์ต',
  'receipt_id': 'r1',
  'receipt': 'GR-00007',
  'supplier_invoice_no': 'INV-77',
  'requested_at': '2026-10-02T04:20:00Z',
  'requested_by': 'สมศรี',
  'decided_at': status == 'REQUESTED' ? null : '2026-10-02T05:00:00Z',
  'decided_by': status == 'REQUESTED' ? null : 'ผู้จัดการร้าน',
  'decision_reason': status == 'REJECTED' ? 'ของไม่เสีย' : null,
  'shipped_at': status == 'SHIPPED' || status == 'CLOSED'
      ? '2026-10-03T03:00:00Z'
      : null,
  'shipped_by': status == 'SHIPPED' || status == 'CLOSED' ? 'สมศรี' : null,
  'closed_at': status == 'CLOSED' ? '2026-10-05T03:00:00Z' : null,
  'pieces': 3,
  'settled': settled,
  'remaining': 36000 - settled,
};

Json claimDetail(String status, {List<Json> settlements = const []}) => {
  ...claimRow(
    status,
    settled: settlements
        .where((x) => x['cancelled'] != true)
        .fold(0, (a, x) => a + (x['amount'] as int)),
  ),
  'items': [
    {
      'id': 'A',
      'name': 'Shirt',
      'color': '-',
      'size': 'M',
      'location': 'box',
      'quantity': 2,
      'unit_cost': 12000,
      'reason': '',
      'amount': 24000,
      'receipt': 'GR-00007',
      'supplier_invoice_no': 'INV-77',
    },
    {
      'id': 'A',
      'name': 'Shirt',
      'color': '-',
      'size': 'M',
      'location': 'shelf',
      'quantity': 1,
      'unit_cost': 12000,
      'reason': '',
      'amount': 12000,
      'receipt': 'GR-00007',
      'supplier_invoice_no': 'INV-77',
    },
  ],
  'settlements': settlements,
};

Json resultRow({bool cancelled = false}) => {
  'id': 'x1',
  'number': 'CS-00001',
  'type': 'DEDUCT_BILL',
  'amount': 20000,
  'settled_on': '2026-10-04',
  'ref_doc_no': 'CN-55',
  'note': '',
  'evidence_id': null,
  'channel': null,
  'deduct_receipt': 'GR-00009',
  'recorded_at': '2026-10-04T04:00:00Z',
  'actor': 'สมศรี',
  'cancelled': cancelled,
  'cancel_reason': cancelled ? 'ผิดใบ' : null,
};

/// What of the receipt can be claimed: 5 shirts came in, 1 is in a claim
/// already; 2 pairs of shorts.
/// What the server says of a damaged piece: its company and the receipts it
/// came in on. Shirt A came on GR-00009 (all claimed already) and GR-00007;
/// shorts B are of another company; C came in before the system: no bill.
Json sourceOf(String product) => {
  'product': {
    'id': product,
    'name': product == 'B' ? 'Shorts' : 'Shirt',
    'color': '-',
    'size': 'M',
    'supplier_id': product == 'B' ? 's-other' : 's-bc',
    'supplier_name': product == 'B' ? 'อีกบริษัท' : 'BCS สปอร์ต',
    'box': 3,
    'shelf': product == 'C' ? 0 : 1,
  },
  'receipts': [
    if (product == 'A') ...[
      {
        'id': 'r9',
        'number': 'GR-00009',
        'received_at': '2026-10-09T04:20:00Z',
        'supplier_invoice_no': '',
        'supplier_id': 's-bc',
        'supplier_name': 'BCS สปอร์ต',
        'received': 2,
        'claimed': 2,
        'claimable': 0,
      },
      {
        'id': 'r1',
        'number': 'GR-00007',
        'received_at': '2026-10-02T04:20:00Z',
        'supplier_invoice_no': 'INV-77',
        'supplier_id': 's-bc',
        'supplier_name': 'BCS สปอร์ต',
        'received': 5,
        'claimed': 1,
        'claimable': 4,
      },
    ],
    if (product == 'B')
      {
        'id': 'r5',
        'number': 'GR-00005',
        'received_at': '2026-10-01T04:20:00Z',
        'supplier_invoice_no': '',
        'supplier_id': 's-other',
        'supplier_name': 'อีกบริษัท',
        'received': 3,
        'claimed': 0,
        'claimable': 3,
      },
  ],
};

/// The supplier's page as the result dialog reads it: one receipt still owed.
Json supplierPage() => {
  'supplier': {'id': 's-bc', 'code': 'BC', 'name': 'BCS สปอร์ต'},
  'receipts': [
    {
      'id': 'r9',
      'number': 'GR-00009',
      'cancelled': false,
      'total_cost': 30000,
      'paid': 0,
      'deducted': 0,
      'unpaid': 30000,
      'status': 'UNPAID',
    },
    {
      'id': 'r1',
      'number': 'GR-00007',
      'cancelled': false,
      'total_cost': 90000,
      'paid': 90000,
      'deducted': 0,
      'unpaid': 0,
      'status': 'PAID',
    },
  ],
  'payments': [],
};

Future<void> plus(WidgetTester t, String id, [int times = 1]) async {
  final add = find.descendant(
    of: find.byKey(Key('claim-qty-$id')),
    matching: find.byTooltip('เพิ่มจำนวน'),
  );
  for (var i = 0; i < times; i++) {
    await t.tap(add);
    await t.pump();
  }
}

void main() {
  testWidgets('the list opens on the claims that are not finished', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    final asked = <Object?>[];
    f.routes['/api/claims'] = (r) {
      asked.add(r.queryParameters['open']);
      return {
        'rows': [
          claimRow('SHIPPED', settled: 20000),
          if (r.queryParameters['open'] == '0')
            {...claimRow('CLOSED', settled: 36000), 'number': 'CL-00000'},
        ],
      };
    };
    await show(t, ClaimsPage(store: f.store));
    expect(asked, ['1']);
    expect(find.text('CL-00001 · BCS สปอร์ต'), findsOneWidget);
    expect(find.text('ส่งคืนแล้ว รอผลเคลม'), findsOneWidget);
    expect(find.textContaining('เหลือ ฿160'), findsOneWidget);
    await t.tap(find.text('ทั้งหมด'));
    await t.pumpAndSettle();
    expect(asked, ['1', '0']);
    expect(find.text('ปิดเคลมแล้ว'), findsOneWidget);
  });

  testWidgets(
    'a claim starts from the damaged goods: the company and the bill are found, one company a claim',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/claims/source'] = (r) =>
          sourceOf('${r.queryParameters['product']}');
      f.routes['/api/claims'] = (_) => claimRow('REQUESTED');
      final codes = ['A', 'B', 'C'];
      scanOverride = (_) async => codes.removeAt(0);
      addTearDown(() => scanOverride = null);
      await show(t, ClaimRequestPage(store: f.store));
      Future<void> tap(String key) async {
        await t.tap(find.byKey(Key(key)));
        await t.pumpAndSettle();
      }

      await tap('claim-send');
      expect(find.textContaining('อย่างน้อย 1 ชิ้น'), findsOneWidget);
      // Shirt A: the newest bill with something left to claim, taken from the shelf.
      await tap('claim-scan');
      expect(find.byKey(const Key('claim-company')), findsOneWidget);
      expect(find.text('BCS สปอร์ต'), findsOneWidget);
      expect(find.textContaining('บิลซื้อเดิม GR-00007'), findsOneWidget);
      // Shorts B are another company's: refused, said why.
      await tap('claim-scan');
      expect(find.byKey(const Key('claim-line-B')), findsNothing);
      expect(find.textContaining('ส่งเคลมแยกตามบริษัท'), findsOneWidget);
      // C came in before the system: no purchase bill, so no claim.
      await tap('claim-scan');
      expect(find.byKey(const Key('claim-line-C')), findsNothing);
      expect(find.textContaining('เคลมได้เฉพาะของที่มีบิลซื้อ'), findsOneWidget);
      // Only one shirt is on the shelf: no more than that from there.
      await plus(t, 'A');
      expect(find.text('ส่งคำขอเคลม 1 ชิ้น'), findsOneWidget);
      await t.tap(
        find.descendant(
          of: find.byKey(const Key('claim-from-A')),
          matching: find.text('กล่อง'),
        ),
      );
      await t.pump();
      await plus(t, 'A');
      expect(find.text('ส่งคำขอเคลม 2 ชิ้น'), findsOneWidget);
      await tap('claim-send');
      expect(find.textContaining('บอกเหตุผลที่เคลม'), findsOneWidget);
      expect(f.posts, isEmpty);
      // A reason in one tap.
      await tap('claim-why-สีตก');
      await tap('claim-send');
      expect(f.posts.single.path, '/api/claims');
      expect(f.posts.single.data, {
        'reason': 'สีตก',
        'items': [
          {'id': 'A', 'location': 'box', 'quantity': 2, 'receipt_id': 'r1'},
        ],
      });
    },
  );

  testWidgets('each item names its bill, and the photo of the damage can be seen', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/claims/c1'] = (_) => {
      ...claimDetail('REQUESTED'),
      'evidence_id': 'e1',
    };
    await show(t, ClaimPage(store: f.store, id: 'c1'));
    expect(find.textContaining('บิลซื้อเดิม GR-00007'), findsNWidgets(2));
    expect(find.textContaining('ไม่มีใบรับ'), findsNothing);
    expect(find.byKey(const Key('claim-photo')), findsOneWidget);
    // Approving asks for nothing more.
    await t.tap(find.byKey(const Key('claim-approve')));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/claims/c1/approve');
  });

  testWidgets(
    'what another device saves shows by itself: a claim approved, a new request to approve',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      var status = 'REQUESTED';
      f.routes['/api/claims/c1'] = (_) => claimDetail(status);
      await show(t, ClaimPage(store: f.store, id: 'c1'));
      expect(find.textContaining('รอผู้จัดการอนุมัติ ยังไม่ต้อง'), findsOneWidget);
      // The manager approves on another device; the shop's data comes again.
      status = 'APPROVED';
      f.store.data = {...f.store.data};
      f.store.notifyListeners();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('claim-ship')), findsOneWidget);

      final m = Fake();
      addTearDown(m.store.dispose);
      var waiting = <Json>[];
      m.routes['/api/claims'] = (_) => {'rows': waiting};
      await show(t, ApprovalsPage(store: m.store));
      await t.tap(find.text('เคลมผู้ขาย'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('claim-CL-00001')), findsNothing);
      waiting = [claimRow('REQUESTED')];
      m.store.data = {...m.store.data};
      m.store.notifyListeners();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('claim-CL-00001')), findsOneWidget);
    },
  );

  testWidgets("deciding a claim is the manager's; staff are told to wait", (
    t,
  ) async {
    final staff = Fake(role: 'staff');
    addTearDown(staff.store.dispose);
    staff.routes['/api/claims/c1'] = (_) => claimDetail('REQUESTED');
    await show(t, ClaimPage(store: staff.store, id: 'c1'));
    expect(find.text('รอผู้จัดการอนุมัติ'), findsOneWidget);
    expect(find.byKey(const Key('claim-approve')), findsNothing);
    expect(find.byKey(const Key('claim-ship')), findsNothing);
    expect(
      find.textContaining('รอผู้จัดการอนุมัติ ยังไม่ต้อง'),
      findsOneWidget,
    );
    expect(find.text('฿360'), findsOneWidget);

    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/claims/c1'] = (_) => claimDetail('REQUESTED');
    await show(t, ClaimPage(store: f.store, id: 'c1'));
    // Refusing needs a reason.
    await t.tap(find.byKey(const Key('claim-reject')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('reason-do')));
    await t.pumpAndSettle();
    expect(f.posts, isEmpty);
    await t.enterText(find.byKey(const Key('reason')), 'ของไม่เสีย');
    await t.tap(find.byKey(const Key('reason-do')));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/claims/c1/reject');
    expect(f.posts.single.data, {'reason': 'ของไม่เสีย'});
    await t.tap(find.byKey(const Key('claim-approve')));
    await t.pumpAndSettle();
    expect(f.posts.last.path, '/api/claims/c1/approve');
  });

  testWidgets(
    'goods leave stock only when somebody confirms they were sent back',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/claims/c1'] = (_) => claimDetail('APPROVED');
      await show(t, ClaimPage(store: f.store, id: 'c1'));
      expect(find.text('อนุมัติแล้ว รอส่งของคืน'), findsOneWidget);
      // Changing the decision is not staff's.
      expect(find.byKey(const Key('claim-reject')), findsNothing);
      await t.tap(find.byKey(const Key('claim-ship')));
      await t.pumpAndSettle();
      // What will be cut, and from where, is said before it is done.
      expect(find.textContaining('จากกล่อง 2 ชิ้น'), findsOneWidget);
      expect(find.textContaining('จากเชลฟ์ 1 ชิ้น'), findsOneWidget);
      await t.tap(find.byKey(const Key('confirm-back')));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      await t.tap(find.byKey(const Key('claim-ship')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-do')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/claims/c1/ship');
    },
  );

  testWidgets(
    'the result of a claim: taken off a bill still owed, or money back; never more than is left',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.store.data['day'] = {'open': '2026-10-06', 'today': '2026-10-06'};
      f.routes['/api/claims/c1'] = (_) => claimDetail('SHIPPED');
      f.routes['/api/suppliers/s-bc'] = (_) => supplierPage();
      f.routes['/api/claims/c1/settlements'] = (_) => {
        ...claimDetail('SHIPPED', settlements: [resultRow()]),
        'settlement': 'CS-00001',
      };
      await show(t, ClaimPage(store: f.store, id: 'c1'));
      expect(find.text('ยอดคงเหลือ'), findsOneWidget);
      Future<void> open() async {
        await t.tap(find.byKey(const Key('claim-settle')));
        await t.pumpAndSettle();
      }

      Future<void> save() async {
        await t.ensureVisible(find.byKey(const Key('result-save')));
        await t.tap(find.byKey(const Key('result-save')));
        await t.pumpAndSettle();
      }

      String? error() =>
          t.widget<Text>(find.byKey(const Key('result-error'))).data;
      await open();
      await save();
      expect(error(), contains('หักจากบิล หรือคืนเป็นเงิน'));
      await t.tap(find.byKey(const Key('result-DEDUCT_BILL')));
      await t.pumpAndSettle();
      // Only receipts the shop still owes money for can be deducted from.
      expect(find.byKey(const Key('result-bill-GR-00009')), findsOneWidget);
      expect(find.byKey(const Key('result-bill-GR-00007')), findsNothing);
      await save();
      expect(error(), contains('ใส่จำนวนเงิน'));
      await t.enterText(find.byKey(const Key('result-amount')), '361');
      await save();
      expect(error(), contains('เหลือ ฿360'));
      // The whole claim is more than that bill is owed.
      await t.tap(find.byKey(const Key('result-all')));
      await t.pump();
      await save();
      expect(error(), contains('เลือกใบรับ'));
      await t.ensureVisible(find.byKey(const Key('result-bill-GR-00009')));
      await t.tap(find.byKey(const Key('result-bill-GR-00009')));
      await t.pump();
      await save();
      expect(error(), contains('ค้างจ่าย ฿300'));
      expect(f.posts, isEmpty);
      await t.enterText(find.byKey(const Key('result-amount')), '200');
      await t.enterText(find.byKey(const Key('result-document')), 'CN-55');
      await save();
      expect(f.posts.single.path, '/api/claims/c1/settlements');
      expect(f.posts.single.data, {
        'type': 'DEDUCT_BILL',
        'amount': 20000,
        'settled_on': '2026-10-06',
        'ref_doc_no': 'CN-55',
        'note': '',
        'deduct_receipt_id': 'r9',
      });
      // Money back: how it came must be said.
      await open();
      await t.tap(find.byKey(const Key('result-CASH_REFUND')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('result-amount')), '160');
      await save();
      expect(error(), contains('เข้ามาทางไหน'));
      // Money into the drawer is the manager's to record: staff are not offered it.
      expect(find.byKey(const Key('result-drawer')), findsNothing);
      await t.ensureVisible(find.byKey(const Key('result-transfer')));
      await t.tap(find.byKey(const Key('result-transfer')));
      await t.pump();
      await save();
      expect(f.posts.last.data, {
        'type': 'CASH_REFUND',
        'amount': 16000,
        'settled_on': '2026-10-06',
        'ref_doc_no': '',
        'note': '',
        'channel': 'transfer',
      });
    },
  );

  testWidgets(
    "a result recorded by mistake is cancelled by the manager, with a reason",
    (t) async {
      final staff = Fake(role: 'staff');
      addTearDown(staff.store.dispose);
      staff.routes['/api/claims/c1'] = (_) =>
          claimDetail('SHIPPED', settlements: [resultRow()]);
      await show(t, ClaimPage(store: staff.store, id: 'c1'));
      expect(
        find.textContaining('CS-00001 · หักจากบิลค่าสินค้า ฿200'),
        findsOneWidget,
      );
      expect(find.textContaining('หักจากใบรับ GR-00009'), findsOneWidget);
      expect(find.byKey(const Key('cancel-CS-00001')), findsNothing);

      final f = Fake();
      addTearDown(f.store.dispose);
      f.routes['/api/claims/c1'] = (_) =>
          claimDetail('SHIPPED', settlements: [resultRow()]);
      await show(t, ClaimPage(store: f.store, id: 'c1'));
      expect(find.text('฿160'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('cancel-CS-00001')));
      await t.tap(find.byKey(const Key('cancel-CS-00001')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('reason')), 'ผิดใบ');
      await t.tap(find.byKey(const Key('reason-do')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/claims/settlements/x1/cancel');
      expect(f.posts.single.data, {'reason': 'ผิดใบ'});
    },
  );

  testWidgets('a closed claim shows what came back and offers nothing more', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/claims/c1'] = (_) => claimDetail(
      'CLOSED',
      settlements: [
        resultRow(),
        {
          ...resultRow(),
          'id': 'x2',
          'number': 'CS-00002',
          'type': 'CASH_REFUND',
          'amount': 16000,
          'channel': 'drawer',
          'deduct_receipt': null,
          'ref_doc_no': '',
        },
      ],
    );
    await show(t, ClaimPage(store: f.store, id: 'c1'));
    expect(find.text('ได้คืนครบแล้ว'), findsOneWidget);
    expect(find.byKey(const Key('claim-settle')), findsNothing);
    expect(find.textContaining('เงินสดเข้าลิ้นชัก'), findsOneWidget);
    expect(
      t.widget<StatusTag>(find.byKey(const Key('claim-status'))).warning,
      isFalse,
    );
  });
}
