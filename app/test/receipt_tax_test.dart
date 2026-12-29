// The VAT inside a price, counted as the server counts it (vatOf in backend/app.mjs).
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/receipt_tax.dart';

void main() {
  test('the VAT inside a price is 7/107 of it, to the satang', () {
    expect(vatOf(62000), 4056);
    expect(vatOf(10988900), 718900);
    expect(vatOf(0), 0);
  });
}
