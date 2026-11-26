import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/admin.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/products.dart';
import 'package:ft_rms/ui/reports.dart';

import 'helpers/fakes.dart';

const sku = <String, dynamic>{
  'id': 'A',
  'model_id': 'MODEL',
  'name': 'Shirt',
  'color': 'White',
  'size': 'M',
  'unit': 'piece',
  'barcodes': ['shared', 'extra'],
  'price': 12550,
  'threshold': 5,
  'box': 7,
  'shelf': 3,
  'version': 2,
};
PosStore fixture(Future<ResponseBody> Function(RequestOptions) handler) {
  final s = PosStore(
    vault: MemoryVault(),
    realtime: false,
    client: Dio()..httpClientAdapter = Adapter(handler),
  );
  s.user = {'id': 'manager', 'role': 'manager', 'name': 'Manager'};
  s.online = true;
  s.data = {
    'products': [Map<String, dynamic>.from(sku)],
    'sales': [],
    'movements': [],
  };
  addTearDown(s.dispose);
  return s;
}

Future<void> screen(WidgetTester t, Widget child) async {
  t.view.physicalSize = const Size(1080, 2200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(MaterialApp(home: child));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('variants use model identity even when display names match', (
    t,
  ) async {
    final s = fixture((r) async => reply({}));
    s.data['products'] = [
      {...sku},
      {...sku, 'id': 'B', 'model_id': 'OTHER', 'size': 'XL'},
    ];
    await screen(t, ProductPage(store: s, modelId: 'MODEL'));
    expect(find.text('ไซซ์ M'), findsOneWidget);
    expect(find.text('ไซซ์ XL'), findsNothing);
  });

  testWidgets(
    'edit SKU sends version and price in satang without changing stock',
    (t) async {
      RequestOptions? write;
      final s = fixture((r) async {
        write = r;
        return reply({...sku, ...r.data});
      });
      await screen(t, SkuEditPage(store: s, product: sku));
      await t.enterText(find.byKey(const Key('sku-price')), '199.75');
      await t.enterText(find.byKey(const Key('sku-threshold')), '0');
      await t.tap(find.byKey(const Key('save-sku')));
      await t.pumpAndSettle();
      expect(write!.path, '/api/products/A/update');
      expect(write!.data['version'], 2);
      expect(write!.data['price'], 19975);
      expect(write!.data['threshold'], 0);
      expect(write!.data.containsKey('barcodes'), isFalse);
      expect(write!.data.containsKey('box'), false);
    },
  );
  testWidgets('account form creates staff with explicit role', (t) async {
    RequestOptions? write;
    final s = fixture((r) async {
      write = r;
      return reply({'id': 'new'});
    });
    await screen(t, UserEditor(store: s));
    await t.enterText(find.byKey(const Key('user-username')), '08');
    await t.enterText(find.byKey(const Key('user-name')), 'Staff Two');
    await t.enterText(find.byKey(const Key('user-password')), '482913');
    await t.tap(find.text('บันทึกบัญชี'));
    await t.pumpAndSettle();
    expect(write!.path, '/api/users');
    expect(write!.data['role'], 'staff');
    expect(write!.data['active'], true);
  });
  testWidgets('SKU detail names the code on the shop labels', (t) async {
    final s = fixture((r) async => reply({}));
    await screen(t, SkuPage(store: s, id: 'A'));
    await t.ensureVisible(find.byKey(const Key('sku-more')));
    await t.tap(find.byKey(const Key('sku-more')));
    await t.pumpAndSettle();
    // The shop's own labels carry the product code: no factory barcode.
    expect(find.text('ป้ายบาร์โค้ดและคิวอาร์ของร้านใช้รหัสสินค้านี้'), findsOneWidget);
    expect(find.textContaining('บาร์โค้ดจากโรงงาน'), findsNothing);
  });
  testWidgets('history fetches next cursor and search resets page', (t) async {
    final calls = <RequestOptions>[];
    final s = fixture((r) async {
      calls.add(r);
      return reply({
        'rows': [
          {
            'id': r.queryParameters['before'] == null ? 'FT-00101' : 'FT-00100',
            'date': '2026-09-27T01:00:00Z',
            'actor': 'Staff',
            'method': 'เงินสด',
            'total': 100,
          },
        ],
        'next': r.queryParameters['before'] == null ? '101' : null,
      });
    });
    await screen(t, Scaffold(body: HistoryView(store: s)));
    await t.tap(find.text('ดูบิลก่อนหน้า'));
    await t.pumpAndSettle();
    expect(calls.last.queryParameters['before'], '101');
    expect(find.text('FT-00100'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Staff');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(calls.last.queryParameters['q'], 'Staff');
    expect(calls.last.queryParameters.containsKey('before'), false);
  });
}
