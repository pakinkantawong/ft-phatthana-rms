// The customer's copy of a bill: the shop prints nothing; the screen is turned
// to the customer, who scans its QR code and keeps the bill on their phone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/checkout.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'ui_flow_test.dart' show ShopFixture;

void main() {
  testWidgets(
    'a bill shows its QR code to the customer, a link to that bill alone',
    (t) async {
      final f = ShopFixture();
      addTearDown(f.store.dispose);
      final bill = {...f.receipt, 'receipt_token': 'ab' * 16};
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          home: ReceiptPage(store: f.store, receipt: bill),
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('receipt-show-customer')));
      await t.tap(find.byKey(const Key('receipt-show-customer')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('customer-qr')), findsOneWidget);
      expect(
        t.widget<QrImageView>(find.byKey(const Key('customer-qr'))),
        isNotNull,
      );
      expect(receiptLink(bill), '${PosStore.endpoint}/r/${'ab' * 16}');
      expect(find.text('สแกนเพื่อเก็บใบเสร็จไว้ในมือถือ'), findsOneWidget);
      await t.tap(find.byKey(const Key('customer-done')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('customer-qr')), findsNothing);

      // A bill from before links existed has no button.
      await t.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: ReceiptPage(store: f.store, receipt: f.receipt),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const Key('receipt-show-customer')), findsNothing);
    },
  );
}
