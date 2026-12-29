import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/admin.dart';
import 'package:ft_rms/ui/labels.dart';
import 'package:ft_rms/ui/insights.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/payments.dart';
import 'package:ft_rms/ui/products.dart';
import 'package:ft_rms/ui/theme.dart';

import 'ui_flow_test.dart' show loadPreviewFonts, preview, screen;
import 'insights_test.dart' show report;
import 'v2_test.dart' show Fake, openWaitingRounds;

Json item(
  String id,
  String name,
  String color,
  String size,
  int price,
  int box,
  int shelf,
) => {
  'id': id,
  'model_id': id.substring(0, id.lastIndexOf('-')),
  'name': name,
  'color': color,
  'size': size,
  'unit': 'ชิ้น',
  'price': price,
  'threshold': 5,
  'box_threshold': 5,
  'box': box,
  'shelf': shelf,
  'version': 1,
  'barcodes': [],
};

// Every restyled page must lay out on a phone without overflow; with
// UI_PREVIEWS set the same run saves the screens for design review.
void main() {
  setUpAll(loadPreviewFonts);

  Fake shop({String role = 'manager'}) {
    final f = Fake(role: role);
    addTearDown(f.store.dispose);
    f.store.data['products'] = [
      item(
        'WW-SH-001-36',
        'เสื้อนักเรียนชาย แขนสั้น',
        'ขาว',
        '36',
        22000,
        24,
        10,
      ),
      item(
        'WW-SH-001-38',
        'เสื้อนักเรียนชาย แขนสั้น',
        'ขาว',
        '38',
        22000,
        16,
        8,
      ),
      item(
        'WW-PT-002-28',
        'กางเกงนักเรียน ขาสั้น',
        'กรมท่า',
        '28',
        29000,
        2,
        2,
      ),
      item('WW-SK-003-L', 'ถุงเท้านักเรียน ข้อยาว', 'ขาว', 'L', 4500, 0, 4),
      item('WW-WM-004-L', 'กางเกงวอร์ม', 'ดำ', 'L', 35000, 0, 0),
      // Sports gear: no colour, no size.
      {
        ...item('WW-BL-005-0', 'ลูกฟุตบอล เบอร์ 5', '', '', 35000, 6, 3),
        'category': 'อุปกรณ์กีฬา',
      },
    ];
    for (final p in (f.store.data['products'] as List).take(3)) {
      p['category'] = 'ชุดนักเรียน';
    }
    return f;
  }

  Future<void> page(WidgetTester t, Widget child, String name) async {
    await screen(
      t,
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: posTheme(),
        builder: readableText,
        home: child,
      ),
    );
    expect(t.takeException(), isNull, reason: name);
    await preview(t, name);
  }

  testWidgets('stock and catalogue pages', (t) async {
    final f = shop();
    await page(t, LowStockPage(store: f.store), '16-low-stock');
    // Shelf at or below 5: trousers (2), socks (4), track pants (0), ball (3).
    // The shirts have 8 and 10 on the shelf, so their boxes do not matter.
    expect(find.text('เติมจากกล่องได้ 2 · ต้องสั่งเพิ่ม 2'), findsOneWidget);
    expect(find.text('เชลฟ์ (4)'), findsOneWidget);
    // Box at or below 5: trousers (2), socks (0), track pants (0).
    expect(find.text('กล่อง (3)'), findsOneWidget);
    expect(find.text('หมดทั้งร้าน · ควรสั่งเพิ่ม'), findsOneWidget);
    // Emptiest shelf first; rows further down are built when scrolled to.
    expect(find.byKey(const Key('refill-WW-PT-002-28')), findsOneWidget);
    expect(find.byKey(const Key('refill-WW-WM-004-L')), findsNothing);
    expect(find.text('แก้จำนวนที่เตือน'), findsWidgets);
    await page(
      t,
      LowStockPage(key: const Key('box'), store: f.store, initial: 'box'),
      '16c-low-stock-box',
    );
    expect(find.text('กล่องใกล้หมด 3 รายการ ควรสั่งเพิ่ม'), findsOneWidget);
    expect(find.byKey(const Key('receive-WW-SK-003-L')), findsOneWidget);
    await page(
      t,
      ProductPage(store: f.store, modelId: 'WW-SH-001'),
      '17b-product-page',
    );
    await page(
      t,
      ModelEditPage(store: f.store, modelId: 'WW-SH-001'),
      '17c-model-edit',
    );
    await page(
      t,
      SkuEditPage(store: f.store, product: f.store.product('WW-SH-001-36')),
      '17d-sku-edit',
    );
    await page(t, SkuPage(store: f.store, id: 'WW-SH-001-36'), '17e-sku');
    await page(
      t,
      ProductPage(
        key: const Key('plain'),
        store: f.store,
        modelId: 'WW-BL-005',
      ),
      '17h-product-page-no-size',
    );
    expect(find.text('ของที่เหลือ'), findsOneWidget);
    await page(
      t,
      SkuPage(key: const Key('plain-sku'), store: f.store, id: 'WW-BL-005-0'),
      '17i-sku-no-size',
    );
    await page(
      t,
      SkuEditPage(
        key: const Key('plain-edit'),
        store: f.store,
        product: f.store.product('WW-BL-005-0'),
      ),
      '17j-sku-edit-no-size',
    );
    await page(t, BulkTransferPage(store: f.store), '19-bulk-transfer');
    await page(
      t,
      BulkTransferPage(
        key: const Key('receive'),
        store: f.store,
        receive: true,
        initialSupplier: const {
          'id': 's-ts',
          'code': 'TS',
          'name': 'ผู้ขายทดสอบ',
        },
      ),
      '19b-bulk-receive',
    );
    // A receipt: the supplier, the quantity and what a piece was bought for.
    await t.tap(find.byKey(const Key('add-line')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining(' · กล่อง ').first);
    await t.pumpAndSettle();
    await t.enterText(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('qty-'),
      ),
      '10',
    );
    await t.enterText(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('cost-'),
      ),
      '150',
    );
    await t.scrollUntilVisible(
      find.byKey(const Key('invoice-no')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await t.enterText(find.byKey(const Key('invoice-no')), 'INV-77');
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await preview(t, '19c-receive-priced');
    await page(t, CountStartPage(store: f.store), '20-count-start');
  });

  testWidgets('staff cannot edit alert points from the low-stock page', (
    t,
  ) async {
    final f = shop(role: 'staff');
    await page(t, LowStockPage(store: f.store), '16b-low-stock-staff');
    expect(find.text('แก้จำนวนที่เตือน'), findsNothing);
  });

  testWidgets('accounts, money and approval pages', (t) async {
    final f = shop();
    f.routes['/api/users'] = (_) => {
      'rows': [
        {
          'id': 'u1',
          'username': '01',
          'name': 'วรวัฒน์',
          'role': 'manager',
          'active': true,
          'version': 1,
        },
        {
          'id': 'u2',
          'username': '02',
          'name': 'สมศรี',
          'role': 'staff',
          'active': true,
          'version': 1,
        },
        {
          'id': 'u3',
          'username': '03',
          'name': 'สมชาย',
          'role': 'staff',
          'active': true,
          'version': 1,
          'locked': true,
        },
        {
          'id': 'u4',
          'username': 'staff',
          'name': 'บัญชีเดิม',
          'role': 'staff',
          'active': true,
          'version': 1,
        },
      ],
    };
    f.routes['/api/cash'] = (_) => {'rows': []};
    f.routes['/api/refunds'] = (_) => {'rows': []};
    f.routes['/api/days/${bangkokDay()}'] = (_) => {
      'items': [
        {
          'category': 'cash_carried',
          'method': '-',
          'count': 1,
          'amount': 600000,
        },
        {'category': 'cash_in', 'method': '-', 'count': 1, 'amount': 100000},
        {'category': 'cash_out', 'method': '-', 'count': 2, 'amount': 185000},
        {'category': 'sales', 'method': 'เงินสด', 'count': 2, 'amount': 73000},
        {
          'category': 'sales',
          'method': 'พร้อมเพย์',
          'count': 1,
          'amount': 38000,
        },
      ],
      'net_sales': 111000,
      'expected_cash': 588000,
      'cash': {
        'start': 600000,
        'start_source': 'carried',
        'start_from': '2026-10-01',
        'sales': 73000,
        'sales_bills': 2,
        'other_in': 100000,
        'out': 185000,
        'net': -12000,
      },
      'entries': [
        {
          'at': '2026-10-02T02:10:00Z',
          'kind': 'cash_in',
          'amount': 100000,
          'note': 'เพิ่มเงินทอน',
          'actor': 'สมศรี',
          'reference': '',
        },
        {
          'at': '2026-10-02T04:25:00Z',
          'kind': 'cash_out',
          'amount': -150000,
          'note': 'ซื้อสินค้าเพิ่ม · เสื้อพละ 10 ตัว',
          'actor': 'วรวัฒน์',
          'reference': '',
        },
        {
          'at': '2026-10-02T07:40:00Z',
          'kind': 'cash_out',
          'amount': -35000,
          'note': 'บำรุงรักษา / ซ่อมแซม',
          'actor': 'วรวัฒน์',
          'reference': '',
        },
      ],
      'stock_out': {
        'bills': 3,
        'billed': 4,
        'deducted': 4,
        'returned': 0,
        'amount': 111000,
        'ok': true,
        'rows': [
          {
            'id': 'WW-PT-002-28',
            'name': 'กางเกงนักเรียน ขาสั้น',
            'color': 'กรมท่า',
            'size': '28',
            'location': 'shelf',
            'billed': 1,
            'deducted': 1,
            'amount': 29000,
            'left': 2,
          },
          {
            'id': 'WW-SH-001-36',
            'name': 'เสื้อนักเรียนชาย แขนสั้น',
            'color': 'ขาว',
            'size': '36',
            'location': 'shelf',
            'billed': 2,
            'deducted': 2,
            'amount': 44000,
            'left': 10,
          },
          {
            'id': 'WW-SH-001-38',
            'name': 'เสื้อนักเรียนชาย แขนสั้น',
            'color': 'ขาว',
            'size': '38',
            'location': 'box',
            'billed': 1,
            'deducted': 1,
            'amount': 38000,
            'left': 16,
          },
        ],
      },
      'stock_in': {
        'receipts': 1,
        'pieces': 10,
        'cost': 150000,
        'rows': [
          {
            'id': '6f1f0c1e-0000-4000-8000-000000000003',
            'number': 'GR-00003',
            'supplier': 'BCS',
            'supplier_invoice_no': 'INV-77',
            'total_cost': 150000,
            'cancelled': false,
            'at': '2026-10-02T04:25:00Z',
            'actor': 'วรวัฒน์',
            'pieces': 10,
            'items': [
              {
                'id': 'WW-SH-001-36',
                'name': 'เสื้อนักเรียนชาย แขนสั้น',
                'color': 'ขาว',
                'size': '36',
                'location': 'box',
                'quantity': 10,
              },
            ],
          },
        ],
      },
      'closes': [],
      'changed_since_close': false,
      'round': {'date': bangkokDay(), 'status': 'OPEN'},
    };
    // Yesterday's round: closed by the system at 17:00, not counted yet.
    final closed = bangkokDay(DateTime.now().subtract(const Duration(days: 1)));
    f.routes['/api/days'] = (_) => {
      'rows': [
        {'date': closed, 'status': 'AUTO_CLOSED'},
      ],
    };
    f.routes['/api/days/$closed'] = (_) => {
      ...(f.routes['/api/days/${bangkokDay()}']!(RequestOptions()) as Json),
      'round': {'date': closed, 'status': 'AUTO_CLOSED'},
    };
    f.routes['/api/exchanges'] = (_) => {'rows': []};
    f.routes['/api/counts'] = (_) => {'rows': []};
    f.routes['/api/payments'] = (_) => {'rows': [], 'next': null};
    await page(t, UsersPage(store: f.store), '21-users');
    await page(t, UserEditor(store: f.store), '21b-user-new');
    await page(t, DrawerPage(store: f.store), '22-drawer');
    // The reasons offered when money leaves the drawer.
    await t.tap(find.byKey(const Key('cash-out')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('reason-ซื้อสินค้าเพิ่ม')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await preview(t, '22b-cash-out');
    expect(find.text('บันทึกเงินออก'), findsOneWidget);
    await t.tap(find.text('กลับไปก่อน'));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView).first, const Offset(0, -700));
    await t.pumpAndSettle();
    await preview(t, '22c-drawer-list');
    await t.scrollUntilVisible(
      find.byKey(const Key('stock-in-state')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.drag(find.byType(ListView).first, const Offset(0, -260));
    await t.pumpAndSettle();
    await preview(t, '22g-stock-in');
    await t.scrollUntilVisible(
      find.byKey(const Key('close-state')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    await preview(t, '22d-stock-out-and-round');
    await openWaitingRounds(t, scrollToRounds: true);
    // Counting the round that the system closed yesterday at 17:00.
    final count = find.byKey(Key('count-$closed'));
    await t.scrollUntilVisible(
      count,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    await t.tap(count);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.enterText(find.byKey(const Key('counted-cash')), '5,860');
    await t.pumpAndSettle();
    await preview(t, '22e-count-step-1');
    await t.enterText(find.byKey(const Key('counted-cash')), '5,880');
    await t.pump();
    await t.tap(find.byKey(const Key('close-step-1')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await preview(t, '22f-count-step-2');
    await t.tap(find.text('ยังไม่บันทึก'));
    await t.pumpAndSettle();
    // Requests still waiting are pointed out before the count.
    f.store.data['approvals'] = {'exchanges': 2, 'counts': 0, 'claims': 1};
    await t.tap(count);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await preview(t, '22h-count-pending');
    await t.tap(find.text('ยังไม่นับ'));
    await t.pumpAndSettle();
    f.store.data['approvals'] = {'exchanges': 0, 'counts': 0, 'claims': 0};
    await page(t, ApprovalsPage(store: f.store), '23-approvals');
    await page(t, PaymentsPage(store: f.store), '24-payments');
    await page(t, LabelsPage(store: f.store), '26-labels');
    await page(
      t,
      CancelSalePage(
        store: f.store,
        receipt: const {
          'id': 'FT-00009',
          'uuid': 'sale-uuid',
          'location': 'shelf',
          'method': 'เงินสด',
          'total': 44000,
          'lines': [
            {
              'id': 'WW-SH-001-36',
              'name': 'เสื้อนักเรียนชาย แขนสั้น',
              'color': 'ขาว',
              'size': '36',
              'price': 22000,
              'qty': 2,
            },
          ],
        },
      ),
      '27-cancel-sale',
    );
  });

  testWidgets('exchange and count pages', (t) async {
    final f = shop(role: 'staff');
    f.store.data['sales'] = [
      for (final n in [124, 125, 126, 127, 128])
        {
          'id': 'FT-00$n',
          'date': '2026-09-28T0${n % 10}:10:00Z',
          'total': 22000 * (n % 3 + 1),
          'status': n == 126 ? 'cancelled' : 'active',
        },
    ];
    final shirt = f.store.product('WW-SH-001-36');
    Json exchangeOf(String status, {bool goods = false}) => {
      'id': 'x',
      'document': 'EX-00007',
      'status': status,
      'note': '',
      'sale_id': 'sale-128',
      'sale': 'FT-00128',
      'bought_on': '2026-09-28',
      'previous': null,
      'requested_at': '2026-09-29T03:20:00Z',
      'requested_by': 'สมศรี',
      'decided_at': status == 'pending' ? null : '2026-09-29T03:30:00Z',
      'decided_by': status == 'pending' ? null : 'ผู้จัดการร้าน',
      'decision_reason': null,
      'completed_at': null,
      'completed_by': null,
      'cancelled_at': null,
      'cancelled_by': null,
      'cancel_reason': null,
      'return_value_total': 22000,
      'new_value_total': goods ? 25000 : null,
      'difference': goods ? 3000 : null,
      'difference_method': null,
      'received': null,
      'business_date': null,
      'refund': null,
      'refund_from': null,
      'refund_method': null,
      'returns': [
        {
          ...shirt,
          'holding_id': 7,
          'quantity': 1,
          'value': 22000,
          'condition': 'pass',
          'condition_note': '',
        },
      ],
      'goods': [
        if (goods)
          {
            ...f.store.product('WW-SH-001-38'),
            'quantity': 1,
            'price': 25000,
            'amount': 25000,
            'kept': 'HELD',
          },
      ],
      'last_day': '2026-10-05',
      'qr_open': null,
      'qr_money': null,
    };
    f.routes['/api/exchanges'] = (r) =>
        r.method == 'GET' ? {'rows': []} : exchangeOf('pending');
    f.routes['/api/exchanges/x'] = (_) => exchangeOf('pending');
    f.routes['/api/exchanges/source'] = (_) => {
      'sale': {
        'id': 'sale-128',
        'document': 'FT-00128',
        'date': '2026-09-28T08:10:00Z',
        'status': 'active',
        'bought_on': '2026-09-28',
        'last_day': '2026-10-05',
        'today': '2026-09-29',
        'within': true,
        'days': 7,
      },
      'rows': [
        {
          ...shirt,
          'id': 7,
          'product_id': shirt['id'],
          'unit_price': 22000,
          'current_price': 22000,
          'original_quantity': 2,
          'quantity': 2,
          'net': 44000,
          'pending': 0,
          'free': 2,
          'from_exchange': null,
        },
      ],
      'open': [],
    };
    await page(t, ExchangePage(store: f.store), '28-exchange');
    expect(find.text('FT-00126'), findsNothing);
    await page(
      t,
      // A key makes this a fresh page rather than the previous one rebuilt.
      ExchangePage(
        key: const Key('with-bill'),
        store: f.store,
        document: 'FT-00128',
      ),
      '29-exchange-bill',
    );
    expect(find.textContaining('เปลี่ยนได้ 2 ชิ้น'), findsOneWidget);
    // Sending a request: the page of the exchange says where it stands and what is next.
    await t.tap(
      find.descendant(
        of: find.byKey(const Key('back-7')),
        matching: find.byIcon(Icons.add),
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('no-defect')));
    await t.tap(find.byKey(const Key('no-defect')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('send-exchange')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('exchange-status')), findsOneWidget);
    expect(t.takeException(), isNull);
    await preview(t, '29b-exchange-sent');
    // The exchange's page was opened over the first one: back, so the next pages are seen.
    await t.tap(find.byKey(const Key('page-back')));
    await t.pumpAndSettle();
    await page(
      t,
      ExchangeGoodsPage(
        store: f.store,
        exchange: exchangeOf('approved', goods: true),
      ),
      '30a-exchange-goods',
    );
    f.routes['/api/exchanges/x'] = (_) => exchangeOf('approved', goods: true);
    await page(
      t,
      ExchangeDetailPage(store: f.store, id: 'x'),
      '30-exchange-difference',
    );
    expect(find.text('กันสินค้าใหม่แล้ว · รอจัดการส่วนต่าง'), findsOneWidget);
    // Help at the point of work: the steps of this job over the page.
    await t.tap(find.byKey(const Key('page-help')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await preview(t, '30b-help-sheet');
    await t.tap(find.byKey(const Key('help-close')));
    await t.pumpAndSettle();
    await page(
      t,
      CountPage(
        store: f.store,
        count: {
          'id': 'k1',
          'number': 'SC-00001',
          'location': 'shelf',
          'status': 'counting',
          'created_by': 'me',
          'created_name': 'สมศรี',
          'created_at': '2026-09-28T03:00:00Z',
          'items': [
            for (final p in f.store.products.take(3))
              {...p, 'system': p['shelf'], 'counted': null},
          ],
        },
      ),
      '31-count',
    );
    expect(find.text('ส่งผลนับ 0/3'), findsOneWidget);
  });

  testWidgets('report, check and guide pages', (t) async {
    final f = shop();
    f.routes['/api/reports/sales'] = (r) => {
      ...report('${r.queryParameters['from']}', '${r.queryParameters['to']}'),
      'days': [
        for (final (i, v) in [0, 18000, 36000, 0, 22000, 26000, 24000].indexed)
          {
            'date': DateTime.parse('${r.queryParameters['from']}')
                .add(Duration(days: i))
                .toIso8601String()
                .substring(0, 10),
            'bills': v == 0 ? 0 : 1,
            'total': v,
            'cash': i == 2 ? 0 : v,
            'promptpay': i == 2 ? v : 0,
          },
      ],
      'top': [
        for (final (i, p) in f.store.products.take(4).indexed)
          {
            ...p,
            'quantity': 9 - i * 2,
            'amount': (9 - i * 2) * (p['price'] as int),
          },
      ],
    };
    await page(t, SalesReportPage(store: f.store), '33-sales-report');
    await page(t, GuidePage(store: f.store), '36-guide');
    await t.tap(find.text('ขายสินค้า'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await preview(t, '36b-guide-open');
  });
}
