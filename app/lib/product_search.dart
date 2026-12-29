import 'store.dart' show Json;

/// Match all words on one SKU before grouping colours and sizes by model.
bool Function(Json) productMatcher(String query) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return (_) => true;
  final words = normalized.split(RegExp(r'\s+'));
  return (product) {
    final text = [
      product['id'],
      product['name'],
      product['supplier'],
      product['color'],
      product['size'],
    ].whereType<Object>().join(' ').toLowerCase();
    return words.every(text.contains);
  };
}
