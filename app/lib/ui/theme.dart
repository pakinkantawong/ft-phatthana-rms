// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   สี ตัวอักษร และชิ้นส่วนที่ทุกหน้าใช้ร่วมกัน รวมถึงวิธีเขียนเงิน ที่เก็บ และวันที่ให้เหมือนกันทั้งแอป
// │ ■ ใครใช้
// │   ทุกหน้าของแอป (ไม่มีหน้าจอของตัวเอง)
// │ ■ ขั้นตอนหลัก
// │   PageFrame = โครงหน้ามาตรฐาน: แถบบน เนื้อหา แถบรายการค้าง ปุ่มล่าง และถามก่อนออกเมื่อยังไม่บันทึก
// │   FormMemory = จำค่าฟอร์มตอนเปิดหน้า เพื่อรู้ว่าผู้ใช้แก้อะไรไปหรือยัง
// └────────────────────────────────────────────────────────────

// Colours and type, the shared building blocks of every page, and how money, places and dates are written.
import 'package:flutter/material.dart';

import '../store.dart';
import 'guide.dart';
import 'visuals.dart';

export 'visuals.dart';

// ▸ สีหลักของแอป: brand น้ำเงินกรมท่า, cream ครีม, sage เขียวเทา, brown น้ำตาล
// The shop mark keeps its original four colours.
// Navy anchors the shop mark and the bill total. Blue is for actions,
// green for settled money and amber for warnings. Keep the text dark on
// light backgrounds so prices and stock counts are easy to read.
// Colour is never the only sign: a state also has its word or its symbol
// (chosen, done, to be checked, delete).
const brand = Color(0xFF0A2947);
const cream = Color(0xFFF3E4C9);
const sage = Color(0xFFD3D4C0);
const brown = Color(0xFF8B5E3C);
// ▸ canvas = สีพื้นหลังของหน้า, ink = สีตัวอักษร, muted = สีตัวอักษรรอง, line = สีเส้นคั่น
const canvas = Color(0xFFF1F5F9);
const ink = Color(0xFF17222E);
const muted = Color(0xFF42556B);
const line = Color(0xFFC6D3E0);
const actionBlue = Color(0xFF1056A2);
const disabledInk = Color(0xFF526173);
const disabledFill = Color(0xFFDFE6EE);
const dangerInk = Color(0xFFA61B2B);
const dangerTint = Color(0xFFFFE8EB);
const formErrorStyle = TextStyle(
  color: dangerInk,
  fontSize: 17,
  height: 1.45,
  fontWeight: FontWeight.w600,
);
const successTint = Color(0xFFE0F5EC);

// ▸ fieldLine = สีกรอบของช่องกรอก
/// The outline of a field: darker than a card's edge, so a place to type is
/// seen as one on a white card as well as on the page.
const fieldLine = Color(0xFF697F96);
// ▸ green = สีของสิ่งที่สำเร็จ/เงินเข้า
const green = Color(0xFF006249);

// ▸ amber = สีเตือน
/// The brown, a little darker than the palette's so that words in it read on
/// the cream of a notice.
const amber = Color(0xFF85400B);

// ▸ brandTint = พื้นสีอ่อนของสิ่งที่เลือก, warningTint = พื้นสีของกล่องเตือน
/// Behind something chosen or something to press that is not the main
/// action: a light blue, with the navy on it.
const brandTint = Color(0xFFE0EEFC);
const warningTint = Color(0xFFFFEED0);

// ▸ จำกัดการขยายตัวอักษรของเครื่องไม่ให้เกิน 200%
/// The app follows the phone's own text-size setting up to twice the normal
/// size, the largest every screen is laid out and tested for
/// (test/large_text_test.dart). Past that the size stays at 200%.
Widget readableText(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(context).copyWith(
    textScaler: MediaQuery.textScalerOf(context)
        .clamp(minScaleFactor: 1, maxScaleFactor: 2),
  ),
  child: child ?? const SizedBox.shrink(),
);

// ▸ ━━ ส่วน: ธีมของแอป ━━
// ▸ ธีมของทั้งแอป: สี ตัวอักษร รูปทรงของปุ่ม ช่องกรอก และกล่องโต้ตอบ
ThemeData posTheme() => ThemeData(
  useMaterial3: true,
  fontFamily: 'Sarabun',
  scaffoldBackgroundColor: canvas,
  colorScheme: ColorScheme.fromSeed(seedColor: brand).copyWith(
    primary: brand,
    onPrimary: Colors.white,
    surface: Colors.white,
    onSurface: ink,
    onSurfaceVariant: muted,
    outline: fieldLine,
    error: dangerInk,
  ),
  snackBarTheme: const SnackBarThemeData(
    backgroundColor: brand,
    contentTextStyle: TextStyle(
      fontFamily: 'Sarabun',
      fontSize: 17,
      height: 1.45,
      color: Colors.white,
      fontWeight: FontWeight.w600,
    ),
    actionTextColor: cream,
  ),
  appBarTheme: const AppBarTheme(
    backgroundColor: Colors.white,
    shape: Border(bottom: BorderSide(color: line)),
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    centerTitle: true,
    toolbarHeight: 64,
    titleTextStyle: TextStyle(
      fontFamily: 'Sarabun',
      fontSize: 20,
      fontWeight: FontWeight.w700,
      color: ink,
    ),
  ),
  textTheme: const TextTheme(
    headlineLarge: TextStyle(
      fontSize: 32,
      fontWeight: FontWeight.w700,
      height: 1.25,
      color: ink,
    ),
    headlineSmall: TextStyle(
      fontSize: 24,
      fontWeight: FontWeight.w700,
      height: 1.4,
      color: ink,
    ),
    titleLarge: TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w700,
      color: ink,
    ),
    titleMedium: TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w600,
      color: ink,
    ),
    bodyLarge: TextStyle(
      fontSize: 18,
      height: 1.5,
      color: ink,
      fontFeatures: AppLayout.numbers,
    ),
    bodyMedium: TextStyle(
      fontSize: 18,
      height: 1.5,
      color: ink,
      fontFeatures: AppLayout.numbers,
    ),
    bodySmall: TextStyle(fontSize: 16, height: 1.5, color: muted),
  ),
  cardTheme: CardThemeData(
    color: Colors.white,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: line),
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: Colors.white,
    errorMaxLines: 4,
    errorStyle: const TextStyle(
      color: dangerInk,
      fontSize: 16,
      height: 1.4,
      fontWeight: FontWeight.w600,
    ),
    hintStyle: const TextStyle(color: muted, fontSize: 17),
    labelStyle: const TextStyle(color: muted, fontSize: 17),
    floatingLabelStyle: const TextStyle(
      color: brand,
      fontSize: 20,
      fontWeight: FontWeight.w600,
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    // Every field has a drawn outline: without one, a field on a white card
    // read as a line of text. The label sits in a gap of the outline.
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: fieldLine, width: 1.2),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: fieldLine, width: 1.2),
    ),
    disabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: line, width: 1.2),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: brand, width: 2),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: dangerInk, width: 1.5),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: dangerInk, width: 2),
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(48, 56),
      backgroundColor: actionBlue,
      foregroundColor: Colors.white,
      disabledBackgroundColor: disabledFill,
      disabledForegroundColor: disabledInk,
      textStyle: const TextStyle(
        fontFamily: 'Sarabun',
        fontWeight: FontWeight.w700,
        fontSize: 18,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      disabledForegroundColor: disabledInk,
      disabledBackgroundColor: disabledFill,
      minimumSize: const Size(48, 52),
      foregroundColor: brand,
      backgroundColor: Colors.white,
      side: const BorderSide(color: fieldLine, width: 1.2),
      textStyle: const TextStyle(
        fontFamily: 'Sarabun',
        fontWeight: FontWeight.w600,
        fontSize: 17,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      minimumSize: const Size(48, 48),
      disabledForegroundColor: disabledInk,
      foregroundColor: brand,
      textStyle: const TextStyle(
        fontFamily: 'Sarabun',
        fontWeight: FontWeight.w600,
        fontSize: 17,
      ),
    ),
  ),
  segmentedButtonTheme: SegmentedButtonThemeData(
    style: SegmentedButton.styleFrom(
      minimumSize: const Size(48, 48),
      backgroundColor: Colors.white,
      foregroundColor: ink,
      // The chosen side also carries a tick, so colour is not the
      // only sign.
      selectedBackgroundColor: actionBlue,
      selectedForegroundColor: Colors.white,
      side: const BorderSide(color: fieldLine),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: const TextStyle(fontFamily: 'Sarabun', fontSize: 17),
    ),
  ),
  chipTheme: ChipThemeData(
    backgroundColor: Colors.white,
    side: const BorderSide(color: fieldLine),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    labelStyle: const TextStyle(
      fontFamily: 'Sarabun',
      color: ink,
      fontSize: 16,
    ),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
  ),
  navigationBarTheme: NavigationBarThemeData(
    height: 80,
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    indicatorColor: actionBlue,
    iconTheme: WidgetStateProperty.resolveWith(
      (s) => IconThemeData(
        color: s.contains(WidgetState.selected) ? Colors.white : muted,
      ),
    ),
    labelTextStyle: WidgetStateProperty.resolveWith(
      (s) => TextStyle(
        fontFamily: 'Sarabun',
        fontSize: 16,
        fontWeight: s.contains(WidgetState.selected)
            ? FontWeight.w700
            : FontWeight.w400,
        color: s.contains(WidgetState.selected) ? brand : muted,
      ),
    ),
  ),
  bottomSheetTheme: const BottomSheetThemeData(
    backgroundColor: Colors.white,
    showDragHandle: true,
    surfaceTintColor: Colors.transparent,
  ),
  dialogTheme: const DialogThemeData(
    backgroundColor: Colors.white,
    titleTextStyle: TextStyle(
      fontFamily: 'Sarabun',
      color: ink,
      fontSize: 23,
      fontWeight: FontWeight.w700,
    ),
    contentTextStyle: TextStyle(
      fontFamily: 'Sarabun',
      color: ink,
      fontSize: 18,
      height: 1.5,
    ),
    surfaceTintColor: Colors.transparent,
  ),
  // The calendar on white like every other dialog, not the pink Material
  // derives from the brand colour.
  datePickerTheme: const DatePickerThemeData(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
  ),
  dividerTheme: const DividerThemeData(color: line, thickness: 1, space: 24),
);

