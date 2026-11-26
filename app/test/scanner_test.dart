import 'dart:io';

import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/platform/scan_setup.dart';

void main() {
  test('the barcode reader the browser needs is handed out by this site, for the scanner release in use', () {
    // The pages may load scripts only from their own address, so the copy
    // must be there, and it must be the one this scanner release works with.
    final script = File('web/$scannerScript');
    expect(script.existsSync(), isTrue, reason: scannerScript);
    expect(script.lengthSync(), greaterThan(100000));
    // Nothing in it that the pages' security policy refuses.
    final source = script.readAsStringSync();
    expect(source.contains('eval('), isFalse);
    expect(source.contains('new Function('), isFalse);
    final lock = File('pubspec.lock').readAsStringSync();
    final version = RegExp(
      r'mobile_scanner:\r?\n(?:.*\r?\n)*?\s+version: "([^"]+)"',
    ).firstMatch(lock)![1];
    expect(
      version,
      scannerPackageVersion,
      reason:
          'mobile_scanner changed: check which @zxing/library version it '
          'pins, replace web/zxing/, then update lib/platform/scan_setup.dart',
    );
  });
}
