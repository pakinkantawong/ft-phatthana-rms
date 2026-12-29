import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/main.dart';
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/theme.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/products.dart';
import 'package:ft_rms/ui/checkout.dart';

import 'helpers/fakes.dart';

class ShopFixture {
  final writes = <RequestOptions>[];

  /// The shop's business day as the server reports it; null on an old server.
  Json? day;

  /// What the server says about transfers waiting (follow, review, adjustments).
  Json? transfers;
  final products = <Json>[
    {
      'id': 'SHIRT38',
      'model_id': 'SHIRT',
      'name': 'เสื้อนักเรียนชาย แขนสั้น',
      'color': 'ขาว',
      'size': '38',
      'barcode': '885012340038',
      'price': 22000,
      'threshold': 5,
      'box': 18,
      'shelf': 6,
    },
    {
      'id': 'SHIRT40',
      'model_id': 'SHIRT',
      'name': 'เสื้อนักเรียนชาย แขนสั้น',
      'color': 'ขาว',
      'size': '40',
      'barcode': '885012340040',
      'price': 22000,
      'threshold': 5,
      'box': 12,
      'shelf': 3,
    },
    {
      'id': 'SHIRT42',
      'model_id': 'SHIRT',
      'name': 'เสื้อนักเรียนชาย แขนสั้น',
      'color': 'ขาว',
      'size': '42',
      'barcode': '885012340042',
      'price': 22000,
      'threshold': 5,
      'box': 2,
      'shelf': 1,
    },
    {
      'id': 'PANTS',
      'model_id': 'PANTS',
      'name': 'กางเกงนักเรียนขาสั้น',
      'color': 'กรมท่า',
      'size': '28',
      'barcode': null,
      'price': 25000,
      'threshold': 5,
      'box': 20,
      'shelf': 9,
    },
    {
      'id': 'SKIRT',
      'model_id': 'SKIRT',
      'name': 'กระโปรงนักเรียน จีบรอบ',
      'color': 'กรมท่า',
      'size': 'M',
      'barcode': null,
      'price': 29000,
      'threshold': 5,
      'box': 20,
      'shelf': 4,
    },
  ];
  late final store = PosStore(
    vault: MemoryVault(),
    realtime: false,
    client: Dio()..httpClientAdapter = Adapter(handle),
  );
  Json receipt = {
    'id': 'FT-00128',
    'uuid': 'fixture',
    'date': DateTime.now().toUtc().toIso8601String(),
    'actor': 'สมศรี',
    'location': 'shelf',
    'method': 'เงินสด',
    'total': 22000,
    'received': 50000,
    'change': 28000,
    'lines': [
      {
        'id': 'SHIRT38',
        'name': 'เสื้อนักเรียนชาย แขนสั้น',
        'color': 'ขาว',
        'size': '38',
        'price': 22000,
        'qty': 1,
        'location': 'shelf',
        'left': 5,
      },
    ],
  };
  Future<ResponseBody> handle(RequestOptions r) async {
    if (r.path == '/api/auth/login') {
      return reply({
        'csrf_token': 'test-token',
        'user': {
          'id': 'test',
          'name': r.data['username'] == 'manager' ? 'วรวัฒน์' : 'สมศรี',
          'role': r.data['username'] == 'manager' ? 'manager' : 'staff',
        },
      });
    }
    if (r.path == '/api/state') {
      return reply({
        'day': ?day,
        'transfers': ?transfers,
        'products': products,
        'sales': [receipt],
        'movements': [
          {
            'type': 'รับเข้า',
            'sku': 'SHIRT38',
            'qty': 2,
            'location': 'box',
            'actor': 'สมศรี',
            'reference': 'test-ref',
            'date': receipt['date'],
          },
        ],
      });
    }
    if (r.path == '/api/reports/day') {
      return reply({
        'rows': [
          {'method': 'เงินสด', 'bills': 1, 'total': '22000'},
        ],
      });
    }
    if (r.path == '/api/stock/receipts') {
      writes.add(r);
      for (final i in r.data['items'] as List) {
        final p = products.firstWhere((p) => p['id'] == i['id']);
        p[i['location']] += i['quantity'] as int;
      }
      return reply({'ok': true, 'number': 'GR-00001'}, 201);
    }
    if (r.path == '/api/stock/transfers') {
      writes.add(r);
      final from = r.data['location'] as String;
      for (final i in r.data['items'] as List) {
        final p = products.firstWhere((p) => p['id'] == i['id']);
        p[from] -= i['quantity'] as int;
        p[from == 'box' ? 'shelf' : 'box'] += i['quantity'] as int;
      }
      return reply({'ok': true, 'number': 'TR-00001'});
    }
    if (r.path == '/api/products/batch') {
      writes.add(r);
      final rows = [
        for (final (i, v) in (r.data['variants'] as List).indexed)
          {
            'id': 'P000${i + 1}',
            'model_id': r.data['model_id'] ?? 'P0001',
            'name': r.data['name'],
            'category': r.data['category'],
            'color': v['color'],
            'size': v['size'],
            'price': r.data['price'],
            'threshold': r.data['threshold'],
            'box_threshold': r.data['box_threshold'],
            'barcodes': const [],
            'box': 0,
            'shelf': 0,
          },
      ];
      products.addAll(rows);
      return reply({'model_id': rows.first['model_id'], 'rows': rows}, 201);
    }
    if (r.path == '/api/products') {
      writes.add(r);
      products.add({
        ...Map<String, dynamic>.from(r.data),
        'box': 0,
        'shelf': 0,
      });
      return reply(r.data, 201);
    }
    if (r.path == '/api/reports/hourly') return reply({'rows': []});
    if (r.path == '/api/activity') {
      return reply({
        'rows': [
          {
            'id': '1',
            'kind': 'stock',
            'action': 'รับเข้า',
            'reference': 'test-ref',
            'details': {'sku': 'SHIRT38', 'qty': 2, 'location': 'box'},
            'actor': 'สมศรี',
            'date': receipt['date'],
          },
        ],
        'next': null,
      });
    }
    if (r.path == '/api/sales' && r.method == 'GET') {
      return reply({
        'rows': [receipt],
        'next': null,
      });
    }
    if (r.path == '/api/sales') {
      writes.add(r);
      return reply(receipt, 201);
    }
    throw StateError('Unexpected ${r.path}');
  }
}

