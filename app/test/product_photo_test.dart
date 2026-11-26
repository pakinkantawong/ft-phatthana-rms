import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/ui/products.dart';
import 'package:ft_rms/store.dart';

import 'helpers/fakes.dart' show reply;
import 'v2_test.dart' show Fake, show;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Fake withPhoto({String role = 'manager'}) {
    final f = Fake(role: role);
    for (final p in f.store.products.where((p) => p['model_id'] == 'M1')) {
      p['image'] = 'old-photo';
    }
    f.routes['/api/models/M1/image'] = (_) =>
        reply({'error': 'no cached photo'}, 404);
    return f;
  }

  testWidgets(
    'removing a model photo requires confirmation and refreshes every size',
    (t) async {
      final f = withPhoto();
      addTearDown(f.store.dispose);
      final original = f.store.products
          .map((p) => Map<String, dynamic>.from(p)..remove('image'))
          .toList();
      f.routes['/api/models/M1/image/delete'] = (_) {
        for (final p in f.store.products.where((p) => p['model_id'] == 'M1')) {
          p.remove('image');
        }
        return {'ok': true};
      };
      await show(t, ProductPage(store: f.store, modelId: 'M1'));
      await t.tap(find.byKey(const Key('remove-photo')));
      await t.pumpAndSettle();
      await t.tap(find.text('เก็บรูปไว้'));
      await t.pumpAndSettle();
      expect(f.posts, isEmpty);
      expect(f.store.products.first['image'], 'old-photo');

      await t.tap(find.byKey(const Key('remove-photo')));
      await t.pumpAndSettle();
      await t.tap(find.text('เอารูปภาพออก').last);
      await t.pumpAndSettle();
      expect(f.posts.single.path, '/api/models/M1/image/delete');
      expect(f.posts.single.headers['Idempotency-Key'], isNotEmpty);
      expect(
        f.store.products
            .where((p) => p['model_id'] == 'M1')
            .every((p) => p['image'] == null),
        isTrue,
      );
      expect(f.store.products, original);
      expect(find.byKey(const Key('remove-photo')), findsNothing);
      expect(find.text('ใส่รูปสินค้า'), findsOneWidget);
    },
  );

  testWidgets('staff can change a photo but cannot remove it', (t) async {
    final f = withPhoto(role: 'staff');
    addTearDown(f.store.dispose);
    await show(t, ProductPage(store: f.store, modelId: 'M1'));
    expect(find.byKey(const Key('change-photo')), findsOneWidget);
    expect(find.text('เปลี่ยนรูปสินค้า'), findsOneWidget);
    expect(find.byKey(const Key('remove-photo')), findsNothing);
  });
  test(
    'small valid PNG stays unchanged and invalid images fail clearly',
    () async {
      final ready = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        Uint8List.fromList([1, 2, 3, 255]),
        1,
        1,
        ui.PixelFormat.rgba8888,
        ready.complete,
      );
      final pixel = await ready.future;
      final png = await pixel.toByteData(format: ui.ImageByteFormat.png);
      pixel.dispose();
      final bytes = png!.buffer.asUint8List();
      expect(await prepareProductPhoto(bytes), bytes);
      await expectLater(
        prepareProductPhoto(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<PosError>()),
      );
      await expectLater(
        prepareProductPhoto(Uint8List(0)),
        throwsA(isA<PosError>()),
      );
    },
  );
  test('large photo is resized below the upload limit while preserving its aspect ratio', () async {
    const width = 1000, height = 600;
    final pixels = Uint8List(width * height * 4), random = Random(2026);
    for (var i = 0; i < pixels.length; i += 4) {
      pixels[i] = random.nextInt(256);
      pixels[i + 1] = random.nextInt(256);
      pixels[i + 2] = random.nextInt(256);
      pixels[i + 3] = 255;
    }
    final ready = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      width,
      height,
      ui.PixelFormat.rgba8888,
      ready.complete,
    );
    final original = await ready.future;
    final png = await original.toByteData(format: ui.ImageByteFormat.png);
    original.dispose();
    expect(png!.lengthInBytes, greaterThan(500 * 1024));
    final small = await prepareProductPhoto(png.buffer.asUint8List());
    expect(small.length, lessThanOrEqualTo(500 * 1024));
    final codec = await ui.instantiateImageCodec(small),
        frame = await codec.getNextFrame();
    expect(frame.image.width, lessThanOrEqualTo(900));
    expect(
      frame.image.width / frame.image.height,
      closeTo(width / height, 0.01),
    );
    frame.image.dispose();
    codec.dispose();
  });
}
