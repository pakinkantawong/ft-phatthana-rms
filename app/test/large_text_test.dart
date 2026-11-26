import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/main.dart';
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/products.dart';
import 'package:ft_rms/ui/theme.dart';

import 'helpers/fakes.dart';
import 'ui_flow_test.dart' show ShopFixture, loadPreviewFonts, preview, screen;

// The shop's phone (Xiaomi 12) is about 393 dp wide. The app follows the phone's
// text size up to 200%: every screen must lay out there without overflowing.
const phone = Size(393, 873);
const fontScale = 2.0;

/// A shop that looks like the phone run: many low-stock SKUs, four-digit
/// totals and sales in the current hour.
class BusyShop extends ShopFixture {
  BusyShop() {
    products
      ..clear()
      ..addAll([
        for (var i = 1; i <= 24; i++)
          {
            'id': 'WW${i.toString().padLeft(3, '0')}',
            'model_id': 'WW${i.toString().padLeft(3, '0')}',
            'name': i <= 8
                ? 'เสื้อนักเรียน'
                : i <= 16
                ? 'กางเกงนักเรียน'
                : 'กระโปรงนักเรียน',
            // Some gear has neither colour nor size.
            'color': i > 20 ? '' : (i.isEven ? 'กรมท่า' : 'ขาว'),
            'size': i > 20 ? '' : ['S', 'M', 'L', 'XL'][i % 4],
            'category': i <= 8
                ? 'ชุดนักเรียนชาย'
                : i <= 16
                ? 'ชุดนักเรียนหญิง'
                : 'อุปกรณ์กีฬาและเครื่องเขียน',
            'barcode': null,
            'price': i <= 8 ? 18000 : 25000,
            'threshold': 12,
            'box_threshold': 130,
            'box': 110 + i,
            'shelf': i % 7,
          },
      ]);
    receipt = {
      ...receipt,
      'id': 'FT-00008',
      'total': 1234500,
      'actor': 'พนักงาน',
    };
  }

  @override
  Future<ResponseBody> handle(RequestOptions r) async {
    if (r.path == '/api/reports/day') {
      return reply({
        'rows': [
          {'method': 'เงินสด', 'bills': 18, 'total': '1234500'},
          {'method': 'พร้อมเพย์', 'bills': 9, 'total': '987650'},
        ],
      });
    }
    if (r.path == '/api/reports/hourly') {
      return reply({
        'rows': [
          for (final hour in [9, 13, 17, 20])
            {'hour': hour, 'method': 'เงินสด', 'total': '${hour * 10000}'},
          {'hour': 17, 'method': 'พร้อมเพย์', 'total': '250000'},
        ],
      });
    }
    return super.handle(r);
  }
}

/// Pages that list earlier requests get an empty list instead of an error.
class QuietShop extends ShopFixture {
  @override
  Future<ResponseBody> handle(RequestOptions r) async =>
      r.path == '/api/exchanges' ? reply({'rows': []}) : super.handle(r);
}

