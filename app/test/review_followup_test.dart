// Regressions found after UX round 4: prepaid transfers, recovered day closes,
// and alert counts at the user's large text setting. All requests are fake.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/main.dart';
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/qr_pay.dart';

import 'helpers/fakes.dart';
import 'qr_pay_test.dart' show transfer;
import 'review_test.dart' show Shop;
import 'ui_flow_test.dart' show loadPreviewFonts, preview, screen;
import 'v2_test.dart' show Fake, show;

Future<Fake> prepaid(
  WidgetTester t,
  String method, {
  String role = 'staff',
}) async {
  final f = Fake(role: role);
  addTearDown(f.store.dispose);
  f.routes['/api/payments'] = (_) => {
    'rows': [
      {
        'id': 'payment-review',
        'available': 18000,
        'method': method,
        'note': 'test payment',
        'actor_name': 'Tester',
        'created_at': '2026-10-04T03:00:00Z',
      },
    ],
    'next': null,
  };
  await show(
    t,
    CheckoutPage(store: f.store, cart: const {'A': 1}, location: 'shelf'),
  );
  await t.ensureVisible(find.byKey(const Key('choose-payment')));
  await t.tap(find.byKey(const Key('choose-payment')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('payment-payment-review')));
  await t.pumpAndSettle();
  return f;
}

Json daySummary(int expected, String date) => {
  'items': [],
  'closes': [],
  'entries': [],
  'net_sales': 0,
  'expected_cash': expected,
  'changed_since_close': false,
  'round': {'date': date, 'status': 'AUTO_CLOSED'},
  'cash': {
    'start': expected,
    'start_source': 'carried',
    'start_from': '2026-10-03',
    'sales': 0,
    'sales_bills': 0,
    'other_in': 0,
    'out': 0,
    'net': 0,
  },
};

/// A shop whose round of yesterday the system has closed and nobody has
/// counted. The first count gets no answer; the same request sent again is
/// saved.
class CountingShop extends Fake {
  final closed = bangkokDay(DateTime.now().subtract(const Duration(days: 1)));
  int attempts = 0;
  bool counted = false;

  CountingShop() : super(role: 'staff') {
    routes['/api/cash'] = (r) => r.method == 'GET' ? {'rows': []} : {'id': 1};
    routes['/api/days'] = (_) => {
      'rows': [
        {
          'date': closed,
          'status': counted ? 'COUNTED' : 'AUTO_CLOSED',
          'counted_cash': counted ? 104000 : null,
          'expected_cash': counted ? 106000 : null,
          'difference': counted ? -2000 : null,
          'counted_by': counted ? 'Tester' : null,
          'revision': counted ? 1 : null,
        },
      ],
    };
    routes['/api/days/$closed'] = (_) => daySummary(106000, closed);
    routes['/api/days/$closed/count'] = (_) {
      attempts++;
      if (attempts == 1) return reply({'error': 'test: no answer'}, 503);
      counted = true;
      return {'revision': 1, 'status': 'COUNTED'};
    };
  }
}