final previewKey = GlobalKey();
Future<void> screen(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 844),
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(RepaintBoundary(key: previewKey, child: child));
  await tester.pumpAndSettle();
}

Future<void> preview(WidgetTester tester, String name) async {
  final destination = Platform.environment['UI_PREVIEWS'];
  if (destination == null) return;
  final boundary =
      previewKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await Directory(destination).create(recursive: true);
    await File('$destination/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
}

/// Loads the app's own font (and Material icons when UI_TEST_ICONS is set),
/// so previews and overflow checks match the phone.
Future<void> loadPreviewFonts() async {
  final sarabun = FontLoader('Sarabun');
  for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    sarabun.addFont(
      File('assets/fonts/Sarabun-$weight.ttf')
          .readAsBytes()
          .then((bytes) => ByteData.sublistView(bytes)),
    );
  }
  await sarabun.load();
  final looped = FontLoader('NotoSansThaiLooped');
  for (final weight in ['Regular', 'SemiBold', 'Bold']) {
    looped.addFont(
      File('assets/fonts/NotoSansThaiLooped-$weight.ttf')
          .readAsBytes()
          .then((bytes) => ByteData.sublistView(bytes)),
    );
  }
  await looped.load();
  final iconsPath = Platform.environment['UI_TEST_ICONS'];
  if (iconsPath != null) {
    final icons = await File(iconsPath).readAsBytes();
    final font = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons)));
    await font.load();
  }
}

