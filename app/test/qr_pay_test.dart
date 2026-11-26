import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/app.dart';
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/ui/qr_pay.dart';
import 'package:ft_rms/ui/theme.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'v2_test.dart' show Fake, show;

/// A payment of 180 baht asked of the gateway at 10:00, good for ten minutes.
Json payment(
  String status, {
  String? follow,
  int available = 0,
  String? sale,
  String? saleError,
  String? problem,
  bool qr = true,
  Json? receipt,
  bool? answered,
}) => {
  'id': 'g1',
  'internal_ref': 'FTQ261009-00001',
  'provider': 'SIMULATOR',
  'amount': 18000,
  'status': status,
  'qr_payload': qr ? 'FT-SIMULATOR|SIMAB12CD34EF56|180.00|THB' : null,
  'expires_at': '2026-10-09T03:10:00Z',
  'paid_at': status == 'SUCCEEDED' ? '2026-10-09T03:02:00Z' : null,
  'last_checked_at': null,
  'created_at': '2026-10-09T03:00:00Z',
  'closed_at': null,
  'problem': problem,
  'sale_error': saleError,
  'intent': {
    'lines': [
      {
        'id': 'A',
        'name': 'Shirt',
        'color': '-',
        'size': 'M',
        'price': 18000,
        'qty': 1,
      },
    ],
  },
  'payment_record_id': status == 'SUCCEEDED' ? 'pr1' : null,
  'sale_id': sale == null ? null : 's1',
  'created_by': 'สมศรี',
  'created_by_id': 'u2',
  'sale': sale,
  'available': available,
  'follow':
      follow ??
      (status == 'PENDING'
          ? 'wait'
          : status == 'UNKNOWN'
          ? 'check'
          : null),
  'receipt': receipt,
  'answered': ?answered,
};

Json bill() => {
  'id': 'FT-00009',
  'uuid': 's1',
  'number': '9',
  'date': '2026-10-09T03:02:00Z',
  'recorded_at': '2026-10-09T03:02:00Z',
  'actor': 'สมศรี',
  'location': 'shelf',
  'method': 'พร้อมเพย์',
  'subtotal': 18000,
  'discount': 0,
  'total': 18000,
  'received': 18000,
  'change': 0,
  'status': 'active',
  'source': 'app',
  'lines': [
    {
      'id': 'A',
      'name': 'Shirt',
      'color': '-',
      'size': 'M',
      'price': 18000,
      'qty': 1,
      'net': 18000,
      'location': 'shelf',
      'left': 4,
    },
  ],
  'cancellation': null,
};

/// 10:04 in Bangkok: six minutes of the QR are left.
DateTime at1004() => DateTime.parse('2026-10-09T03:04:00Z');
String text(WidgetTester t, String key) =>
    t.widget<Text>(find.byKey(Key(key))).data!;
String status(WidgetTester t) =>
    t.widget<StatusTag>(find.byKey(const Key('qr-status'))).label;

Future<void> open(
  WidgetTester t,
  Fake f,
  Json p, {
  ValueChanged<Object?>? onPop,
}) =>
    show(
      t,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () async {
                final r = await Navigator.push<Json>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => QrPaymentPage(
                      store: f.store,
                      payment: p,
                      live: false,
                      now: at1004,
                    ),
                  ),
                );
                onPop?.call(r);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ).then((_) async {
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
    });

