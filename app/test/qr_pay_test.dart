import 'dart:convert';

import 'package:dio/dio.dart' show ResponseBody;
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/slip_qr.dart';
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/qr_pay.dart';
import 'package:ft_rms/ui/theme.dart';

import 'v2_test.dart' show Fake, show;
import 'helpers/fakes.dart' show reply;

/// A made-up PromptPay QR.
const shopQr =
    '00020101021129370016A000000677010111011300660000000005802TH530376463048956';

/// The small QR on a bank's slip, made up: bank 004 and a reference.
const slipQr = '0041000600000101030040220014348093012ABC012345102TH9104299E';

/// A transfer of 180 baht to the shop's QR, started at 10:00.
Json transfer(
  String status, {
  List<Json> slips = const [],
  int available = 0,
  String? sale,
  String? saleError,
  Json? receipt,
  Json? adjustment,
}) => {
  'id': 't1',
  'reference': 'TRF261209-00001',
  'amount': 18000,
  'status': status,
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
  'exchange_id': null,
  'business_date': '2026-12-09',
  'created_at': '2026-12-09T03:00:00Z',
  'created_by': 'สมศรี',
  'created_by_id': 'u2',
  'store_qr_id': 'q1',
  'receiver_name': 'ร้าน เอฟ.ที. พัฒนา',
  'account_text': 'กสิกร xxx-1234',
  'payment_record_id': status == 'CONFIRMED' ? 'pr1' : null,
  'sale_id': sale == null ? null : 's1',
  'sale': sale,
  'sale_error': saleError,
  'available': available,
  'receipt': receipt,
  'slips': slips,
  'adjustment': adjustment,
  'follow': switch (status) {
    'AWAITING_SLIP' => 'slip',
    'TO_REVIEW' => 'review',
    'NEEDS_FIX' => 'fix',
    'CONFIRMED' when available > 0 => 'money',
    _ => null,
  },
};

Json slip(String result, {int amount = 18000, String? reason}) => {
  'id': 'x1',
  'evidence_id': 'e1',
  'amount': amount,
  'transferred_at': '2026-12-09T03:02:00Z',
  'reference_no': '0123456789',
  'uploaded_by': 'สมศรี',
  'result': result,
  'checked_by': result == 'PENDING' ? null : 'สมชาย',
  'reason': reason,
};

