import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/ui/reports.dart';

import 'v2_test.dart' show Fake, show;

void main() {
  for (final afterClose in [false, true]) {
    testWidgets(
      'bill date filter includes the open round ${afterClose ? 'after' : 'before'} 17:00',
      (t) async {
        final f = Fake();
        addTearDown(f.store.dispose);
        final now = DateTime.now().toUtc().add(const Duration(hours: 7));
        final today = DateTime.utc(now.year, now.month, now.day);
        final open = today.add(Duration(days: afterClose ? 1 : 0));
        String iso(DateTime d) => d.toIso8601String().substring(0, 10);
        f.store.data['day'] = {'today': iso(today), 'open': iso(open)};
        f.routes['/health'] = (_) => {'api': '2.3.0'};
        final requestedDays = <String?>[];
        f.routes['/api/sales'] = (r) {
          requestedDays.add(r.queryParameters['day'] as String?);
          return {'rows': [], 'next': null};
        };
        await show(t, Scaffold(body: HistoryView(store: f.store)));
        expect(find.text('ยังไม่มีบิลขาย'), findsOneWidget);
        await t.tap(find.byKey(const Key('bills-pick-day')));
        await t.pumpAndSettle();
        final picker = t.widget<DatePickerDialog>(
          find.byType(DatePickerDialog),
        );
        expect(iso(picker.lastDate), iso(open));
        expect(iso(picker.initialDate!), iso(open));
        await t.tap(find.text('ดูบิลของวันนี้'));
        await t.pumpAndSettle();
        expect(requestedDays.last, iso(open));
        expect(find.text('ไม่พบบิลที่ตรงกับเงื่อนไข'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
}
