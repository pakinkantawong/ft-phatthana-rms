import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/selling.dart';
import 'package:ft_rms/ui/theme.dart' show posTheme, readableText;

import 'helpers/fakes.dart';
import 'ui_flow_test.dart' show loadPreviewFonts;

Json sku(
  String id, {
  String model = 'M1',
  int price = 18000,
  String size = 'M',
}) => {
  'id': id,
  'model_id': model,
  'name': 'Shirt',
  'color': 'White',
  'size': size,
  'price': price,
  'unit_cost': 12000,
  'threshold': 1,
  'box_threshold': 3,
  'box': 5,
  'shelf': 5,
  'barcodes': [],
};

class Fake {
  Fake({this.role = 'manager'});
  final String role;
  final posts = <RequestOptions>[];
  final routes = <String, Object Function(RequestOptions)>{};
  late final store = () {
    final s = PosStore(
      vault: MemoryVault(),
      realtime: false,
      client: Dio()..httpClientAdapter = Adapter(handle),
    );
    s.user = {'id': 'me', 'role': role, 'name': 'Tester'};
    s.online = true;
    s.data = {
      'products': [
        sku('A'),
        sku('B', size: 'L'),
        sku('C', model: 'OTHER'),
        sku('D', price: 20000, size: 'XL'),
      ],
      'sales': [],
      'movements': [],
      'holds': [],
    };
    return s;
  }();
  Future<ResponseBody> handle(RequestOptions r) async {
    if (r.path == '/api/state' && !routes.containsKey(r.path)) {
      return reply(store.data);
    }
    if (r.method == 'POST') posts.add(r);
    final route = routes[r.path];
    if (route == null) return reply({'ok': true});
    final answer = route(r);
    return answer is ResponseBody ? answer : reply(answer);
  }
}

Future<void> show(
  WidgetTester t,
  Widget child, {
  bool expandRounds = true,
}) async {
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(MaterialApp(home: child));
  await t.pumpAndSettle();
  // Existing day-close workflows continue after opening the newly folded rounds.
  if (expandRounds && child is DrawerPage) {
    final details = find.byKey(const Key('cash-entry-details'));
    if (details.evaluate().isNotEmpty) {
      await t.ensureVisible(details);
      await t.tap(find.text('รายการเงินเข้า–ออก').first);
      await t.pumpAndSettle();
    }
    await openWaitingRounds(t);
  }
}

Future<void> openWaitingRounds(
  WidgetTester t, {
  bool scrollToRounds = false,
}) async {
  final waiting = find.byKey(const Key('rounds-waiting'));
  if (waiting.evaluate().isEmpty && scrollToRounds) {
    await t.scrollUntilVisible(
      waiting,
      300,
      scrollable: find.byType(Scrollable).first,
    );
  }
  if (waiting.evaluate().isEmpty) return;
  if (find
      .descendant(of: waiting, matching: find.byType(FilledButton))
      .evaluate()
      .isNotEmpty) {
    return;
  }
  await t.ensureVisible(waiting);
  await t.tap(
    find
        .descendant(
          of: waiting,
          matching: find.textContaining('รอบที่รอนับหรือยืนยัน'),
        )
        .first,
  );
  await t.pumpAndSettle();
}

/// In the day-close check, types the cash the system worked out as the cash
/// that was counted (read from the dialog itself): the drawer is right.
Future<void> typeCounted(WidgetTester t) async {
  final row = find
      .ancestor(of: find.text('เงินสดที่ระบบคำนวณ'), matching: find.byType(OverflowBar))
      .first;
  final shown = t
      .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
      .last
      .data!;
  await t.enterText(
    find.byKey(const Key('counted-cash')),
    shown.replaceAll('฿', ''),
  );
  await t.pump();
}

