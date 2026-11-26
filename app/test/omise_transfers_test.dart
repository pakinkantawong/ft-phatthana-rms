import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/ui/insights.dart';
import 'package:ft_rms/ui/theme.dart';

import 'v2_test.dart' show Fake;
import 'insights_test.dart' show report;

void main() {
  for (final enabled in [false, true]) {
    testWidgets('automatic Omise report has no manual form, enabled=$enabled', (
      t,
    ) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.data['day'] = {'open': '2026-10-27', 'today': '2026-10-27'};
      f.routes['/api/reports/sales'] = (r) => {
        ...report('2026-10-27', '2026-10-27'),
        'omise_transfers': {
          'count': 1,
          'gross': '100000',
          'fee': '2140',
          'deposited': '97860',
          'waiting_fees': 0,
          'charge_fees': {
            'count': 1,
            'gross': '18000',
            'fee': '318',
            'net': '17682',
          },
          'sync': {
            'enabled': enabled,
            'mode': enabled ? 'TEST' : 'SIMULATOR',
            'last_success_at': '2026-10-27T01:00:00Z',
          },
        },
      };
      await t.pumpWidget(
        MaterialApp(
          theme: posTheme(),
          home: SalesReportPage(store: f.store),
        ),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byKey(const Key('omise-automatic-report')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('บันทึกยอดโอน'), findsNothing);
      expect(find.text('เลขอ้างอิงการโอน Omise'), findsNothing);
      if (enabled) {
        expect(find.text('ข้อมูล Omise ทดสอบ ไม่ใช่เงินจริง'), findsOneWidget);
        expect(find.text('ค่าธรรมเนียมรับชำระ'), findsOneWidget);
      } else {
        expect(find.textContaining('ยังใช้โหมดจำลอง QR'), findsOneWidget);
        expect(find.text('ค่าธรรมเนียมรับชำระ'), findsNothing);
      }
    });
  }
  testWidgets(
    'missing Omise fee values stay unknown rather than showing zero',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.data['day'] = {'open': '2026-10-27', 'today': '2026-10-27'};
      f.routes['/api/reports/sales'] = (r) => {
        ...report('2026-10-27', '2026-10-27'),
        'omise_transfers': {
          'count': 0,
          'gross': '0',
          'fee': '0',
          'deposited': '0',
          'waiting_fees': 1,
          'charge_fees': {'count': 0, 'gross': '0', 'fee': '0', 'net': '0'},
          'sync': {
            'enabled': true,
            'mode': 'TEST',
            'last_success_at': null,
            'last_error': 'unavailable',
          },
        },
      };
      await t.pumpWidget(
        MaterialApp(
          theme: posTheme(),
          home: SalesReportPage(store: f.store),
        ),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byKey(const Key('omise-automatic-report')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text('ยังไม่ทราบยอดค่าธรรมเนียม กำลังรอข้อมูล Omise'),
        findsOneWidget,
      );
      expect(find.text('ค่าธรรมเนียมรับชำระ'), findsNothing);
      expect(
        find.text('กำลังตรวจยอดโอน ยังไม่ถือว่ายอดเป็นศูนย์'),
        findsOneWidget,
      );
    },
  );
}
