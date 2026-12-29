import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/insights.dart';

import 'v2_test.dart' show Fake, show;

Json report(String from, String to) => {
  'from': from,
  'to': to,
  'bills': 5,
  'total': 126000,
  'cash': 90000,
  'promptpay': 36000,
  'days': [
    {'date': from, 'bills': 0, 'total': 0, 'cash': 0, 'promptpay': 0},
    {
      'date': to,
      'bills': 5,
      'total': 126000,
      'cash': 90000,
      'promptpay': 36000,
    },
  ],
  'top': [
    {
      'id': 'A',
      'name': 'Shirt',
      'color': 'White',
      'size': 'M',
      'quantity': 4,
      'amount': 72000,
    },
    {
      'id': 'BALL',
      'name': 'Football',
      'color': '',
      'size': '',
      'quantity': 3,
      'amount': 54000,
    },
  ],
};

void main() {
  // Thursday 2 May 2030: its week began on Sunday 28 April, in the month before.
  const newest = '2030-05-02';
  testWidgets(
    'the sales report of a week (Sunday to Saturday): the total, the best sellers and each day',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.data['day'] = {'open': newest, 'today': newest};
      final asked = <String>[];
      f.routes['/api/reports/sales'] = (r) {
        asked.add('${r.queryParameters['from']}..${r.queryParameters['to']}');
        return report(
          '${r.queryParameters['from']}',
          '${r.queryParameters['to']}',
        );
      };
      await show(t, SalesReportPage(store: f.store));
      String period() =>
          t.widget<Text>(find.byKey(const Key('report-period'))).data!;
      bool canGoOn() =>
          t
              .widget<ButtonStyleButton>(find.byKey(const Key('report-next')))
              .onPressed !=
          null;
      // The week that holds today; days that have not come are not asked for.
      expect(asked.single, '2030-04-28..2030-05-02');
      expect(period(), 'อาทิตย์ 28 เม.ย. – เสาร์ 4 พ.ค. 2573');
      expect(canGoOn(), isFalse);
      expect(
        t.widget<Text>(find.byKey(const Key('report-total'))).data,
        '฿1,260',
      );
      expect(find.text('5 บิล · ขายได้ 1 จาก 2 วัน'), findsOneWidget);
      expect(find.text('฿900'), findsOneWidget);
      expect(find.text('฿360'), findsOneWidget);
      // Best sellers by pieces; a product without colour or size reads plainly.
      expect(find.text('Shirt White M'), findsOneWidget);
      expect(find.text('4 ชิ้น'), findsOneWidget);
      expect(find.text('Football'), findsOneWidget);
      // Newest day first; a day without a bill says so.
      await t.scrollUntilVisible(
        find.text('ไม่มีการขาย'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('5 บิล · ฿1,260'), findsOneWidget);
      // The week before: a whole week, and the way forward is open again.
      await t.tap(find.byKey(const Key('report-prev')));
      await t.pumpAndSettle();
      expect(asked.last, '2030-04-21..2030-04-27');
      expect(period(), 'อาทิตย์ 21 เม.ย. – เสาร์ 27 เม.ย. 2573');
      expect(canGoOn(), isTrue);
      // The same day read as a day, a month and a year.
      await t.tap(find.text('วัน'));
      await t.pumpAndSettle();
      expect(asked.last, '2030-04-25..2030-04-25');
      expect(period(), '25 เม.ย. 2573');
      await t.tap(find.text('เดือน'));
      await t.pumpAndSettle();
      expect(asked.last, '2030-04-01..2030-04-30');
      expect(period(), 'เมษายน 2573');
      await t.tap(find.text('ปี'));
      await t.pumpAndSettle();
      expect(asked.last, '2030-01-01..2030-05-02');
      expect(period(), 'ปี 2573');
      expect(canGoOn(), isFalse);
      await t.tap(find.byKey(const Key('report-prev')));
      await t.pumpAndSettle();
      expect(asked.last, '2029-01-01..2029-12-31');
    },
  );

  testWidgets(
    'a month is read by its weeks, each cut at the ends of the month; a year by its months',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.data['day'] = {'open': newest, 'today': newest};
      // One bill a day worth ten baht times the day of the month; half of it is cost.
      f.routes['/api/reports/sales'] = (r) {
        final from = DateTime.parse('${r.queryParameters['from']}T00:00:00Z');
        final to = DateTime.parse('${r.queryParameters['to']}T00:00:00Z');
        final days = [
          for (var d = from; !d.isAfter(to); d = d.add(const Duration(days: 1)))
            {
              'date': d.toIso8601String().substring(0, 10),
              'bills': 1,
              'total': d.day * 1000,
              'cash': d.day * 1000,
              'promptpay': 0,
              'cost': d.day * 500,
              'costed': d.day * 1000,
            },
        ];
        final total = days.fold<int>(0, (a, d) => a + (d['total'] as int));
        return {
          ...report(
            '${r.queryParameters['from']}',
            '${r.queryParameters['to']}',
          ),
          'days': days,
          'bills': days.length,
          'total': total,
          'cash': total,
          'promptpay': 0,
        };
      };
      await show(t, SalesReportPage(store: f.store));
      await t.tap(find.text('เดือน'));
      await t.pumpAndSettle();
      // May so far: its two days only, although their week began in April.
      final weeks = find.byKey(const Key('report-weeks'));
      Finder inWeeks(String text) =>
          find.descendant(of: weeks, matching: find.text(text));
      expect(inWeeks('1–2 พ.ค.'), findsOneWidget);
      expect(inWeeks('2 บิล · ฿30'), findsOneWidget);
      await t.tap(find.byKey(const Key('report-prev')));
      await t.pumpAndSettle();
      // April 2030 begins on a Monday and ends on a Tuesday: the first and the
      // last line are part-weeks, cut at the month's own days.
      expect(inWeeks('1–6 เม.ย.'), findsOneWidget);
      expect(inWeeks('7–13 เม.ย.'), findsOneWidget);
      expect(inWeeks('28–30 เม.ย.'), findsOneWidget);
      expect(inWeeks('3 บิล · ฿870'), findsOneWidget);
      expect(inWeeks('ต้นทุน ฿435 · กำไรขั้นต้น ฿435'), findsOneWidget);
      // Each day of the month is still listed below.
      expect(find.text('ยอดขายแต่ละวัน'), findsOneWidget);
      await t.tap(find.text('ปี'));
      await t.pumpAndSettle();
      final months = find.byKey(const Key('report-months'));
      expect(
        find.descendant(of: months, matching: find.text('พฤษภาคม 2573')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: months, matching: find.text('มกราคม 2573')),
        findsOneWidget,
      );
      // April: 1 + 2 + ... + 30 = 465 times ten baht.
      expect(
        find.descendant(of: months, matching: find.text('30 บิล · ฿4,650')),
        findsOneWidget,
      );
      expect(find.text('ยอดขายแต่ละวัน'), findsNothing);
      // A single day has nothing to break down.
      await t.tap(find.text('วัน'));
      await t.pumpAndSettle();
      expect(find.text('1 บิล'), findsOneWidget);
      expect(find.text('ยอดขายแต่ละวัน'), findsNothing);
      expect(find.text('เฉลี่ยต่อวันที่ขายได้'), findsNothing);
    },
  );

  testWidgets(
    'the guide opens one topic at a time; manager topics are the manager\'s',
    (t) async {
      final staff = Fake(role: 'staff');
      addTearDown(staff.store.dispose);
      await show(t, GuidePage(store: staff.store));
      expect(find.text('เปิดร้าน'), findsOneWidget);
      expect(find.text('ขายสินค้า'), findsOneWidget);
      expect(find.text('ปิดรอบ ยืนยันยอด'), findsNothing);
      expect(find.text('เริ่มใช้ระบบครั้งแรก'), findsNothing);
      expect(find.textContaining('ไม่ต้องกดเปิดวัน'), findsNothing);
      await t.tap(find.text('เปิดร้าน'));
      await t.pumpAndSettle();
      // Nothing is started by hand: the round follows the clock.
      expect(find.textContaining('ไม่ต้องกดเปิดวัน'), findsOneWidget);
      expect(find.textContaining('ขายหลัง 17:00 น.'), findsOneWidget);
      // The jobs added for the shop's own way of working have their steps.
      expect(find.text('ผูกบาร์โค้ดโรงงาน'), findsNothing);
      await t.tap(find.text('รับสินค้าเข้า'));
      await t.pumpAndSettle();
      expect(find.textContaining('เพิ่มทั้งรุ่น (ทุกไซซ์)'), findsOneWidget);
      final manager = Fake();
      addTearDown(manager.store.dispose);
      await show(t, GuidePage(store: manager.store));
      await t.scrollUntilVisible(
        find.text('บันทึกผิด แก้อย่างไร'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('ปิดรอบ ยืนยันยอด'), findsOneWidget);
      // How the shop starts: the goods already there come in by a whole-shop count.
      expect(find.text('เริ่มใช้ระบบครั้งแรก'), findsOneWidget);
    },
  );

  testWidgets(
    'a confirmed transfer shows the time on its slip and the time it was checked, apart (FR-07.03)',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.data['day'] = {'open': newest, 'today': newest};
      f.routes['/api/reports/sales'] = (r) => {
        ...report(
          '${r.queryParameters['from']}',
          '${r.queryParameters['to']}',
        ),
        'transfers': {
          'confirmed': [
            {
              'reference': 'TRF300502-00001',
              'amount': 36000,
              'sale': 'FT-00009',
              'confirmed_by': 'สมศรี',
              'reference_no': '',
              'transferred_at': '2030-05-02T03:10:00Z',
              'confirmed_at': '2030-05-02T03:25:00Z',
            },
          ],
          'pending': {'count': 0, 'amount': 0},
          'after_close': [],
        },
      };
      await show(t, SalesReportPage(store: f.store));
      final row = find.byKey(const ValueKey('transfer-row-TRF300502-00001'));
      await t.scrollUntilVisible(
        row,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      final text = t
          .widget<Text>(find.descendant(of: row, matching: find.byType(Text)))
          .data!;
      expect(text, contains('โอนตามสลิป 2 พ.ค. 2573  10:10 น.'));
      expect(text, contains('ยืนยันรับเงิน 2 พ.ค. 2573  10:25 น.'));
      expect(t.takeException(), isNull);
    },
  );
}