// ▸ ชื่อคนพร้อมคำว่า "คุณ" ข้างหน้าหนึ่งครั้ง
/// A person's name with "คุณ" before it, once: some accounts were saved with
/// the word already in the name ("คุณวรวัฒน์").
String personName(Object? value) {
  final name = '${value ?? ''}'.trim();
  return name.isEmpty || name.startsWith('คุณ') ? name : 'คุณ$name';
}

// ▸ ชื่อวิธีชำระที่คนอ่าน: ค่าที่เก็บ 'พร้อมเพย์' แสดงเป็น "โอน QR" ให้ตรงกับปุ่ม "สแกน QR"
/// How a payment method reads on screen: the stored 'พร้อมเพย์' (a transfer
/// to the shop's QR) reads "โอน QR", the same words as the checkout button.
String methodLabel(Object? method) =>
    method == 'พร้อมเพย์' ? 'โอน QR' : '${method ?? ''}';

// ▸ ━━ ส่วน: ตัวช่วยเขียนเงิน ที่เก็บ และวันเวลา ━━
// ▸ แปลงสตางค์เป็นข้อความเงินบาท เช่น ฿1,060
// ▸ ↳ รับ: สตางค์ (null ได้) | คืน: ข้อความเช่น ฿1,060 ใช้ทุกที่ที่แสดงเงิน
String baht(int? value) {
  if (value == null) return 'รอผู้จัดการยืนยันราคา';
  final parts = money(value).split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]},',
  );
  return '฿$whole${parts[1] == '00' ? '' : '.${parts[1]}'}';
}

// ▸ แปลงตำแหน่งเป็นคำ: กล่อง หรือ เชลฟ์
String place(String value) => value == 'box' ? 'กล่อง' : 'เชลฟ์';
// ▸ แปลงข้อความเวลาเป็นเวลาไทย
DateTime bangkok(String value) =>
    DateTime.parse(value).toUtc().add(const Duration(hours: 7));
// ▸ thaiMonths = ชื่อเดือนย่อภาษาไทย
const thaiMonths = [
  'ม.ค.',
  'ก.พ.',
  'มี.ค.',
  'เม.ย.',
  'พ.ค.',
  'มิ.ย.',
  'ก.ค.',
  'ส.ค.',
  'ก.ย.',
  'ต.ค.',
  'พ.ย.',
  'ธ.ค.',
];

// ▸ วันเวลาแบบที่ร้านอ่าน เช่น 4 ต.ค. 2569 09:05 น.
/// A moment as the shop reads it: 4 ต.ค. 2569  09:05 น.
String dateLabel(String value) {
  final d = bangkok(value);
  return '${d.day} ${thaiMonths[d.month - 1]} ${d.year + 543}  ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} น.';
}

// ▸ บิลนี้เป็นของวันนี้หรือไม่
bool isToday(Json sale) {
  final d = bangkok(sale['date']);
  final now = DateTime.now().toUtc().add(const Duration(hours: 7));
  return d.year == now.year && d.month == now.month && d.day == now.day;
}

// ▸ ━━ ส่วน: ของใกล้หมด ━━
// ▸ จำนวนคงเหลือรวม กล่อง + เชลฟ์
int remaining(Json p) => (p['box'] as int) + (p['shelf'] as int);

/// Only exclude an unverified zero when the server explicitly reports it.
/// Older snapshots retain their existing stock alerts.
bool needsOpening(Json p) => p['stock_started'] == false && remaining(p) == 0;

String? stockTask(Json p) {
  if (needsOpening(p)) return 'opening';
  if (remaining(p) == 0) return 'empty';
  if (shelfLow(p) && p['box'] > 0) return 'refill';
  if (boxLow(p) || shelfLow(p)) return 'order';
  return null;
}

bool shelfLow(Json p) =>
    !needsOpening(p) && (p['shelf'] as int) <= (p['threshold'] as int);

// ▸ กล่องใกล้หมดหรือไม่
/// A backend older than 1.8 has no alert point for the box, so no box alert.
bool boxLow(Json p) =>
    !needsOpening(p) &&
    p['box_threshold'] != null &&
    (p['box'] as int) <= (p['box_threshold'] as int);
// ▸ ตำแหน่งที่ระบุใกล้หมดหรือไม่
bool lowAt(Json p, String location) =>
    location == 'box' ? boxLow(p) : shelfLow(p);

// ▸ ใกล้หมดอย่างน้อยหนึ่งที่หรือไม่
/// Needs attention in at least one of the two places.
bool lowStock(Json p) => shelfLow(p) || boxLow(p);

