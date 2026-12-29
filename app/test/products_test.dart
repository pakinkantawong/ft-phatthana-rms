import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/products.dart';
import 'package:ft_rms/ui/selling.dart';
import 'package:ft_rms/ui/theme.dart';

import 'helpers/fakes.dart';
import 'v2_test.dart' show Fake, show, sku;

// The catalogue screens the owner uses: one product = one model with sizes.
// Fake shop: A (M), B (L) and D (XL, dearer) are model M1; C is another model.
void main() {
  test('sizes follow numeric and garment order within each color', () {
    final sizes = [
      '8L',
      'XL',
      'M',
      'S',
      '2L',
      'L',
      '3XL',
      '12',
      '8',
      'JL',
      'JS',
      'JSS',
      'JM',
      'JXL',
    ];
    final rows = [for (final size in sizes) sku(size, size: size)]
      ..sort(compareVariants);
    expect(rows.map(sizeOf), [
      '8',
      '12',
      'S',
      'M',
      'L',
      'XL',
      '2L',
      '3XL',
      '8L',
      'JSS',
      'JS',
      'JM',
      'JL',
      'JXL',
    ]);
  });
  testWidgets('phone filters switch and clear stock status', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.product('C')['shelf'] = 0;
    await show(t, Scaffold(body: InventoryView(store: f.store)));
    t.view.physicalSize = const Size(360, 720);
    await t.pumpAndSettle();
    final button = find.byKey(const Key('filter-สถานะสต็อก'));
    await t.tap(button);
    await t.pumpAndSettle();
    await t.tap(find.text('เติมเชลฟ์ (1)').last);
    await t.pumpAndSettle();
    expect(find.text('แสดง 1 รุ่น · 1 สี/ไซซ์'), findsOneWidget);
    await t.tap(button);
    await t.pumpAndSettle();
    await t.tap(find.text('ทั้งหมด').last);
    await t.pumpAndSettle();
    expect(find.text('ทุกสถานะ'), findsOneWidget);
  });

  testWidgets(
    'one card for distinct sizes across models, original stock and prices',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      final rows = f.store.products;
      for (final p in rows) {
        p['supplier_id'] = 'same';
      }
      expect(displayModels(rows), isEmpty);
      f.store.product('C')
        ..['shelf'] = 1
        ..['size'] = 'XXL'
        ..['price'] = 22000
        ..['box'] = 9;
      expect(displayModels(rows).values.toSet().length, 1);
      await show(t, Scaffold(body: SellingView(store: f.store)));
      expect(find.text('Shirt'), findsOneWidget);
      expect(find.text('${baht(18000)}–${baht(22000)}'), findsOneWidget);
      await t.tap(find.text('เลือกไซซ์'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('size-C')), findsOneWidget);
      expect(find.textContaining(baht(22000)), findsWidgets);
      expect(
        t.getTopLeft(find.byKey(const Key('size-B'))).dy,
        lessThan(t.getTopLeft(find.byKey(const Key('size-C'))).dy),
      );
      Finder add(String id) => find.descendant(
        of: find.byKey(Key('size-$id')),
        matching: find.byTooltip('เพิ่มจำนวน'),
      );
      for (final id in ['C', 'C', 'A']) {
        await t.ensureVisible(add(id));
        await t.tap(add(id));
        await t.pumpAndSettle();
      }
      expect(find.textContaining('ตะกร้า 2 ชิ้น'), findsOneWidget);
      expect(find.textContaining('เชลฟ์เหลือ 4 ชิ้น'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('variant-done')));
      await t.tap(find.byKey(const Key('variant-done')));
      await t.pumpAndSettle();
      expect(find.text(baht(40000)), findsOneWidget);
      await show(t, Scaffold(body: InventoryView(store: f.store)));
      await t.tap(find.text('Shirt'));
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(find.byKey(const Key('stock-size-D'))).dy,
        lessThan(t.getTopLeft(find.byKey(const Key('stock-size-C'))).dy),
      );
      await t.tap(find.byKey(const Key('stock-size-C')));
      await t.pumpAndSettle();
      expect(t.widget<ProductPage>(find.byType(ProductPage)).modelId, 'OTHER');
      expect(f.store.product('C')['box'], 9);
      expect(f.posts, isEmpty);
    },
  );

  testWidgets('stock work separates unverified zero from depleted stock', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    for (final id in ['A', 'B', 'C', 'D']) {
      f.store.product(id)
        ..['shelf'] = 0
        ..['box'] = 0
        ..['stock_started'] = id != 'A';
    }
    f.store.product('C')['box'] = 4;
    f.store.product('D')['shelf'] = 1;
    expect(f.store.products.where(lowStock).length, 3);
    await show(t, Scaffold(body: InventoryView(store: f.store)));
    for (final task in ['empty', 'order', 'refill', 'opening']) {
      await t.tap(find.byKey(Key('task-$task')));
      await t.pumpAndSettle();
      expect(find.text('แสดง 1 รุ่น · 1 สี/ไซซ์'), findsOneWidget);
    }
    expect(find.text('ตรวจยอดตั้งต้น'), findsOneWidget);
    expect(find.text('สินค้าหมด'), findsNothing);
  });

  testWidgets('ready first, filter reserved stock and keep payment fixed', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    for (final id in ['A', 'B', 'D']) {
      f.store.product(id)['reserved'] = 5;
    }
    await show(t, Scaffold(body: SellingView(store: f.store)));
    final first = find.byKey(const Key('shelf-C'));
    final other = find.byKey(const Key('shelf-A'));
    expect(t.getTopLeft(first).dy, lessThan(t.getTopLeft(other).dy));
    await t.tap(find.byKey(const Key('ready-only')));
    await t.pumpAndSettle();
    expect(other, findsNothing);
    expect(first, findsOneWidget);
    final pay = find.byKey(const Key('checkout'));
    final before = t.getCenter(pay);
    await t.tap(find.text('เพิ่ม').first);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('open-cart')), findsOneWidget);
    expect(t.getCenter(pay), before);
  });

  testWidgets(
    'removing a product asks first, says what is lost and deletes the whole model',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      await show(t, ProductPage(store: f.store, modelId: 'M1'));
      await t.ensureVisible(find.byKey(const Key('delete-model')));
      await t.tap(find.byKey(const Key('delete-model')));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      expect(find.textContaining('ทั้ง 3 สี/ไซซ์'), findsOneWidget);
      expect(find.textContaining('ของที่เหลือ 30 ชิ้น'), findsOneWidget);
      await t.tap(find.text('ลบสินค้า'));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/models/M1/delete');
    },
  );

  testWidgets('staff and managers can choose a photo while adding a product', (
    t,
  ) async {
    for (final role in ['staff', 'manager']) {
      final f = Fake(role: role);
      addTearDown(f.store.dispose);
      await show(t, ProductFormPage(store: f.store));
      final picker = find.byKey(const Key('pick-photo'));
      await t.ensureVisible(picker);
      expect(picker, findsOneWidget);
      await t.tap(picker);
      await t.pumpAndSettle();
      expect(find.text('ถ่ายรูปใหม่'), findsOneWidget);
      expect(find.text('เลือกจากรูปในเครื่อง'), findsOneWidget);
      Navigator.of(t.element(find.text('รูปสินค้า'))).pop();
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      await t.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'an empty shelf and box say sold out, including a model with several sizes',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      for (final p in f.store.products) {
        p['shelf'] = 0;
        p['box'] = 0;
      }
      await show(t, Scaffold(body: InventoryView(store: f.store)));
      expect(find.byKey(const Key('out-of-stock-M1')), findsOneWidget);
      await show(t, SkuPage(store: f.store, id: 'A'));
      expect(find.byKey(const Key('sku-out-of-stock')), findsOneWidget);
      await show(t, Scaffold(body: SellingView(store: f.store)));
      expect(find.text('สินค้าหมด'), findsWidgets);
      expect(find.text('เลือกไซซ์'), findsNothing);
      expect(
        t
            .widget<TextButton>(find.widgetWithText(TextButton, 'หมด').first)
            .onPressed,
        isNull,
      );
      // The model remains available when one size has stock; only the empty SKU is marked out.
      f.store.products.first['shelf'] = 2;
      await show(t, Scaffold(body: SellingView(store: f.store)));
      expect(find.text('เลือกไซซ์'), findsOneWidget);
    },
  );

  testWidgets(
    'staff add sizes and delete products; the price is the manager\'s',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      await show(t, ProductPage(store: f.store, modelId: 'M1'));
      for (final key in ['add-variant', 'delete-model']) {
        expect(find.byKey(Key(key)), findsOneWidget, reason: key);
      }
      // Every size has its confirmed price: nothing for staff to price here.
      expect(find.byKey(const Key('edit-model')), findsNothing);
      // A new size waiting for its price: staff may put one in, for the manager to confirm.
      f.store.products.first['price_confirmed'] = false;
      await show(t, ProductPage(store: f.store, modelId: 'M1'));
      expect(find.text('ใส่ราคาสินค้าใหม่'), findsOneWidget);
      expect(find.byKey(const Key('change-photo')), findsOneWidget);
      expect(find.text('ไซซ์ XL'), findsOneWidget);
    },
  );

  testWidgets(
    'editing a product sends only what changed, for every size at once',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      await show(t, ModelEditPage(store: f.store, modelId: 'M1'));
      // Sizes are priced differently, so the price starts empty and stays
      // untouched unless a number is typed.
      final price = find.byKey(const Key('model-price'));
      expect(t.widget<TextField>(price).controller!.text, '');
      await t.enterText(find.byKey(const Key('model-name')), 'Polo');
      await t.tap(find.byKey(const Key('save-model')));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/models/M1/update');
      expect(f.posts.single.data, {'name': 'Polo'});
    },
  );

  testWidgets(
    'a single size is edited with four plain fields and can be removed',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.data['products'][0]['version'] = 3;
      await show(t, SkuPage(store: f.store, id: 'A'));
      await t.tap(find.byKey(const Key('edit-sku')));
      await t.pumpAndSettle();
      expect(
        t
            .widget<TextField>(find.byKey(const Key('sku-price')))
            .controller!
            .text,
        '180',
      );
      await t.enterText(find.byKey(const Key('sku-price')), '195');
      await t.tap(find.byKey(const Key('save-sku')));
      await t.pumpAndSettle();
      final body = f.posts.single.data as Map;
      expect(f.posts.single.path, '/api/products/A/update');
      expect(
        [body['price'], body['size'], body['model_id'], body['version']],
        [19500, 'M', 'M1', 3],
      );
      f.posts.clear();
      await t.ensureVisible(find.byKey(const Key('sku-more')));
      await t.tap(find.byKey(const Key('sku-more')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('delete-sku')));
      await t.tap(find.byKey(const Key('delete-sku')));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      await t.tap(find.text('ลบ'));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/products/A/delete');
    },
  );

  testWidgets('adding sizes to an existing product keeps its name and price', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/products/batch'] = (_) => {'model_id': 'M1', 'rows': []};
    await show(t, ProductFormPage(store: f.store, model: f.store.product('A')));
    expect(find.byKey(const Key('product-name')), findsNothing);
    await t.tap(find.byKey(const Key('size-chip-2XL')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('save-product')));
    await t.pumpAndSettle();
    expect(f.posts.single.data, {
      'name': 'Shirt',
      'price': 18000,
      // More sizes take the alert points the product already uses.
      'threshold': 1,
      'box_threshold': 3,
      'model_id': 'M1',
      'variants': [
        {'color': '', 'size': '2XL'},
      ],
    });
  });

  // A ball: one item, no colour, no size, in a category.
  Json ball() => {
    ...sku('E', model: 'BALL', price: 35000),
    'name': 'Ball',
    'color': '',
    'size': '',
    'category': 'กีฬา',
    'version': 1,
  };

  test('colour and size are shown only when a product has them', () {
    final shirt = sku('A');
    expect(variantLabel(shirt), 'สีWhite · ไซซ์ M');
    expect(productLabel(shirt), 'Shirt White M');
    expect(variantLabel(ball()), '');
    expect(productLabel(ball()), 'Ball');
    expect(variantOrName(ball()), 'Ball');
    // What the first product forms wrote when nothing was typed.
    expect(variantLabel({...shirt, 'color': 'ไม่ระบุ'}), 'ไซซ์ M');
    expect(variantLabel({...shirt, 'color': 'ไม่ระบุ', 'size': '-'}), '');
    expect(dotted(['', 'a', null, 'b']), 'a · b');
  });

  testWidgets('sizes are asked for only when the product comes in sizes', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/products/batch'] = (_) => {'model_id': 'P1', 'rows': []};
    await show(t, ProductFormPage(store: f.store));
    await t.enterText(find.byKey(const Key('product-name')), 'ลูกฟุตบอล');
    await t.enterText(find.byKey(const Key('product-price')), '350');
    await t.tap(find.byKey(const Key('save-product')));
    await t.pumpAndSettle();
    expect(find.textContaining('เลือกไซซ์อย่างน้อยหนึ่งไซซ์'), findsOneWidget);
    expect(f.posts, isEmpty);
    await t.tap(find.text('ไม่มีไซซ์'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('size-chip-M')), findsNothing);
    expect(find.byKey(const Key('other-size')), findsNothing);
    await t.tap(find.byKey(const Key('new-category')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('category-name')), ' อุปกรณ์กีฬา ');
    await t.tap(find.byKey(const Key('category-ok')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('pick-category-อุปกรณ์กีฬา')), findsOneWidget);
    await t.tap(find.byKey(const Key('save-product')));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/products/batch');
    expect(f.posts.single.data, {
      'name': 'ลูกฟุตบอล',
      'price': 35000,
      'threshold': 3,
      'box_threshold': 3,
      'category': 'อุปกรณ์กีฬา',
      'variants': [
        {'color': '', 'size': ''},
      ],
    });
  });

  testWidgets(
    'another colour of a sizeless product needs a colour that is not there yet',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      f.store.data['products'].add(ball());
      f.routes['/api/products/batch'] = (_) => {'model_id': 'BALL', 'rows': []};
      await show(
        t,
        ProductFormPage(store: f.store, model: f.store.product('E')),
      );
      // It has no sizes, so none are offered and no category is asked again.
      expect(find.byKey(const Key('size-chip-M')), findsNothing);
      expect(find.byKey(const Key('new-category')), findsNothing);
      await t.tap(find.byKey(const Key('save-product')));
      await t.pumpAndSettle();
      expect(find.text('ใส่สีที่จะเพิ่ม'), findsOneWidget);
      expect(f.posts, isEmpty);
      await t.enterText(find.byKey(const Key('product-color')), 'แดง');
      await t.tap(find.byKey(const Key('save-product')));
      await t.pumpAndSettle();
      expect((f.posts.single.data as Map)['variants'], [
        {'color': 'แดง', 'size': ''},
      ]);
      expect((f.posts.single.data as Map).containsKey('category'), isFalse);
    },
  );

  testWidgets('a size that exists is not added twice, placeholder or not', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    // An early product: its colour was saved as the placeholder.
    for (final p in f.store.products) {
      p['color'] = 'ไม่ระบุ';
    }
    await show(t, ProductFormPage(store: f.store, model: f.store.product('A')));
    await t.tap(find.byKey(const Key('size-chip-L')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('save-product')));
    await t.pumpAndSettle();
    expect(find.text('มีสีและไซซ์นี้อยู่แล้ว'), findsOneWidget);
    expect(f.posts, isEmpty);
  });

  testWidgets('a product page without sizes shows what is left, not sizes', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.data['products'].add(ball());
    await show(t, ProductPage(store: f.store, modelId: 'BALL'));
    expect(find.text('หมวด กีฬา'), findsOneWidget);
    expect(find.text('ของที่เหลือ'), findsOneWidget);
    expect(find.textContaining('ไซซ์ที่มี'), findsNothing);
    expect(find.text('Ball'), findsNWidgets(2));
    await t.ensureVisible(find.byKey(const Key('delete-model')));
    await t.tap(find.byKey(const Key('delete-model')));
    await t.pumpAndSettle();
    expect(find.textContaining('สินค้านี้จะหายจากหน้าขาย'), findsOneWidget);
  });

  testWidgets('colour and size can be emptied when editing one item', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.data['products'][0]
      ..['color'] = 'ไม่ระบุ'
      ..['version'] = 2;
    await show(t, SkuEditPage(store: f.store, product: f.store.product('A')));
    final color = find.byKey(const Key('sku-color'));
    expect(t.widget<TextField>(color).controller!.text, '');
    await t.enterText(find.byKey(const Key('sku-size')), '');
    await t.tap(find.byKey(const Key('save-sku')));
    await t.pumpAndSettle();
    final body = f.posts.single.data as Map;
    expect([body['color'], body['size'], body['price']], ['', '', 18000]);
  });

  testWidgets('the category of a product is chosen, changed or cleared', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.data['products'].add(ball());
    await show(t, ModelEditPage(store: f.store, modelId: 'M1'));
    // The shop's existing category is one tap.
    await t.ensureVisible(find.byKey(const Key('pick-category-กีฬา')));
    await t.tap(find.byKey(const Key('pick-category-กีฬา')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('save-model')));
    await t.pumpAndSettle();
    expect(f.posts.single.data, {'category': 'กีฬา'});
  });

  testWidgets('tapping the chosen category again takes the product out of it', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.data['products'].add(ball());
    await show(t, ModelEditPage(store: f.store, modelId: 'BALL'));
    await t.ensureVisible(find.byKey(const Key('pick-category-กีฬา')));
    await t.tap(find.byKey(const Key('pick-category-กีฬา')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('save-model')));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/models/BALL/update');
    expect(f.posts.single.data, {'category': ''});
  });

  testWidgets('the stock list is narrowed by category', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    await show(t, Scaffold(body: InventoryView(store: f.store)));
    // No category in the shop yet: no extra row of buttons.
    expect(find.byKey(const Key('category-all')), findsNothing);
    f.store.data['products'].add(ball());
    f.store.notifyListeners();
    await show(
      t,
      Scaffold(
        body: InventoryView(key: const Key('again'), store: f.store),
      ),
    );
    expect(find.text('Shirt'), findsWidgets);
    await t.tap(find.byKey(const Key('category-กีฬา')));
    await t.pumpAndSettle();
    expect(find.text('Ball'), findsOneWidget);
    expect(find.text('Shirt'), findsNothing);
    await t.tap(find.byKey(const Key('category-all')));
    await t.pumpAndSettle();
    expect(find.text('Shirt'), findsWidgets);
  });

  testWidgets(
    'the shelf and the box are listed apart, each with what to do next',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      // Alert points: shelf 1, box 3. C stays at 5 and 5.
      // A: shelf empty, box full.  B: shelf fine, box empty.  D: both low.
      f.store.product('A')
        ..['shelf'] = 0
        ..['box'] = 50;
      f.store.product('B')
        ..['shelf'] = 9
        ..['box'] = 0;
      f.store.product('D')
        ..['shelf'] = 1
        ..['box'] = 3;
      await show(t, LowStockPage(store: f.store));
      expect(find.text('เชลฟ์ (2)'), findsOneWidget);
      expect(find.text('กล่อง (2)'), findsOneWidget);
      // The shelf list: A and D, emptiest first. B's empty box is not here.
      expect(
        find.text('เชลฟ์ใกล้หมด 2 รายการ ควรเติมจากกล่อง'),
        findsOneWidget,
      );
      expect(find.text('เชลฟ์เหลือ 0 ชิ้น'), findsOneWidget);
      expect(find.text('ในกล่องมี 50 ชิ้น เติมเชลฟ์ได้'), findsOneWidget);
      expect(find.textContaining('ไซซ์ L'), findsNothing);
      expect(find.byKey(const Key('refill-A')), findsOneWidget);
      expect(find.byKey(const Key('receive-A')), findsNothing);
      // The box list: B and D. A's empty shelf is not here.
      await t.tap(find.text('กล่อง (2)'));
      await t.pumpAndSettle();
      expect(find.text('กล่องใกล้หมด 2 รายการ ควรสั่งเพิ่ม'), findsOneWidget);
      expect(find.text('กล่องเหลือ 0 ชิ้น'), findsOneWidget);
      expect(find.text('บนเชลฟ์มี 9 ชิ้น'), findsOneWidget);
      expect(find.text('เตือนเมื่อกล่องเหลือไม่เกิน 3'), findsNWidgets(2));
      expect(find.textContaining('ไซซ์ M'), findsNothing);
      expect(find.byKey(const Key('refill-B')), findsNothing);
      // When the order arrives it is received straight from here.
      await t.tap(find.byKey(const Key('receive-B')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('qty-B')), findsOneWidget);
      expect(find.text('รับสินค้าเข้า'), findsWidgets);
    },
  );

  testWidgets('a shelf that runs low is refilled from the box in one tap', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.product('A')
      ..['shelf'] = 0
      ..['box'] = 50;
    await show(t, LowStockPage(store: f.store));
    await t.tap(find.byKey(const Key('refill-A')));
    await t.pumpAndSettle();
    // The transfer page opens with the product already listed.
    expect(find.byKey(const Key('qty-A')), findsOneWidget);
    expect(find.byKey(const Key('submit-bulk-transfer')), findsOneWidget);
  });

  testWidgets('empty stock only offers reset when filtered', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.products.clear();
    await show(t, Scaffold(body: InventoryView(store: f.store)));
    expect(find.text('ดูทั้งหมด'), findsNothing);
    await t.tap(find.byKey(const Key('low-box')));
    await t.pumpAndSettle();
    expect(find.text('ดูทั้งหมด'), findsOneWidget);
    await t.tap(find.text('ดูทั้งหมด'));
    await t.pumpAndSettle();
    expect(find.text('ดูทั้งหมด'), findsNothing);
  });

  testWidgets('the stock list filters the shelf and the box separately', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.product('A')['shelf'] = 0; // shelf low only
    f.store.product('C')['box'] = 2; // box low only (another product)
    await show(t, Scaffold(body: InventoryView(store: f.store)));
    expect(find.text('เชลฟ์ใกล้หมด (1)'), findsOneWidget);
    expect(find.text('กล่องใกล้หมด (1)'), findsOneWidget);
    // Each card says which place is low and what to do about it.
    expect(
      find.text('เชลฟ์ใกล้หมด 1 สี/ไซซ์ · เติมจากกล่องได้'),
      findsOneWidget,
    );
    expect(find.text('กล่องใกล้หมด · ควรสั่งเพิ่ม'), findsOneWidget);
    // The total on the right is explained: how many sizes, and where.
    expect(find.text('เฉพาะสี/ไซซ์ที่แสดง'), findsNothing);
    expect(
      t.widget<Pieces>(find.byKey(const Key('stock-split-M1'))).text,
      'ในกล่อง 15',
    );
    expect(
      t.widget<Pieces>(find.byKey(const Key('stock-split-OTHER'))).text,
      'ในกล่อง 2',
    );
    expect(find.text('ขายได้จากเชลฟ์'), findsNWidgets(2));
    await t.tap(find.byKey(const Key('low-box')));
    await t.pumpAndSettle();
    expect(find.text('กล่องใกล้หมด · ควรสั่งเพิ่ม'), findsOneWidget);
    expect(find.textContaining('เชลฟ์ใกล้หมด 1 สี/ไซซ์'), findsNothing);
    await t.tap(find.byKey(const Key('low-shelf')));
    await t.pumpAndSettle();
    // Only the size that is low is listed, so its card names no count.
    expect(find.text('เชลฟ์หมด · เติมจากกล่องได้'), findsOneWidget);
    expect(find.textContaining('กล่องใกล้หมด ·'), findsNothing);
    // With nothing in the box there is nothing to refill from.
    f.store.product('A')['box'] = 0;
    expect(
      lowAdvice([f.store.product('A')], 'shelf'),
      'ในกล่องไม่มีของ ควรสั่งเพิ่ม',
    );
  });

  testWidgets('reserved stock keeps both physical and sellable quantities', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.product('A')['reserved'] = 2;
    await show(t, Scaffold(body: InventoryView(store: f.store)));
    expect(
      t.widget<Pieces>(find.byKey(const Key('stock-split-M1'))).text,
      'บนเชลฟ์ 15 · ในกล่อง 15',
    );
    expect(find.text('13 ชิ้น'), findsOneWidget);
    await show(t, SkuPage(store: f.store, id: 'A'));
    expect(find.text('กันไว้ 2 ชิ้น'), findsOneWidget);
    expect(find.text('3 ชิ้น'), findsOneWidget);
  });

  testWidgets('one item says which of its numbers can be sold', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    await show(t, SkuPage(store: f.store, id: 'A'));
    expect(find.text('ขายได้จากเชลฟ์'), findsOneWidget);
    expect(find.byKey(const Key('scope-shelf')), findsNothing);
    expect(
      t.widget<Text>(find.byKey(const Key('scope-box'))).data,
      'ย้ายมาเชลฟ์ก่อน จึงขายได้',
    );
  });

  testWidgets('the box alert point is set for one item or the whole product', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.store.product('A')['version'] = 2;
    await show(t, SkuEditPage(store: f.store, product: f.store.product('A')));
    expect(
      t
          .widget<TextField>(find.byKey(const Key('sku-box-threshold')))
          .controller!
          .text,
      '3',
    );
    await t.enterText(find.byKey(const Key('sku-box-threshold')), '20');
    await t.tap(find.byKey(const Key('save-sku')));
    await t.pumpAndSettle();
    final body = f.posts.single.data as Map;
    expect([body['threshold'], body['box_threshold']], [1, 20]);
  });

  testWidgets('the whole product gets a new box alert point, nothing else', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    await show(t, ModelEditPage(store: f.store, modelId: 'M1'));
    await t.enterText(find.byKey(const Key('model-box-threshold')), '12');
    await t.tap(find.byKey(const Key('save-model')));
    await t.pumpAndSettle();
    expect(f.posts.single.data, {'box_threshold': 12});
  });

  testWidgets('a new product can be given both alert points', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/products/batch'] = (_) => {'model_id': 'P1', 'rows': []};
    await show(t, ProductFormPage(store: f.store));
    await t.enterText(find.byKey(const Key('product-name')), 'เข็มขัด');
    await t.enterText(find.byKey(const Key('product-price')), '90');
    await t.tap(find.text('ไม่มีไซซ์'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('ตั้งค่าเพิ่มเติม'));
    await t.tap(find.text('ตั้งค่าเพิ่มเติม'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('product-threshold')), '3');
    await t.enterText(find.byKey(const Key('product-box-threshold')), '24');
    await t.tap(find.byKey(const Key('save-product')));
    await t.pumpAndSettle();
    final body = f.posts.single.data as Map;
    expect([body['threshold'], body['box_threshold']], [3, 24]);
  });

  test(
    'a product photo is downloaded once, then read from the device',
    () async {
      final folder = await Directory.systemTemp.createTemp('pos-photos');
      addTearDown(() => folder.delete(recursive: true));
      var downloads = 0;
      final requestedVersions = <Object?>[];
      PosStore open() => PosStore(
        vault: MemoryVault(),
        realtime: false,
        photoFolder: folder,
        client: Dio()
          ..httpClientAdapter = Adapter((r) async {
            if (!r.path.endsWith('/image')) return reply({'ok': true});
            downloads++;
            requestedVersions.add(r.queryParameters['v']);
            return ResponseBody.fromBytes([1, 2, 3, downloads], 200);
          }),
      );
      final first = open();
      final p = {'model_id': 'M1', 'image': 'aaaa'};
      expect(await first.productImage(p), [1, 2, 3, 1]);
      expect(await first.productImage(p), [1, 2, 3, 1]);
      first.dispose();
      // The next start of the app finds it without asking the server.
      final second = open();
      addTearDown(second.dispose);
      expect(await second.productImage(p), [1, 2, 3, 1]);
      expect(downloads, 1);
      // A changed photo has a new tag: fetched again, the old file is gone.
      expect(await second.productImage({...p, 'image': 'bbbb'}), [1, 2, 3, 2]);
      expect(folder.listSync().map((f) => f.uri.pathSegments.last), [
        'M1.bbbb',
      ]);
      expect(requestedVersions, ['aaaa', 'bbbb']);
      // Another product's photo is left alone.
      await second.productImage({'model_id': 'M10', 'image': 'cccc'});
      expect(folder.listSync().length, 2);
    },
  );

  test('a photo is sent as an image for the model; an oversized one is refused first', () async {
    final f = Fake();
    addTearDown(f.store.dispose);
    final jpeg = [0xff, 0xd8, 0xff, 0xe0, ...List.filled(200, 7)];
    await f.store.setModelImage('M1', jpeg);
    expect(f.posts.single.path, '/api/models/M1/image');
    expect(f.posts.single.headers['content-type'], 'image/jpeg');
    f.posts.clear();
    await expectLater(
      f.store.setModelImage('M1', List.filled(600 * 1024, 1)),
      throwsA(isA<PosError>()),
    );
    expect(f.posts, isEmpty);
  });

  testWidgets('staff saves a new product and sizes without supplying a price', (
    t,
  ) async {
    final f = Fake(role: 'staff');
    addTearDown(f.store.dispose);
    await show(t, ProductFormPage(store: f.store));
    expect(find.byKey(const Key('product-price')), findsNothing);
    await t.enterText(find.byKey(const Key('product-name')), 'สินค้าใหม่');
    await t.tap(find.byKey(const Key('size-chip-M')));
    await t.tap(find.byKey(const Key('save-product')));
    await t.pumpAndSettle();
    final sent = f.posts.single.data as Map;
    expect(sent.containsKey('price'), isFalse);
    expect(sent['variants'], [
      {'color': '', 'size': 'M'},
    ]);
  });

  testWidgets(
    'staff changes the size without sending price or manager fields',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      final p = f.store.products.first;
      p['version'] = 1;
      p['price'] = null;
      await show(t, SkuEditPage(store: f.store, product: p));
      expect(find.byKey(const Key('sku-price')), findsOneWidget);
      expect(find.byKey(const Key('sku-threshold')), findsNothing);
      await t.enterText(find.byKey(const Key('sku-size')), '3XL');
      await t.tap(find.byKey(const Key('save-sku')));
      await t.pumpAndSettle();
      expect(f.posts.single.data, {
        'id': 'A',
        'version': 1,
        'color': 'White',
        'size': '3XL',
      });
    },
  );

  testWidgets(
    'pending products render in stock and the manager can confirm their price',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      for (final p in f.store.products) {
        p['price'] = null;
      }
      await show(t, Scaffold(body: InventoryView(store: f.store)));
      expect(find.textContaining('รอผู้จัดการยืนยันราคา'), findsWidgets);
      expect(t.takeException(), isNull);
      await show(t, ProductPage(store: f.store, modelId: 'M1'));
      await t.tap(find.byKey(const Key('edit-model')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('model-price')), '190');
      await t.tap(find.byKey(const Key('save-model')));
      await t.pumpAndSettle();
      expect((f.posts.single.data as Map)['price'], 19000);
    },
  );

  testWidgets(
    'an unpriced product stays out of selling while priced products remain',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      for (final p in f.store.products) {
        if (p['model_id'] == 'M1') {
          p['price'] = 19000;
          p['price_confirmed'] = false;
          p['name'] = 'รอราคา';
        } else {
          p['name'] = 'พร้อมขาย';
        }
      }
      await show(t, Scaffold(body: SellingView(store: f.store)));
      expect(find.text('รอราคา'), findsNothing);
      expect(find.text('พร้อมขาย'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'staff adds a size using the chosen product as its price source',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      await show(
        t,
        ProductFormPage(store: f.store, model: f.store.products.first),
      );
      await t.tap(find.byKey(const Key('size-chip-S')));
      await t.tap(find.byKey(const Key('save-product')));
      await t.pumpAndSettle();
      final sent = f.posts.single.data as Map;
      expect(sent['source_product_id'], 'A');
      expect(sent.containsKey('price'), isFalse);
    },
  );

  testWidgets(
    'staff see the price, cannot change it, and confirm deletion in the dialog',
    (t) async {
      final f = Fake(role: 'staff');
      addTearDown(f.store.dispose);
      final p = f.store.products.first;
      p['version'] = 1;
      await show(t, SkuPage(store: f.store, id: 'A'));
      expect(find.text('แก้สี ไซซ์'), findsOneWidget);
      await t.tap(find.byKey(const Key('edit-sku')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('sku-price')), findsNothing);
      expect(find.textContaining('เปลี่ยนได้เฉพาะผู้จัดการ'), findsOneWidget);
      await t.enterText(find.byKey(const Key('sku-size')), 'L');
      await t.tap(find.byKey(const Key('save-sku')));
      await t.pumpAndSettle();
      // The price goes as it is: the server takes an unchanged price from staff.
      expect((f.posts.single.data as Map)['price'], p['price']);
      f.posts.clear();
      await t.tap(find.byKey(const Key('sku-more')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('delete-sku')));
      await t.tap(find.byKey(const Key('delete-sku')));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      await t.tap(find.text('ลบ'));
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/products/A/delete');
    },
  );

  testWidgets(
    'manager confirms the same provisional price without changing the amount',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      for (final p in f.store.products) {
        p['price'] = 19000;
        p['price_confirmed'] = false;
      }
      await show(t, ModelEditPage(store: f.store, modelId: 'M1'));
      await t.tap(find.byKey(const Key('save-model')));
      await t.pumpAndSettle();
      expect((f.posts.single.data as Map)['price'], 19000);
    },
  );
}