void main() {
  setUpAll(loadPreviewFonts);
  testWidgets('small phones keep sales tabs and receipt actions usable', (
    t,
  ) async {
    final f = ShopFixture();
    addTearDown(f.store.dispose);
    await screen(t, PosApp(store: f.store), size: const Size(360, 720));
    await t.enterText(find.byKey(const Key('username')), '02');
    await t.enterText(find.byKey(const Key('password')), '482913');
    await t.tap(find.byKey(const Key('login')));
    await t.pumpAndSettle();
    for (final tab in ['ขายสินค้า', 'สต็อก', 'บิลขาย', 'งานร้าน']) {
      await t.tap(find.text(tab).last);
      await t.pumpAndSettle();
      await preview(t, 'mobile-$tab');
    }
    for (final width in [320.0, 360.0, 390.0]) {
      await screen(
        t,
        MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          theme: posTheme(),
          builder: readableText,
          home: ReceiptPage(store: f.store, receipt: f.receipt, justSold: true),
        ),
        size: Size(width, 680),
        scale: width == 320 ? 2 : 1,
      );
      for (final action in ['receipt-pdf', 'receipt-close']) {
        expect(find.byKey(Key(action)).hitTestable(), findsOneWidget);
      }
      await preview(t, 'mobile-receipt-${width.toInt()}');
    }
  });

  testWidgets(
    'reference-style login, staff home, stock variants and empty search',
    (tester) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      await screen(tester, PosApp(store: f.store));
      await preview(tester, '01-login');
      await tester.enterText(find.byKey(const Key('username')), '02');
      await tester.enterText(find.byKey(const Key('password')), '482913');
      await tester.tap(find.byKey(const Key('login')));
      await tester.pumpAndSettle();
      expect(find.textContaining('คุณสมศรี'), findsOneWidget);
      await preview(tester, '02-selling');
      await tester.tap(find.text('บิลขาย').last);
      await tester.pumpAndSettle();
      expect(find.text('FT-00128'), findsOneWidget);
      await preview(tester, '02b-bills');
      await tester.tap(find.text('สต็อก').last);
      await tester.pumpAndSettle();
      expect(find.text('เสื้อนักเรียนชาย แขนสั้น'), findsOneWidget);
      await preview(tester, '03-inventory');
      await tester.tap(find.text('เสื้อนักเรียนชาย แขนสั้น'));
      await tester.pumpAndSettle();
      expect(find.text('ไซซ์ 42'), findsOneWidget);
      // Staff may delete products; the price is the manager's.
      expect(find.byKey(const Key('edit-model')), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const Key('delete-model')),
        250,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.byKey(const Key('delete-model')), findsOneWidget);
      await preview(tester, '04-variants');
      await tester.scrollUntilVisible(
        find.text('ไซซ์ 42'),
        -250,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('ไซซ์ 42'));
      await tester.pumpAndSettle();
      expect(find.textContaining('เหลือทั้งร้าน'), findsOneWidget);
      await preview(tester, '05-sku');
      await tester.tap(find.byKey(const Key('page-back')).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('page-back')).last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('inventory-search')),
        'ไม่มีสินค้านี้',
      );
      await tester.pumpAndSettle();
      expect(find.text('ไม่พบ “ไม่มีสินค้านี้”'), findsOneWidget);
      await preview(tester, '06-empty-search');
      await tester.tap(find.text('ดูทั้งหมด'));
      await tester.pumpAndSettle();
      expect(find.text('เสื้อนักเรียนชาย แขนสั้น'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'receiving and moving one product send its place and the typed quantity',
    (tester) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      await tester.runAsync(() => f.store.login('staff', 'pw'));
      Future<void> open({required bool receive}) => screen(
        tester,
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: posTheme(),
          builder: readableText,
          home: BulkTransferPage(
            store: f.store,
            receive: receive,
            initialId: 'SHIRT42',
            initialSupplier: receive
                ? const {'id': 's-ts', 'code': 'TS', 'name': 'ผู้ขายทดสอบ'}
                : null,
          ),
        ),
      );
      final quantity = find.byKey(const Key('qty-SHIRT42'));
      final confirm = find.byKey(const Key('submit-bulk-transfer'));
      await open(receive: true);
      await tester.enterText(quantity, '6');
      // What one piece was bought for: 95 baht.
      await tester.enterText(find.byKey(const Key('cost-SHIRT42-box')), '95');
      await tester.pumpAndSettle();
      await preview(tester, '07-stock-receive');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(f.writes.single.path, '/api/stock/receipts');
      expect(f.writes.single.data, {
        'supplier_id': 's-ts',
        'items': [
          {
            'id': 'SHIRT42',
            'location': 'box',
            'quantity': 6,
            'unit_cost': 9500,
          },
        ],
      });
      expect(f.store.product('SHIRT42')['box'], 8);
      await tester.pumpWidget(const SizedBox.shrink());
      await open(receive: false);
      await tester.enterText(quantity, '99');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(find.text('กล่องมีแค่ 8 ชิ้น'), findsOneWidget);
      await tester.enterText(quantity, '2');
      await tester.pumpAndSettle();
      await preview(tester, '08-stock-transfer');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(f.writes.last.path, '/api/stock/transfers');
      expect(f.writes.last.data, {
        'items': [
          {'id': 'SHIRT42', 'quantity': 2},
        ],
        'location': 'box',
      });
      expect(f.store.product('SHIRT42')['box'], 6);
      expect(f.store.product('SHIRT42')['shelf'], 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'by QR a transfer to the shop is started; the receipt is saved as a picture',
    (tester) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      await tester.runAsync(() => f.store.login('staff', 'pw'));
      await screen(
        tester,
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: posTheme(),
          builder: readableText,
          home: CheckoutPage(
            store: f.store,
            cart: const {'SHIRT38': 1},
            location: 'shelf',
          ),
        ),
      );
      await tester.enterText(find.byKey(const Key('cash-received')), '500');
      await tester.pumpAndSettle();
      expect(find.text('฿280'), findsOneWidget);
      await preview(tester, '09-checkout');
      await tester.tap(find.text('สแกน QR'));
      await tester.pumpAndSettle();
      // Nothing to tick here: the slip is checked on the transfer page, and the bill follows.
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byKey(const Key('qr-panel')), findsOneWidget);
      expect(find.text('แสดง QR ร้านให้ลูกค้าโอน'), findsOneWidget);
      await preview(tester, '09b-checkout-qr');
      await tester.pumpWidget(const SizedBox.shrink());
      await screen(
        tester,
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: posTheme(),
          builder: readableText,
          home: ReceiptPage(store: f.store, receipt: f.receipt),
        ),
      );
      await preview(tester, '10-receipt');
      // Under the receipt, for the shop: what left the stock with this bill.
      await tester.scrollUntilVisible(
        find.byKey(const Key('stock-check')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('ตรวจของออกจากสต็อก'), findsOneWidget);
      expect(
        find.text(
          'เสื้อนักเรียนชาย แขนสั้น ขาว 38\nออกจากเชลฟ์ 1 ชิ้น · เหลือ 5 ชิ้น',
        ),
        findsOneWidget,
      );
      await preview(tester, '10b-receipt-stock-check');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'manager dashboard loads server totals and exposes manager tools',
    (tester) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      await tester.runAsync(() => f.store.login('manager', 'pw'));
      await screen(tester, PosApp(store: f.store));
      expect(find.textContaining('คุณวรวัฒน์'), findsOneWidget);
      await tester.tap(find.text('งานร้าน').last);
      await tester.pumpAndSettle();
      expect(find.text('ตรวจความถูกต้อง'), findsNothing);
      expect(find.text('ข้อความข้อมูลส่วนบุคคล'), findsNothing);
      expect(find.text('ปรับปรุงรอบที่ปิดแล้ว'), findsNothing);
      expect(find.text('เพิ่มเติม'), findsNothing);
      expect(
        tester.getTopLeft(find.text('งานของผู้จัดการ')).dy,
        lessThan(tester.getTopLeft(find.text('งานประจำวัน')).dy),
      );
      await preview(tester, '11-manager-hub');
      // Products are managed where they are listed: the stock tab.
      expect(find.text('จัดการสินค้า'), findsNothing);
      await tester.tap(find.text('สต็อก').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('add-product')), findsOneWidget);
      await preview(tester, '12-manage-products');
      await tester.tap(find.text('กางเกงนักเรียนขาสั้น'));
      await tester.pumpAndSettle();
      for (final key in ['edit-model', 'add-variant']) {
        expect(find.byKey(Key(key)), findsOneWidget, reason: key);
      }
      expect(find.byKey(const Key('change-photo')), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      await preview(tester, '12b-product-page');
      await tester.tap(find.byKey(const Key('page-back')).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('งานร้าน').last);
      await tester.pumpAndSettle();
      // Manager history is now at the top of the hub.
      await Scrollable.ensureVisible(
        tester.element(find.text('ประวัติรายการ')),
        alignment: 0.3,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ประวัติรายการ'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('รับเข้า · เสื้อนักเรียนชาย แขนสั้น ขาว 38'),
        findsOneWidget,
      );
      expect(find.text('ดูรายละเอียด'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'staff open both bulk stock forms from stock without a preset SKU',
    (tester) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      await tester.runAsync(() => f.store.login('staff', 'pw'));
      await screen(tester, PosApp(store: f.store));
      await tester.tap(find.text('สต็อก').last);
      await tester.pumpAndSettle();
      for (final key in ['receive-stock', 'transfer-stock']) {
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        final form = tester.widget<BulkTransferPage>(
          find.byType(BulkTransferPage),
        );
        expect(form.receive, key == 'receive-stock');
        expect(form.initialId, isNull);
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('staff hub shows non-duplicate jobs without expanding sections', (
    tester,
  ) async {
    final f = ShopFixture();
    addTearDown(f.store.dispose);
    await tester.runAsync(() => f.store.login('staff', 'pw'));
    await screen(tester, PosApp(store: f.store));
    await tester.tap(find.text('งานร้าน').last);
    await tester.pumpAndSettle();
    expect(find.text('รับสินค้าเข้า'), findsNothing);
    expect(find.text('ย้ายสินค้า'), findsNothing);
    expect(find.textContaining('สินค้าใกล้หมด'), findsNothing);
    for (final job in ['เปลี่ยนสินค้า', 'เงินลิ้นชักและปิดรอบ']) {
      expect(find.text(job), findsOneWidget, reason: job);
    }
    expect(find.text('ตรวจนับสินค้า'), findsOneWidget);
    expect(find.text('เคลมผู้ขาย'), findsOneWidget);
    await preview(tester, 'hub-simple-collapsed');
    await tester.ensureVisible(find.byKey(const Key('inventory-jobs')));

    for (final job in ['ตรวจนับสินค้า', 'เคลมผู้ขาย', 'ผู้ขาย']) {
      expect(find.text(job), findsOneWidget);
    }
    // Manager work never appears for staff.
    for (final hidden in [
      'รออนุมัติ',
      'บัญชีพนักงาน',
      'ประวัติรายการ',
      'รายงานยอดขาย',
      'ตรวจความถูกต้อง',
    ]) {
      expect(find.text(hidden), findsNothing, reason: hidden);
    }
    expect(find.text('ติดตามรายการโอน'), findsOneWidget);
    // The guide is for everyone, below the visible job groups.
    await tester.scrollUntilVisible(
      find.text('วิธีใช้แอป'),
      250,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('วิธีใช้แอป'), findsOneWidget);
    // Staff have no "more" group: transfers are with the everyday jobs.
    expect(find.byKey(const Key('more-jobs')), findsNothing);
    await preview(tester, '11b-staff-hub');
    await tester.scrollUntilVisible(
      find.text('ติดตามรายการโอน'),
      -250,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      tester.getTopLeft(find.text('ติดตามรายการโอน')).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('inventory-jobs'))).dy),
    );

    // Nobody records money by hand: no tile for it (owner, 2026-10-24).
    expect(find.text('เงินรับที่ยังไม่มีบิล'), findsNothing);
    expect(find.text('ติดตามรายการโอน'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'work waiting shows as a number on the shop tab from every page, and a new slip to check is said at once with a button to open it',
    (tester) async {
      final f = ShopFixture()
        ..transfers = {'qr': true, 'follow': 1, 'review': 0, 'adjustments': 0};
      addTearDown(f.store.dispose);
      await tester.runAsync(() => f.store.login('staff', 'pw'));
      await screen(tester, PosApp(store: f.store));
      // On the selling page: the shop tab carries the number.
      final badge = tester.widget<Badge>(find.byKey(const Key('hub-waiting')));
      expect(badge.isLabelVisible, isTrue);
      expect(
        find.descendant(
          of: find.byKey(const Key('hub-waiting')),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('slip-arrived')), findsNothing);
      // Another device attaches a slip: this one hears of it on its next refresh.
      f.transfers = {'qr': true, 'follow': 2, 'review': 1, 'adjustments': 0};
      await tester.runAsync(f.store.refresh);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('slip-arrived')), findsOneWidget);
      expect(
        find.text('มีสลิปใหม่รอตรวจ (รอตรวจทั้งหมด 1 รายการ)'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('hub-waiting')),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
      // The same count again is not news.
      await tester.runAsync(f.store.refresh);
      expect(f.store.slipArrivals.value, 1);
      // Nothing waiting: no number.
      f.transfers = {'qr': true, 'follow': 0, 'review': 0, 'adjustments': 0};
      await tester.runAsync(f.store.refresh);
      await tester.pump();
      expect(
        tester
            .widget<Badge>(find.byKey(const Key('hub-waiting')))
            .isLabelVisible,
        isFalse,
      );
      expect(f.store.slipArrivals.value, 1);
      // The notice goes by itself after ten seconds.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('slip-arrived')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('small phone layout and larger text remain navigable', (
    tester,
  ) async {
    final f = ShopFixture();
    addTearDown(f.store.dispose);
    await tester.runAsync(() => f.store.login('staff', 'pw'));
    await screen(
      tester,
      PosApp(store: f.store),
      size: const Size(360, 800),
      scale: 1.2,
    );
    for (final label in ['ขายสินค้า', 'สต็อก', 'บิลขาย', 'งานร้าน']) {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }
  });

  testWidgets('after 17:00 the shop goes on selling, for the next day', (
    tester,
  ) async {
    // 2 Oct, past 17:00: the system has closed that round and trades in 3 Oct.
    final f = ShopFixture()
      ..day = {
        'open': '2026-10-03',
        'today': '2026-10-02',
        'closes_at': '2026-10-03T10:00:00.000Z',
      };
    addTearDown(f.store.dispose);
    await tester.runAsync(() => f.store.login('staff', 'pw'));
    await screen(tester, PosApp(store: f.store));
    await tester.tap(find.text('ขายสินค้า').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('after-close-note')), findsOneWidget);
    expect(
      find.textContaining('นับเป็นยอดของวันที่ 3 ต.ค. 2569'),
      findsOneWidget,
    );
    expect(find.textContaining('เปิดวันขาย'), findsNothing);
    await preview(tester, '14c-selling-after-close');
    expect(f.writes, isEmpty);
    await tester.enterText(find.byType(TextField), 'SHIRT38');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('เพิ่ม SHIRT38'));
    await tester.tap(find.byTooltip('เพิ่ม SHIRT38'));
    await tester.pumpAndSettle();
    expect(find.text('ตะกร้า · 1 ชิ้น'), findsOneWidget);
  });

  testWidgets('sale and stock match unordered words on a single SKU', (
    tester,
  ) async {
    final f = ShopFixture();
    addTearDown(f.store.dispose);
    await tester.runAsync(() => f.store.login('staff', 'pw'));
    await screen(tester, PosApp(store: f.store));
    await tester.tap(find.text('ขายสินค้า').last);
    await tester.pumpAndSettle();
    const query = ' 38   ขาว เสื้อ ';
    await tester.enterText(find.byType(TextField), query);
    await tester.pumpAndSettle();
    expect(find.byTooltip('เพิ่ม SHIRT38'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'shirt38 40');
    await tester.pumpAndSettle();
    expect(find.text('ไม่พบสินค้า'), findsOneWidget);
    await tester.tap(find.text('สต็อก').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('inventory-search')), query);
    await tester.pumpAndSettle();
    expect(find.text('แสดง 1 รุ่น · 1 สี/ไซซ์'), findsOneWidget);
    expect(f.writes, isEmpty);
  });

  testWidgets('sale catalog adds to cart and opens location picker', (
    tester,
  ) async {
    final f = ShopFixture();
    addTearDown(f.store.dispose);
    await tester.runAsync(() => f.store.login('staff', 'pw'));
    await screen(tester, PosApp(store: f.store));
    await tester.tap(find.text('ขายสินค้า').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'SHIRT38');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('เพิ่ม SHIRT38'));
    await tester.tap(find.byTooltip('เพิ่ม SHIRT38'));
    await tester.pumpAndSettle();
    expect(find.text('ตะกร้า · 1 ชิ้น'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, 600));
    await tester.pumpAndSettle();
    await preview(tester, '14-selling');
    // Without a search the shirt is one card; its sizes are picked in a sheet.
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('เสื้อนักเรียนชาย แขนสั้น'), findsOneWidget);
    expect(find.text('3 สี/ไซซ์'), findsOneWidget);
    await tester.tap(find.text('เสื้อนักเรียนชาย แขนสั้น'));
    await tester.pumpAndSettle();
    await preview(tester, '15-size-picker');
    // Each size has its own − number +; nothing is added by touching the row.
    final plus = find.descendant(
      of: find.byKey(const Key('size-SHIRT40')),
      matching: find.byTooltip('เพิ่มจำนวน'),
    );
    await tester.tap(plus);
    await tester.pumpAndSettle();
    await tester.tap(plus);
    await tester.pumpAndSettle();
    await preview(tester, '15b-size-picker-chosen');
    await tester.tap(find.byKey(const Key('variant-done')));
    await tester.pumpAndSettle();
    expect(find.text('ตะกร้า · 3 ชิ้น'), findsOneWidget);
    // The cart opens from the bottom bar and can drop an item.
    await tester.tap(find.byKey(const Key('open-cart')));
    await tester.pumpAndSettle();
    expect(find.textContaining('สีขาว · ไซซ์ 40'), findsOneWidget);
    await tester.tap(find.byTooltip('ลดจำนวน').last);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(20, 60));
    await tester.pumpAndSettle();
    expect(find.text('ตะกร้า · 2 ชิ้น'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'sales come off the shelf; the box is shown and refills an empty shelf',
    (tester) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      // The trousers are all in the box: none on the shelf to sell.
      final pants = f.products.firstWhere((p) => p['id'] == 'PANTS');
      pants['shelf'] = 0;
      await tester.runAsync(() => f.store.login('staff', 'pw'));
      await screen(tester, PosApp(store: f.store));
      // No choice of place any more: the shelf is the only one.
      expect(find.byKey(const Key('pick-location')), findsNothing);
      expect(find.text('หยิบจากกล่อง'), findsNothing);

      await tester.enterText(find.byType(TextField), 'SHIRT38');
      await tester.pumpAndSettle();
      // Both counts are in sight; only the shelf is for sale.
      expect(find.textContaining('เชลฟ์เหลือ'), findsOneWidget);
      expect(find.textContaining('ในกล่อง'), findsOneWidget);
      await tester.tap(find.byTooltip('เพิ่ม SHIRT38'));
      await tester.pumpAndSettle();
      expect(find.text('ตะกร้า · 1 ชิ้น'), findsOneWidget);

      // An empty shelf with goods in the box offers the move, not a sale.
      await tester.enterText(find.byType(TextField), 'PANTS');
      await tester.pumpAndSettle();
      expect(find.textContaining('เชลฟ์หมด'), findsOneWidget);
      expect(
        find.text('ในกล่องมี ${pants['box']} ชิ้น ย้ายมาเชลฟ์ก่อนขาย'),
        findsOneWidget,
      );
      expect(find.byTooltip('เพิ่ม PANTS'), findsNothing);
      await preview(tester, '32-shelf-empty');
      await tester.tap(find.byKey(const Key('refill-PANTS')));
      await tester.pumpAndSettle();
      expect(find.text('ย้ายสินค้า'), findsWidgets);
      // The page holds a line that is not saved: leaving it asks first.
      await tester.tap(find.byKey(const Key('page-back')).last);
      await tester.pumpAndSettle();
      expect(find.text('ออกโดยไม่บันทึก?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('stay-on-page')));
      await tester.pumpAndSettle();
      expect(find.text('ย้ายสินค้า'), findsWidgets);
      await tester.tap(find.byKey(const Key('page-back')).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('leave-page')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('checkout')));
      await tester.pumpAndSettle();
      expect(find.textContaining('หยิบจากเชลฟ์'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('cash-received')), '500');
      await tester.tap(find.byKey(const Key('confirm-sale')));
      await tester.pumpAndSettle();
      final body = f.writes.single.data as Map;
      expect(body['cart'], {'SHIRT38': 1});
      expect(body['location'], 'shelf');
      expect(body.containsKey('locations'), false);
    },
  );

  testWidgets(
    'a new product takes a name, a price and its sizes; codes come from the server',
    (tester) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      await tester.runAsync(() => f.store.login('manager', 'pw'));
      await screen(
        tester,
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: posTheme(),
          builder: readableText,
          home: ProductFormPage(store: f.store),
        ),
      );
      final save = find.byKey(const Key('save-product'));
      // Nothing is sent until there is a name, a price and at least one size.
      await tester.tap(save);
      await tester.pumpAndSettle();
      // Said at the field and above the save button.
      expect(find.text('ใส่ชื่อสินค้า'), findsNWidgets(2));
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('product-name')))
            .decoration!
            .errorText,
        'ใส่ชื่อสินค้า',
      );
      await tester.enterText(
        find.byKey(const Key('product-name')),
        'เสื้อกีฬา',
      );
      await tester.enterText(find.byKey(const Key('product-price')), '250.50');
      await tester.enterText(find.byKey(const Key('product-color')), 'น้ำเงิน');
      for (final size in ['M', 'L']) {
        await tester.ensureVisible(find.byKey(Key('size-chip-$size')));
        await tester.tap(find.byKey(Key('size-chip-$size')));
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.byKey(const Key('other-size')));
      await tester.enterText(find.byKey(const Key('other-size')), '36');
      await tester.pumpAndSettle();
      await preview(tester, '17-product-create');
      // The size still in the field is saved too, so the button counts it.
      expect(find.text('บันทึก 3 ไซซ์'), findsOneWidget);
      expect(
        find.text('ไซซ์ 36 ที่พิมพ์ค้างไว้จะถูกบันทึกด้วย'),
        findsOneWidget,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(f.writes.single.path, '/api/products/batch');
      expect(f.writes.single.data, {
        'name': 'เสื้อกีฬา',
        'price': 25050,
        'threshold': 3,
        'box_threshold': 3,
        'variants': [
          {'color': 'น้ำเงิน', 'size': 'M'},
          {'color': 'น้ำเงิน', 'size': 'L'},
          {'color': 'น้ำเงิน', 'size': '36'},
        ],
      });
      expect(f.writes.single.headers['Idempotency-Key'], isNotEmpty);
      expect(f.store.product('P0003')['size'], '36');
      expect(f.store.product('P0001')['box'], 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a product without sizes takes a name and a price, and can go in a category',
    (tester) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      await tester.runAsync(() => f.store.login('manager', 'pw'));
      await screen(
        tester,
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: posTheme(),
          builder: readableText,
          home: ProductFormPage(store: f.store),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('product-name')),
        'ลูกฟุตบอล เบอร์ 5',
      );
      await tester.enterText(find.byKey(const Key('product-price')), '350');
      await tester.tap(find.text('ไม่มีไซซ์'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('new-category')));
      await tester.tap(find.byKey(const Key('new-category')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('category-name')),
        'อุปกรณ์กีฬา',
      );
      await preview(tester, '17g-new-category');
      await tester.tap(find.byKey(const Key('category-ok')));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pumpAndSettle();
      await preview(tester, '17f-product-no-size');
      expect(find.text('บันทึกสินค้า'), findsOneWidget);
      await tester.tap(find.byKey(const Key('save-product')));
      await tester.pumpAndSettle();
      expect(f.writes.single.data, {
        'name': 'ลูกฟุตบอล เบอร์ 5',
        'price': 35000,
        'threshold': 3,
        'box_threshold': 3,
        'category': 'อุปกรณ์กีฬา',
        'variants': [
          {'color': '', 'size': ''},
        ],
      });
      expect(f.store.categories, ['อุปกรณ์กีฬา']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'categories narrow the selling and stock lists; a plain product sells in one tap',
    (tester) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      for (final p in f.products) {
        p['category'] = 'ชุดนักเรียน';
      }
      f.products.add({
        'id': 'P0100',
        'model_id': 'P0100',
        'name': 'ลูกฟุตบอล เบอร์ 5',
        'color': '',
        'size': '',
        'category': 'อุปกรณ์กีฬา',
        'barcode': null,
        'price': 35000,
        'threshold': 2,
        'box': 4,
        'shelf': 3,
      });
      await tester.runAsync(() => f.store.login('staff', 'pw'));
      await screen(tester, PosApp(store: f.store));
      await tester.tap(find.text('ขายสินค้า').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('category-all')), findsOneWidget);
      await tester.tap(find.byKey(const Key('category-อุปกรณ์กีฬา')));
      await tester.pumpAndSettle();
      expect(find.text('ลูกฟุตบอล เบอร์ 5'), findsOneWidget);
      expect(find.text('เสื้อนักเรียนชาย แขนสั้น'), findsNothing);
      // No size to choose: the button adds it straight away.
      await tester.tap(find.byTooltip('เพิ่ม P0100'));
      await tester.pumpAndSettle();
      expect(find.text('ตะกร้า · 1 ชิ้น'), findsOneWidget);
      await preview(tester, '14b-selling-category');
      await tester.tap(find.byKey(const Key('open-cart')));
      await tester.pumpAndSettle();
      // The line has a name and a price, and no empty colour or size.
      expect(find.text(baht(35000)), findsWidgets);
      expect(find.textContaining(' / '), findsNothing);
      await tester.tap(find.byKey(const Key('cart-done')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('category-ชุดนักเรียน')));
      await tester.pumpAndSettle();
      expect(find.text('ลูกฟุตบอล เบอร์ 5'), findsNothing);
      expect(find.text('เสื้อนักเรียนชาย แขนสั้น'), findsOneWidget);
      // On phones inventory categories open in a sheet.
      await tester.tap(find.text('สต็อก').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('filter-หมวดสินค้า')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('อุปกรณ์กีฬา').last);
      await tester.pumpAndSettle();
      expect(find.text('ลูกฟุตบอล เบอร์ 5'), findsOneWidget);
      expect(find.text('กางเกงนักเรียนขาสั้น'), findsNothing);
      await preview(tester, '03b-inventory-category');
      expect(tester.takeException(), isNull);
    },
  );
}