// ▸ คำแนะนำเมื่อของใกล้หมด (เติมจากกล่อง หรือสั่งเพิ่ม)
/// What to do about [items] running low at [location]: a low shelf is refilled
/// from the box when the box has some, a low box means ordering more.
String lowAdvice(Iterable<Json> items, String location) => location == 'box'
    ? 'ควรสั่งเพิ่ม'
    : items.any((p) => (p['box'] as int) > 0)
    ? 'เติมจากกล่องได้'
    : 'ในกล่องไม่มีของ ควรสั่งเพิ่ม';

// ▸ ━━ ส่วน: ข้อความสี ไซซ์ และชื่อสินค้า ━━
// ▸ ข้อความของสีหรือไซซ์ (ว่างถ้าสินค้าไม่มี)
/// A colour or size as the shop wrote it, or '' when the product has none
/// (a ball, a belt). Early products were saved with a placeholder instead.
String optionText(Object? value) {
  final text = '${value ?? ''}'.trim();
  return text == 'ไม่ระบุ' || text == '-' ? '' : text;
}

// ▸ สี และไซซ์ของสินค้าเป็นข้อความ
String colorOf(Map p) => optionText(p['color']);
String sizeOf(Map p) => optionText(p['size']);

// ▸ ต่อข้อความที่ไม่ว่างด้วยตัวคั่น
/// Joins the parts that have something to say: 'ขาว · ไซซ์ M · ฿180.00'.
String dotted(Iterable<Object?> parts, [String sep = ' · ']) =>
    parts.map((v) => '${v ?? ''}').where((v) => v.isNotEmpty).join(sep);

// ▸ ข้อความหลายชิ้นคั่นด้วยจุด ที่ตัดบรรทัดเฉพาะระหว่างชิ้น เป็น StatelessWidget
/// Short facts side by side ("บนเชลฟ์ 8 · ในกล่อง 10"). On a narrow line a
/// whole fact moves down: a number is never left on a line of its own, away
/// from the word it counts.
class Pieces extends StatelessWidget {
  const Pieces(this.parts, {super.key, this.style});
  // ▸ parts = ชิ้นข้อความ
  final List<String> parts;
  // ▸ style = รูปแบบตัวอักษร
  final TextStyle? style;

  // ▸ ข้อความทุกชิ้นต่อกันเป็นบรรทัดเดียว
  /// The facts as one line of text.
  String get text => parts.join(' · ');
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Wrap(
    children: [
      for (final (i, part) in parts.indexed)
        Text(i == 0 ? part : ' · $part', style: style),
    ],
  );
}

// ▸ ข้อความสีและไซซ์ของสินค้า
/// 'สีขาว · ไซซ์ M', 'ไซซ์ M', 'สีขาว', or '' for a product with neither. The
/// words stay on wherever a bill, a cart or a request is checked: "ขาว · 38"
/// leaves the reader to guess which is which.
String variantLabel(Map p, {bool word = true, String sep = ' · '}) => dotted([
  if (colorOf(p).isNotEmpty) word ? 'สี${colorOf(p)}' : colorOf(p),
  if (sizeOf(p).isNotEmpty) word ? 'ไซซ์ ${sizeOf(p)}' : sizeOf(p),
], sep);

// ▸ สี/ไซซ์ของสินค้า ถ้าไม่มีใช้ชื่อสินค้า
/// What tells an item apart from the others of its product; its name when
/// nothing does.
String variantOrName(Map p) {
  final v = variantLabel(p, word: false);
  return v.isEmpty ? '${p['name']}' : v;
}

// ▸ ชื่อสินค้าพร้อมสีและไซซ์
/// The product's name with its colour and size when it has them.
String productLabel(Map p) =>
    dotted([modelName(p), colorOf(p), sizeOf(p)], ' ');

/// Card identity only. Always use the original SKU and model for writes.
/// Check the full catalogue before filtering so a search cannot hide conflicts.
Map<String, String> displayModels(List<Json> products) {
  final families = <(Object?, Object?, Object?, Object?), List<Json>>{};
  final counts = <String, int>{};
  for (final p in products) {
    final id = p['model_id'] as String?;
    if (id == null) continue;
    counts[id] = (counts[id] ?? 0) + 1;
    final key = (p['supplier_id'], p['name'], p['category'], p['unit']);
    families.putIfAbsent(key, () => []).add(p);
  }
  final result = <String, String>{};
  for (final rows in families.values) {
    if (rows.length < 2 ||
        rows.first['supplier_id'] == null ||
        optionText(rows.first['name']).isEmpty) {
      continue;
    }
    final ids = rows.map((p) => p['model_id'] as String).toSet();
    if (ids.length < 2 ||
        ids.fold<int>(0, (n, id) => n + counts[id]!) != rows.length) {
      continue;
    }
    final variants = <(String, String)>{};
    if (rows.any(
      (p) =>
          sizeOf(p).isEmpty ||
          !variants.add((colorOf(p).toLowerCase(), sizeOf(p).toLowerCase())),
    )) {
      continue;
    }
    for (final id in ids) {
      result[id] = ids.first;
    }
  }
  return result;
}

String displayKey(Json p, Map<String, String> models) =>
    models[p['model_id']] ?? p['model_id'] ?? p['name'];

// ▸ ชื่อรุ่นพร้อมชื่อบริษัทข้างหน้า (ถ้ารู้)
/// The product's name with its company before it, when known: the names in
/// the shop's file are the companies' own model codes ("ลีก้า · L-105").
String modelName(Map p) => dotted([p['supplier'], p['name']]);

// ▸ เรียงสี/ไซซ์ของรุ่นเดียวกัน: สีก่อน แล้วไซซ์จากเล็กไปใหญ่ (S M L XL, 36 38 40)
/// Orders the items of one product as they hang: by colour, then size from
/// small to large. Letter sizes go S, M, L, XL (a prefix such as the J of
/// "JS" keeps its own row of sizes); numbers go by value; anything else by
/// its letters.
int compareVariants(Map a, Map b) {
  final byColor = colorOf(a).compareTo(colorOf(b));
  if (byColor != 0) return byColor;
  const order = {
    'XXXS': 0, 'XXS': 1, 'XS': 2, 'SS': 3, 'S': 4, 'M': 5, 'L': 6, //
    'XL': 7, 'XXL': 8, '2XL': 8, 'XXXL': 9, '3XL': 9, '4XL': 10, '5XL': 11,
  };
  (String, num, String) key(Map p) {
    final size = sizeOf(p).toUpperCase().replaceAll(' ', '');
    final n = num.tryParse(size);
    if (n != null) return ('', n, '');
    final large = RegExp(r'^(\d+)X?L$').firstMatch(size);
    if (large != null) return ('\u0001', 6 + int.parse(large[1]!), size);
    final m = RegExp(
      r'^(.*?)(XXXS|XXS|XS|SS|S|M|L|XL|XXL|2XL|XXXL|3XL|4XL|5XL)$',
    ).firstMatch(size);
    // Numbers first, then each run of letter sizes (S M L, then JS JM JL).
    if (m != null) return ('${m.group(1)!}', order[m.group(2)]!, '');
    return ('￿', 0, size);
  }

  final x = key(a), y = key(b);
  return x.$1 != y.$1
      ? x.$1.compareTo(y.$1)
      : x.$2 != y.$2
      ? x.$2.compareTo(y.$2)
      : x.$3.compareTo(y.$3);
}

