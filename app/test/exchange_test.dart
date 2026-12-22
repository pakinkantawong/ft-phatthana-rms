// Exchanging goods (SE02 v.3 FR-15 to FR-20): the pages of each step.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/app.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/qr_pay.dart';
import 'package:ft_rms/ui/theme.dart' show StatusTag, StepperControl;

import 'v2_test.dart' show Fake, show;

/// Bill FT-00012: two shirts at 180 baht, bought on 8 Oct, exchangeable until 15 Oct.
Json sourceOf({
  bool within = true,
  int pending = 0,
  String status = 'active',
}) => {
  'sale': {
    'id': 'sale-uuid',
    'document': 'FT-00012',
    'date': '2026-10-08T04:00:00Z',
    'status': status,
    'bought_on': '2026-10-08',
    'last_day': '2026-10-15',
    'today': within ? '2026-10-09' : '2026-10-16',
    'within': within,
    'days': 7,
  },
  'rows': [
    {
      'id': 7,
      'product_id': 'A',
      'name': 'Shirt',
      'color': 'White',
      'size': 'M',
      'model_id': 'M1',
      'unit_price': 18000,
      'current_price': 18000,
      'original_quantity': 2,
      'quantity': 2,
      'net': 36000,
      'pending': pending,
      'free': 2 - pending,
      'from_exchange': null,
      'unit_cost': 12000,
    },
  ],
  'open': [],
};

Json good(String id, int price, {String size = 'XL', String kept = 'HELD'}) => {
  'id': id,
  'name': 'Shirt',
  'color': 'White',
  'size': size,
  'quantity': 1,
  'price': price,
  'amount': price,
  'kept': kept,
};

/// Exchange EX-00001: one shirt of that bill (180 baht) comes back.
Json exchangeRow(
  String status, {
  List<Json> goods = const [],
  String? method,
  int? received,
  String? refundFrom,
  Json? qrOpen,
  Json? qrMoney,
}) {
  final fresh = goods.fold(0, (a, g) => a + (g['amount'] as int));
  final decided = status != 'pending' && status != 'cancelled';
  return {
    'id': 'x1',
    'document': 'EX-00001',
    'status': status,
    'note': '',
    'sale_id': 'sale-uuid',
    'sale': 'FT-00012',
    'bought_on': '2026-10-08',
    'previous': null,
    'requested_at': '2026-10-09T04:20:00Z',
    'requested_by': 'สมศรี',
    'decided_at': decided ? '2026-10-09T04:30:00Z' : null,
    'decided_by': decided ? 'ผู้จัดการร้าน' : null,
    'decision_reason': status == 'rejected' ? 'เกินเงื่อนไขร้าน' : null,
    'completed_at': status == 'completed' ? '2026-10-09T05:00:00Z' : null,
    'completed_by': status == 'completed' ? 'สมศรี' : null,
    'cancelled_at': status == 'cancelled' ? '2026-10-09T05:00:00Z' : null,
    'cancelled_by': status == 'cancelled' ? 'สมศรี' : null,
    'cancel_reason': status == 'cancelled' ? '' : null,
    'return_value_total': 18000,
    'new_value_total': goods.isEmpty ? null : fresh,
    'difference': goods.isEmpty ? null : fresh - 18000,
    'difference_method': method,
    'received': received,
    'business_date': status == 'completed' ? '2026-10-09' : null,
    'refund': refundFrom == null ? null : 'RF-00003',
    'refund_from': refundFrom,
    'refund_method': refundFrom == null ? null : 'เงินสด',
    'returns': [
      {
        'holding_id': 7,
        'id': 'A',
        'name': 'Shirt',
        'color': 'White',
        'size': 'M',
        'quantity': 1,
        'value': 18000,
        'condition': 'pass',
        'condition_note': '',
      },
    ],
    'goods': goods,
    'last_day': '2026-10-15',
    'qr_open': qrOpen,
    'qr_money': qrMoney,
  };
}

/// The exchange page reads x1 from [now], and every step answers with it.
void serve(Fake f, Json Function() now) {
  f.routes['/api/exchanges/x1'] = (_) => now();
  for (final step in ['approve', 'reject', 'items', 'cancel', 'complete']) {
    f.routes['/api/exchanges/x1/$step'] = (_) => now();
  }
}

