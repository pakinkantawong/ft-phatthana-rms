import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/app.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/theme.dart';

import 'v2_test.dart' show Fake, show;

/// The week of Sunday 4 to Saturday 10 October 2026: sold 1,440 baht, the
/// drawer holds 11,140 baht, so 1,140 baht is above the change fund.
Json handover({
  bool confirmed = false,
  int compensated = 0,
  int deposited = 0,
}) => {
  'id': 'w1',
  'number': 'WK-00001',
  'week_start': '2026-10-04',
  'week_end': '2026-10-10',
  'total_sales': 144000,
  'total_cost': 0,
  'gross_profit': 0,
  'drawer_cash': 1114000,
  'change_fund': 1000000,
  'expected_handover': 114000,
  'handed_amount': 114000,
  'receiver_name': 'คุณวรวัฒน์',
  'note': '',
  'handed_by': 'สมศรี',
  'handed_at': '2026-10-10T10:30:00Z',
  'confirmed_by': confirmed ? 'ผู้จัดการร้าน' : null,
  'confirmed_at': confirmed ? '2026-10-10T11:00:00Z' : null,
  'cancelled': false,
  'cancel_reason': null,
  'deposited': deposited,
  'compensated': compensated,
  'to_deposit': 114000 - compensated - deposited,
};

Json weekOf(
  String status, {
  Json? handed,
  List<Json> deposits = const [],
  List<Json> compensations = const [],
  List<Json> advances = const [],
  int drawer = 1114000,
}) => {
  'week_start': '2026-10-04',
  'week_end': '2026-10-10',
  'today': '2026-10-11',
  'status': status,
  'days': [
    for (final (i, v) in [0, 0, 0, 108000, 0, 0, 36000].indexed)
      {
        'date': '2026-10-${(4 + i).toString().padLeft(2, '0')}',
        'bills': v == 0 ? 0 : (v == 108000 ? 2 : 1),
        'total': v,
        'cash': v,
        'qr': 0,
        'cost': 0,
        'costed': 0,
      },
  ],
  'bills': 3,
  'total': 144000,
  'cash': 126000,
  'qr': 18000,
  'cost': 0,
  'gross': 0,
  'sales_without_cost': 144000,
  'handover': handed,
  'deposits': deposits,
  'compensations': compensations,
  'advances': advances,
  'drawer_cash': drawer,
  'change_fund': 1000000,
  'expected_handover': drawer > 1000000 ? drawer - 1000000 : 0,
  'top_up_needed': drawer < 1000000 ? 1000000 - drawer : 0,
};

Json advance() => {
  'id': 'rf1',
  'number': 'RF-00001',
  'amount': 18000,
  'method': 'เงินสด',
  'reason': 'ยกเลิกบิล FT-00003: ลูกค้าเปลี่ยนใจ',
  'created_at': '2026-10-07T04:00:00Z',
  'actor': 'ผู้จัดการร้าน',
  'settled': 0,
  'owed': 18000,
};

/// 3,000 baht of their own that the manager put into the drawer on Wednesday.
Json topUpAdvance() => {
  'kind': 'top_up',
  'id': '7',
  'number': 'TU-00007',
  'amount': 300000,
  'method': 'เงินสด',
  'reason': 'ผู้จัดการเติมเงินลิ้นชัก: เงินหมดกลางสัปดาห์',
  'created_at': '2026-10-07T04:00:00Z',
  'actor': 'ผู้จัดการร้าน',
  'settled': 0,
  'owed': 300000,
};

String label(WidgetTester t, String key) => t
    .widgetList<Text>(
      find.descendant(of: find.byKey(Key(key)), matching: find.byType(Text)),
    )
    .map((w) => w.data)
    .join(' | ');