Json bill() => {
  'id': 'FT-00009',
  'uuid': 's1',
  'number': '9',
  'date': '2026-12-09T03:05:00Z',
  'recorded_at': '2026-12-09T03:05:00Z',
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
  'lines': [],
  'cancellation': null,
};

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
                    builder: (_) =>
                        QrPaymentPage(store: f.store, payment: p, live: false),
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
  test('statuses are said in the shop\'s words', () {
    expect(
      [
        for (final s in [
          'AWAITING_SLIP',
          'TO_REVIEW',
          'NEEDS_FIX',
          'CONFIRMED',
          'CANCELLED',
        ])
          qrStatusLabel(s),
      ],
      ['รอหลักฐาน', 'รอตรวจ', 'ต้องแก้ไข', 'ยืนยันแล้ว', 'ยกเลิก'],
    );
    expect(
      qrFollowLabel(transfer('CONFIRMED', available: 18000)),
      'ยืนยันรับเงินแล้ว ยังไม่มีบิล',
    );
    expect(qrFollowLabel(transfer('CONFIRMED')), isNull);
  });

  testWidgets(
    'the slip is fetched for whoever checks it, once; the QR shown is the one the transfer was started with',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      final asked = <String>[];
      f.routes['/api/transfers/t1/slips/x1/image'] = (r) {
        asked.add('${r.path}?${r.uri.query}');
        return ResponseBody.fromBytes([1, 2, 3], 200);
      };
      f.routes['/api/store-qr/image'] = (r) {
        asked.add('${r.path}?${r.uri.query}');
        return ResponseBody.fromBytes([1, 2, 3], 200);
      };
      await open(t, f, transfer('TO_REVIEW', slips: [slip('PENDING')]));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(asked.where((x) => x.contains('/slips/x1/image')).length, 1);
      expect(asked.where((x) => x.contains('/api/evidence')), isEmpty);
      // Ticking a box redraws the page; the picture is not fetched again.
      await t.ensureVisible(find.byKey(const Key('check-receiver')));
      await t.tap(find.byKey(const Key('check-receiver')));
      await t.pumpAndSettle();
      expect(asked.where((x) => x.contains('/slips/x1/image')).length, 1);
    },
  );

  testWidgets(
    'a slip erased by the retention policy says so in words (DR-04)',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/transfers/t1/slips/x1/image'] = (r) =>
          reply({'error': 'รูปนี้ลบแล้วตามระยะเวลาเก็บข้อมูลของร้าน'}, 410);
      f.routes['/api/store-qr/image'] = (r) =>
          ResponseBody.fromBytes([1, 2, 3], 200);
      await open(t, f, transfer('TO_REVIEW', slips: [slip('PENDING')]));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(
        find.text(
          'เปิดรูปสลิปไม่ได้: รูปนี้ลบแล้วตามระยะเวลาเก็บข้อมูลของร้าน',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('a transfer already confirmed opens and stays open, to be read', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    var popped = false;
    await open(
      t,
      f,
      transfer('CONFIRMED', sale: 'FT-00009', receipt: bill()),
      onPop: (_) => popped = true,
    );
    expect(popped, isFalse);
    expect(status(t), 'ยืนยันแล้ว');
  });

  testWidgets(
    'a new transfer shows the shop QR and its receiver, and asks for the slip; nothing is sent without a picture',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      await open(t, f, transfer('AWAITING_SLIP'));
      expect(status(t), 'รอหลักฐาน');
      expect(find.byKey(const Key('qr-image')), findsOneWidget);
      expect(
        t.widget<Text>(find.byKey(const Key('qr-receiver'))).data,
        contains('ร้าน เอฟ.ที. พัฒนา'),
      );
      // Two ways to add the slip, each in words: take a picture or choose one.
      expect(find.text('ถ่ายรูป'), findsOneWidget);
      expect(find.text('เลือกรูปในเครื่อง'), findsOneWidget);
      expect(find.byKey(const Key('evidence-file')), findsNothing);
      expect(
        t
            .widget<TextField>(find.byKey(const Key('slip-amount')))
            .controller!
            .text,
        '180',
      );
      await t.ensureVisible(find.byKey(const Key('qr-attach')));
      await t.tap(find.byKey(const Key('qr-attach')));
      await t.pumpAndSettle();
      expect(find.text('แนบรูปสลิปก่อน'), findsOneWidget);
      expect(f.posts, isEmpty);
    },
  );

  testWidgets(
    'a slip waiting for its check: every point must be ticked before the money is confirmed; then the bill comes back',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/transfers/t1/review'] = (_) => transfer(
        'CONFIRMED',
        sale: 'FT-00009',
        receipt: bill(),
        slips: [slip('PASS')],
      );
      Object? popped;
      await open(
        t,
        f,
        transfer('TO_REVIEW', slips: [slip('PENDING')]),
        onPop: (r) => popped = r,
      );
      expect(status(t), 'รอตรวจ');
      expect(find.byKey(const Key('qr-review')), findsOneWidget);
      final pass = find.byKey(const Key('qr-pass'));
      expect(t.widget<FilledButton>(pass).onPressed, isNull);
      expect(find.text('ติ๊กตรวจให้ครบ 4 ข้อก่อนยืนยัน'), findsOneWidget);
      for (final k in ['receiver', 'amount', 'time', 'account']) {
        await t.ensureVisible(find.byKey(Key('check-$k')));
        await t.tap(find.byKey(Key('check-$k')));
        await t.pumpAndSettle();
      }
      expect(t.widget<FilledButton>(pass).onPressed, isNotNull);
      await t.ensureVisible(pass);
      await t.tap(pass);
      await t.pumpAndSettle();
      // Four ticks were the check: one press confirms, no second question.
      expect(find.byKey(const Key('confirm-do')), findsNothing);
      final sent = f.posts.singleWhere(
        (r) => r.path == '/api/transfers/t1/review',
      );
      expect(sent.data['result'], 'PASS');
      expect(sent.data['checks'], {
        'receiver': true,
        'amount': true,
        'time': true,
        'account': true,
      });
      expect(((popped as Map)['receipt'] as Map)['id'], 'FT-00009');
    },
  );

  testWidgets('a slip that does not pass is recorded with its reason', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/transfers/t1/review'] = (_) => transfer(
      'NEEDS_FIX',
      slips: [slip('FAIL', reason: 'ชื่อผู้รับไม่ตรง')],
    );
    await open(t, f, transfer('TO_REVIEW', slips: [slip('PENDING')]));
    await t.ensureVisible(find.byKey(const Key('qr-fail')));
    await t.tap(find.byKey(const Key('qr-fail')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('reason')), 'ชื่อผู้รับไม่ตรง');
    await t.tap(find.text('บันทึกว่าไม่ผ่าน'));
    await t.pumpAndSettle();
    final sent = f.posts.singleWhere(
      (r) => r.path == '/api/transfers/t1/review',
    );
    expect(sent.data['result'], 'FAIL');
    expect(sent.data['reason'], 'ชื่อผู้รับไม่ตรง');
    expect(status(t), 'ต้องแก้ไข');
    expect(find.byKey(const Key('qr-needs-fix')), findsOneWidget);
    expect(find.byKey(const Key('qr-attach')), findsOneWidget);
  });

  testWidgets('a slip for another amount is said not to match', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    await open(
      t,
      f,
      transfer('TO_REVIEW', slips: [slip('PENDING', amount: 17000)]),
    );
    expect(find.byKey(const Key('qr-amount-mismatch')), findsOneWidget);
  });

  testWidgets(
    'confirmed money with no bill says why and where to use it; one confirmed after its round closed says so',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      await open(
        t,
        f,
        transfer(
          'CONFIRMED',
          available: 18000,
          saleError: 'A ที่เชลฟ์มีสินค้าไม่พอ',
          slips: [slip('PASS')],
          adjustment: {'business_date': '2026-12-08', 'status': 'PENDING'},
        ),
      );
      expect(status(t), 'ยืนยันแล้ว');
      expect(find.textContaining('ยังไม่มีบิล'), findsWidgets);
      expect(find.textContaining('A ที่เชลฟ์มีสินค้าไม่พอ'), findsOneWidget);
      expect(
        find.textContaining('ยืนยันหลังปิดรอบ 2026-12-08'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('qr-money')), findsOneWidget);
      expect(find.byKey(const Key('qr-cancel')), findsNothing);
    },
  );

  testWidgets('a transfer is given up with a reason', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/transfers/t1/cancel'] = (_) => {
      ...transfer('CANCELLED'),
      'cancel_reason': 'ลูกค้าจ่ายเงินสดแทน',
    };
    await open(t, f, transfer('AWAITING_SLIP'));
    await t.ensureVisible(find.byKey(const Key('qr-cancel')));
    await t.tap(find.byKey(const Key('qr-cancel')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('reason')), 'ลูกค้าจ่ายเงินสดแทน');
    await t.tap(find.text('ยกเลิกรายการโอนนี้').last);
    await t.pumpAndSettle();
    final sent = f.posts.singleWhere(
      (r) => r.path == '/api/transfers/t1/cancel',
    );
    expect(sent.data, {'reason': 'ลูกค้าจ่ายเงินสดแทน'});
    expect(status(t), 'ยกเลิก');
    expect(find.byKey(const Key('qr-closed')), findsOneWidget);
  });

  testWidgets(
    'the follow-up list names what is left to do; the manager may set the QR',
    (t) async {
      final f = Fake(role: 'manager');
      addTearDown(f.store.dispose);
      f.routes['/api/transfers'] = (_) => {
        'rows': [
          transfer('TO_REVIEW'),
          {
            ...transfer('CONFIRMED', available: 18000),
            'id': 't2',
            'reference': 'TRF261209-00002',
          },
        ],
      };
      await show(t, QrFollowPage(store: f.store));
      expect(find.text('มีสลิปรอตรวจ'), findsOneWidget);
      expect(find.text('ยืนยันรับเงินแล้ว ยังไม่มีบิล'), findsOneWidget);
      expect(find.byKey(const Key('open-store-qr')), findsOneWidget);
    },
  );

  testWidgets('the QR to scan has the amount in it, and says so', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    await open(t, f, {...transfer('AWAITING_SLIP'), 'qr': shopQr});
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('qr-with-amount')), findsOneWidget);
    expect(find.byType(StoreQrImage), findsNothing);
    expect(find.text('สแกนแล้วยอด ฿180 ขึ้นในแอปธนาคารให้เอง'), findsOneWidget);
  });

  testWidgets(
    'a transfer on a QR without an amount shows the picture and what to type',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/store-qr/image'] = (_) =>
          ResponseBody.fromBytes([1, 2, 3], 200);
      await open(t, f, transfer('AWAITING_SLIP'));
      await t.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('qr-with-amount')), findsNothing);
      expect(find.byType(StoreQrImage), findsOneWidget);
      expect(find.text('ลูกค้าต้องพิมพ์ยอด ฿180 เอง'), findsOneWidget);
    },
  );

  testWidgets(
    'one button puts the amount in the QR already in use, keeping its picture and name',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      var withAmount = false;
      f.routes['/api/store-qr/history'] = (_) => {
        'rows': [
          {
            'id': 'q1',
            'image_id': 'img1',
            'receiver_name': 'ร้าน เอฟ.ที.',
            'account_text': 'กสิกร',
            'active': true,
            'with_amount': withAmount,
            'created_by': 'สมชาย',
            'created_at': '2026-12-09T03:00:00Z',
          },
        ],
      };
      f.routes['/api/store-qr/image'] = (_) =>
          ResponseBody.fromBytes([1, 2, 3], 200);
      String? found;
      await show(t, StoreQrPage(store: f.store, read: (_) async => found));
      final button = find.byKey(const Key('store-qr-add-amount'));
      // A picture that cannot be read changes nothing.
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.textContaining('อ่าน QR ในรูปไม่ได้'), findsOneWidget);
      expect(f.posts, isEmpty);
      found = shopQr;
      withAmount = true;
      await t.tap(button);
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/store-qr');
      expect(f.posts.single.data, {
        'image_id': 'img1',
        'receiver_name': 'ร้าน เอฟ.ที.',
        'account_text': 'กสิกร',
        'payload': shopQr,
      });
      expect(find.byKey(const Key('store-qr-with-amount')), findsOneWidget);
      expect(button, findsNothing);
    },
  );

  testWidgets('a new picture that is not a PromptPay QR is not even sent', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/store-qr/history'] = (_) => {'rows': <Json>[]};
    await show(
      t,
      StoreQrPage(
        store: f.store,
        read: (_) async => 'https://line.me/ti/p/abc',
        picker: (_) async => Uint8List.fromList([0xff, 0xd8, 0xff]),
      ),
    );
    final pick = find.byKey(const Key('evidence-gallery'));
    await t.ensureVisible(pick);
    await t.tap(pick);
    await t.pumpAndSettle();
    expect(find.textContaining('ไม่ใช่ QR พร้อมเพย์'), findsOneWidget);
    expect(f.posts, isEmpty);
  });

  testWidgets(
    'a second QR picture that is not sent does not lend its account to the first',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      final other = shopQr.replaceFirst('66000000000', '66000000001');
      f.routes['/api/store-qr/history'] = (_) => {'rows': <Json>[]};
      var sends = 0;
      f.routes['/api/evidence'] = (_) =>
          ++sends == 1 ? {'id': 'img1'} : reply({'error': 'ส่งไม่ได้'}, 500);
      var picked = 0;
      await show(
        t,
        StoreQrPage(
          store: f.store,
          read: (_) async => picked == 1 ? shopQr : other,
          picker: (_) async {
            picked++;
            return base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
            );
          },
        ),
      );
      for (var i = 0; i < 2; i++) {
        final pick = find.byKey(const Key('evidence-gallery'));
        await t.ensureVisible(pick);
        await t.tap(pick);
        await t.pumpAndSettle();
      }
      expect(sends, 2);
      await t.enterText(find.byKey(const Key('store-qr-receiver')), 'ร้าน');
      await t.tap(find.byKey(const Key('store-qr-save')));
      await t.pumpAndSettle();
      await t.tap(find.text('ใช้ QR ใหม่').last);
      await t.pumpAndSettle();
      final sent = f.posts.singleWhere((r) => r.path == '/api/store-qr');
      expect(sent.data['image_id'], 'img1');
      expect(sent.data['payload'], shopQr);
    },
  );

  test('the small QR of a slip gives its reference; nothing else does', () {
    final good = SlipQr.of(slipQr);
    expect(
      [good.kind, good.reference],
      [SlipQrKind.slip, '014348093012ABC01234'],
    );
    expect(SlipQr.of(shopQr).kind, SlipQrKind.payment);
    for (final other in [
      null,
      '',
      'https://line.me/ti/p/abc',
      slipQr.replaceFirst('014348', '014349'),
      slipQr.substring(0, 40),
      '0-100',
    ]) {
      expect(SlipQr.of(other).kind, SlipQrKind.none, reason: '$other');
    }
  });

  testWidgets(
    'the reference is filled in from the slip; another picture is warned about but may still go',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/evidence'] = (_) => {'id': 'e1'};
      f.routes['/api/transfers/t1/slips'] = (_) =>
          transfer('TO_REVIEW', slips: [slip('PENDING')]);
      String? found = slipQr;
      await show(
        t,
        QrPaymentPage(
          store: f.store,
          payment: transfer('AWAITING_SLIP'),
          live: false,
          read: (_) async =>
              found == 'broken' ? throw Exception('no reader') : found,
          picker: (_) async => base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
          ),
        ),
      );
      Future<void> pick() async {
        final gallery = find.byKey(const Key('evidence-gallery'));
        await t.ensureVisible(gallery);
        await t.tap(gallery);
        await t.pumpAndSettle();
      }

      String reference() => t
          .widget<TextField>(find.byKey(const Key('slip-reference')))
          .controller!
          .text;
      await pick();
      expect(reference(), '014348093012ABC01234');
      expect(find.byKey(const Key('slip-qr-slip')), findsOneWidget);
      // Another picture: the number of the first one does not stay with it.
      found = shopQr;
      await pick();
      expect(reference(), '');
      expect(find.byKey(const Key('slip-qr-payment')), findsOneWidget);
      found = 'broken';
      await pick();
      expect(find.byKey(const Key('slip-qr-none')), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('slip-reference')));
      await t.enterText(find.byKey(const Key('slip-reference')), 'typed-1');
      await t.ensureVisible(find.byKey(const Key('qr-attach')));
      await t.tap(find.byKey(const Key('qr-attach')));
      await t.pumpAndSettle();
      final sent = f.posts.singleWhere(
        (r) => r.path == '/api/transfers/t1/slips',
      );
      expect(sent.data['reference_no'], 'typed-1');
    },
  );

  testWidgets('a slip without a reference is said to the one who checks it', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    await open(
      t,
      f,
      transfer(
        'TO_REVIEW',
        slips: [
          {...slip('PENDING'), 'reference_no': ''},
        ],
      ),
    );
    expect(find.byKey(const Key('qr-no-reference')), findsOneWidget);
  });

  Future<void> tick(WidgetTester t) async {
    for (final k in ['receiver', 'amount', 'time', 'account']) {
      await t.ensureVisible(find.byKey(Key('check-$k')));
      await t.tap(find.byKey(Key('check-$k')));
      await t.pump();
    }
  }

  testWidgets(
    'ticks belong to the slip they were made on: a new slip from another device is checked anew',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      var now = transfer('TO_REVIEW', slips: [slip('PENDING')]);
      f.routes['/api/transfers/t1'] = (_) => now;
      await show(t, QrPaymentPage(store: f.store, payment: now, live: true));
      await tick(t);
      final pass = find.byKey(const Key('qr-pass'));
      expect(t.widget<FilledButton>(pass).onPressed, isNotNull);
      now = transfer(
        'TO_REVIEW',
        slips: [
          slip('REPLACED'),
          {...slip('PENDING'), 'id': 'x2'},
        ],
      );
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(pass).onPressed, isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a confirmation whose answer was lost can be checked on the page itself',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      var lost = true;
      f.routes['/api/transfers/t1/review'] = (_) => lost
          ? reply({'error': 'x'}, 503)
          : transfer('CONFIRMED', sale: 'FT-00009', receipt: bill());
      Object? popped;
      await open(
        t,
        f,
        transfer('TO_REVIEW', slips: [slip('PENDING')]),
        onPop: (r) => popped = r,
      );
      await tick(t);
      await t.tap(find.byKey(const Key('qr-pass')));
      await t.pumpAndSettle();
      expect(f.store.pending, isNotNull);
      final strip = find.byKey(const Key('pending-here'));
      expect(strip, findsOneWidget);
      lost = false;
      await t.tap(
        find.descendant(
          of: strip,
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );
      await t.pumpAndSettle();
      expect(((popped as Map?)?['receipt'] as Map?)?['id'], 'FT-00009');
    },
  );

  testWidgets(
    'confirmed here and seen confirmed at the same moment: one page is closed, not two',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      final done = transfer('CONFIRMED', sale: 'FT-00009', receipt: bill());
      f.routes['/api/transfers/t1/review'] = (_) => done;
      f.routes['/api/transfers/t1'] = (_) => done;
      await show(
        t,
        Builder(
          builder: (context) => FilledButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (inner) => Scaffold(
                  body: FilledButton(
                    key: const Key('middle'),
                    onPressed: () => Navigator.push(
                      inner,
                      MaterialPageRoute(
                        builder: (_) => QrPaymentPage(
                          store: f.store,
                          payment: transfer(
                            'TO_REVIEW',
                            slips: [slip('PENDING')],
                          ),
                          live: false,
                        ),
                      ),
                    ),
                    child: const Text('pay'),
                  ),
                ),
              ),
            ),
            child: const Text('first'),
          ),
        ),
      );
      await t.tap(find.text('first'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('middle')));
      await t.pumpAndSettle();
      await tick(t);
      // The page asks for the status and the press goes out in the same moment.
      final state = t.state(find.byType(QrPaymentPage)) as dynamic;
      final Future<void> asked = state.refresh() as Future<void>;
      await t.tap(find.byKey(const Key('qr-pass')));
      await t.pumpAndSettle();
      await asked;
      expect(find.byType(QrPaymentPage), findsNothing);
      expect(find.byKey(const Key('middle')), findsOneWidget);
    },
  );

  testWidgets('staff do not see the QR settings', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/transfers'] = (_) => {'rows': <Json>[]};
    await show(t, QrFollowPage(store: f.store));
    expect(find.byKey(const Key('open-store-qr')), findsNothing);
    expect(find.text('ไม่มีรายการที่ต้องทำต่อ'), findsOneWidget);
  });

  test('a count\'s discrepancy is a percentage of what was counted, or pieces when nothing was', () {
    expect(
      countDiscrepancy([
        {'counted': 9, 'system': 10},
        {'counted': 11, 'system': 10},
      ]),
      'คลาดเคลื่อน 10.0% (ต่างกัน 2 ชิ้น จากที่นับได้ 20 ชิ้น)',
    );
    expect(
      countDiscrepancy([
        {'counted': 0, 'system': 3},
      ]),
      'นับได้รวม 0 ชิ้น คิดเป็นร้อยละไม่ได้ · ต่างจากระบบ 3 ชิ้น',
    );
  });
}