void main() {
  setUpAll(loadPreviewFonts);

  /// Collects layout errors with the widget that caused them, instead of
  /// stopping at the first one.
  Future<List<String>> collect(Future<void> Function() body) async {
    final errors = <String>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.toString();
      final where = RegExp(r'(\w+:file:///\S+)')
          .firstMatch(text)
          ?.group(1)
          ?.split('/')
          .last;
      errors.add('${details.exceptionAsString().split('\n').first} @ $where');
    };
    try {
      await body();
    } finally {
      FlutterError.onError = previous;
    }
    return errors;
  }

  for (final role in ['manager', 'staff']) {
    testWidgets('main tabs fit a large-font phone for $role', (tester) async {
      final f = BusyShop();
      addTearDown(f.store.dispose);
      await tester.runAsync(() => f.store.login(role, 'pw'));
      final errors = await collect(() async {
        await screen(
          tester,
          PosApp(store: f.store),
          size: phone,
          scale: fontScale,
        );
        for (final tab in ['สต็อก', 'บิลขาย', 'งานร้าน', 'ขายสินค้า']) {
          await tester.tap(find.text(tab).last);
          await tester.pumpAndSettle();
          if (role == 'staff') await preview(tester, 'large-200-$tab');
        }
        await tester.tap(find.text('งานร้าน').last);
        await tester.pumpAndSettle();
        await tester.drag(find.byKey(const Key('hub')), const Offset(0, -3000));
        await tester.pumpAndSettle();
      });
      expect(errors, isEmpty, reason: errors.join('\n'));
    });
  }

  testWidgets('inner pages fit a large-font phone', (tester) async {
    final f = QuietShop();
    addTearDown(f.store.dispose);
    for (final p in f.products) {
      p['category'] = 'ชุดนักเรียนและชุดพละ';
    }
    f.products.add({
      'id': 'BALL',
      'model_id': 'BALL',
      'name': 'ลูกฟุตบอลหนังเย็บ เบอร์ 5',
      'color': '',
      'size': '',
      'category': 'อุปกรณ์กีฬาและเครื่องเขียน',
      'barcode': null,
      'price': 35000,
      'threshold': 5,
      'box_threshold': 5,
      'box': 2,
      'shelf': 1,
    });
    await tester.runAsync(() => f.store.login('manager', 'pw'));
    final shirt = f.products.first;
    final ball = f.products.last;
    final pages = <String, Widget>{
      'login': PosApp(store: ShopFixture().store),
      'checkout': CheckoutPage(
        store: f.store,
        cart: const {'SHIRT38': 1},
        location: 'shelf',
      ),
      'receipt': ReceiptPage(store: f.store, receipt: f.receipt),
      'receive': BulkTransferPage(
        store: f.store,
        receive: true,
        initialId: 'SHIRT42',
      ),
      'transfer': BulkTransferPage(store: f.store, initialId: 'SHIRT42'),
      'bulk transfer': BulkTransferPage(store: f.store),
      'bulk receive': BulkTransferPage(store: f.store, receive: true),
      'sku': SkuPage(store: f.store, id: 'SHIRT42'),
      'low stock': LowStockPage(store: f.store),
      'low stock box': LowStockPage(store: f.store, initial: 'box'),
      'product form': ProductFormPage(store: f.store),
      'product page': ProductPage(store: f.store, modelId: 'SHIRT'),
      'model edit': ModelEditPage(store: f.store, modelId: 'SHIRT'),
      'sku edit': SkuEditPage(store: f.store, product: shirt),
      'plain product page': ProductPage(store: f.store, modelId: 'BALL'),
      'plain sku': SkuPage(store: f.store, id: 'BALL'),
      'plain sku edit': SkuEditPage(store: f.store, product: ball),
      'add colour to plain': ProductFormPage(store: f.store, model: ball),
      'count start': CountStartPage(store: f.store),
      'count': CountPage(
        store: f.store,
        count: {
          'id': 'k1',
          'number': 'SC-00001',
          'location': 'shelf',
          'status': 'counting',
          'created_by': 'test',
          'created_name': 'วรวัฒน์',
          'created_at': '2026-09-28T03:00:00Z',
          'items': [
            for (final p in f.products.take(3))
              {...p, 'system': p['shelf'], 'counted': null},
          ],
        },
      ),
      'exchange': ExchangePage(store: f.store),
      'exchange goods': ExchangeGoodsPage(
        store: f.store,
        exchange: {
          'document': 'EX-00001',
          'return_value_total': shirt['price'],
          'goods': [
            {'id': shirt['id'], 'quantity': 1},
          ],
        },
      ),
    };
    final failures = <String>[];
    for (final entry in pages.entries) {
      final errors = await collect(() async {
        await screen(
          tester,
          entry.value is PosApp
              ? entry.value
              : MaterialApp(
                  theme: posTheme(),
                  builder: readableText,
                  home: entry.value,
                ),
          size: phone,
          scale: fontScale,
        );
      });
      failures.addAll(errors.map((e) => '${entry.key}: $e'));
      await tester.pumpWidget(const SizedBox.shrink());
    }
    expect(failures, isEmpty, reason: failures.join('\n'));
  });
}