void main() {
  test('a sale request carries no discount', () async {
    final f = Fake();
    addTearDown(f.store.dispose);
    await f.store.checkout({'A': 1}, 'shelf', 'เงินสด', 20000);
    expect((f.posts.single.data as Map).containsKey('discount'), isFalse);
  });

  testWidgets('the payment page has no discount, for staff or the manager', (
    t,
  ) async {
    // Discounts are out of scope (SE02 v.3): the amount due is the bill.
    for (final role in ['staff', 'manager']) {
      final f = Fake(role: role);
      addTearDown(f.store.dispose);
      await show(
        t,
        CheckoutPage(store: f.store, cart: const {'A': 2}, location: 'shelf'),
      );
      expect(find.byKey(const Key('discount')), findsNothing, reason: role);
      expect(find.textContaining('ส่วนลด'), findsNothing, reason: role);
      expect(find.text('฿360'), findsWidgets, reason: role);
      await t.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'cancel bill posts actual returns and refund after confirmation',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      final receipt = {
        'id': 'FT-00009',
        'uuid': 'sale-uuid',
        'location': 'box',
        'method': 'เงินสด',
        'total': 36000,
        'lines': [
          {
            'id': 'A',
            'name': 'Shirt',
            'color': 'White',
            'size': 'M',
            'price': 18000,
            'qty': 2,
          },
        ],
      };
      f.routes['/api/sales/sale-uuid/cancel'] = (_) => {
        ...receipt,
        'status': 'cancelled',
      };
      await show(t, CancelSalePage(store: f.store, receipt: receipt));
      await t.tap(find.byTooltip('ลดจำนวน'));
      await t.enterText(find.byKey(const Key('cancel-reason')), 'คิดเงินผิด');
      await t.tap(find.byKey(const Key('confirm-cancel')));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      // The confirmation says in figures what comes back and what is paid out.
      expect(find.textContaining('รับสินค้ากลับ 1 จาก 2 ชิ้น'), findsOneWidget);
      expect(
        find.textContaining('คืนเงิน ฿360 ทางเงินสด จ่ายจากลิ้นชัก'),
        findsOneWidget,
      );
      await t.tap(find.text('ยกเลิกบิล'));
      await t.pumpAndSettle();
      final body = f.posts.single.data as Map;
      expect(body['returns'], [
        {'id': 'A', 'location': 'box', 'qty': 1},
      ]);
      expect(body['refund'], {
        'amount': 36000,
        'method': 'เงินสด',
        'paid_from': 'drawer',
        'evidence_id': null,
      });
    },
  );

  testWidgets(
    'cancelling a bill picked from both places returns each line to its own',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      Json line(String id, String size, String location) => {
        'id': id,
        'name': 'Shirt',
        'color': 'White',
        'size': size,
        'price': 18000,
        'qty': 1,
        'location': location,
      };
      final receipt = {
        'id': 'FT-00010',
        'uuid': 'mixed-uuid',
        'location': 'shelf',
        'method': 'เงินสด',
        'total': 36000,
        'lines': [line('A', 'M', 'shelf'), line('B', 'L', 'box')],
      };
      f.routes['/api/sales/mixed-uuid/cancel'] = (_) => {
        ...receipt,
        'status': 'cancelled',
      };
      await show(t, CancelSalePage(store: f.store, receipt: receipt));
      expect(find.text('ขาย 1 ชิ้น · หยิบจากกล่อง'), findsOneWidget);
      await t.enterText(find.byKey(const Key('cancel-reason')), 'คิดเงินผิด');
      await t.tap(find.byKey(const Key('confirm-cancel')));
      await t.pumpAndSettle();
      await t.tap(find.text('ยกเลิกบิล'));
      await t.pumpAndSettle();
      expect((f.posts.single.data as Map)['returns'], [
        {'id': 'A', 'location': 'shelf', 'qty': 1},
        {'id': 'B', 'location': 'box', 'qty': 1},
      ]);
    },
  );

  for (final creatorRole in ['manager', 'staff']) {
    testWidgets(
      'staff can count requests created by $creatorRole according to shared permissions',
      (t) async {
        final f = Fake(role: 'staff');
        addTearDown(f.store.dispose);
        final count = <String, dynamic>{
          'id': 'shared',
          'number': 'SC-00002',
          'location': 'shelf',
          'status': 'counting',
          'created_by': 'other',
          'created_role': creatorRole,
          'created_name': 'ผู้เริ่มรอบ',
          'created_at': '2026-10-12T03:00:00Z',
          'items': [
            {
              'id': 'A',
              'name': 'เสื้อ',
              'color': '',
              'size': '',
              'system': 5,
              'counted': null,
            },
          ],
        };
        f.routes['/api/counts/shared/submit'] = (r) => {
          ...count,
          'status': 'submitted',
          'items': [
            {...(count['items'] as List).first as Map, 'counted': 4},
          ],
        };
        await show(t, CountPage(store: f.store, count: count));
        expect(find.text('ยกเลิกรอบ'), findsNothing);
        if (creatorRole == 'staff') {
          expect(find.byKey(const Key('submit-count')), findsNothing);
          return;
        }
        await t.enterText(find.byKey(const Key('count-A')), '4');
        await t.tap(find.byKey(const Key('submit-count')));
        await t.pumpAndSettle();
        expect(f.posts.single.path, '/api/counts/shared/submit');
        expect(f.posts.single.data['counted'], {'A': 4});
        expect(find.text('รอผู้จัดการ'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('count entry submits every counted SKU', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    final count = {
      'id': 'k1',
      'number': 'SC-00001',
      'location': 'shelf',
      'status': 'counting',
      'created_by': 'me',
      'created_name': 'Tester',
      'created_at': '2026-09-28T03:00:00Z',
      'items': [
        {
          'id': 'A',
          'name': 'Shirt',
          'color': 'White',
          'size': 'M',
          'system': 5,
          'counted': null,
        },
        {
          'id': 'B',
          'name': 'Shirt',
          'color': 'White',
          'size': 'L',
          'system': 5,
          'counted': null,
        },
      ],
    };
    f.routes['/api/counts/k1/submit'] = (r) => {
      ...count,
      'status': 'submitted',
      'items': [
        for (final i in count['items'] as List)
          {...i as Map, 'counted': (r.data['counted'] as Map)[i['id']]},
      ],
    };
    await show(t, CountPage(store: f.store, count: count));
    // A drawn field with a label and a unit; empty is said to be empty.
    expect(find.text('จำนวนที่นับได้'), findsWidgets);
    expect(find.text('ยังไม่ได้กรอก'), findsWidgets);
    await t.enterText(find.byKey(const Key('count-A')), '0');
    await t.pump();
    expect(
      t.widget<Text>(find.byKey(const Key('count-state-A'))).data,
      'นับได้ 0 ชิ้น',
    );
    await t.enterText(find.byKey(const Key('count-A')), '100000');
    await t.tap(find.byKey(const Key('submit-count')));
    await t.pumpAndSettle();
    expect(f.posts, isEmpty);
    expect(find.text('นับได้สูงสุด 99,999 ชิ้น'), findsWidgets);
    await t.enterText(find.byKey(const Key('count-A')), '4');
    await t.tap(find.byKey(const Key('submit-count')));
    await t.pumpAndSettle();
    expect(f.posts, isEmpty); // B missing
    await t.enterText(find.byKey(const Key('count-B')), '5');
    await t.tap(find.byKey(const Key('submit-count')));
    await t.pumpAndSettle();
    expect(f.posts.single.data['counted'], {'A': 4, 'B': 5});
    expect(find.text('รอผู้จัดการ'), findsOneWidget);
  });

  // The drawer page. The system closes the round of a day at 17:00; a closed
  // round is counted, then confirmed by the manager.
  final yesterday = bangkokDay(
    DateTime.now().subtract(const Duration(days: 1)),
  );

  /// A round as the server says it: [status] is OPEN, AUTO_CLOSED, COUNTED
  /// or CONFIRMED. The records expect 1,060 baht.
  Json roundRow(
    String date,
    String status, {
    int counted = 105500,
    int revision = 1,
  }) {
    final done = status == 'COUNTED' || status == 'CONFIRMED';
    return {
      'date': date,
      'status': status,
      'closes_at': '${date}T10:00:00.000Z',
      'counted_cash': done ? counted : null,
      'expected_cash': done ? 106000 : null,
      'difference': done ? counted - 106000 : null,
      'counted_by': done ? 'สมศรี' : null,
      'counted_at': done ? '${date}T10:20:00.000Z' : null,
      'revision': done ? revision : null,
      'confirmed_by': status == 'CONFIRMED' ? 'ผู้จัดการร้าน' : null,
      'confirmed_at': status == 'CONFIRMED' ? '${date}T11:00:00.000Z' : null,
    };
  }

  Json dayOf({
    List<Json> closes = const [],
    bool changed = false,
    String source = 'carried',
    String status = 'OPEN',
  }) => {
    'items': [
      if (source == 'carried')
        {
          'category': 'cash_carried',
          'method': '-',
          'count': 1,
          'amount': 100000,
        },
      if (source == 'counted')
        {
          'category': 'cash_opening',
          'method': '-',
          'count': 1,
          'amount': 100000,
        },
      {'category': 'cash_in', 'method': '-', 'count': 1, 'amount': 20000},
      {'category': 'cash_out', 'method': '-', 'count': 1, 'amount': 50000},
      {'category': 'sales', 'method': 'เงินสด', 'count': 2, 'amount': 36000},
      {'category': 'sales', 'method': 'พร้อมเพย์', 'count': 1, 'amount': 18000},
    ],
    'net_sales': 54000,
    'expected_cash': (source == 'none' ? 0 : 100000) + 6000,
    'cash': {
      'start': source == 'none' ? 0 : 100000,
      'start_source': source,
      'start_from': source == 'carried' ? '2026-10-01' : null,
      'sales': 36000,
      'sales_bills': 2,
      'other_in': 20000,
      'out': 50000,
      'net': 6000,
    },
    'entries': [
      {
        'at': '2026-10-02T02:05:00Z',
        'kind': 'cash_in',
        'amount': 20000,
        'note': 'เพิ่มเงินทอน',
        'actor': 'สมศรี',
        'reference': '',
        'id': 7,
        'adjustment': false,
        'reverses': null,
        'reversed': false,
      },
      {
        'at': '2026-10-02T04:20:00Z',
        'kind': 'cash_out',
        'amount': -50000,
        'note': 'ซื้อสินค้าเพิ่ม · เสื้อพละ 10 ตัว',
        'actor': 'วรวัฒน์',
        'reference': 'GR-00003',
        'id': 8,
        'adjustment': false,
        'reverses': null,
        'reversed': false,
      },
    ],
    'stock_in': {
      'receipts': 1,
      'pieces': 10,
      'cost': 50000,
      'rows': [
        {
          'id': '6f1f0c1e-0000-4000-8000-000000000003',
          'number': 'GR-00003',
          'supplier': 'BCS',
          'supplier_invoice_no': 'INV-77',
          'total_cost': 50000,
          'cancelled': false,
          'at': '2026-10-02T04:20:00Z',
          'actor': 'วรวัฒน์',
          'pieces': 10,
          'items': [
            {
              'id': 'A',
              'name': 'Shirt',
              'color': 'White',
              'size': 'M',
              'location': 'box',
              'quantity': 10,
            },
          ],
        },
      ],
    },
    'stock_out': {
      'bills': 3,
      'billed': 3,
      'deducted': 3,
      'returned': 0,
      'amount': 54000,
      'ok': true,
      'rows': [
        {
          'id': 'A',
          'name': 'Shirt',
          'color': 'White',
          'size': 'M',
          'location': 'shelf',
          'billed': 2,
          'deducted': 2,
          'amount': 36000,
          'left': 3,
        },
        {
          'id': 'B',
          'name': 'Shirt',
          'color': 'White',
          'size': 'L',
          'location': 'box',
          'billed': 1,
          'deducted': 1,
          'amount': 18000,
          'left': 4,
        },
      ],
    },
    'closes': closes,
    'changed_since_close': changed,
    'round': roundRow(
      bangkokDay(),
      status,
      counted: closes.isEmpty ? 105500 : closes.first['counted_cash'] as int,
    ),
  };
  Json closed(int revision, int counted, {bool confirmed = false}) => {
    'revision': revision,
    'counted_cash': counted,
    'expected_cash': 106000,
    'difference': counted - 106000,
    'created_at': '2026-10-02T10:20:00Z',
    'actor': 'สมศรี',
    'note': '',
    'confirmed_at': confirmed ? '2026-10-02T11:00:00Z' : null,
    'confirmed_by': confirmed ? 'ผู้จัดการร้าน' : null,
  };

  /// [rounds] are the closed rounds the page lists as waiting; [days] the
  /// figures of days other than today, by date.
  Future<Fake> drawer(
    WidgetTester t,
    Json day, {
    String role = 'manager',
    bool phone = false,
    bool openRounds = true,
    List<Json> rounds = const [],
    Map<String, Json> days = const {},
  }) async {
    final f = Fake(role: role);
    addTearDown(f.store.dispose);
    f.routes['/api/cash'] = (r) => r.method == 'GET'
        ? {
            'rows': [
              {
                'type': 'out',
                'amount': 50000,
                'reason': 'ซื้อสินค้าเพิ่ม',
                'actor': 'สมศรี',
                'created_at': '2026-10-02T04:20:00Z',
              },
            ],
            'expected_cash': 86000,
          }
        : {'id': 1};
    f.routes['/api/refunds'] = (_) => {'rows': []};
    f.routes['/api/days'] = (_) => {'rows': rounds};
    f.routes['/api/days/${bangkokDay()}'] = (_) => day;
    for (final e in days.entries) {
      f.routes['/api/days/${e.key}'] = (_) => e.value;
    }
    if (!phone) {
      await show(t, DrawerPage(store: f.store));
      return f;
    }
    // A screen like the owner's phone on 8 Oct 2026: 393 x 873, text at 145%,
    // the app's own font and theme (the widths decide what is in sight).
    await t.runAsync(loadPreviewFonts);
    t.view.physicalSize = const Size(393, 873);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.45;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetViewInsets);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      MaterialApp(
        theme: posTheme(),
        builder: readableText,
        home: DrawerPage(store: f.store),
      ),
    );
    await t.pumpAndSettle();
    if (openRounds) await openWaitingRounds(t, scrollToRounds: true);
    final count = find.text('นับเงินรอบนี้');
    if (count.evaluate().isNotEmpty) await t.ensureVisible(count.first);
    return f;
  }

  testWidgets(
    'drawer shows received cash and customer change without reducing the net twice',
    (t) async {
      final day = dayOf();
      final cash = day['cash'] as Map<String, dynamic>;
      cash['sales_received'] = 100000;
      cash['sales_change'] = 64000;
      await drawer(t, day);
      expect(find.text('รับเงินสดจากการขาย'), findsOneWidget);
      expect(find.text('+฿1,000'), findsOneWidget);
      expect(find.text('ทอนเงินลูกค้า'), findsOneWidget);
      expect(find.text('−฿640'), findsOneWidget);
      expect(
        t.widget<Text>(find.byKey(const Key('expected-cash'))).data,
        '฿1,060',
      );
      expect(find.text('+฿60'), findsOneWidget);
    },
  );

  testWidgets('phone drawer keeps cash history folded until requested', (
    t,
  ) async {
    await drawer(t, dayOf(), phone: true, openRounds: false);
    final details = find.byKey(const Key('cash-entry-details'));
    await t.scrollUntilVisible(
      details,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await Scrollable.ensureVisible(t.element(details), alignment: 0.2);
    await t.pumpAndSettle();
    expect(find.text('ขายเงินสด 2 บิล'), findsNothing);
    await t.tap(find.text('รายการเงินเข้า–ออก').first);
    await t.pumpAndSettle();
    expect(find.text('ขายเงินสด 2 บิล'), findsOneWidget);
    expect(find.text('เงินเข้า · เพิ่มเงินทอน'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('open drawer reflects cash sold on another device', (t) async {
    final day = dayOf();
    final f = await drawer(t, day);
    final user = f.store.user;
    f.routes['/api/auth/login'] = (_) => {'csrf_token': 'test', 'user': user};
    await t.runAsync(() => f.store.login('01', 'test'));
    await t.pumpAndSettle();
    day['expected_cash'] = 124000;
    (day['cash'] as Map)['sales'] = 54000;
    (day['cash'] as Map)['net'] = 24000;
    await t.runAsync(() async {
      await f.store.refresh();
      await Future<void>.delayed(Duration.zero);
    });
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(find.byKey(const Key('expected-cash'))).data,
      '฿1,240',
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('the drawer reads as one sum: start, money in, money out', (
    t,
  ) async {
    await drawer(t, dayOf());
    // What should be in the drawer, and the three lines that make it up.
    expect(
      t.widget<Text>(find.byKey(const Key('expected-cash'))).data,
      '฿1,060',
    );
    expect(find.text('ยกมาจากวันที่ 1 ต.ค. 2569'), findsOneWidget);
    expect(find.text('+฿360'), findsNWidgets(2)); // the sum and the list
    expect(find.text('2 บิล'), findsOneWidget);
    expect(find.text('+฿200'), findsNWidgets(2));
    // The sum, the list, and the goods receipt the money paid for.
    expect(find.text('−฿500'), findsNWidgets(2));
    expect(find.text('รวมเงินเข้า–ออกวันนี้'), findsOneWidget);
    expect(find.text('+฿60'), findsOneWidget);
    // The list says who did what, when and why.
    expect(find.text('ขายเงินสด 2 บิล'), findsOneWidget);
    expect(find.text('เงินเข้า · เพิ่มเงินทอน'), findsOneWidget);
    expect(find.text('09:05 · สมศรี'), findsOneWidget);
    expect(
      find.text('เงินออก · ซื้อสินค้าเพิ่ม · เสื้อพละ 10 ตัว'),
      findsOneWidget,
    );
    // PromptPay is a sale but not drawer cash.
    expect(find.text('เข้าบัญชีร้าน ไม่อยู่ในลิ้นชัก'), findsOneWidget);
    expect(find.text('฿540'), findsOneWidget);
    // Not the first day, so nothing asks for a first count.
    expect(find.text('เริ่มใช้ครั้งแรก'), findsNothing);
    expect(
      find.text('รอบนี้ยังเปิดอยู่ ระบบปิดรอบเองเวลา 17:00 น.'),
      findsOneWidget,
    );
    // After the first day the float is only shown: nothing asks to count.
    expect(find.byKey(const Key('set-opening')), findsNothing);
  });

  testWidgets('the first day asks to count the drawer once', (t) async {
    final f = await drawer(t, dayOf(source: 'none'));
    expect(find.text('เริ่มใช้ครั้งแรก'), findsOneWidget);
    expect(find.text('ยังไม่ได้ใส่'), findsOneWidget);
    await t.tap(find.byKey(const Key('set-opening')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('amount')), '6000');
    await t.tap(find.text('บันทึก'));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/cash');
    expect(f.posts.single.data, {
      'type': 'opening',
      'amount': 600000,
      'reason': '',
    });
  });

  testWidgets('a day counted this morning says so and offers no second count', (
    t,
  ) async {
    await drawer(t, dayOf(source: 'counted'));
    expect(find.text('นับไว้วันนี้'), findsOneWidget);
    expect(find.byKey(const Key('set-opening')), findsNothing);
  });

  testWidgets('money out is recorded with a reason chosen by one tap', (
    t,
  ) async {
    final f = await drawer(t, dayOf());
    await t.tap(find.byKey(const Key('cash-out')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('amount')), '500');
    // An amount alone is not enough: what the money was for must be said.
    await t.tap(find.byKey(const Key('cash-save')));
    await t.pumpAndSettle();
    expect(find.text('เลือกเหตุผล'), findsOneWidget);
    expect(f.posts, isEmpty);
    for (final reason in [
      'ซื้อสินค้าเพิ่ม',
      'บำรุงรักษา / ซ่อมแซม',
      'ปรับยอดให้ตรงเงินจริง',
    ]) {
      expect(find.byKey(Key('reason-$reason')), findsOneWidget);
    }
    await t.tap(find.byKey(const Key('reason-ซื้อสินค้าเพิ่ม')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('cash-detail')), 'เสื้อพละ 10 ตัว');
    await t.tap(find.byKey(const Key('cash-save')));
    await t.pumpAndSettle();
    expect(f.posts.single.data, {
      'type': 'out',
      'amount': 50000,
      'reason': 'ซื้อสินค้าเพิ่ม · เสื้อพละ 10 ตัว',
    });
  });

  testWidgets(
    'there is no "money in" button: money comes in by selling, by money '
    'received and by the manager\'s top-up; "other" needs a few words',
    (t) async {
      final f = await drawer(t, dayOf());
      // The owner's rule: the page has "money out" and the top-up only.
      expect(find.byKey(const Key('cash-in')), findsNothing);
      expect(find.text('เงินเข้า'), findsNothing);
      expect(find.byKey(const Key('cash-top-up')), findsOneWidget);
      await t.tap(find.byKey(const Key('cash-out')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('reason-เพิ่มเงินทอน')), findsNothing);
      await t.enterText(find.byKey(const Key('amount')), '200');
      await t.tap(find.byKey(const Key('reason-อื่น ๆ')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('cash-save')));
      await t.pumpAndSettle();
      expect(find.text('พิมพ์เหตุผลสั้น ๆ'), findsOneWidget);
      await t.enterText(find.byKey(const Key('cash-detail')), 'ค่าส่งของ');
      await t.tap(find.byKey(const Key('cash-save')));
      await t.pumpAndSettle();
      expect(f.posts.single.data, {
        'type': 'out',
        'amount': 20000,
        'reason': 'ค่าส่งของ',
      });
    },
  );

  testWidgets('goods out are shown against the bills, place by place', (
    t,
  ) async {
    await drawer(t, dayOf());
    await t.scrollUntilVisible(
      find.byKey(const Key('stock-out-state')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('ของออกตรงกับบิลทุกรายการ'), findsOneWidget);
    expect(
      find.text('ขาย 3 บิล · ของออก 3 ชิ้น · เงินเข้า ฿540'),
      findsOneWidget,
    );
    expect(find.text('ออกจากเชลฟ์ 2 ชิ้น · เหลือ 3 ชิ้น'), findsOneWidget);
    expect(find.text('ออกจากกล่อง 1 ชิ้น · เหลือ 4 ชิ้น'), findsOneWidget);
  });

  testWidgets('goods out that do not match the bills are flagged in words', (
    t,
  ) async {
    final day = dayOf();
    final out = day['stock_out'] as Map;
    out['ok'] = false;
    out['deducted'] = 2;
    ((out['rows'] as List).first as Map)['deducted'] = 1;
    await drawer(t, day);
    await t.scrollUntilVisible(
      find.byKey(const Key('stock-out-state')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('ของออกไม่ตรงกับบิล ต้องตรวจสอบ'), findsOneWidget);
    expect(find.text('ในบิลขาย 2 ชิ้น แต่ตัดสต็อก 1 ชิ้น'), findsOneWidget);
  });

  testWidgets(
    "today's round has nothing to close: the system closes it at 17:00",
    (t) async {
      final f = await drawer(t, dayOf());
      expect(find.text('รอบวันนี้ ${thaiDay(bangkokDay())}'), findsOneWidget);
      expect(find.byKey(const Key('round-rule')), findsOneWidget);
      await t.scrollUntilVisible(
        find.byKey(const Key('close-state')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text('รอบนี้ยังเปิดอยู่ ระบบปิดรอบเองเวลา 17:00 น.'),
        findsOneWidget,
      );
      // Nothing to press: no close, no count, no day to start.
      expect(find.byKey(const Key('close-day')), findsNothing);
      expect(find.byKey(const Key('confirm-day')), findsNothing);
      expect(find.textContaining('เปิดวันขาย'), findsNothing);
      expect(f.posts, isEmpty);
    },
  );

  testWidgets(
    'a round the system closed waits to be counted: staff type the cash '
    'without being shown what the records expect, and save once',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/cash'] = (r) => {
        'rows': [],
        // Kept from staff until the closed round is counted.
        'expected_cash': null,
        'count_first': yesterday,
      };
      f.routes['/api/days'] = (_) => {
        'rows': [roundRow(yesterday, 'AUTO_CLOSED')],
      };
      f.routes['/api/days/$yesterday'] = (_) => {
        'date': yesterday,
        'blind': true,
        'closes': [],
      };
      f.routes['/api/days/$yesterday/count'] = (_) => {
        'revision': 1,
        'counted_cash': 105500,
        'expected_cash': 106000,
        'difference': -500,
      };
      await show(t, DrawerPage(store: f.store));
      expect(find.text('รอบวันที่ ${thaiDay(yesterday)}'), findsOneWidget);
      expect(
        find.text('ระบบปิดรอบแล้วเมื่อ 17:00 น. ยังไม่ได้นับเงิน'),
        findsOneWidget,
      );
      // What the drawer holds is not shown while the count is waiting.
      expect(find.byKey(const Key('drawer-cash')), findsNothing);
      expect(find.byKey(const Key('drawer-cash-hidden')), findsOneWidget);
      await t.tap(find.byKey(Key('count-$yesterday')));
      await t.pumpAndSettle();
      // Step 1: only the cash that was really counted. No figure of the
      // records, no difference.
      expect(
        find.text('นับเงินรอบวันที่ ${thaiDay(yesterday)}'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('blind-count')), findsOneWidget);
      expect(find.text('เงินสดที่ระบบคำนวณ'), findsNothing);
      expect(find.text('ส่วนต่าง'), findsNothing);
      expect(find.text('ยอดขายรวม'), findsNothing);
      expect(
        t.widget<FilledButton>(find.byKey(const Key('close-step-1'))).onPressed,
        isNull,
      );
      await t.enterText(find.byKey(const Key('counted-cash')), '1,055');
      await t.pump();
      expect(find.byKey(const Key('difference-note')), findsNothing);
      await t.tap(find.byKey(const Key('close-step-1')));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      // Step 2: what will be written, said once more.
      expect(find.text('บันทึกการนับเงิน?'), findsOneWidget);
      expect(
        find.textContaining('฿1,055 จะเป็นเงินต้นของรอบถัดไป'),
        findsOneWidget,
      );
      expect(
        find.textContaining('ผู้จัดการจะตรวจและยืนยันยอดนี้อีกขั้น'),
        findsOneWidget,
      );
      await t.tap(find.text('บันทึกการนับ'));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(f.posts.single.path, '/api/days/$yesterday/count');
      // No expected figure goes back: staff were never shown one. Staff do
      // not confirm.
      expect(f.posts.single.data, {'counted_cash': 105500, 'note': ''});
      // Only now is the difference said.
      expect(find.textContaining('บันทึกการนับแล้ว · '), findsOneWidget);
      await t.pumpAndSettle();
    },
  );

  testWidgets('the manager counts and confirms in one step', (t) async {
    final f = await drawer(
      t,
      dayOf(),
      rounds: [roundRow(yesterday, 'AUTO_CLOSED')],
      days: {yesterday: dayOf(status: 'AUTO_CLOSED')},
    );
    await t.tap(find.byKey(Key('count-$yesterday')));
    await t.pumpAndSettle();
    await typeCounted(t);
    await t.tap(find.byKey(const Key('close-step-1')));
    await t.pumpAndSettle();
    expect(find.text('นับและยืนยันยอดของรอบนี้?'), findsOneWidget);
    expect(find.textContaining('ผู้จัดการจะตรวจ'), findsNothing);
    await t.tap(find.text('นับและยืนยันยอด'));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/days/$yesterday/count');
    expect(f.posts.single.data, {
      'counted_cash': 106000,
      'expected_cash': 106000,
      'note': '',
      'confirm': true,
    });
  });

  testWidgets(
    'a counted round waits for the manager, who confirms the count shown',
    (t) async {
      final f = await drawer(
        t,
        dayOf(),
        rounds: [roundRow(yesterday, 'COUNTED', revision: 2)],
      );
      expect(find.textContaining('นับได้ ฿1,055 โดย สมศรี'), findsOneWidget);
      expect(find.textContaining('รอผู้จัดการยืนยัน'), findsOneWidget);
      await t.tap(find.byKey(Key('confirm-$yesterday')));
      await t.pumpAndSettle();
      expect(find.text('ยืนยันยอดของรอบนี้?'), findsOneWidget);
      expect(find.textContaining('ตามบันทึกควรมี ฿1,060'), findsOneWidget);
      await t.tap(find.text('ยืนยันยอด').last);
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/days/$yesterday/confirm');
      // The count the manager looked at: a newer one is not confirmed unseen.
      expect(f.posts.single.data, {'revision': 2});
    },
  );

  testWidgets('staff may count a round again but not confirm it', (t) async {
    await drawer(
      t,
      dayOf(),
      role: 'staff',
      rounds: [roundRow(yesterday, 'COUNTED')],
    );
    expect(find.textContaining('รอผู้จัดการยืนยัน'), findsOneWidget);
    expect(find.byKey(Key('confirm-$yesterday')), findsNothing);
    expect(find.byKey(Key('recount-$yesterday')), findsOneWidget);
  });

  testWidgets('a confirmed round is no longer listed as waiting', (t) async {
    await drawer(t, dayOf(), rounds: [roundRow(yesterday, 'CONFIRMED')]);
    expect(find.byKey(Key('round-$yesterday')), findsNothing);
    expect(find.byKey(Key('count-$yesterday')), findsNothing);
  });

  testWidgets(
    'typing the counted cash keeps the difference in sight (large text, '
    'keyboard open)',
    (t) async {
      await drawer(
        t,
        dayOf(),
        phone: true,
        rounds: [roundRow(yesterday, 'AUTO_CLOSED')],
        days: {yesterday: dayOf(status: 'AUTO_CLOSED')},
      );
      await t.tap(find.byKey(Key('count-$yesterday')));
      await t.pumpAndSettle();
      // The number keyboard opens.
      t.view.viewInsets = const FakeViewPadding(bottom: 302);
      await t.pumpAndSettle();
      final shown = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SingleChildScrollView),
      );
      bool inSight(Finder f) {
        final view = t.getRect(shown), r = t.getRect(f);
        return r.top >= view.top - 1 && r.bottom <= view.bottom + 1;
      }

      // What the phone showed: the line is below what the dialog shows.
      expect(inSight(find.text('ส่วนต่าง')), false);
      await typeCounted(t);
      await t.pumpAndSettle();
      // Typed: the answer is in sight, and so is what was typed.
      expect(inSight(find.text('เงินตรงกับที่ควรมี')), true);
      expect(inSight(find.byKey(const Key('counted-cash'))), true);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('stopping at either step saves nothing', (t) async {
    final f = await drawer(
      t,
      dayOf(),
      rounds: [roundRow(yesterday, 'AUTO_CLOSED')],
      days: {yesterday: dayOf(status: 'AUTO_CLOSED')},
    );
    await t.tap(find.byKey(Key('count-$yesterday')));
    await t.pumpAndSettle();
    await t.tap(find.text('ยังไม่นับ'));
    await t.pumpAndSettle();
    expect(f.posts, isEmpty);
    await t.tap(find.byKey(Key('count-$yesterday')));
    await t.pumpAndSettle();
    await typeCounted(t);
    await t.tap(find.byKey(const Key('close-step-1')));
    await t.pumpAndSettle();
    await t.tap(find.text('ยังไม่บันทึก'));
    await t.pumpAndSettle();
    expect(f.posts, isEmpty);
  });

  testWidgets('staff are offered the first drawer count only while it is due', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    var needed = false;
    f.routes['/api/days'] = (_) => {'rows': []};
    f.routes['/api/cash'] = (r) => r.method == 'GET'
        ? {
            'rows': [
              {
                'type': 'in',
                'amount': 20000,
                'reason': 'เพิ่มเงินทอน',
                'actor': 'สมศรี',
                'created_at': '2026-10-02T02:05:00Z',
              },
            ],
            'opening_needed': needed,
            'expected_cash': 120000,
          }
        : {'id': 1};
    // The drawer is carried from yesterday: nothing offers to count it again.
    await show(t, DrawerPage(store: f.store));
    expect(find.text('เงินเข้า · เพิ่มเงินทอน'), findsOneWidget);
    expect(find.byKey(const Key('set-opening')), findsNothing);
    // Money in and out is the manager's: staff have no button for it.
    expect(find.byKey(const Key('cash-in')), findsNothing);
    // A shop that has never counted its drawer: the first count is offered.
    needed = true;
    await show(t, DrawerPage(key: const Key('first'), store: f.store));
    expect(find.text('นับเงินในลิ้นชักครั้งแรก'), findsOneWidget);
    await t.tap(find.byKey(const Key('set-opening')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('amount')), '1000');
    await t.tap(find.text('บันทึก'));
    await t.pumpAndSettle();
    expect(f.posts.single.data, {
      'type': 'opening',
      'amount': 100000,
      'reason': '',
    });
  });

  testWidgets('the count points out requests still waiting for a decision', (
    t,
  ) async {
    final f = await drawer(
      t,
      dayOf(),
      rounds: [roundRow(yesterday, 'AUTO_CLOSED')],
      days: {yesterday: dayOf(status: 'AUTO_CLOSED')},
    );
    final button = find.byKey(Key('count-$yesterday'));
    // Nothing waiting: the figures only.
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('close-pending')), findsNothing);
    await t.tap(find.text('ยังไม่นับ'));
    await t.pumpAndSettle();
    // Two exchange requests and a supplier claim wait for the manager.
    f.store.data['approvals'] = {'exchanges': 2, 'counts': 0, 'claims': 1};
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('close-pending')), findsOneWidget);
    expect(
      find.textContaining(
        'ยังมีรายการรออนุมัติ: เปลี่ยนสินค้า 2 · เคลมผู้ขาย 1',
      ),
      findsOneWidget,
    );
    // A warning, not a stop: the count may still go on.
    expect(find.byKey(const Key('close-step-1')), findsOneWidget);
    expect(f.posts, isEmpty);
  });

  testWidgets('a confirmed round says so, with who counted and who confirmed', (
    t,
  ) async {
    await drawer(
      t,
      dayOf(
        closes: [closed(2, 105500, confirmed: true), closed(1, 105000)],
        status: 'CONFIRMED',
      ),
    );
    await t.scrollUntilVisible(
      find.byKey(const Key('close-state')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text('ยืนยันแล้ว เงินสด ฿1,055 โดย ผู้จัดการร้าน'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('close-day')), findsNothing);
    expect(find.byKey(const Key('confirm-day')), findsNothing);
    // Every count is kept: the one that was confirmed and the one before it.
    await t.scrollUntilVisible(
      find.textContaining('นับครั้งที่ 1 · เงินสด ฿1,050'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.textContaining('นับครั้งที่ 2 · เงินสด ฿1,055'),
      findsOneWidget,
    );
    expect(find.textContaining('ยืนยันเมื่อ'), findsOneWidget);
  });

  testWidgets(
    'a counted round shows the manager the confirmation, and says when its '
    'figures changed afterwards',
    (t) async {
      final f = await drawer(
        t,
        dayOf(closes: [closed(1, 106000)], changed: true, status: 'COUNTED'),
      );
      await t.scrollUntilVisible(
        find.byKey(const Key('confirm-day')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text('นับแล้ว เงินสด ฿1,060 · รอผู้จัดการยืนยัน'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('changed-since')), findsOneWidget);
      await t.tap(find.byKey(const Key('confirm-day')));
      await t.pumpAndSettle();
      await t.tap(find.text('ยืนยันยอด').last);
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/days/${bangkokDay()}/confirm');
      expect(f.posts.single.data, {'revision': 1});
    },
  );

  testWidgets(
    'after 17:00 selling goes on, and the page says which day the bills '
    'count for',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      // 2 Oct, past 17:00: the round being traded in is 3 Oct.
      f.store.data['day'] = {
        'open': '2026-10-03',
        'today': '2026-10-02',
        'closes_at': '2026-10-03T10:00:00.000Z',
      };
      await show(t, Scaffold(body: SellingView(store: f.store)));
      expect(find.byKey(const Key('after-close-note')), findsOneWidget);
      expect(
        find.textContaining('นับเป็นยอดของวันที่ 3 ต.ค. 2569'),
        findsOneWidget,
      );
      // Nothing to start: the goods are added as at any other time.
      expect(find.textContaining('เปิดวันขาย'), findsNothing);
      await t.tap(find.byTooltip('เพิ่ม C'));
      await t.pumpAndSettle();
      expect(find.text('ตะกร้า · 1 ชิ้น'), findsOneWidget);
    },
  );

  testWidgets('before 17:00 the selling page says nothing about the round', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.store.data['day'] = {
      'open': '2026-10-02',
      'today': '2026-10-02',
      'closes_at': '2026-10-02T10:00:00.000Z',
    };
    await show(t, Scaffold(body: SellingView(store: f.store)));
    expect(find.byKey(const Key('after-close-note')), findsNothing);
  });

  testWidgets('only the manager is offered the adjustment, and it is marked', (
    t,
  ) async {
    final f = await drawer(t, dayOf());
    await t.tap(find.byKey(const Key('cash-out')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('amount')), '5');
    await t.tap(find.byKey(const Key('reason-ปรับยอดให้ตรงเงินจริง')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('cash-save')));
    await t.pumpAndSettle();
    expect(f.posts.single.data, {
      'type': 'out',
      'amount': 500,
      'reason': 'ปรับยอดให้ตรงเงินจริง',
      'adjustment': true,
    });
  });

  testWidgets(
    'the manager puts their own money into the drawer as a top-up that is owed back',
    (t) async {
      final f = await drawer(t, dayOf());
      f.routes['/api/change-fund/top-up'] = (_) => {'owed': 200000};
      await t.ensureVisible(find.byKey(const Key('cash-top-up')));
      expect(
        find.textContaining('ระบบบันทึกยอดที่ร้านต้องคืนผู้จัดการ'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const Key('cash-top-up')));
      await t.pumpAndSettle();
      expect(find.text('ผู้จัดการเติมเงินเข้าลิ้นชัก'), findsOneWidget);
      await t.enterText(find.byKey(const Key('amount')), '2000');
      await t.tap(find.byKey(const Key('money-save')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/change-fund/top-up');
      expect(f.posts.single.data, {'amount': 200000, 'note': ''});
      expect(find.textContaining('ร้านค้างคืนผู้จัดการยอดนี้'), findsOneWidget);
    },
  );

  testWidgets('adjustments made in the day are pointed out above the buttons', (
    t,
  ) async {
    final day = dayOf();
    (day['cash'] as Map)
      ..['adjust_in'] = 0
      ..['adjust_out'] = 500;
    await drawer(t, day);
    expect(find.text('ในนี้มีการปรับยอดให้ตรงเงินจริง ออก ฿5'), findsOneWidget);
  });

  testWidgets('a wrong entry is cancelled from the list; a receipt\'s is not', (
    t,
  ) async {
    final f = await drawer(t, dayOf());
    f.routes['/api/cash/7/reverse'] = (_) => {'id': 9};
    await t.scrollUntilVisible(
      find.byKey(const Key('reverse-7')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    // The money paid for GR-00003 is cancelled with that receipt.
    expect(find.byKey(const Key('reverse-8')), findsNothing);
    await t.tap(find.byKey(const Key('reverse-7')));
    await t.pumpAndSettle();
    expect(find.textContaining('รายการเดิมยังอยู่ในประวัติ'), findsOneWidget);
    await t.tap(find.text('ยกเลิกรายการ').last);
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/cash/7/reverse');
  });

  testWidgets('goods in are shown with what was paid, and can be cancelled', (
    t,
  ) async {
    final f = await drawer(t, dayOf());
    await t.scrollUntilVisible(
      find.byKey(const Key('stock-in-state')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    // What the goods cost is said; paying the supplier is recorded apart.
    expect(
      find.text('รับเข้า 1 ใบ · 10 ชิ้น · ราคาซื้อรวม ฿500'),
      findsOneWidget,
    );
    expect(find.text('GR-00003 · BCS · บิล INV-77'), findsOneWidget);
    expect(find.text('Shirt White M · เข้ากล่อง 10 ชิ้น'), findsOneWidget);
    final cancel = find.byKey(const Key('cancel-receipt-GR-00003'));
    await t.scrollUntilVisible(
      cancel,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(cancel);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('reason')), 'รับผิดใบ');
    // The button names what it does.
    expect(find.text('ยืนยัน'), findsNothing);
    await t.tap(find.widgetWithText(FilledButton, 'ยกเลิกใบรับ'));
    await t.pumpAndSettle();
    expect(
      f.posts.single.path,
      '/api/stock/receipts/6f1f0c1e-0000-4000-8000-000000000003/cancel',
    );
    expect(f.posts.single.data, {'reason': 'รับผิดใบ'});
  });

  testWidgets(
    'staff record ordinary expenses and see the drawer, but cannot top up or confirm a close',
    (t) async {
      await drawer(t, dayOf(), role: 'staff');
      // SE02 v.4 FR-26: staff can record ordinary expenses.
      expect(find.byKey(const Key('cash-out')), findsOneWidget);
      for (final key in ['cash-in', 'cash-top-up']) {
        expect(find.byKey(Key(key)), findsNothing, reason: key);
      }
      final held = find.byKey(const Key('drawer-cash'));
      expect(
        find.descendant(of: held, matching: find.text('฿860')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: held,
          matching: find.text(
            'พนักงานบันทึกเงินออกได้ การเติมเงินส่วนตัวเป็นของผู้จัดการ',
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('เงินออก · ซื้อสินค้าเพิ่ม'), findsOneWidget);
      expect(find.byKey(const Key('expected-cash')), findsNothing);
      expect(find.byKey(const Key('close-day')), findsNothing);
    },
  );

  testWidgets('a summary from a backend before 1.8 still adds up', (t) async {
    // No "cash" block and no entries: the lines come from the items.
    await drawer(t, {
      'items': [
        {
          'category': 'cash_opening',
          'method': '-',
          'count': 1,
          'amount': 100000,
        },
        {'category': 'cash_out', 'method': '-', 'count': 1, 'amount': 50000},
        {'category': 'sales', 'method': 'เงินสด', 'count': 2, 'amount': 36000},
      ],
      'net_sales': 36000,
      'expected_cash': 86000,
      'closes': [],
      'changed_since_close': false,
      'round': roundRow(bangkokDay(), 'OPEN'),
    });
    expect(t.widget<Text>(find.byKey(const Key('expected-cash'))).data, '฿860');
    expect(find.text('นับไว้วันนี้'), findsOneWidget);
    expect(find.text('ขายเงินสด 2 บิล'), findsOneWidget);
    expect(find.text('−฿140'), findsOneWidget);
  });

  testWidgets('exchange page finds a recent bill without typing its number', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.store.data['sales'] = [
      {
        'id': 'FT-00001',
        'date': '2026-09-27T03:00:00Z',
        'total': 18000,
        'status': 'cancelled',
      },
      {
        'id': 'FT-00002',
        'date': '2026-09-28T03:00:00Z',
        'total': 36000,
        'status': 'active',
      },
    ];
    final asked = <Object?>[];
    f.routes['/api/exchanges/source'] = (r) {
      asked.add(r.queryParameters['doc']);
      return {
        'sale': {
          'id': 'sale-2',
          'document': 'FT-00002',
          'date': '2026-09-28T03:00:00Z',
          'status': 'active',
          'bought_on': '2026-09-28',
          'last_day': '2026-10-05',
          'today': '2026-09-29',
          'within': true,
          'days': 7,
        },
        'rows': [],
        'open': [],
      };
    };
    f.routes['/api/exchanges'] = (_) => {'rows': []};
    await show(t, ExchangePage(store: f.store));
    expect(find.text('FT-00001'), findsNothing); // cancelled bills are left out
    await t.tap(find.text('FT-00002'));
    await t.pumpAndSettle();
    expect(asked, ['FT-00002']);
  });

  testWidgets('count start picks every size of a model in one tap', (t) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    f.routes['/api/counts'] = (r) => {
      'id': 'k1',
      'number': 'SC-00001',
      'location': r.data['location'],
      'status': 'counting',
      'created_by': 'me',
      'created_name': 'Tester',
      'created_at': '2026-09-28T03:00:00Z',
      'items': [],
    };
    await show(t, CountStartPage(store: f.store));
    await t.tap(find.byKey(const Key('model-M1')));
    await t.pumpAndSettle();
    expect(find.text('เริ่มนับ 3 รายการที่เชลฟ์'), findsOneWidget);
    await t.tap(find.byKey(const Key('begin-count')));
    await t.pumpAndSettle();
    final body = f.posts.single.data as Map;
    expect(body['location'], 'shelf');
    // Nothing is held any more: every size of the model is counted.
    expect(body['items'], ['A', 'B', 'D']);
  });
}
