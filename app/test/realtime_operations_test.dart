import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/operations.dart';

import 'helpers/fakes.dart';
import 'v2_test.dart' show Fake, show;
import 'weekly_test.dart' show weekOf, handover, label;

Future<void> connect(WidgetTester t, Fake f) async {
  final user = f.store.user;
  f.routes['/api/auth/login'] = (_) => {'csrf_token': 'test', 'user': user};
  await t.runAsync(() => f.store.login('01', 'test'));
}

Future<void> changed(WidgetTester t, PosStore s) async {
  await t.runAsync(() async {
    await s.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });
  await t.pump();
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );
  await t.pumpAndSettle();
}

Json countOf(String status, {int? counted}) => {
  'id': 'k1',
  'number': 'SC-00001',
  'location': 'shelf',
  'status': status,
  'created_by': 'manager',
  'created_role': 'manager',
  'created_name': 'ผู้จัดการ',
  'created_at': '2026-10-12T03:00:00Z',
  'items': [
    {
      'id': 'A',
      'name': 'เสื้อ',
      'color': '',
      'size': '',
      'system': 5,
      'counted': counted,
    },
  ],
};
void main() {
  testWidgets(
    'a rejected pending action unlocks week controls without another data read',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      var reads = 0;
      f.routes['/api/weeks/2026-10-04'] = (_) {
        reads++;
        return weekOf('WAITING');
      };
      f.routes['/api/reject'] = (_) =>
          reply({'error': 'รายการไม่ถูกต้อง'}, 400);
      await connect(t, f);
      f.store.pending = {
        'owner': f.store.user!['id'],
        'path': '/api/reject',
        'body': {},
        'key': 'test-key',
      };
      await show(t, WeekPage(store: f.store, start: '2026-10-04'));
      final button = find.byKey(const Key('week-hand'));
      expect(t.widget<FilledButton>(button).onPressed, isNull);
      await t.runAsync(() async {
        try {
          await f.store.retryPending();
        } on PosError {
          // API ปฏิเสธรายการแน่นอน จึงทดสอบว่าปุ่มกลับมาใช้ได้
        }
      });
      await t.pumpAndSettle();
      expect(f.store.pending, isNull);
      expect(t.widget<FilledButton>(button).onPressed, isNotNull);
      expect(reads, 1);
    },
  );

  testWidgets(
    'count refresh keeps typed quantities, then follows another staff submission',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      Json latest = countOf('counting');
      f.routes['/api/counts/k1'] = (_) => latest;
      await connect(t, f);
      await show(t, CountPage(store: f.store, count: latest));
      await t.enterText(find.byKey(const Key('count-A')), '4');
      latest = {...latest, 'note': 'อีกเครื่องดูรอบนี้'};
      await changed(t, f.store);
      expect(
        t.widget<TextField>(find.byKey(const Key('count-A'))).controller!.text,
        '4',
      );
      latest = countOf('submitted', counted: 8);
      await changed(t, f.store);
      expect(find.byKey(const Key('submit-count')), findsNothing);
      expect(find.text('รอผู้จัดการ'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('late count response cannot revert a submitted round', (t) async {
    final old = Completer<ResponseBody>();
    var reads = 0;
    final store = PosStore(
      vault: MemoryVault(),
      realtime: false,
      client: Dio()
        ..httpClientAdapter = Adapter((r) async {
          if (r.path == '/api/auth/login') {
            return reply({
              'csrf_token': 'test',
              'user': {'id': 'me', 'role': 'staff'},
            });
          }
          if (r.path == '/api/state') return reply(state);
          if (r.path == '/api/counts/k1') {
            return ++reads == 1
                ? old.future
                : reply(countOf('submitted', counted: 8));
          }
          return reply({'ok': true});
        }),
    );
    addTearDown(store.dispose);
    await t.runAsync(() => store.login('02', 'test'));
    await show(t, CountPage(store: store, count: countOf('counting')));
    await changed(t, store);
    expect(find.byKey(const Key('submit-count')), findsNothing);
    old.complete(reply(countOf('counting')));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('submit-count')), findsNothing);
    expect(find.text('รอผู้จัดการ'), findsOneWidget);
  });
  testWidgets('open week updates after a handover is confirmed elsewhere', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    var confirmed = false;
    f.routes['/api/weeks/2026-10-04'] = (_) => weekOf(
      confirmed ? 'CONFIRMED' : 'HANDED',
      handed: handover(confirmed: confirmed),
    );
    await connect(t, f);
    await show(t, WeekPage(store: f.store, start: '2026-10-04'));
    expect(find.byKey(const Key('week-confirm')), findsOneWidget);
    confirmed = true;
    await changed(t, f.store);
    expect(find.byKey(const Key('week-confirm')), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('weekly list reloads totals from another device', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    var total = 10000;
    f.routes['/api/weeks'] = (_) => {
      'today': '2026-10-12',
      'rows': [
        {
          'week_start': '2026-10-11',
          'week_end': '2026-10-17',
          'status': 'OPEN',
          'bills': 1,
          'total': total,
          'handover': null,
        },
      ],
      'drawer_cash': 1000000,
      'change_fund': 1000000,
      'expected_handover': 0,
      'top_up_needed': 0,
    };
    await connect(t, f);
    await show(t, WeeksPage(store: f.store));
    expect(find.textContaining('ยอดขาย ฿100'), findsOneWidget);
    total = 25000;
    await changed(t, f.store);
    expect(find.textContaining('ยอดขาย ฿250'), findsOneWidget);
  });
  testWidgets('fund updates while an open money entry keeps its typed amount', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    var drawer = 950000;
    f.routes['/api/change-fund'] = (_) => {
      'drawer_cash': drawer,
      'change_fund': 1000000,
      'expected_handover': 0,
      'top_up_needed': 1000000 - drawer,
      'owed': 0,
      'advances': [],
      'top_ups': [],
    };
    await connect(t, f);
    await show(t, ChangeFundPage(store: f.store));
    await t.tap(find.byKey(const Key('fund-top-up')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('amount')), '345');
    drawer = 960000;
    await changed(t, f.store);
    expect(
      t.widget<TextField>(find.byKey(const Key('amount'))).controller!.text,
      '345',
    );
    Navigator.of(t.element(find.byKey(const Key('amount')))).pop();
    await t.pumpAndSettle();
    expect(label(t, 'fund-need'), contains('฿400'));
    expect(t.takeException(), isNull);
  });
}