void main() {
  testWidgets('the list of weeks says which one waits for its money', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/weeks'] = (_) => {
      'today': '2026-10-11',
      'rows': [
        {
          'week_start': '2026-10-11',
          'week_end': '2026-10-17',
          'status': 'OPEN',
          'bills': 0,
          'total': 0,
          'handover': null,
        },
        {
          'week_start': '2026-10-04',
          'week_end': '2026-10-10',
          'status': 'WAITING',
          'bills': 3,
          'total': 144000,
          'handover': null,
        },
      ],
      'drawer_cash': 1114000,
      'change_fund': 1000000,
      'expected_handover': 114000,
      'top_up_needed': 0,
    };
    await show(t, WeeksPage(store: f.store));
    expect(find.text('อาทิตย์ 4 ต.ค. – เสาร์ 10 ต.ค. 2569'), findsOneWidget);
    expect(find.text('รอส่งมอบเงิน'), findsOneWidget);
    expect(find.text('สัปดาห์นี้ยังไม่สิ้นสุด'), findsOneWidget);
    expect(find.textContaining('ยอดขาย ฿1,440'), findsOneWidget);
    expect(
      find.textContaining('เก็บเงินทอนไว้ในลิ้นชัก 10,000 บาท'),
      findsOneWidget,
    );
  });

  testWidgets(
    'handing over: the drawer keeps its 10,000 baht, what is above it is handed to a named person',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/weeks/2026-10-04'] = (_) => weekOf('WAITING');
      await show(t, WeekPage(store: f.store, start: '2026-10-04'));
      expect(label(t, 'week-total'), contains('฿1,440'));
      expect(label(t, 'week-expected'), 'ควรส่งมอบ | ฿1,140');
      expect(find.textContaining('ยังไม่รวมยอดขาย ฿1,440'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('week-hand')));
      await t.tap(find.byKey(const Key('week-hand')));
      await t.pumpAndSettle();
      expect(find.textContaining('ควรส่งมอบ ฿1,140'), findsOneWidget);
      Future<void> save() async {
        await t.tap(find.byKey(const Key('hand-save')));
        await t.pumpAndSettle();
      }

      String error() =>
          t.widget<Text>(find.byKey(const Key('hand-error'))).data!;
      // Nothing is assumed: the amount is typed or taken from the figure shown.
      await save();
      expect(error(), contains('ใส่จำนวนเงินที่ส่งมอบ'));
      await t.enterText(find.byKey(const Key('hand-amount')), '11141');
      await save();
      expect(error(), contains('ส่งมอบเกินนั้นไม่ได้'));
      await t.tap(find.byKey(const Key('hand-expected')));
      await t.pump();
      await save();
      expect(error(), 'ใส่ชื่อผู้รับเงิน');
      expect(f.posts, isEmpty);
      await t.enterText(find.byKey(const Key('hand-receiver')), ' คุณวรวัฒน์ ');
      await save();
      expect(f.posts.single.path, '/api/weeks/2026-10-04/handover');
      // The figure the amount was chosen against goes along, so a drawer that
      // changed meanwhile is caught by the server.
      expect(f.posts.single.data, {
        'amount': 114000,
        'receiver_name': 'คุณวรวัฒน์',
        'note': '',
        'drawer_cash': 1114000,
      });
    },
  );

  testWidgets(
    "confirming the money, taking back what the manager paid and depositing the rest are the manager's",
    (t) async {
      final staff = Fake(role: 'staff');
      addTearDown(staff.store.dispose);
      staff.routes['/api/weeks/2026-10-04'] = (_) =>
          weekOf('HANDED', handed: handover(), drawer: 1000000);
      await show(t, WeekPage(store: staff.store, start: '2026-10-04'));
      expect(
        find.textContaining('ผู้ส่งมอบ สมศรี · ผู้รับ คุณวรวัฒน์'),
        findsOneWidget,
      );
      expect(find.text('รอผู้จัดการยืนยันว่ารับเงินแล้ว'), findsOneWidget);
      expect(find.byKey(const Key('week-confirm')), findsNothing);
      expect(find.byKey(const Key('week-hand')), findsNothing);

      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.data['day'] = {'open': '2026-10-11', 'today': '2026-10-11'};
      var confirmed = false;
      f.routes['/api/weeks/2026-10-04'] = (_) => confirmed
          ? weekOf(
              'CONFIRMED',
              handed: handover(confirmed: true),
              advances: [advance()],
              drawer: 1000000,
            )
          : weekOf('HANDED', handed: handover(), drawer: 1000000);
      f.routes['/api/weeks/2026-10-04/confirm'] = (_) {
        confirmed = true;
        return handover(confirmed: true);
      };
      await t.pumpWidget(const SizedBox.shrink());
      await show(t, WeekPage(store: f.store, start: '2026-10-04'));
      await t.ensureVisible(find.byKey(const Key('week-confirm')));
      expect(find.text('ยืนยันว่ารับเงิน ฿1,140 แล้ว'), findsOneWidget);
      await t.tap(find.byKey(const Key('week-confirm')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/weeks/2026-10-04/confirm');
      // Now the money's way on: what the manager is owed, then the bank.
      expect(label(t, 'week-left'), 'ยังไม่ได้นำฝาก | ฿1,140');
      await t.ensureVisible(find.byKey(const Key('compensate-RF-00001')));
      expect(find.textContaining('ไม่แตะเงินในลิ้นชัก'), findsOneWidget);
      await t.tap(find.byKey(const Key('compensate-RF-00001')));
      await t.pumpAndSettle();
      // The amount starts at what is owed; it may be changed.
      expect(
        t.widget<TextField>(find.byKey(const Key('amount'))).controller!.text,
        '180.00',
      );
      await t.tap(find.byKey(const Key('money-save')));
      await t.pumpAndSettle();
      expect(f.posts.last.path, '/api/weeks/2026-10-04/compensations');
      expect(f.posts.last.data, {
        'refund_id': 'rf1',
        'amount': 18000,
        'note': '',
      });
      await t.ensureVisible(find.byKey(const Key('week-deposit')));
      await t.tap(find.byKey(const Key('week-deposit')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('deposit-amount')), '1141');
      await t.tap(find.byKey(const Key('deposit-save')));
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(find.byKey(const Key('deposit-error'))).data,
        contains('ฝากเกินนั้นไม่ได้'),
      );
      await t.tap(find.byKey(const Key('deposit-all')));
      await t.enterText(find.byKey(const Key('deposit-reference')), 'SLIP-1');
      await t.tap(find.byKey(const Key('deposit-save')));
      await t.pumpAndSettle();
      expect(f.posts.last.path, '/api/weeks/2026-10-04/deposits');
      expect(f.posts.last.data, {
        'amount': 114000,
        'deposited_on': '2026-10-11',
        'reference_no': 'SLIP-1',
        'note': '',
      });
    },
  );

  testWidgets(
    'a week whose money went all the way shows it; a wrong deposit is cancelled with a reason',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.routes['/api/weeks/2026-10-04'] = (_) => weekOf(
        'CONFIRMED',
        handed: handover(confirmed: true, compensated: 18000, deposited: 96000),
        drawer: 1000000,
        compensations: [
          {
            'id': 1,
            'amount': 18000,
            'note': '',
            'created_at': '2026-10-10T11:05:00Z',
            'actor': 'ผู้จัดการร้าน',
            'refund': 'RF-00001',
            'reason': 'ยกเลิกบิล FT-00003: ลูกค้าเปลี่ยนใจ',
          },
        ],
        deposits: [
          {
            'id': 'd1',
            'number': 'BD-00001',
            'amount': 96000,
            'deposited_on': '2026-10-11',
            'reference_no': 'SLIP-1',
            'note': '',
            'evidence_id': null,
            'recorded_at': '2026-10-11T03:00:00Z',
            'actor': 'ผู้จัดการร้าน',
            'cancelled': false,
            'cancel_reason': null,
          },
        ],
      );
      await show(t, WeekPage(store: f.store, start: '2026-10-04'));
      expect(label(t, 'week-left'), 'นำฝากครบแล้ว | ');
      expect(find.byKey(const Key('week-deposit')), findsNothing);
      expect(
        t.widget<StatusTag>(find.byKey(const Key('week-status'))).warning,
        isFalse,
      );
      await t.ensureVisible(find.byKey(const Key('cancel-BD-00001')));
      expect(find.textContaining('RF-00001 · ฿180'), findsOneWidget);
      await t.tap(find.byKey(const Key('cancel-BD-00001')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('reason')), 'ยังไม่ได้ไปธนาคาร');
      await t.tap(find.byKey(const Key('reason-do')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/weeks/deposits/d1/cancel');
      expect(f.posts.single.data, {'reason': 'ยังไม่ได้ไปธนาคาร'});
    },
  );

  testWidgets(
    'the change fund is read against 10,000 baht; what is put in is real money, apart from what the manager is owed',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.routes['/api/change-fund'] = (_) => {
        'drawer_cash': 950000,
        'change_fund': 1000000,
        'expected_handover': 0,
        'top_up_needed': 50000,
        'advances': [advance()],
        'owed': 18000,
        'top_ups': [],
      };
      await show(t, ChangeFundPage(store: f.store));
      expect(label(t, 'fund-need'), 'ต้องเติมเงินทอน | ฿500');
      expect(label(t, 'fund-owed'), contains('ค้างชดเชยรวม | ฿180'));
      expect(
        find.textContaining('ระบบบันทึกยอดที่ร้านต้องคืนผู้จัดการ'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const Key('fund-top-up')));
      await t.pumpAndSettle();
      // The amount offered is what the drawer is short of, not less the debt.
      expect(
        t.widget<TextField>(find.byKey(const Key('amount'))).controller!.text,
        '500.00',
      );
      await t.tap(find.byKey(const Key('money-save')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/change-fund/top-up');
      expect(f.posts.single.data, {'amount': 50000, 'note': ''});
    },
  );

  testWidgets(
    'top-up form caps at 2,000 or the remaining drawer space and disables at the target',
    (t) async {
      for (final cash in [300000, 950000, 1000000, 1114000]) {
        final f = Fake();
        addTearDown(f.store.dispose);
        f.routes['/api/change-fund'] = (_) => {
          'drawer_cash': cash,
          'change_fund': 1000000,
          'expected_handover': cash > 1000000 ? cash - 1000000 : 0,
          'top_up_needed': cash < 1000000 ? 1000000 - cash : 0,
          'advances': <Json>[],
          'owed': 0,
          'top_ups': <Json>[],
        };
        await show(t, ChangeFundPage(store: f.store));
        final button = find.byKey(const Key('fund-top-up'));
        if (cash >= 1000000) {
          expect(t.widget<FilledButton>(button).onPressed, isNull);
        } else {
          await t.tap(button);
          await t.pumpAndSettle();
          final cap = cash == 950000 ? 500 : 2000;
          expect(
            t
                .widget<TextField>(find.byKey(const Key('amount')))
                .controller!
                .text,
            '$cap.00',
          );
          await t.enterText(find.byKey(const Key('amount')), '${cap + 1}');
          await t.tap(find.byKey(const Key('money-save')));
          await t.pumpAndSettle();
          expect(f.posts, isEmpty);
          expect(find.textContaining('เติมได้ไม่เกิน'), findsOneWidget);
          await t.enterText(find.byKey(const Key('amount')), '$cap');
          await t.tap(find.byKey(const Key('money-save')));
          await t.pumpAndSettle();
          expect(f.posts.single.data, {'amount': cap * 100, 'note': ''});
        }
        await t.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'money the manager put into the drawer is taken back out of the handed money, named as a top-up',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.routes['/api/weeks/2026-10-04'] = (_) => weekOf(
        'CONFIRMED',
        handed: handover(confirmed: true),
        advances: [topUpAdvance()],
        drawer: 1000000,
      );
      f.routes['/api/weeks/2026-10-04/compensations'] = (_) =>
          handover(confirmed: true);
      await show(t, WeekPage(store: f.store, start: '2026-10-04'));
      await t.ensureVisible(find.byKey(const Key('compensate-TU-00007')));
      expect(
        find.text('เงินที่ร้านค้างคืนผู้จัดการ (ยังไม่ได้ชดเชย)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('TU-00007 · ค้างชดเชย ฿3,000'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const Key('compensate-TU-00007')));
      await t.pumpAndSettle();
      // Not more than the handed money that is left (1,140 baht).
      expect(
        t.widget<TextField>(find.byKey(const Key('amount'))).controller!.text,
        '1140.00',
      );
      await t.tap(find.byKey(const Key('money-save')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/weeks/2026-10-04/compensations');
      expect(f.posts.single.data, {
        'top_up_id': 7,
        'amount': 114000,
        'note': '',
      });
    },
  );

  testWidgets(
    'the handover waits until every round of the week has been counted',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/weeks/2026-10-04'] = (_) => {
        ...weekOf('WAITING'),
        'uncounted': ['2026-10-06', '2026-10-10'],
        // Kept from staff while a count is waiting.
        'drawer_cash': null,
        'expected_handover': null,
        'top_up_needed': null,
        'count_first': '2026-10-10',
      };
      await show(t, WeekPage(store: f.store, start: '2026-10-04'));
      expect(find.byKey(const Key('week-count-first')), findsOneWidget);
      expect(
        find.textContaining(
          'ยังไม่ได้นับ: ${thaiDay('2026-10-06')} · ${thaiDay('2026-10-10')}',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('week-waiting')), findsNothing);
      expect(find.byKey(const Key('week-hand')), findsNothing);
      expect(f.posts, isEmpty);
    },
  );

  testWidgets('what the shop owes the manager is one list: a refund paid for the shop and '
      'money put into the drawer are given back the same ways', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/change-fund'] = (_) => {
      'drawer_cash': 1300000,
      'change_fund': 1000000,
      'expected_handover': 300000,
      'top_up_needed': 0,
      'advances': [
        {...advance(), 'kind': 'refund'},
        topUpAdvance(),
      ],
      'owed': 318000,
      'top_ups': [],
    };
    await show(t, ChangeFundPage(store: f.store));
    // Who paid is named on each line.
    expect(find.textContaining('จ่ายแทนร้านโดย ผู้จัดการร้าน'), findsOneWidget);
    expect(find.textContaining('เติมเข้าลิ้นชักโดย'), findsOneWidget);
    for (final (number, how, path) in [
      ('RF-00001', 'transfer', '/api/refunds/rf1/settle'),
      ('TU-00007', 'drawer', '/api/change-fund/top-ups/7/settle'),
    ]) {
      await t.ensureVisible(find.byKey(Key('settle-$number')));
      await t.tap(find.byKey(Key('settle-$number')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key('settle-$how')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('money-save')));
      await t.pumpAndSettle();
      expect(f.posts.last.path, path);
      expect((f.posts.last.data as Map)['paid_from'], how);
    }
    expect(
      (f.posts.first.data as Map)['amount'],
      18000,
      reason: 'what is still owed is offered',
    );
  });

  testWidgets(
    'the hub says so while a week waits for its money, and only then',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      await show(t, PosApp(store: f.store));
      await t.tap(find.text('งานร้าน').last);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('week-alert')), findsNothing);
      // The change fund page is the manager's.
      expect(find.text('เงินทอนและยอดชดเชย'), findsNothing);
      f.store.data['week'] = {'waiting': 1, 'to_confirm': 0};
      f.store.notifyListeners();
      await t.pumpAndSettle();
      expect(find.text('สัปดาห์ที่ผ่านมารอส่งมอบเงิน'), findsOneWidget);
      // A handover waiting for the manager is the manager's to hear about.
      f.store.data['week'] = {'waiting': 0, 'to_confirm': 1};
      f.store.notifyListeners();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('week-alert')), findsNothing);
    },
  );
}