// ▸ ━━ ส่วน: ชิ้นส่วนแสดงผลที่ใช้ร่วมกัน ━━
// ▸ แถบเลือกหมวดสินค้า เป็น StatelessWidget เพราะค่าที่เลือกเก็บอยู่ที่หน้าที่ใช้
/// The shop's categories as one tap each, to narrow a product list. Nothing
/// is shown until a product has been put in a category.
class CategoryBar extends StatelessWidget {
  const CategoryBar({
    super.key,
    required this.categories,
    required this.selected,
    required this.onChanged,
  });
  // ▸ categories = หมวดทั้งหมด
  final List<String> categories;
  // ▸ selected = หมวดที่เลือกอยู่
  final String? selected;
  // ▸ onChanged = ฟังก์ชันเมื่อเลือกหมวด
  final ValueChanged<String?> onChanged;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    if (categories.isEmpty) return const SizedBox.shrink();
    final chips = [
      for (final c in <String?>[null, ...categories])
        ChoiceChip(
          key: Key('category-${c ?? 'all'}'),
          label: Text(c ?? 'ทุกหมวด'),
          selected: selected == c,
          showCheckmark: false,
          selectedColor: brand,
          labelStyle: TextStyle(color: selected == c ? Colors.white : ink),
          onSelected: (_) => onChanged(c),
        ),
    ];
    // With large text the chips would stack and push the products off the
    // screen: they take one line that scrolls sideways instead.
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: largeText(context)
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final chip in chips)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: chip,
                    ),
                ],
              ),
            )
          : Wrap(spacing: 8, runSpacing: 4, children: chips),
    );
  }
}

// ▸ ตัวอักษรของเครื่องถูกตั้งให้ใหญ่กว่าปกติมาก (เกิน 130%) หรือไม่
/// The phone's text is set clearly larger than normal (above 130%).
bool largeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(100) > 130;

// ▸ พื้นหลังของทุกหน้า เป็น StatelessWidget
/// What lies behind every screen.
class PageBackdrop extends StatelessWidget {
  const PageBackdrop({super.key, required this.child});
  final Widget child;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  // The page behind every screen is one calm blue-grey, painted by the
  // Scaffold itself (scaffoldBackgroundColor). This widget used to draw a
  // gradient; it stays as the one place to change the backdrop, and
  // paints nothing, because list rows draw their ink on what is behind them.
  @override
  Widget build(BuildContext context) => child;
}

// ▸ shopName, systemName = ชื่อร้านและชื่อระบบ ใช้ที่เดียวกันทั้งแอป
/// The shop's name, said the same everywhere.
const shopName = 'F.T. พัฒนา';
const systemName = 'F.T. พัฒนา Cloud RMS';

// ▸ ผู้ออกใบเสร็จตามมาตรา 105 ทวิ: ชื่อนิติบุคคล ที่อยู่ และเลขประจำตัวผู้เสียภาษี
/// Who issues the receipts, as the Revenue Code asks of a receipt (มาตรา
/// 105 ทวิ): the partnership's name, its address and its tax number.
const shopLegalName = 'ห้างหุ้นส่วนจำกัด เอฟ.ที.พัฒนา 2556';
const shopAddress = '20/1 ถ.วิชยานนท์ ต.ช้างม่อย\nอ.เมือง จ.เชียงใหม่ 50300';
const shopTaxId = '0503556006443';
const shopPhone = '083-152-1326';

/// The issuer's lines as printed under the shop's name.
const shopIssuer =
    '$shopLegalName\n$shopAddress\nเลขประจำตัวผู้เสียภาษี $shopTaxId\nโทร $shopPhone';

// ▸ โลโก้ของร้าน เป็น StatelessWidget
/// The shop's mark: "F.T." in cream on a navy badge, with sage dots and a
/// brown line, the shop's four colours. It is drawn, not written, so it
/// looks the same at every size and does not grow with the reading size.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.width = 44});
  // ▸ width = ความกว้างของโลโก้
  final double width;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Semantics(
    label: shopName,
    image: true,
    child: CustomPaint(size: Size.square(width), painter: const _MarkPainter()),
  );
}

// ▸ ตัววาดโลโก้ ใช้ CustomPainter เพราะวาดรูปทรงเอง
class _MarkPainter extends CustomPainter {
  const _MarkPainter();
  // ▸ bars = ตำแหน่งและขนาดของแท่งที่ประกอบเป็นตัวอักษร F และ T
  // In a 100 x 100 square: x, y, width, height of the bars of F and of T.
  static const bars = <List<double>>[
    [17.0, 23.0, 11.0, 42.0],
    [17.0, 23.0, 24.0, 10.0],
    [17.0, 40.0, 20.0, 9.0],
    [49.0, 23.0, 28.0, 10.0],
    [57.5, 23.0, 11.0, 42.0],
  ];
  // ▸ paint: วาดรูปลงบนผืนผ้าใบ
  @override
  void paint(Canvas c, Size size) {
    final u = size.width / 100;
    RRect box(double x, double y, double w, double h, double r) =>
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x * u, y * u, w * u, h * u),
          Radius.circular(r * u),
        );
    c.drawRRect(box(0, 0, 100, 100, 22), Paint()..color = brand);
    final letter = Paint()..color = cream;
    for (final b in bars) {
      c.drawRRect(box(b[0], b[1], b[2], b[3], 1.2), letter);
    }
    final dot = Paint()..color = sage;
    c.drawCircle(Offset(44.5 * u, 60.5 * u), 4.5 * u, dot);
    c.drawCircle(Offset(79 * u, 60.5 * u), 4.5 * u, dot);
    c.drawRRect(box(17, 73, 66.5, 5, 2.5), Paint()..color = brown);
  }

  // ▸ shouldRepaint: บอกว่าต้องวาดใหม่หรือไม่เมื่อค่าเปลี่ยน
  @override
  bool shouldRepaint(_MarkPainter old) => false;
}

// ▸ ป้ายสถานะเล็ก ๆ เป็น StatelessWidget
class StatusTag extends StatelessWidget {
  const StatusTag(
    this.label, {
    super.key,
    this.warning = false,
    this.cancelled = false,
  });
  final bool cancelled;
  // ▸ label = ข้อความบนป้าย
  final String label;
  // ▸ warning = ใช้สีเตือนหรือไม่
  final bool warning;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: cancelled
          ? dangerTint
          : warning
          ? warningTint
          : successTint,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 16,
        color: cancelled
            ? dangerInk
            : warning
            ? amber
            : green,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

// ▸ กล่องคำอธิบายสั้นพร้อมไอคอน เป็น StatelessWidget
/// A short explanation with the brand info icon.
class InfoNote extends StatelessWidget {
  const InfoNote(this.text, {super.key, this.icon = Icons.info_outline});
  // ▸ text = ข้อความ, icon = ไอคอน
  final String text;
  final IconData icon;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: brand, size: 19),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 16, color: muted, height: 1.55),
          ),
        ),
      ],
    ),
  );
}

// ▸ เหตุผลที่ยังบันทึกไม่ได้ (ออฟไลน์ หรือมีรายการค้าง) null = บันทึกได้
// ▸ ↳ รับ: store | คืน: ข้อความที่บอกผู้ใช้ หรือ null | ใช้ปิดปุ่มบันทึกของทุกหน้า
/// Why nothing can be saved right now, as what to do about it: no connection,
/// or an earlier command whose result is not known yet. Null when it can.
String? saveBlocked(PosStore s) => !s.online
    ? 'ยังไม่เชื่อมต่อ ตรวจอินเทอร์เน็ตก่อนบันทึก'
    : s.pending != null
    ? 'กด “ตรวจผลรายการนี้” ก่อนบันทึกอีกครั้ง'
    : null;

// ▸ ตัวหุ้มปุ่มที่บอกเหตุผลเมื่อปุ่มกดไม่ได้ เป็น StatelessWidget
/// A button with, just above it, the reason it cannot be pressed. A greyed
/// button alone leaves the user guessing what is missing.
class WhyNot extends StatelessWidget {
  const WhyNot({super.key, required this.reason, required this.child});
  // ▸ reason = เหตุผล (null = กดได้)
  final String? reason;
  // ▸ child = ปุ่มที่ถูกหุ้ม
  final Widget child;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (reason != null)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: warningTint,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            reason!,
            key: const Key('why-not'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: amber,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      child,
    ],
  );
}