void main() {
  omiseQrTests();
  testWidgets(
    'a QR on the screen is not money: it is shown with its time, and the bill comes when the gateway confirms',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      Object? popped = 'nothing';
      // The gateway has not said anything yet; asked again, the money is in and
      // the bill is written.
      f.routes['/api/gateway/payments/g1/check'] = (_) =>
          payment('SUCCEEDED', sale: 'FT-00009', receipt: bill());
      await open(t, f, payment('PENDING'), onPop: (r) => popped = r);
      expect(text(t, 'qr-amount'), '฿180');
      expect(status(t), 'รอลูกค้าชำระ');
      expect(find.byType(QrImageView), findsOneWidget);
      expect(text(t, 'qr-time'), contains('เหลือเวลา 06:00 นาที'));
      expect(find.textContaining('ยังไม่ถือว่ารับเงิน'), findsOneWidget);
      expect(find.textContaining('FTQ261009-00001'), findsOneWidget);
      expect(find.textContaining('Shirt'), findsOneWidget);
      // No simulator strip unless the simulator is what is connected.
      expect(find.byKey(const Key('qr-simulator')), findsNothing);
      expect(popped, 'nothing');
      await t.tap(find.byKey(const Key('qr-check')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/gateway/payments/g1/check');
      // The page hands the bill back at once.
      expect(find.byType(QrPaymentPage), findsNothing);
      expect((popped as Map)['receipt']['id'], 'FT-00009');
    },
  );

  testWidgets(
    'when the gateway does not answer the result is unknown, and the page says not to take the money twice',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/gateway/payments/g1/check'] = (_) =>
          payment('UNKNOWN', answered: false);
      await open(t, f, payment('PENDING'));
      await t.tap(find.byKey(const Key('qr-check')));
      await t.pumpAndSettle();
      expect(status(t), 'ยังไม่ทราบผล');
      expect(find.byType(QrImageView), findsNothing);
      expect(find.textContaining('อย่าเก็บเงินลูกค้าซ้ำ'), findsOneWidget);
      expect(
        text(t, 'qr-message'),
        contains('ยังติดต่อ Payment Gateway ไม่ได้'),
      );
      // It can still be asked again; it is not called failed.
      expect(find.byKey(const Key('qr-check')), findsOneWidget);
      expect(find.byKey(const Key('qr-closed')), findsNothing);
    },
  );

  testWidgets(
    'giving a QR up asks the gateway first; one that ended without money leads back to choosing how to pay',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      Object? popped;
      f.routes['/api/gateway/payments/g1/cancel'] = (_) =>
          payment('CANCELLED', answered: true);
      await open(t, f, payment('PENDING'), onPop: (r) => popped = r);
      await t.tap(find.byKey(const Key('qr-cancel')));
      await t.pumpAndSettle();
      expect(find.textContaining('ถาม Payment Gateway ก่อน'), findsOneWidget);
      await t.tap(find.byKey(const Key('confirm-back')));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      await t.tap(find.byKey(const Key('qr-cancel')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-do')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/gateway/payments/g1/cancel');
      expect(status(t), 'ยกเลิก QR แล้ว');
      expect(
        find.textContaining('ไม่มีการรับเงินจากรายการนี้'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('qr-check')), findsNothing);
      await t.tap(find.byKey(const Key('qr-back')));
      await t.pumpAndSettle();
      expect(popped, {'closed': true});
    },
  );

  testWidgets(
    'money that came in without a bill is said plainly: no second charge, and nothing is refunded by itself',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      Object? popped;
      await open(
        t,
        f,
        payment(
          'SUCCEEDED',
          follow: 'money',
          available: 18000,
          saleError: 'A มีสินค้าไม่พอ',
        ),
        onPop: (r) => popped = r,
      );
      expect(status(t), 'ชำระสำเร็จ');
      expect(find.text('เงินเข้าแล้ว ฿180 แต่ยังไม่มีบิล'), findsOneWidget);
      expect(find.text('เหตุผล: A มีสินค้าไม่พอ'), findsOneWidget);
      expect(find.textContaining('ไม่ต้องเก็บเงินลูกค้าอีก'), findsOneWidget);
      expect(find.textContaining('ระบบไม่คืนเงินให้เอง'), findsOneWidget);
      expect(find.byKey(const Key('qr-money')), findsOneWidget);
      await t.tap(find.byKey(const Key('qr-back')));
      await t.pumpAndSettle();
      expect(popped, {'money': true});
    },
  );

  testWidgets(
    'a notification that was not believed is named; a wrong amount is not money',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      await open(
        t,
        f,
        payment(
          'PENDING',
          problem: 'ผลแจ้งจาก Payment Gateway มียอดไม่ตรงกับรายการนี้',
        ),
      );
      expect(status(t), 'รอลูกค้าชำระ');
      expect(text(t, 'qr-problem'), contains('ยอดไม่ตรง'));
    },
  );

  testWidgets(
    'from checkout: by QR a payment is asked, the QR is shown, and the bill is handed on when it is paid',
    (t) async {
      qrLiveUpdates = false;
      addTearDown(() => qrLiveUpdates = true);
      // Saying that the money came in is the manager's: staff are not shown
      // the simulator's controls.
      final staff = Fake(role: 'staff');
      addTearDown(staff.store.dispose);
      staff.store.data['gateway'] = {
        'provider': 'SIMULATOR',
        'simulated': true,
      };
      expect(staff.store.gatewaySimulated, isFalse);
      final f = Fake(role: 'manager');
      addTearDown(f.store.dispose);
      f.store.data['gateway'] = {
        'provider': 'SIMULATOR',
        'simulated': true,
        'qr_minutes': 10,
        'follow': 0,
      };
      expect(f.store.gatewaySimulated, isTrue);
      var paid = false;
      f.routes['/api/gateway/payments'] = (_) => {
        ...payment('PENDING'),
        // Far in the future, so that the QR is still good whenever this runs.
        'expires_at': '2099-01-01T00:00:00Z',
      };
      f.routes['/api/gateway/simulator'] = (_) {
        paid = true;
        return {
          'result': 'paid',
          'shop': {
            'status': 200,
            'body': {'result': 'applied'},
          },
        };
      };
      f.routes['/api/gateway/payments/g1'] = (_) => paid
          ? payment('SUCCEEDED', sale: 'FT-00009', receipt: bill())
          : payment('PENDING');
      Object? receipt;
      await show(
        t,
        Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                receipt = await Navigator.push<Json>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CheckoutPage(
                      store: f.store,
                      cart: {'A': 1},
                      location: 'shelf',
                    ),
                  ),
                );
              },
              child: const Text('pay'),
            ),
          ),
        ),
      );
      await t.tap(find.text('pay'));
      await t.pumpAndSettle();
      await t.tap(find.text('สแกน QR'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-sale')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/gateway/payments');
      expect(find.byType(QrPaymentPage), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      // The simulator is connected: the tester plays the customer.
      expect(find.textContaining('ไม่ใช่เงินจริง'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('qr-pretend')));
      await t.tap(find.byKey(const Key('qr-pretend')));
      await t.pumpAndSettle();
      expect(f.posts.last.path, '/api/gateway/simulator');
      expect(f.posts.last.data, {'action': 'pay', 'ref': 'FTQ261009-00001'});
      // Paid: both pages close and the bill is what checkout hands back.
      expect(find.byType(QrPaymentPage), findsNothing);
      expect(find.byType(CheckoutPage), findsNothing);
      expect((receipt as Map)['id'], 'FT-00009');
    },
  );

  testWidgets(
    'the list of QR payments to follow up says what each one needs; the hub points to it only while something waits',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      final asked = <Object?>[];
      f.routes['/api/gateway/payments'] = (r) {
        asked.add(r.queryParameters['follow']);
        return {
          'rows': [
            payment('UNKNOWN'),
            {
              ...payment('SUCCEEDED', follow: 'money', available: 18000),
              'id': 'g2',
              'internal_ref': 'FTQ261009-00002',
            },
            if (r.queryParameters['follow'] == '0')
              {
                ...payment('SUCCEEDED', sale: 'FT-00009'),
                'id': 'g3',
                'internal_ref': 'FTQ261009-00003',
              },
          ],
        };
      };
      await show(t, QrFollowPage(store: f.store));
      expect(asked, ['1']);
      expect(find.text('฿180 · ยังไม่ทราบผล'), findsOneWidget);
      expect(find.text('ต้องตรวจสถานะกับ Payment Gateway'), findsOneWidget);
      expect(find.text('เงินเข้าแล้ว ยังไม่มีบิล'), findsOneWidget);
      // No simulator button unless the simulator is what is connected.
      expect(find.byKey(const Key('open-simulator')), findsNothing);
      await t.tap(find.text('ทั้งหมด'));
      await t.pumpAndSettle();
      expect(asked, ['1', '0']);
      expect(find.textContaining('บิล FT-00009'), findsOneWidget);

      // The hub: silent while nothing waits, an alert while something does.
      await t.pumpWidget(const SizedBox.shrink());
      await show(t, PosApp(store: f.store));
      await t.tap(find.text('งานร้าน').last);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('qr-follow-alert')), findsNothing);
      f.store.data['gateway'] = {
        'provider': 'SIMULATOR',
        'simulated': true,
        'qr_minutes': 10,
        'follow': 2,
      };
      f.store.notifyListeners();
      await t.pumpAndSettle();
      expect(find.text('การชำระ QR ต้องติดตาม 2 รายการ'), findsOneWidget);
    },
  );

  testWidgets(
    'the simulator says in plain words what the shop answered each kind of notification',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      var offline = false;
      f.routes['/api/gateway/simulator'] = (r) {
        if (r.method == 'GET') {
          return {
            'offline': offline,
            'rows': [
              {
                'provider_ref': 'SIMAB12CD34EF56',
                'internal_ref': 'FTQ261009-00001',
                'amount': 18000,
                'status': 'PENDING',
                'expires_at': '2026-10-09T03:10:00Z',
                'paid_at': null,
                'created_at': '2026-10-09T03:00:00Z',
              },
            ],
          };
        }
        final action = (r.data as Map)['action'];
        if (action == 'offline') offline = true;
        return switch (action) {
          'forge' => {
            'result': 'forged',
            'shop': {
              'status': 401,
              'body': {'result': 'rejected', 'reason': 'signature'},
            },
          },
          'wrong_amount' => {
            'result': 'wrong amount',
            'shop': {
              'status': 202,
              'body': {'result': 'rejected', 'reason': 'amount'},
            },
          },
          'resend' => {
            'result': 'sent again',
            'shop': {
              'status': 200,
              'body': {'result': 'duplicate'},
            },
          },
          'pay_silently' => {'result': 'paid, not told'},
          _ => {'result': '$action'},
        };
      };
      await show(t, GatewaySimulatorPage(store: f.store));
      expect(find.textContaining('ใช้ทดสอบเท่านั้น'), findsOneWidget);
      expect(find.text('฿180 · รอจ่าย'), findsOneWidget);
      await t.tap(find.byKey(const Key('sim-FTQ261009-00001')));
      await t.pumpAndSettle();
      String answer() => t
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('sim-answer')),
              matching: find.byType(Text),
            ),
          )
          .data!;
      Future<String> press(String action) async {
        final button = find.byKey(Key('sim-$action-FTQ261009-00001'));
        await t.ensureVisible(button);
        await t.tap(button);
        await t.pumpAndSettle();
        // The list is loaded again after each action: open the order again.
        await t.tap(find.byKey(const Key('sim-FTQ261009-00001')));
        await t.pumpAndSettle();
        return answer();
      }

      expect(await press('forge'), 'ร้านปฏิเสธ: ตรวจที่มาของผลแจ้งไม่ผ่าน');
      expect(f.posts.last.data, {'action': 'forge', 'ref': 'SIMAB12CD34EF56'});
      expect(await press('wrong_amount'), 'ร้านปฏิเสธ: ยอดเงินไม่ตรงกับรายการ');
      expect(
        await press('resend'),
        'ร้านตอบว่าเคยได้รับผลแจ้งนี้แล้ว ไม่บันทึกซ้ำ',
      );
      expect(await press('pay_silently'), contains('ไม่ได้แจ้งร้าน'));
      // The whole gateway can be made to stop answering.
      await t.ensureVisible(find.byKey(const Key('sim-offline')));
      await t.tap(find.byKey(const Key('sim-offline')));
      await t.pumpAndSettle();
      expect(f.posts.last.data, {'action': 'offline'});
      expect(answer(), 'Gateway ไม่ตอบแล้ว');
      expect(
        t.widget<SwitchListTile>(find.byKey(const Key('sim-offline'))).value,
        isTrue,
      );
    },
  );
}

void omiseQrTests() {
  testWidgets('Omise QR PNG uses an image, not a QR encoding of the image URI', (
    tester,
  ) async {
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a6ioAAAAASUVORK5CYII=';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: gatewayQrImage('data:image/png;base64,$png')),
      ),
    );
    expect(find.byType(Image), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
  });
  testWidgets('invalid Omise QR image shows a clear failure', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: gatewayQrImage('data:image/png;base64,%%%')),
      ),
    );
    expect(find.textContaining('โหลดรูป QR ไม่สำเร็จ'), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
  });
}
