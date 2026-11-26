import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/app.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/labels.dart';
import 'package:ft_rms/ui/scanner.dart';
import 'package:ft_rms/ui/theme.dart';

import 'v2_test.dart' show Fake, show;

void main() {
  test('a label says which product it is, and whether it is a box\'s', () {
    // The shop's shelf barcode and a factory barcode carry the bare code.
    expect(readLabel(' LG-L105-M '), (code: 'LG-L105-M', place: 'shelf'));
    expect(readLabel('8850123456789'), (code: '8850123456789', place: 'shelf'));
    // The box's QR code says so in front of the same code.
    expect(readLabel('BOX:LG-L105-M'), (code: 'LG-L105-M', place: 'box'));
    expect(readLabel('box: LG-L105-M'), (code: 'LG-L105-M', place: 'box'));
    // The bare word is not a label of anything.
    expect(readLabel('BOX:'), (code: 'BOX:', place: 'shelf'));
  });

  testWidgets(
    'the label file: products are found by typing, one kind per file, and the file is handed over as a PDF',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      ({Uint8List bytes, String name})? handed;
      final download = saveLabelFile;
      saveLabelFile = (bytes, name) async {
        handed = (bytes: bytes, name: name);
        return true;
      };
      addTearDown(() => saveLabelFile = download);
      f.routes['/api/labels'] = (_) => ResponseBody.fromBytes(
        [0x25, 0x50, 0x44, 0x46, 0x2d],
        200,
        headers: {
          Headers.contentTypeHeader: ['application/pdf'],
        },
      );
      await show(t, LabelsPage(store: f.store));
      String? why() => find.byKey(const Key('why-not')).evaluate().isEmpty
          ? null
          : t.widget<Text>(find.byKey(const Key('why-not'))).data;
      bool canExport() =>
          t
              .widget<ButtonStyleButton>(find.byKey(const Key('export-labels')))
              .onPressed !=
          null;
      // Thousands of products: nothing is listed until something is typed.
      expect(find.byKey(const Key('labels-empty')), findsOneWidget);
      expect(find.byKey(const Key('labels-A')), findsNothing);
      expect(why(), contains('ค้นหาสินค้า'));
      expect(canExport(), isFalse);
      await t.enterText(find.byKey(const Key('labels-search')), 'ไม่มีของนี้');
      await t.pumpAndSettle();
      expect(find.text('ไม่พบสินค้าที่ค้นหา'), findsOneWidget);
      await t.enterText(find.byKey(const Key('labels-search')), 'shirt');
      await t.pumpAndSettle();
      expect(find.byKey(const Key('labels-A')), findsOneWidget);
      expect(find.textContaining('รหัส A'), findsOneWidget);
      // Two labels of A, one of B.
      await t.enterText(find.byKey(const Key('labels-A')), '2');
      await t.enterText(find.byKey(const Key('labels-B')), '1');
      await t.pumpAndSettle();
      expect(find.text('สร้างไฟล์ป้ายเชลฟ์ 3 ป้าย'), findsOneWidget);
      expect(why(), isNull);
      // With the search cleared, what was chosen stays in sight.
      await t.enterText(find.byKey(const Key('labels-search')), '');
      await t.pumpAndSettle();
      expect(find.text('สินค้าที่เลือกไว้'), findsOneWidget);
      expect(find.byKey(const Key('labels-A')), findsOneWidget);
      expect(find.byKey(const Key('labels-C')), findsNothing);
      // A number the file cannot hold is an error, not a zero.
      await t.enterText(find.byKey(const Key('labels-B')), '5000');
      await t.pumpAndSettle();
      expect(find.byKey(const Key('labels-error-B')), findsOneWidget);
      expect(why(), contains('แก้จำนวนป้ายที่กรอกผิดก่อน'));
      expect(canExport(), isFalse);
      await t.enterText(find.byKey(const Key('labels-B')), '1');
      await t.pumpAndSettle();
      // The box's kind is a QR code, for stock work.
      await t.tap(find.byKey(const Key('labels-kind-box')));
      await t.pumpAndSettle();
      expect(find.text('สร้างไฟล์ป้ายกล่อง 3 ป้าย'), findsOneWidget);
      expect(find.textContaining('ใช้กับงานสต็อก ไม่ใช้ขาย'), findsOneWidget);
      await t.tap(find.byKey(const Key('export-labels')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/labels');
      expect(f.posts.single.data, {
        'items': [
          {'id': 'A', 'count': 2},
          {'id': 'B', 'count': 1},
        ],
        'place': 'box',
        'price': true,
      });
      expect(handed!.name, 'labels-box-qr.pdf');
      expect(String.fromCharCodes(handed!.bytes), '%PDF-');
      // The other kind is another file.
      await t.tap(find.byKey(const Key('labels-kind-shelf')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('export-labels')));
      await t.pumpAndSettle();
      expect((f.posts.last.data as Map)['place'], 'shelf');
      expect(handed!.name, 'labels-shelf-barcode.pdf');
    },
  );

  testWidgets(
    'labels by what the shop holds, for a whole company found by typing; a price not confirmed is not printed',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      f.routes['/api/labels'] = (_) =>
          ResponseBody.fromBytes([37, 80, 68, 70, 45], 200);
      saveLabelFile = (bytes, name) async => true;
      for (final p in f.store.products) {
        p['supplier'] = p['id'] == 'C' ? 'อีกบริษัท' : 'BCS สปอร์ต';
      }
      // D: 3 in the box, none on the shelf; its price waits for the manager.
      final d = f.store.products.firstWhere((p) => p['id'] == 'D');
      d['shelf'] = 0;
      d['box'] = 3;
      d['price_confirmed'] = false;
      await show(t, LabelsPage(store: f.store));
      await t.enterText(find.byKey(const Key('labels-search')), 'BCS');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('labels-fill-stock')));
      await t.pumpAndSettle();
      // A piece label for every piece, shelf and box: A, B 10 each, D 3.
      expect(find.text('สร้างไฟล์ป้ายเชลฟ์ 23 ป้าย'), findsOneWidget);
      await t.tap(find.byKey(const Key('export-labels')), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      expect(find.textContaining('ยังไม่ยืนยันราคา'), findsWidgets);
      // Without the price, the label can be made now.
      await t.tap(find.byKey(const Key('labels-price')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('export-labels')));
      await t.pumpAndSettle();
      expect((f.posts.single.data as Map)['price'], false);
      expect((f.posts.single.data as Map)['items'], [
        {'id': 'A', 'count': 10},
        {'id': 'B', 'count': 10},
        {'id': 'D', 'count': 3},
      ]);
    },
  );

  testWidgets(
    'at the till a shelf barcode adds the product; a box label is not sold from and leads to moving the goods',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      var label = 'BOX:A';
      scanOverride = (_) async => label;
      addTearDown(() => scanOverride = null);
      await show(t, PosApp(store: f.store));
      String result() => t
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const Key('scan-result')),
              matching: find.byType(Text),
            ),
          )
          .map((w) => w.data)
          .join(' ');
      Future<void> scan() async {
        await t.tap(find.text('สแกน').first);
        await t.pumpAndSettle();
      }

      // The box's QR code: said plainly, nothing added.
      await scan();
      expect(find.byKey(const Key('box-label')), findsOneWidget);
      expect(find.textContaining('ร้านขายจากเชลฟ์เท่านั้น'), findsOneWidget);
      expect(find.textContaining('ในกล่องมี 5 ชิ้น'), findsOneWidget);
      await t.tap(find.byKey(const Key('box-label-back')));
      await t.pumpAndSettle();
      expect(result(), contains('ป้ายกล่อง ยังไม่ได้เพิ่มในบิล'));
      expect(find.textContaining('ยังไม่ได้เลือกสินค้า'), findsOneWidget);
      // The barcode on the piece itself: one piece in the bill.
      label = 'A';
      await scan();
      expect(find.byKey(const Key('box-label')), findsNothing);
      expect(result(), contains('เพิ่ม'));
      expect(find.textContaining('ยังไม่ได้เลือกสินค้า'), findsNothing);
      // The box label again, taking the way on: the page for moving goods to the shelf.
      label = 'box:A';
      await scan();
      await t.tap(find.byKey(const Key('box-label-move')));
      await t.pumpAndSettle();
      expect(find.byType(BulkTransferPage), findsOneWidget);
      expect(f.posts, isEmpty);
    },
  );

  testWidgets('the hub offers the labels with the stock jobs', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    await show(t, PosApp(store: f.store));
    await t.tap(find.text('งานร้าน').last);
    await t.pumpAndSettle();
    // Labels are stock work: with the stock jobs, not under "more".
    await t.scrollUntilVisible(
      find.text('พิมพ์ป้ายสินค้า'),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('hub')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('inventory-jobs')),
        matching: find.text('พิมพ์ป้ายสินค้า'),
      ),
      findsOneWidget,
    );
    await t.tap(find.text('พิมพ์ป้ายสินค้า'));
    await t.pumpAndSettle();
    expect(find.byType(LabelsPage), findsOneWidget);
    expect(
      t.widget<PageFrame>(find.byType(PageFrame).last).help,
      'พิมพ์ป้ายสินค้า',
    );
  });
}
