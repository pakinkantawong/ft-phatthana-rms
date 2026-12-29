import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/main.dart';
import 'package:ft_rms/ui/checkout.dart';
import 'package:ft_rms/store.dart';

import 'helpers/fakes.dart';

void main() {
  testWidgets('login, cash checkout, receipt, history and logout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var remaining = 3;
    final receipts = <Json>[];
    final writes = <RequestOptions>[];
    final store = PosStore(
      vault: MemoryVault(),
      realtime: false,
      client: Dio()
        ..httpClientAdapter = Adapter((request) async {
          switch (request.path) {
            case '/api/auth/login':
              return reply({'csrf_token': 'test-token', 'user': user});
            case '/print/test-receipt/pdf':
              expect(request.method, 'GET');
              expect(request.headers['X-CSRF-Token'], 'test-token');
              return ResponseBody.fromString(
                '%PDF-1.7',
                200,
                headers: {
                  'content-type': ['application/pdf'],
                },
              );
            case '/api/state':
              return reply({
                'products': [
                  {
                    'id': 'SKU1',
                    'name': 'เสื้อนักเรียน',
                    'color': 'ขาว',
                    'size': 'M',
                    'barcode': 'SKU1',
                    'price': 18000,
                    'threshold': 2,
                    'box': 10,
                    'shelf': remaining,
                  },
                ],
                'sales': receipts,
                'movements': [],
              });
            case '/api/sales':
              if (request.method == 'GET') {
                return reply({'rows': receipts, 'next': null});
              }
              writes.add(request);
              remaining--;
              final receipt = <String, dynamic>{
                'id': 'FT-00001',
                'uuid': 'test-receipt',
                'date': DateTime.now().toIso8601String(),
                'actor': 'พนักงาน',
                'location': 'shelf',
                'method': 'เงินสด',
                'total': 18000,
                'received': 20000,
                'change': 2000,
                'lines': [
                  {
                    'id': 'SKU1',
                    'name': 'เสื้อนักเรียน',
                    'color': 'ขาว',
                    'size': 'M',
                    'price': 18000,
                    'qty': 1,
                  },
                ],
              };
              receipts.add(receipt);
              return reply(receipt, 201);
            case '/api/auth/logout':
              return reply({'ok': true});
            default:
              throw StateError('Unexpected request: ${request.path}');
          }
        }),
    );
    addTearDown(store.dispose);
    await tester.pumpWidget(PosApp(store: store));
    await tester.enterText(find.byKey(const Key('username')), '02');
    await tester.enterText(find.byKey(const Key('password')), '482913');
    await tester.tap(find.byKey(const Key('login')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ขายสินค้า').last);
    expect(find.text('ยังไม่ได้เลือกสินค้า'), findsOneWidget);
    expect(find.text('฿0'), findsNothing);
    expect(find.textContaining('ในกล่อง 0'), findsNothing);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('เพิ่ม SKU1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('checkout')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'เงินที่รับ (บาท)'),
      '200.00',
    );
    await tester.tap(find.text('ยืนยันขาย'));
    await tester.tap(find.text('ยืนยันขาย'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(writes, hasLength(1));
    expect(writes.single.data['cart'], {'SKU1': 1});
    expect(writes.single.data['received'], 20000);
    expect(writes.single.data['location'], 'shelf');
    expect(writes.single.headers['Idempotency-Key'], isNotEmpty);
    expect(find.text('FT-00001'), findsOneWidget);
    expect(store.product('SKU1')['shelf'], 2);
    expect(store.pending, isNull);
    // The receipt says the sale is done, shows the change, and leads back to selling.
    expect(find.text('ขายสำเร็จ'), findsOneWidget);
    expect(find.textContaining('บันทึกการขายแล้ว'), findsNothing);
    expect(find.text('ทอนเงิน ฿20'), findsOneWidget);
    expect(find.text('กลับไปขายสินค้า'), findsOneWidget);
    await tester.tap(find.byKey(const Key('receipt-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('บิลขาย').last);
    await tester.pumpAndSettle();
    expect(find.text('FT-00001'), findsOneWidget);
    final previous = saveReceiptFile;
    addTearDown(() => saveReceiptFile = previous);
    final saved = <String>[];
    saveReceiptFile = (bytes, name) async {
      expect(String.fromCharCodes(bytes), '%PDF-1.7');
      saved.add(name);
      return true;
    };
    await tester.ensureVisible(find.text('สร้างไฟล์ใบเสร็จ PDF'));
    await tester.tap(find.text('สร้างไฟล์ใบเสร็จ PDF'));
    await tester.pumpAndSettle();
    expect(saved, ['FT-00001.pdf']);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(writes, hasLength(1));
    // Signing out lives at the end of the shop hub, away from the refresh button.
    await tester.tap(find.text('งานร้าน').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ออกจากระบบ'),
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('hub')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ออกจากระบบ'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('login')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'money input keeps satang exact and rejects invalid payment formats',
    () {
      expect(parseMoney('180'), 18000);
      expect(parseMoney(' 180.50 '), 18050);
      expect(parseMoney('0.01'), 1);
      // Thousands may be written with commas, as on a banknote count.
      expect(parseMoney('1,000'), 100000);
      expect(parseMoney('12,345.50'), 1234550);
      for (final input in [
        '',
        '-1',
        '1.001',
        'abc',
        '1,00',
        '1,0000',
        ',100',
        '1e3',
      ]) {
        expect(parseMoney(input), isNull, reason: input);
      }
      expect(money(18050), '180.50');
    },
  );
}