// ▸ การ์ดพื้นขาวมุมโค้งของแอป เป็น StatelessWidget
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.color,
  });
  // ▸ child = เนื้อหา, padding = ระยะขอบใน, color = สีพื้น
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Card(
    color: color,
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

// ▸ หัวข้อของส่วนในหน้า เป็น StatelessWidget
class SectionLabel extends StatelessWidget {
  const SectionLabel(
    this.text, {
    super.key,
    this.trailing,
    this.padding = const EdgeInsets.only(top: 24, bottom: 14),
  });
  // ▸ text = ข้อความหัวข้อ
  final String text;
  final EdgeInsetsGeometry padding;
  // ▸ trailing = widget ด้านขวาของหัวข้อ
  final Widget? trailing;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Row(
      children: [
        Container(
          width: 5,
          height: 24,
          margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(
            color: actionBlue,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: ink,
              fontSize: 18,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

// ▸ แถวที่แตะได้พร้อมไอคอน (รายการเมนู) เป็น StatelessWidget
class ActionRow extends StatelessWidget {
  const ActionRow(
    this.title,
    this.icon,
    this.onTap, {
    super.key,
    this.subtitle,
    this.trailing,
    this.color = brand,
  });
  // ▸ title, icon, onTap, subtitle, trailing, color = ชื่อ ไอคอน ฟังก์ชันเมื่อแตะ คำอธิบาย ของด้านขวา และสี
  final String title;
  final IconData icon;
  final VoidCallback? onTap;
  final String? subtitle;
  final Widget? trailing;
  final Color color;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
    minVerticalPadding: 12,
    leading: Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: brandTint,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: color, size: 23),
    ),
    title: Text(
      title,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
    ),
    subtitle: subtitle == null
        ? null
        : Text(subtitle!, style: const TextStyle(fontSize: 15, color: muted)),
    trailing:
        trailing ?? const Icon(Icons.chevron_right, size: 20, color: brand),
    onTap: onTap,
  );
}

// ▸ หน้าว่างพร้อมคำอธิบาย เป็น StatelessWidget
class EmptyState extends StatelessWidget {
  const EmptyState(
    this.title,
    this.message, {
    super.key,
    this.icon = Icons.search_off_rounded,
    this.action,
  });
  // ▸ title, message = หัวเรื่องและคำอธิบาย
  final String title, message;
  // ▸ icon = ไอคอน
  final IconData icon;
  // ▸ action = ปุ่มที่ให้ทำต่อ (ถ้ามี)
  final Widget? action;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ShopIllustration(
            scene: icon == Icons.receipt_long_outlined ? 'receipt' : 'sale',
            width: 112,
            height: 88,
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (message.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted, fontSize: 15),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    ),
  );
}

// ▸ เวลาเป็นข้อความ เช่น 14:32 น.
/// "14:32 น." of a moment, in the shop's time.
String clock(DateTime at) {
  final d = at.toUtc().add(const Duration(hours: 7));
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} น.';
}

// ▸ ป้ายบอกสถานะการเชื่อมต่อกับเซิร์ฟเวอร์ เป็น StatelessWidget ที่วาดใหม่ตาม store
class OnlineBadge extends StatelessWidget {
  const OnlineBadge(this.store, {super.key, this.showTime = false});
  final PosStore store;

  // ▸ showTime = แสดงเวลาที่อ่านข้อมูลล่าสุดหรือไม่
  /// Under the tag, when the data on screen was last read from the server.
  final bool showTime;
  // ▸ ListenableBuilder วาดใหม่เมื่อสถานะการเชื่อมต่อเปลี่ยน
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      // Three states, each with its own words: no connection; connected but
      // other phones' changes no longer arrive by themselves; all well.
      final label = !store.online
          ? 'ยังไม่เชื่อมต่อ'
          : store.liveBehind
          ? 'ข้อมูลอาจเก่า'
          : 'เชื่อมต่อแล้ว';
      final fine = store.online && !store.liveBehind;
      final time = store.online && store.syncedAt != null
          ? 'ข้อมูล ${clock(store.syncedAt!)}'
          : null;
      // With large text the words would push the signed-in name off the bar:
      // the tag becomes a symbol with the same colours, and the strip below
      // the bar says in words whatever is not well.
      if (largeText(context)) {
        return Tooltip(
          message: time == null ? label : '$label · $time',
          child: Icon(
            !store.online
                ? Icons.cloud_off
                : fine
                ? Icons.cloud_done_outlined
                : Icons.sync_problem,
            color: fine ? green : amber,
            size: 24,
          ),
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          StatusTag(label, warning: !fine),
          if (showTime && time != null)
            Text(
              time,
              key: const Key('synced-at'),
              style: const TextStyle(
                fontSize: 15,
                color: muted,
                fontWeight: FontWeight.w400,
              ),
            ),
        ],
      );
    },
  );
}

// ▸ ━━ ส่วน: ปุ่มเพิ่มลดจำนวน ━━
// ▸ ปุ่ม − จำนวน + เป็น StatelessWidget เพราะค่าถูกเก็บโดยหน้าที่ใช้
class StepperControl extends StatelessWidget {
  const StepperControl({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 1,
    this.max = 9999,
    this.enabled = true,
  });
  // ▸ value, min, max = ค่าปัจจุบัน ค่าน้อยสุด ค่ามากสุด
  final int value, min, max;
  // ▸ enabled = แก้ได้หรือไม่
  final bool enabled;
  // ▸ onChanged = ฟังก์ชันเมื่อค่าเปลี่ยน
  final ValueChanged<int> onChanged;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: fieldLine),
      borderRadius: BorderRadius.circular(24),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _StepButton(
          tooltip: 'ลดจำนวน',
          word: 'ลด',
          icon: Icons.remove,
          onTap: enabled && value > min ? () => onChanged(value - 1) : null,
        ),
        SizedBox(
          width: 36,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
        _StepButton(
          tooltip: 'เพิ่มจำนวน',
          word: 'เพิ่ม',
          icon: Icons.add,
          onTap: enabled && value < max ? () => onChanged(value + 1) : null,
        ),
      ],
    ),
  );
}

