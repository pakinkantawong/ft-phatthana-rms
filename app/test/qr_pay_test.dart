import 'package:dio/dio.dart' show ResponseBody;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/qr_pay.dart';
import 'package:ft_rms/ui/theme.dart';

import 'v2_test.dart' show Fake, show;
import 'helpers/fakes.dart' show reply;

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
      f.routes['/api/transfers/t1/slips/x1/image'] =
          (r) => reply({'error': 'รูปนี้ลบแล้วตามระยะเวลาเก็บข้อมูลของร้าน'}, 410);
      f.routes['/api/store-qr/image'] =
          (r) => ResponseBody.fromBytes([1, 2, 3], 200);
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

  testWidgets(
    'a transfer already confirmed opens and stays open, to be read',
    (t) async {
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
    },
  );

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

  testWidgets('staff do not see the QR settings', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/transfers'] = (_) => {'rows': <Json>[]};
    await show(t, QrFollowPage(store: f.store));
    expect(find.byKey(const Key('open-store-qr')), findsNothing);
    expect(find.text('ไม่มีรายการที่ต้องทำต่อ'), findsOneWidget);
  });

  test(
    'a count\'s discrepancy is a percentage of what was counted, or pieces when nothing was',
    () {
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
    },
  );
}