Future<void> interruptedCount(WidgetTester t, CountingShop f) async {
  addTearDown(f.store.dispose);
  await show(t, DrawerPage(store: f.store));
  await t.tap(find.byKey(Key('count-${f.closed}')));
  await t.pumpAndSettle();
  await t.enterText(find.byKey(const Key('counted-cash')), '1040');
  await t.pump();
  await t.tap(find.byKey(const Key('close-step-1')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('confirm-do')));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadPreviewFonts);
  for (final method in ['เงินสด', 'พร้อมเพย์']) {
    testWidgets(
      'previously recorded $method completes checkout without a hidden tick',
      (t) async {
        final f = await prepaid(t, method);
        expect(find.byKey(const Key('cash-received')), findsNothing);
        expect(find.byKey(const Key('money-in')), findsNothing);
        await t.tap(find.byKey(const Key('confirm-sale')));
        await t.pumpAndSettle();
        expect(f.posts.single.path, '/api/sales');
        expect(f.posts.single.data['payment_record_id'], 'payment-review');
        expect(f.posts.single.data['method'], method);
        expect(f.posts.single.data['received'], 18000);
        // Money already recorded needs nobody's tick.
        expect(f.posts.single.data['confirmed'], true);
      },
    );
  }

  testWidgets(
    'recorded money taken off again leaves a transfer to be checked, not to a tick',
    (t) async {
      final f = await prepaid(t, 'พร้อมเพย์');
      // The server is not reached here: only what is asked of it is looked at.
      f.routes['/api/transfers'] = (_) => ResponseBody.fromString(
        '{"error":"ติดต่อเซิร์ฟเวอร์ไม่ได้"}',
        503,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
      await t.tap(find.byTooltip('ยกเลิกใช้เงินรับเดิม'));
      await t.pumpAndSettle();
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('แสดง QR ร้านให้ลูกค้าโอน'), findsOneWidget);
      await t.tap(find.byKey(const Key('confirm-sale')));
      await t.pumpAndSettle();
      // What is asked is a transfer, never a bill.
      expect(f.posts.single.path, '/api/transfers');
    },
  );

  testWidgets(
    'a transfer whose answer never came is checked, and its QR page opens',
    (t) async {
      final f = await prepaid(t, 'พร้อมเพย์');
      var lost = true;
      f.routes['/api/transfers'] = (_) => lost
          ? ResponseBody.fromString(
              '{"error":"x"}',
              503,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            )
          : transfer('AWAITING_SLIP');
      await t.tap(find.byTooltip('ยกเลิกใช้เงินรับเดิม'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-sale')));
      await t.pumpAndSettle();
      lost = false;
      // The connection is back.
      f.store.online = true;
      await f.store.refreshQuietly();
      await t.pumpAndSettle();
      final check = find.byKey(const Key('check-pending'));
      await t.ensureVisible(check);
      await t.tap(check);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.byType(QrPaymentPage), findsOneWidget);
      expect(f.store.pending, isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a count whose answer never came is checked, and saved once with the '
    'same request',
    (t) async {
      final f = CountingShop();
      await interruptedCount(t, f);
      // Neither "saved" nor "not saved" is claimed; the round still waits.
      expect(f.store.pending, isNotNull);
      expect(find.byKey(Key('count-${f.closed}')), findsOneWidget);
      final first = f.posts.last;
      expect(first.path, '/api/days/${f.closed}/count');
      expect(first.data, {
        'counted_cash': 104000,
        'expected_cash': 106000,
        'note': '',
      });
      final originalKey = first.headers['Idempotency-Key'];
      await t.tap(find.byKey(const Key('check-pending-here')));
      await t.pumpAndSettle();
      expect(f.store.pending, isNull);
      // The same request, not a second count.
      expect(f.posts.last.headers['Idempotency-Key'], originalKey);
      expect(f.posts.where((r) => r.path.endsWith('/count')), hasLength(2));
      expect(f.attempts, 2);
      // The page read the rounds again: counted, waiting for the manager.
      expect(find.byKey(Key('count-${f.closed}')), findsNothing);
      expect(find.textContaining('รอผู้จัดการยืนยัน'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  for (final width in [320.0, 390.0]) {
    for (final count in [24, 123]) {
      testWidgets(
        'low stock count $count has its own space at 200% on width $width',
        (t) async {
          final f = Shop();
          addTearDown(f.store.dispose);
          final product = f.products.first;
          f.products
            ..clear()
            ..addAll(
              List.generate(
                count,
                (i) => {...product, 'id': 'LOW-$i', 'shelf': 0},
              ),
            );
          await t.runAsync(() => f.store.login('staff', 'pw'));
          await screen(
            t,
            PosApp(store: f.store),
            scale: 2,
            size: Size(width, 844),
          );
          await t.tap(find.text('สต็อก').last);
          await t.pumpAndSettle();
          final button = find.byKey(const Key('low-stock'));
          await t.ensureVisible(button);
          await t.pumpAndSettle();
          final label = find.text('สินค้าใกล้หมด ($count)');
          expect(t.getRect(button).contains(t.getRect(label).center), isTrue);
          expect(t.takeException(), isNull);
          await preview(t, 'stock-fixed-${width.toInt()}-$count');
          await t.tap(button);
          await t.pumpAndSettle();
          expect(find.text('สินค้าใกล้หมด'), findsOneWidget);
          expect(t.takeException(), isNull);
        },
      );
    }
  }
}