// ▸ ปุ่ม − / + ที่มีคำกำกับใต้ไอคอน ("ลด" "เพิ่ม") และพื้นที่กดใหญ่ 52 จุด
/// A − or + with its word under it and a 52-point target, for older hands.
class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.tooltip,
    required this.word,
    required this.icon,
    required this.onTap,
  });
  final String tooltip, word;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null ? disabledInk : actionBlue;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        // At least 52 points; it grows with large text instead of cutting it.
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 52, minHeight: 52),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: color),
              Text(
                word,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.1,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ▸ ช่องจำนวนที่พิมพ์หรือกด − + ได้ เป็น StatefulWidget เพราะมีช่องกรอกและข้อความผิดพลาดของตัวเอง
/// Quantity that can be stepped or typed: receiving 120 pieces should not
/// take 119 taps.
class QuantityPill extends StatefulWidget {
  const QuantityPill({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 1,
    this.max = 9999,
    this.enabled = true,
    this.fieldKey,
    this.onProblem,
  });
  // ▸ value, min, max = ค่าปัจจุบัน ค่าน้อยสุด ค่ามากสุด
  final int value, min, max;
  // ▸ enabled = แก้ได้หรือไม่
  final bool enabled;

  // ▸ onChanged = ฟังก์ชันเมื่อได้จำนวนที่ถูกต้อง
  /// Called with every valid typed or stepped quantity, and with 0 while
  /// the field is empty, not a number or out of range.
  final ValueChanged<int> onChanged;

  // ▸ onProblem = ฟังก์ชันแจ้งเมื่อพิมพ์ผิดหรือกลับมาถูก
  /// Called with what is wrong with what was typed ("ใส่ตัวเลข 0–100"), and
  /// with null once it is a number in range or the field is empty. A wrong
  /// entry is not the same as zero, and the page can say so.
  final ValueChanged<String?>? onProblem;
  // ▸ fieldKey = key ของช่องกรอก สำหรับชุดทดสอบ
  final Key? fieldKey;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<QuantityPill> createState() => _QuantityPillState();
}

// ▸ ใส่จุลภาคคั่นหลักพัน
/// 9999 as "9,999".
String grouped(int n) =>
    '$n'.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

// ▸ State ของช่องจำนวน
class _QuantityPillState extends State<QuantityPill> {
  // ▸ text = ตัวควบคุมช่องกรอก
  late final text = TextEditingController(text: '${widget.value}');
  // ▸ problem = ข้อความว่าพิมพ์ผิดอย่างไร
  String? problem;
  // ▸ didUpdateWidget: ถูกเรียกเมื่อ widget แม่ส่งค่าใหม่มา
  @override
  void didUpdateWidget(covariant QuantityPill old) {
    super.didUpdateWidget(old);
    // Follow changes made elsewhere, but never rewrite what is being typed.
    if (widget.value != 0 && int.tryParse(text.text) != widget.value) {
      text.text = '${widget.value}';
    }
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  // ▸ จำและแจ้งว่าพิมพ์ผิดอย่างไร
  void _say(String? wrong) {
    if (wrong == problem) return;
    setState(() => problem = wrong);
    widget.onProblem?.call(wrong);
  }

  // ▸ เพิ่มหรือลดจำนวนตามปุ่ม − +
  void step(int by) {
    final next = (widget.value + by).clamp(widget.min, widget.max);
    text.text = '$next';
    _say(null);
    widget.onChanged(next);
  }

  // ▸ เมื่อพิมพ์ตัวเลข: ตรวจแล้วแจ้งค่าใหม่หรือข้อผิดพลาด
  // ▸ ↳ รับ: ข้อความที่พิมพ์ | ค่านอกช่วง min–max แจ้งข้อผิดพลาดและส่งค่า 0 ให้หน้าที่ใช้
  void typed(String v) {
    final raw = v.trim(), n = int.tryParse(raw);
    final ok = n != null && n >= widget.min && n <= widget.max;
    _say(
      raw.isEmpty || ok
          ? null
          : 'ใส่ตัวเลข ${grouped(widget.min)}–${grouped(widget.max)}',
    );
    widget.onChanged(ok ? n : 0);
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 17, fontWeight: FontWeight.w700);
    // As wide as the largest number allowed, at the size of text the person
    // has chosen: a long number is read whole, not cut at a fixed width.
    final painter = TextPainter(
      text: TextSpan(
        text: '${widget.max}',
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width + 28;
    painter.dispose();
    OutlineInputBorder edge(Color color, double width) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: color, width: width),
    );
    final wrong = problem != null;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: fieldLine),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'ลดจำนวน',
            onPressed: widget.enabled && widget.value > widget.min
                ? () => step(-1)
                : null,
            icon: const Icon(Icons.remove, size: 18),
          ),
          SizedBox(
            width: width,
            // A drawn box: the number between − and + can be typed, and
            // looks like it.
            child: Semantics(
              label: 'จำนวน พิมพ์ตัวเลขได้',
              child: TextField(
                key: widget.fieldKey,
                controller: text,
                enabled: widget.enabled,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                style: style,
                onChanged: typed,
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 4,
                  ),
                  border: edge(fieldLine, 1.2),
                  enabledBorder: edge(
                    wrong ? dangerInk : fieldLine,
                    wrong ? 1.8 : 1.2,
                  ),
                  disabledBorder: edge(line, 1.2),
                  focusedBorder: edge(wrong ? dangerInk : brand, 2),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'เพิ่มจำนวน',
            onPressed: widget.enabled && widget.value < widget.max
                ? () => step(1)
                : null,
            icon: const Icon(Icons.add, size: 18),
          ),
        ],
      ),
    );
  }
}

// ▸ แสดงข้อความสั้นด้านล่างจอ
// A new message takes the place of the one showing: in a row of scans or
// taps, what is said is about the last one, not a queue of older ones.
void toast(BuildContext context, Object message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$message')));

// ▸ รูปย่อของสินค้าที่วาดจากชื่อ เป็น StatelessWidget
/// Product thumbnail drawn from the product name (no photos are stored).
class ProductThumb extends StatelessWidget {
  const ProductThumb(this.name, {super.key, this.size = 72});
  // ▸ name = ชื่อสินค้า
  final String name;
  // ▸ size = ขนาดของรูป
  final double size;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) {
    final kind = name.contains('กางเกง') || name.contains('กระโปรง')
        ? 1
        : name.contains('ถุงเท้า')
        ? 3
        : name.contains('พละ') ||
              name.contains('กีฬา') ||
              name.contains('วอร์ม')
        ? 2
        : name.contains('เสื้อ')
        ? 0
        : -1;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: brandTint,
        borderRadius: BorderRadius.circular(16),
      ),
      child: kind < 0
          ? Icon(
              Icons.local_mall_outlined,
              color: brand.withValues(alpha: .7),
              size: size * .42,
            )
          : ProductArt(kind: kind, label: name),
    );
  }
}

// ▸ evidenceBusy = มีรูปหลักฐานกำลังส่งอยู่หรือไม่ (ทั้งแอปใช้ร่วมกัน หน้าจะยังไม่ให้บันทึก)
/// True while an evidence photo is on its way to the server. Every page frame
/// listens: its save button waits and the page cannot be left, so a record is
/// never saved without the photo the person believes is attached.
final evidenceBusy = ValueNotifier<bool>(false);

// ▸ ━━ ส่วน: ความจำของฟอร์ม และแถบรายการค้าง ━━
// ▸ mixin FormMemory = ความสามารถเสริมของ State แบบฟอร์ม: จำค่าตอนเปิดหน้าเพื่อรู้ว่ามีการแก้ที่ยังไม่บันทึก
/// For a form: remembers what it held when it opened, so that leaving asks
/// only when something was really changed, never for a form that was only
/// looked at.
mixin FormMemory<T extends StatefulWidget> on State<T> {
  // ▸ ค่าทั้งหมดของฟอร์มเป็นข้อความเดียว (หน้าที่ใช้ต้องเขียนเอง)
  /// Everything the form holds, as one text.
  String get held;
  // ▸ _openedWith = ค่าของฟอร์มตอนเปิดหน้า
  String? _openedWith;
  // ▸ จำค่าของฟอร์มตอนเปิดหน้า
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _openedWith ??= held;
  }

  // ▸ ผู้ใช้แก้อะไรไปจากตอนเปิดหน้าหรือยัง
  /// What is typed or chosen is not what the page opened with.
  bool get changed => _openedWith != null && held != _openedWith;
}