Map bodyOf(Fake f, String path) =>
    f.posts.lastWhere((r) => r.path == path).data as Map;
bool enabled(WidgetTester t, String key) =>
    t.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed != null;
String statusOf(WidgetTester t) =>
    t.widget<StatusTag>(find.byKey(const Key('exchange-status'))).label;

void main() {
  testWidgets(
    '1. the bill is found, pieces are chosen, and the request goes only once the goods are said to have no defect',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      final asked = <Object?>[];
      f.routes['/api/exchanges/source'] = (r) {
        asked.add(r.queryParameters['doc']);
        return sourceOf();
      };
      f.routes['/api/exchanges'] = (r) =>
          r.method == 'GET' ? {'rows': []} : exchangeRow('pending');
      serve(f, () => exchangeRow('pending'));
      await show(t, ExchangePage(store: f.store, document: 'FT-00012'));
      expect(asked, ['FT-00012']);
      expect(find.text('บิล FT-00012'), findsOneWidget);
      // FR-15: the days the bill's goods may be exchanged are said.
      expect(
        t.widget<Text>(find.byKey(const Key('exchange-window'))).data,
        allOf(contains('ซื้อวันที่ 8'), contains('เปลี่ยนได้ถึงวันที่ 15')),
      );
      expect(find.textContaining('เปลี่ยนได้ 2 ชิ้น'), findsOneWidget);
      // No piece chosen: nothing to send, and the button says what is missing.
      expect(enabled(t, 'send-exchange'), false);
      expect(find.text('เลือกจำนวนชิ้นที่ลูกค้านำมาเปลี่ยน'), findsOneWidget);
      final plus = find.descendant(
        of: find.byKey(const Key('back-7')),
        matching: find.byIcon(Icons.add),
      );
      await t.tap(plus);
      await t.pumpAndSettle();
      // A piece is chosen but nobody has said it has no defect.
      expect(find.text('ส่งคำขอเปลี่ยน 1 ชิ้น ให้ผู้จัดการ'), findsOneWidget);
      expect(enabled(t, 'send-exchange'), false);
      await t.ensureVisible(find.byKey(const Key('no-defect')));
      await t.tap(find.byKey(const Key('no-defect')));
      await t.pumpAndSettle();
      expect(enabled(t, 'send-exchange'), true);
      await t.tap(find.byKey(const Key('send-exchange')));
      await t.pumpAndSettle();
      expect(bodyOf(f, '/api/exchanges'), {
        'sale_id': 'sale-uuid',
        'items': [
          {'holding_id': 7, 'quantity': 1, 'condition': 'pass'},
        ],
        'note': '',
      });
      // The request is shown with its next step; staff cannot approve it.
      expect(statusOf(t), 'รอผู้จัดการอนุมัติ');
      expect(find.textContaining('อ้างอิงบิล FT-00012'), findsOneWidget);
      expect(find.byKey(const Key('exchange-approve')), findsNothing);
      expect(find.byKey(const Key('exchange-choose')), findsNothing);
      expect(find.byKey(const Key('exchange-cancel')), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    '2. a bill past its week, or cancelled, is shown but nothing can be asked from it',
    (t) async {
      for (final late in [true, false]) {
        final f = Fake(role: 'staff');
        f.routes['/api/exchanges/source'] = (_) =>
            late ? sourceOf(within: false) : sourceOf(status: 'cancelled');
        f.routes['/api/exchanges'] = (_) => {'rows': []};
        await show(
          t,
          ExchangePage(key: UniqueKey(), store: f.store, document: 'FT-00012'),
        );
        expect(
          find.byKey(const Key('exchange-late')),
          late ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('บิลนี้ยกเลิกแล้ว เปลี่ยนสินค้าไม่ได้'),
          late ? findsNothing : findsOneWidget,
        );
        expect(find.byKey(const Key('no-defect')), findsNothing);
        expect(
          t.widget<StepperControl>(find.byKey(const Key('back-7'))).enabled,
          false,
        );
        expect(enabled(t, 'send-exchange'), false);
        await t.pumpWidget(const SizedBox.shrink());
        f.store.dispose();
      }
    },
  );

  testWidgets(
    '3. the manager approves or refuses with a reason; then the new goods can be chosen',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      var now = exchangeRow('pending');
      serve(f, () => now);
      await show(t, ExchangeDetailPage(store: f.store, id: 'x1'));
      expect(statusOf(t), 'รอผู้จัดการอนุมัติ');
      // Refusing asks why.
      await t.tap(find.byKey(const Key('exchange-reject')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('reason')), 'เกินเงื่อนไขร้าน');
      now = exchangeRow('rejected');
      await t.tap(find.byKey(const Key('reason-do')));
      await t.pumpAndSettle();
      expect(bodyOf(f, '/api/exchanges/x1/reject'), {
        'reason': 'เกินเงื่อนไขร้าน',
      });
      expect(statusOf(t), 'ไม่อนุมัติ');
      expect(find.textContaining('เหตุผล: เกินเงื่อนไขร้าน'), findsOneWidget);
      expect(find.byKey(const Key('exchange-choose')), findsNothing);
      expect(find.byKey(const Key('exchange-cancel')), findsNothing);
      // Another request, approved: the page moves on to choosing the goods.
      now = exchangeRow('pending');
      await show(
        t,
        ExchangeDetailPage(key: UniqueKey(), store: f.store, id: 'x1'),
      );
      now = exchangeRow('approved');
      await t.tap(find.byKey(const Key('exchange-approve')));
      await t.pumpAndSettle();
      expect(f.posts.last.path, '/api/exchanges/x1/approve');
      expect(statusOf(t), 'อนุมัติแล้ว · รอเลือกสินค้าใหม่');
      expect(find.byKey(const Key('exchange-choose')), findsOneWidget);
      expect(find.byKey(const Key('exchange-cash')), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    '4. new goods are chosen from the shelf at today\'s price, with the difference shown before they are kept aside',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      // Two of the five D on the shelf are kept aside for somebody else; C has none free.
      final products = (f.store.data['products'] as List).cast<Json>();
      products.firstWhere((p) => p['id'] == 'D')['reserved'] = 2;
      products.firstWhere((p) => p['id'] == 'C')['reserved'] = 5;
      var now = exchangeRow('approved');
      serve(f, () => now);
      await show(t, ExchangeDetailPage(store: f.store, id: 'x1'));
      await t.tap(find.byKey(const Key('exchange-choose')));
      await t.pumpAndSettle();
      expect(find.text('เลือกสินค้าใหม่'), findsOneWidget);
      expect(enabled(t, 'goods-save'), false);
      await t.tap(find.byKey(const Key('goods-add')));
      await t.pumpAndSettle();
      // Only what can be taken from the shelf is offered.
      expect(find.text('Shirt · White · XL'), findsOneWidget);
      expect(find.textContaining('C · กล่อง'), findsNothing);
      await t.tap(find.text('Shirt · White · XL'));
      await t.pumpAndSettle();
      expect(find.textContaining('บนเชลฟ์เลือกได้ 3 ชิ้น'), findsOneWidget);
      expect(
        t.widget<Text>(find.byKey(const Key('goods-summary'))).data,
        'สินค้าเดิม ฿180 · สินค้าใหม่ ฿200\nลูกค้าจ่ายเพิ่ม ฿20',
      );
      now = exchangeRow('approved', goods: [good('D', 20000)]);
      await t.tap(find.byKey(const Key('goods-save')));
      await t.pumpAndSettle();
      expect(bodyOf(f, '/api/exchanges/x1/items'), {
        'items': [
          {'id': 'D', 'quantity': 1},
        ],
      });
      // Back on the exchange: kept aside, with the difference and how to settle it.
      expect(statusOf(t), 'กันสินค้าใหม่แล้ว · รอจัดการส่วนต่าง');
      expect(
        find.descendant(
          of: find.byKey(const Key('exchange-difference')),
          matching: find.text('ลูกค้าจ่ายเพิ่ม ฿20'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('exchange-cash')), findsOneWidget);
      expect(find.byKey(const Key('exchange-qr')), findsOneWidget);
      expect(find.byKey(const Key('exchange-refund-drawer')), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    '5. a difference the customer pays in cash finishes the exchange, and the slip names the bill',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      var now = exchangeRow('approved', goods: [good('D', 20000)]);
      serve(f, () => now);
      await show(t, ExchangeDetailPage(store: f.store, id: 'x1'));
      await t.tap(find.byKey(const Key('exchange-cash')));
      await t.pumpAndSettle();
      // The amount starts at the difference; the customer hands over 50 baht.
      expect(
        t.widget<TextField>(find.byKey(const Key('amount'))).controller!.text,
        '20.00',
      );
      await t.enterText(find.byKey(const Key('amount')), '50');
      now = exchangeRow(
        'completed',
        goods: [good('D', 20000, kept: 'CONSUMED')],
        method: 'เงินสด',
        received: 5000,
      );
      await t.tap(find.byKey(const Key('money-save')));
      await t.pumpAndSettle();
      expect(bodyOf(f, '/api/exchanges/x1/complete'), {
        'difference': 2000,
        'cash': {'received': 5000},
      });
      expect(find.textContaining('ทอนเงิน ฿30'), findsOneWidget);
      // FR-20: the record of the exchange, with the bill it came from.
      final slip = find.byKey(const Key('exchange-slip'));
      expect(slip, findsOneWidget);
      expect(
        find.descendant(
          of: slip,
          matching: find.text('ใบเปลี่ยนสินค้า EX-00001'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('อ้างอิงบิล FT-00012'), findsOneWidget);
      expect(statusOf(t), 'เปลี่ยนเสร็จแล้ว');
      expect(find.text('รับเงินสด ฿50 · ทอน ฿30'), findsOneWidget);
      for (final key in [
        'exchange-cash',
        'exchange-choose',
        'exchange-cancel',
      ]) {
        expect(find.byKey(Key(key)), findsNothing, reason: key);
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    '6. cheaper goods: the difference goes back from the drawer or is paid by the manager; level goods need no money',
    (t) async {
      for (final from in ['drawer', 'manager']) {
        // Money the manager pays for the shop is owed back: staff give back
        // from the drawer, and only the manager records "the manager pays".
        final f = Fake(role: from == 'manager' ? 'manager' : 'staff');
        var now = exchangeRow('approved', goods: [good('B', 10000, size: 'L')]);
        serve(f, () => now);
        await show(
          t,
          ExchangeDetailPage(key: UniqueKey(), store: f.store, id: 'x1'),
        );
        expect(find.text('ร้านคืนเงินลูกค้า ฿80'), findsOneWidget);
        expect(find.byKey(const Key('exchange-cash')), findsNothing);
        if (from == 'drawer') {
          expect(
            find.byKey(const Key('exchange-refund-manager')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('exchange-refund-manager-note')),
            findsOneWidget,
          );
        }
        await t.tap(find.byKey(Key('exchange-refund-$from')));
        await t.pumpAndSettle();
        // FR-19: what each choice does to the drawer is said before it is done.
        expect(
          find.textContaining(
            from == 'drawer'
                ? 'ยอดเงินในลิ้นชักจะลดลง ฿80'
                : 'ยอดเงินในลิ้นชักไม่เปลี่ยน',
          ),
          findsOneWidget,
        );
        now = exchangeRow(
          'completed',
          goods: [good('B', 10000, size: 'L', kept: 'CONSUMED')],
          method: 'เงินสด',
          refundFrom: from,
        );
        await t.tap(find.byKey(const Key('confirm-do')));
        await t.pumpAndSettle();
        expect(bodyOf(f, '/api/exchanges/x1/complete'), {
          'difference': -8000,
          'refund': {'method': 'เงินสด', 'paid_from': from},
        });
        expect(
          find.text(
            '${from == 'manager' ? 'ผู้จัดการจ่ายแทน' : 'คืนจากลิ้นชัก'} · RF-00003',
          ),
          findsOneWidget,
        );
        await t.pumpWidget(const SizedBox.shrink());
        f.store.dispose();
      }
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      var now = exchangeRow('approved', goods: [good('B', 18000, size: 'L')]);
      serve(f, () => now);
      await show(t, ExchangeDetailPage(store: f.store, id: 'x1'));
      expect(find.text('ราคาเท่ากัน ไม่มีส่วนต่าง'), findsOneWidget);
      now = exchangeRow(
        'completed',
        goods: [good('B', 18000, size: 'L', kept: 'CONSUMED')],
      );
      await t.tap(find.byKey(const Key('exchange-finish')));
      await t.pumpAndSettle();
      expect(bodyOf(f, '/api/exchanges/x1/complete'), {'difference': 0});
      expect(statusOf(t), 'เปลี่ยนเสร็จแล้ว');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    '7. a difference paid by QR: the QR is for the exchange, nothing else can be done while it is open, and money that came late is used',
    (t) async {
      qrLiveUpdates = false;
      addTearDown(() => qrLiveUpdates = true);
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      Json qr(String status, {String exchange = 'approved'}) => {
        'id': 'q1',
        'reference': 'TRF261209-00004',
        'amount': 2000,
        'status': status,
        'intent': {
          'exchange': 'x1',
          'document': 'EX-00001',
          'difference': 2000,
        },
        'exchange_id': 'x1',
        'exchange': 'EX-00001',
        'exchange_status': exchange,
        'receiver_name': 'ร้าน เอฟ.ที. พัฒนา',
        'available': 0,
        'sale': null,
        'sale_error': null,
        'receipt': null,
        'slips': [
          if (status != 'AWAITING_SLIP')
            {
              'id': 's1',
              'evidence_id': 'e1',
              'amount': 2000,
              'transferred_at': '2026-12-09T03:02:00Z',
              'reference_no': '',
              'uploaded_by': 'สมศรี',
              'result': status == 'CONFIRMED' ? 'PASS' : 'PENDING',
            },
        ],
        'follow': null,
      };
      var now = exchangeRow('approved', goods: [good('D', 20000)]);
      serve(f, () => now);
      f.routes['/api/transfers'] = (_) => qr('AWAITING_SLIP');
      await show(t, ExchangeDetailPage(store: f.store, id: 'x1'));
      await t.tap(find.byKey(const Key('exchange-qr')));
      await t.pumpAndSettle();
      expect(bodyOf(f, '/api/transfers'), {
        'exchange_id': 'x1',
        'difference': 2000,
      });
      // The transfer page says what the money is for.
      expect(t.widget<Text>(find.byKey(const Key('qr-amount'))).data, '฿20');
      expect(
        find.textContaining('ระบบจะบันทึกการเปลี่ยนสินค้า EX-00001 ให้เอง'),
        findsOneWidget,
      );
      await t.pageBack();
      await t.pumpAndSettle();
      // The slip came and is checked: the exchange is finished by the server.
      f.routes['/api/transfers/q1'] = (_) => qr('TO_REVIEW');
      now = exchangeRow(
        'approved',
        goods: [good('D', 20000)],
        qrOpen: {
          'id': 'q1',
          'internal_ref': 'TRF261209-00004',
          'status': 'TO_REVIEW',
        },
      );
      await show(
        t,
        ExchangeDetailPage(key: UniqueKey(), store: f.store, id: 'x1'),
      );
      await t.tap(find.byKey(const Key('exchange-qr-open')));
      await t.pumpAndSettle();
      for (final k in ['receiver', 'amount', 'time', 'account']) {
        await t.ensureVisible(find.byKey(Key('check-$k')));
        await t.tap(find.byKey(Key('check-$k')));
        await t.pumpAndSettle();
      }
      now = exchangeRow(
        'completed',
        goods: [good('D', 20000, kept: 'CONSUMED')],
        method: 'พร้อมเพย์',
        received: 2000,
      );
      f.routes['/api/transfers/q1/review'] = (_) =>
          qr('CONFIRMED', exchange: 'completed');
      await t.ensureVisible(find.byKey(const Key('qr-pass')));
      await t.tap(find.byKey(const Key('qr-pass')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('qr-amount')), findsNothing);
      expect(statusOf(t), 'เปลี่ยนเสร็จแล้ว');
      expect(
        find.text('รับโอนผ่าน QR (ตรวจสลิปและยืนยันแล้ว)'),
        findsOneWidget,
      );
      // ---- A transfer not finished: only the way to it is offered.
      now = exchangeRow(
        'approved',
        goods: [good('D', 20000)],
        qrOpen: {
          'id': 'q1',
          'internal_ref': 'TRF261209-00004',
          'status': 'AWAITING_SLIP',
        },
      );
      await show(
        t,
        ExchangeDetailPage(key: UniqueKey(), store: f.store, id: 'x1'),
      );
      expect(find.byKey(const Key('exchange-qr-open')), findsOneWidget);
      for (final key in [
        'exchange-cash',
        'exchange-qr',
        'exchange-choose',
        'exchange-cancel',
      ]) {
        expect(find.byKey(Key(key)), findsNothing, reason: key);
      }
      // ---- Money that came in after its QR was given up: used, not asked for again.
      now = exchangeRow(
        'approved',
        goods: [good('D', 20000)],
        qrMoney: {'id': 'q1', 'payment_record_id': 'pay-9', 'available': 2000},
      );
      await show(
        t,
        ExchangeDetailPage(key: UniqueKey(), store: f.store, id: 'x1'),
      );
      expect(find.byKey(const Key('exchange-cash')), findsNothing);
      expect(find.text('ใช้เงินโอนที่ยืนยันแล้ว ฿20'), findsOneWidget);
      now = exchangeRow(
        'completed',
        goods: [good('D', 20000, kept: 'CONSUMED')],
        method: 'พร้อมเพย์',
        received: 2000,
      );
      await t.tap(find.byKey(const Key('exchange-use-qr')));
      await t.pumpAndSettle();
      expect(bodyOf(f, '/api/exchanges/x1/complete'), {
        'difference': 2000,
        'payment_record_id': 'pay-9',
      });
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    '8. an exchange is given up after being asked twice; the list shows what is not finished first',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      var now = exchangeRow('approved', goods: [good('D', 20000)]);
      serve(f, () => now);
      await show(t, ExchangeDetailPage(store: f.store, id: 'x1'));
      await t.ensureVisible(find.byKey(const Key('exchange-cancel')));
      await t.tap(find.byKey(const Key('exchange-cancel')));
      await t.pumpAndSettle();
      expect(
        find.textContaining('สินค้าใหม่ที่กันไว้จะกลับไปขายได้ตามปกติ'),
        findsOneWidget,
      );
      // Leaving the question changes nothing.
      await t.tap(find.byKey(const Key('confirm-back')));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      await t.tap(find.byKey(const Key('exchange-cancel')));
      await t.pumpAndSettle();
      now = exchangeRow(
        'cancelled',
        goods: [good('D', 20000, kept: 'RELEASED')],
      );
      await t.tap(find.byKey(const Key('confirm-do')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/exchanges/x1/cancel');
      expect(statusOf(t), 'ยกเลิกแล้ว');
      // The list: open exchanges first, each a tap away.
      f.routes['/api/exchanges'] = (_) => {
        'rows': [
          {
            ...exchangeRow('completed', goods: [good('D', 20000)]),
            'document': 'EX-00003',
          },
          {...exchangeRow('approved'), 'document': 'EX-00002'},
          {...exchangeRow('pending'), 'document': 'EX-00001'},
        ],
      };
      await show(t, ExchangePage(key: UniqueKey(), store: f.store));
      final tiles = t
          .widgetList<InkWell>(
            find.byWidgetPredicate(
              (w) => w is InkWell && '${w.key}'.contains('exchange-EX-'),
            ),
          )
          .map((w) => '${w.key}')
          .toList();
      expect(tiles, [
        "[<'exchange-EX-00002'>]",
        "[<'exchange-EX-00001'>]",
        "[<'exchange-EX-00003'>]",
      ]);
      expect(find.text('อนุมัติแล้ว · รอเลือกสินค้าใหม่'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    '9. the hub says when an approved exchange waits; pieces kept aside are not counted as sellable',
    (t) async {
      expect(shelfFree({'shelf': 5, 'reserved': 2}), 3);
      expect(shelfFree({'shelf': 5}), 5);
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.store.data['exchanges'] = {'pending': 1, 'approved': 2};
      expect([f.store.exchangesPending, f.store.exchangesApproved], [1, 2]);
      await show(t, PosApp(store: f.store));
      await t.tap(find.text('งานร้าน').last);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('exchange-alert')), findsOneWidget);
      expect(
        find.text('เปลี่ยนสินค้าที่อนุมัติแล้ว รอทำต่อ 2 รายการ'),
        findsOneWidget,
      );
      // A request that only waits for the manager is not the cashier's to act on.
      f.store.data['exchanges'] = {'pending': 1, 'approved': 0};
      f.store.notifyListeners();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('exchange-alert')), findsNothing);
    },
  );
}
