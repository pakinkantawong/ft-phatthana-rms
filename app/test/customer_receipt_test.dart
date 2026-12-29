// The customer's copy of a bill: the shop prints it on A4;
// the QR code the customer used to scan is gone.
import 'dart:async';

import 'package:dio/dio.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/ui/checkout.dart';

import 'helpers/fakes.dart' show Adapter;
import 'ui_flow_test.dart' show ShopFixture;

void main() {
  test('exchange deadline follows midnight in Bangkok', () {
    final bill = <String, dynamic>{'exchange_until': '2026-12-25'};
    String? status(String time) => exchangeTimeLeft(bill, DateTime.parse(time));
    expect(status('2026-12-24T16:59:59Z'), 'เหลือเวลาเปลี่ยนสินค้าอีก 1 วัน');
    expect(
      status('2026-12-24T17:00:00Z'),
      'วันนี้เป็นวันสุดท้ายที่เปลี่ยนสินค้าได้',
    );
    expect(status('2026-12-25T17:00:00Z'), 'พ้นกำหนดเปลี่ยนสินค้าแล้ว');
    bill['status'] = 'cancelled';
    expect(status('2026-12-24T17:00:00Z'), isNull);
  });
  testWidgets('receipt PDF rejects errors and retries', (t) async {
    final f = ShopFixture();
    addTearDown(f.store.dispose);
    final bill = {
      ...f.receipt,
      'uuid': '0f8fad5b-d9cb-469f-a165-70867728950e',
      'exchange_until': '2026-12-25',
      'exchanges': [
        {'number': 'EX-00003', 'date': '2026-12-19T04:30:00Z'},
      ],
    };
    t.view.physicalSize = const Size(360, 680);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: ReceiptPage(store: f.store, receipt: bill),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byKey(const Key('receipt-issuer')), findsNothing);
    expect(find.textContaining('เลขประจำตัวผู้เสียภาษี'), findsNothing);
    expect(find.text('ใบเสร็จรับเงิน'), findsNothing);
    expect(find.text('FT-00128'), findsOneWidget);
    expect(find.text('฿220'), findsOneWidget);
    expect(find.text('รับเงินสด ฿500 · ทอน ฿280'), findsOneWidget);
    expect(find.text('พนักงานขาย ${bill['actor']}'), findsOneWidget);
    expect(find.textContaining('เปลี่ยนสินค้า EX-00003'), findsOneWidget);
    expect(find.text('แสดงใบเสร็จให้ลูกค้า'), findsNothing);
    expect(find.text('ใส่ข้อมูลลูกค้า'), findsNothing);
    expect(find.byKey(const Key('receipt-customer')), findsNothing);
    final previous = saveReceiptFile;
    addTearDown(() => saveReceiptFile = previous);
    final saved = <String>[];
    saveReceiptFile = (bytes, name) async {
      saved.add(name);
      return true;
    };
    final pending = Completer<ResponseBody>();
    var requests = 0;
    f.store.api.httpClientAdapter = Adapter((request) async {
      expect(request.path, '/print/${bill['uuid']}/pdf');
      requests++;
      if (requests == 1) return ResponseBody.fromString('<html>', 200);
      return pending.future;
    });
    final button = find.byKey(const Key('receipt-pdf'));
    await t.tap(button);
    await t.pumpAndSettle();
    expect(saved, isEmpty);
    expect(find.textContaining('ไฟล์ใบเสร็จไม่ถูกต้อง'), findsOneWidget);
    await t.tap(button);
    await t.tap(button);
    await t.pump();
    expect(find.text('กำลังสร้างไฟล์…'), findsOneWidget);
    pending.complete(
      ResponseBody.fromString(
        '%PDF-1.7',
        200,
        headers: {
          'content-type': ['application/pdf'],
        },
      ),
    );
    await t.pumpAndSettle();
    expect(requests, 2);
    expect(saved, ['FT-00128.pdf']);
    // A bill not yet saved has nothing to print.
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: ReceiptPage(
          store: f.store,
          receipt: {...f.receipt}..remove('uuid'),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byKey(const Key('receipt-print')), findsNothing);
    expect(find.byKey(const Key('receipt-pdf')), findsNothing);
  });
}