// ▸ แถบแจ้งรายการที่ส่งแล้วยังไม่ทราบผล เป็น StatefulWidget เพราะมีสถานะกำลังตรวจผล
/// A save whose answer never came, checked from the page it was made on:
/// the person does not have to go back to the main page or guess whether to
/// press save again. The request is asked again under its own key, so a save
/// that did go through is never made twice.
class PendingStrip extends StatefulWidget {
  const PendingStrip({
    super.key,
    required this.store,
    this.saves = const [],
    this.onSaved,
  });
  final PosStore store;
  // ▸ saves = คำสั่งที่หน้านี้ส่ง (ใช้จับคู่กับรายการค้าง)
  final List<String> saves;
  // ▸ onSaved = ฟังก์ชันเมื่อรายการค้างสำเร็จ
  final ValueChanged<Json>? onSaved;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<PendingStrip> createState() => _PendingStripState();
}

// ▸ State ของแถบรายการค้าง
class _PendingStripState extends State<PendingStrip> {
  // ▸ checking = กำลังตรวจผลกับเซิร์ฟเวอร์
  bool checking = false;
  // ▸ note = ข้อความผลการตรวจ
  String? note;

  // ▸ คำสั่งที่ยังไม่ทราบผลเป็นของหน้านี้หรือไม่
  /// The unanswered save was made on this page.
  bool get mine {
    final path = '${widget.store.pending?['path']}';
    return widget.saves.any(path.startsWith);
  }

  // ▸ ตรวจผลของคำสั่งที่ค้างกับเซิร์ฟเวอร์
  // ▸ ↳ เรียกเมื่อ: กด "ตรวจผล" ในแถบรายการค้าง | ถามซ้ำด้วยกุญแจเดิม จึงไม่บันทึกซ้ำ
  Future<void> check() async {
    // The strip is gone the moment the answer is in, so what must outlive it
    // is taken now.
    final messenger = ScaffoldMessenger.of(context);
    final own = mine, sale = widget.store.pending?['path'] == '/api/sales';
    final saved = widget.onSaved;
    setState(() {
      checking = true;
      note = null;
    });
    try {
      final result = await widget.store.retryPending();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            own
                ? 'ตรวจแล้ว: บันทึกสำเร็จ ไม่ต้องบันทึกซ้ำ'
                : sale
                ? 'ตรวจแล้ว: การขายก่อนหน้าบันทึกสำเร็จ ดูใบเสร็จได้ที่ “บิลขาย”'
                : 'ตรวจแล้ว: รายการก่อนหน้าบันทึกสำเร็จ',
          ),
        ),
      );
      if (own) saved?.call(result);
    } catch (e) {
      if (widget.store.pending == null) {
        // The server refused it for good: nothing was saved.
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'ตรวจแล้ว: รายการนั้นไม่ได้ถูกบันทึก ($e) บันทึกใหม่ได้',
            ),
          ),
        );
      } else if (mounted) {
        setState(() => note = 'ยังตรวจไม่ได้: $e');
      }
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Container(
    key: const Key('pending-here'),
    color: warningTint,
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          checking
              ? 'กำลังตรวจผล…'
              : mine
              ? 'ยังไม่ทราบผลของรายการที่เพิ่งบันทึกในหน้านี้'
              : 'รายการก่อนหน้ายังไม่ทราบผล',
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: amber,
          ),
        ),
        Text(
          mine
              ? 'อย่าบันทึกซ้ำ ให้กด “ตรวจผลรายการนี้”'
              : 'กด “ตรวจผลรายการนี้” ก่อนเริ่มรายการใหม่',
          style: const TextStyle(fontSize: 16, height: 1.5),
        ),
        if (note != null)
          Text(
            note!,
            key: const Key('pending-note'),
            style: const TextStyle(fontSize: 15, color: amber),
          ),
        const SizedBox(height: 10),
        FilledButton(
          key: const Key('check-pending-here'),
          onPressed: checking || !widget.store.online ? null : check,
          child: Text(
            checking
                ? 'กำลังตรวจ…'
                : !widget.store.online
                ? 'รอเชื่อมต่ออินเทอร์เน็ต'
                : 'ตรวจผลรายการนี้',
          ),
        ),
      ],
    ),
  );
}

// ▸ ข้อความโหลดไม่สำเร็จพร้อมปุ่มลองใหม่ เป็น StatelessWidget
/// A page that could not load says so and offers to try again, right there.
class LoadFailed extends StatelessWidget {
  const LoadFailed(this.message, {super.key, required this.onRetry});
  // ▸ message = ข้อความ
  final String message;
  // ▸ onRetry = ฟังก์ชันลองใหม่
  final VoidCallback? onRetry;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.cloud_off, size: 40, color: muted),
        const SizedBox(height: 8),
        const Text(
          'เปิดข้อมูลไม่สำเร็จ',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: muted),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('retry-load'),
          onPressed: onRetry,
          child: const Text('ลองใหม่'),
        ),
      ],
    ),
  );
}

// ▸ เปิดกล่องเลือกวันที่แบบของร้าน (แสดงปี พ.ศ.)
// ▸ ↳ รับ: context, title, initial (วันที่เริ่ม), first–last (ช่วงที่เลือกได้) | คืน: วันที่ หรือ null
/// The shop's date picker. The picker counts years in ค.ศ. while the app
/// writes dates in พ.ศ., so its heading says the year both ways.
Future<DateTime?> pickShopDate(
  BuildContext context, {
  required String title,
  required DateTime initial,
  required DateTime first,
  required DateTime last,
  String confirm = 'เลือกวันนี้',
}) => showDatePicker(
  context: context,
  initialDate: initial,
  firstDate: first,
  lastDate: last,
  helpText: '$title · ปี ค.ศ. ${initial.year} คือ พ.ศ. ${initial.year + 543}',
  cancelText: 'กลับไปก่อน',
  confirmText: confirm,
  fieldLabelText: 'วัน/เดือน/ปี ค.ศ.',
  fieldHintText: 'วว/ดด/ปปปป',
  errorFormatText: 'พิมพ์เป็น วัน/เดือน/ปี ค.ศ. เช่น 4/10/2026',
  errorInvalidText: 'วันที่นี้เลือกไม่ได้',
);

// ▸ ━━ ส่วน: PageFrame — โครงหน้ามาตรฐาน ━━
// ▸ PageFrame = โครงหน้ามาตรฐานของแอป (หัวเรื่อง ปุ่มกลับ ปุ่มวิธีทำ แถบรายการค้าง ปุ่มล่าง) เป็น StatelessWidget ที่หุ้ม Scaffold ไว้ ทุกหน้างานจึงเหมือนกัน
class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.title,
    required this.store,
    required this.child,
    this.bottom,
    this.actions,
    this.subtitle,
    this.step,
    this.busy = false,
    this.unsaved = false,
    this.unsavedNow,
    this.onDiscardDraft,
    this.help,
    this.saves = const [],
    this.onPendingSaved,
    this.pendingStrip = true,
  });
  // ▸ title = หัวเรื่องของหน้า
  final String title;
  // ▸ store = สถานะของแอป
  final PosStore store;
  // ▸ child = เนื้อหาของหน้า
  final Widget child;

  // ▸ busy = กำลังส่งคำสั่ง (ล็อกจอไว้)
  /// The page is saving: it cannot be left until the answer is in, so nobody
  /// walks away from a save and repeats it; and what was typed is locked, so
  /// the screen cannot show something other than what is being sent.
  final bool busy;

  // ▸ unsaved = มีข้อมูลที่ยังไม่บันทึก (ถามก่อนออก)
  /// Something was typed here that is not saved yet: leaving asks first.
  final bool unsaved;

  /// The same question for a form whose fields are not watched one by one:
  /// asked at the moment of leaving, true when what is typed is not what the
  /// page opened with. A form that was only looked at is left without a
  /// question.
  final bool Function()? unsavedNow;

  // ▸ onDiscardDraft = ฟังก์ชันล้างร่างที่เก็บในเครื่อง
  /// The page keeps its unfinished work on the phone. Leaving then says that
  /// it is kept, and offers to clear it instead; this clears it.
  final VoidCallback? onDiscardDraft;

  // ▸ help = หัวข้อคู่มือของปุ่ม "วิธีทำ"
  /// The job this page does, by its name in the guide: the header then has a
  /// "วิธีทำ" button that opens its steps over the page.
  final String? help;

  // ▸ saves = คำสั่งที่หน้านี้ส่ง
  /// The API paths (or their beginnings) this page saves to. A save from
  /// here that got no answer is then said to be this page's own, and once
  /// the server confirms it [onPendingSaved] gets its result.
  final List<String> saves;
  // ▸ onPendingSaved = ฟังก์ชันเมื่อรายการค้างสำเร็จ
  final ValueChanged<Json>? onPendingSaved;

  // ▸ pendingStrip = แสดงแถบรายการค้างหรือไม่
  /// The strip that checks an unanswered save; off on a page that has its
  /// own (the payment page).
  final bool pendingStrip;
  // ▸ bottom = ปุ่มด้านล่าง
  final Widget? bottom;
  // ▸ actions = ปุ่มบนขวา
  final List<Widget>? actions;

  // ▸ subtitle = บรรทัดอธิบายใต้หัวเรื่อง
  /// One muted line under the header that says what the page is for.
  final String? subtitle;

  // ▸ step = ขั้นของงาน (0–2) สำหรับแถบขั้นตอน
  /// 0–2 shows the request → approval → done progress strip.
  final int? step;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: evidenceBusy,
    builder: (context, sending, _) => _guarded(context, sending),
  );

  // ▸ PopScope กันการออกจากหน้าเมื่อกำลังส่งหรือมีข้อมูลยังไม่บันทึก
  // ▸ ↳ รับ: sending = กำลังส่งรูปอยู่หรือไม่ | ระหว่างส่งหรือบันทึกออกจากหน้าไม่ได้ ถ้าไม่ได้แก้อะไรออกได้เลยไม่ถาม
  Widget _guarded(BuildContext context, bool sending) => PopScope(
    canPop: !busy && !unsaved && !sending && unsavedNow == null,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      if (sending) return toast(context, 'กำลังส่งรูป รอสักครู่แล้วค่อยออก');
      if (busy) return toast(context, 'กำลังบันทึก รอสักครู่แล้วค่อยออก');
      // Nothing was changed: the page is left without a question.
      if (!unsaved && !(unsavedNow?.call() ?? false)) {
        return Navigator.pop(context);
      }
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => onDiscardDraft != null
            // What was typed is kept on the phone: say so, do not claim
            // it will be lost.
            ? AlertDialog(
                title: const Text('ออกจากหน้านี้?'),
                content: const Text(
                  'งานที่ทำค้างไว้ถูกเก็บไว้ในเครื่องนี้แล้ว กลับมาทำต่อได้',
                ),
                actions: [
                  TextButton(
                    key: const Key('stay-on-page'),
                    onPressed: () => Navigator.pop(c, 'stay'),
                    child: const Text('ทำต่อในหน้านี้'),
                  ),
                  TextButton(
                    key: const Key('leave-clear'),
                    onPressed: () => Navigator.pop(c, 'clear'),
                    child: const Text('ออกและล้างงานค้าง'),
                  ),
                  FilledButton(
                    key: const Key('leave-keep'),
                    onPressed: () => Navigator.pop(c, 'leave'),
                    child: const Text('ออก เก็บงานค้างไว้'),
                  ),
                ],
              )
            : AlertDialog(
                title: const Text('ออกโดยไม่บันทึก?'),
                content: const Text(
                  'ข้อมูลที่กรอกไว้ในหน้านี้ยังไม่ได้บันทึก ถ้าออกตอนนี้ข้อมูลจะหาย',
                ),
                actions: [
                  TextButton(
                    key: const Key('leave-page'),
                    onPressed: () => Navigator.pop(c, 'leave'),
                    child: const Text('ออกโดยไม่บันทึก'),
                  ),
                  FilledButton(
                    key: const Key('stay-on-page'),
                    onPressed: () => Navigator.pop(c, 'stay'),
                    child: const Text('ทำต่อในหน้านี้'),
                  ),
                ],
              ),
      );
      if (choice == null || choice == 'stay' || !context.mounted) return;
      if (choice == 'clear') onDiscardDraft?.call();
      Navigator.pop(context);
    },
    child: _frame(context, sending),
  );

  // ▸ Scaffold = โครงหน้าพื้นฐานของ Flutter (แถบบน เนื้อหา ส่วนล่าง) ที่ PageFrame หุ้มไว้
  Widget _frame(BuildContext context, bool sending) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      leadingWidth: 104,
      leading: Navigator.canPop(context) ? const AppBackButton() : null,
      title: Text(title),
      actions: [
        ...?actions,
        // With large text there is no room for the word beside the title, and
        // a bare symbol would have to be guessed: the button then moves to
        // its own row under the header, word and all.
        if (help != null && !largeText(context))
          TextButton.icon(
            key: const Key('page-help'),
            onPressed: () => showGuide(context, help!),
            icon: const Icon(Icons.help_outline, size: 20),
            label: const Text('วิธีทำ'),
          ),
        // Inner pages stay clean; the tag appears only when something is wrong.
        ListenableBuilder(
          listenable: store,
          builder: (_, _) => store.online
              ? const SizedBox(width: 8)
              : Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: OnlineBadge(store),
                ),
        ),
      ],
    ),
    body: PageBackdrop(
      child: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // (Not while the keyboard is open: the room goes to what is
                // being typed and to the button after it.)
                if (help != null &&
                    largeText(context) &&
                    MediaQuery.viewInsetsOf(context).bottom == 0)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                      child: TextButton.icon(
                        key: const Key('page-help'),
                        onPressed: () => showGuide(context, help!),
                        icon: const Icon(Icons.help_outline, size: 22),
                        label: const Text('วิธีทำ'),
                      ),
                    ),
                  ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                    child: Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                if (step != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: RequestProgress(step: step!),
                  ),
                // A save that never got its answer is checked right here,
                // on the page it was made on.
                if (pendingStrip)
                  ListenableBuilder(
                    listenable: store,
                    builder: (context, _) => store.pending == null || busy
                        ? const SizedBox.shrink()
                        : PendingStrip(
                            store: store,
                            saves: saves,
                            onSaved: onPendingSaved,
                          ),
                  ),
                if (busy)
                  Container(
                    key: const Key('saving-banner'),
                    color: brandTint,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.hourglass_top, size: 18, color: brand),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'กำลังบันทึก… แก้ข้อมูลในหน้านี้ไม่ได้จนกว่าจะเสร็จ',
                            style: TextStyle(fontSize: 15),
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  // While saving, nothing on the page takes a tap or a key:
                  // what the screen shows stays what was sent.
                  child: IgnorePointer(
                    ignoring: busy,
                    child: ExcludeFocus(
                      excluding: busy,
                      child: Opacity(opacity: busy ? .6 : 1, child: child),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    bottomNavigationBar: bottom == null
        ? null
        : KeyboardDock(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                border: const Border(top: BorderSide(color: line)),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: !sending
                      ? bottom
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(bottom: 6),
                              child: Text(
                                'รอส่งรูปเสร็จก่อนบันทึก',
                                key: Key('evidence-wait'),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: amber, fontSize: 15),
                              ),
                            ),
                            AbsorbPointer(
                              child: Opacity(opacity: .45, child: bottom),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ),
  );
}
