// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   "คลังกลาง" ของแอป: เก็บการเข้าสู่ระบบ ข้อมูลของร้าน และมีเมธอดหนึ่งตัวต่อหนึ่งคำสั่งของ API
// │   ทุกหน้าจออ่านข้อมูลและสั่งงานผ่านคลาส PosStore ในไฟล์นี้ ไม่มีหน้าใดเรียก API เอง
// │ ■ ใครใช้
// │   ทุกหน้าของแอป (พนักงานและผู้จัดการ) สิทธิ์จริงตรวจที่เซิร์ฟเวอร์อีกชั้น
// │ ■ ขั้นตอนหลัก
// │   อ่านข้อมูล: GET /api/state → เก็บใน data → แจ้งหน้าจอให้วาดใหม่ (notifyListeners)
// │   เขียนข้อมูล: _mutate จดเป็น "รายการค้าง" ลงเครื่องก่อนส่ง พร้อมกุญแจกันบันทึกซ้ำ
// │   ข้อมูลสด: WebSocket แจ้งเมื่อมีคนอื่นแก้ข้อมูล แล้วแอปโหลดใหม่เอง
// └────────────────────────────────────────────────────────────

// Everything the app knows and every request it makes: the session, the shop's data, and one method per action of the API.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'platform/auth_transport.dart';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

// ▸ Json = ชื่อเล่นของ Map<String, dynamic> (ข้อมูลรูปแบบ JSON)
typedef Json = Map<String, dynamic>;

// ▸ ━━ ส่วน: ตัวช่วยเรื่องเงิน ราคา และรหัสผ่าน ━━
// ▸ เพดานที่ผู้จัดการเติมเงินลิ้นชักได้ต่อครั้ง คำนวณจากเงินที่มีในลิ้นชัก
/// Older local data without the flag is already confirmed.
/// Maximum manager top-up: 2,000 baht, within a 10,000-baht drawer balance.
int topUpLimit(int cash) =>
    cash >= 1000000 ? 0 : (1000000 - cash).clamp(0, 200000);

// ▸ สินค้านี้มีราคาที่ยืนยันแล้ว (ขายได้) หรือไม่
bool priceReady(Json p) => p['price'] != null && p['price_confirmed'] != false;

// ▸ appVersion = รุ่นของแอป ส่งไปกับทุกคำขอ เซิร์ฟเวอร์ปฏิเสธแอปที่เก่าเกิน
/// This app's version, sent with every request: the server refuses an app
/// too old for it. Kept equal to `version:` in pubspec.yaml (a test checks).
const appVersion = '2.19.13';

// ▸ usernameRule = กติกาของรหัสพนักงาน: ตัวเลข 2–6 หลัก
/// People sign in with their employee number and a 6-digit password, both
/// digits only: the shop's people are 40-70 and type them on the number pad.
/// (In the ERD these are User.Username and User.PasswordHash.)
final usernameRule = RegExp(r'^\d{2,6}$');
// ▸ ตัดช่องว่างหัวท้ายของรหัสพนักงาน
String cleanUsername(String name) => name.trim();
// ▸ usernameText = ข้อความบอกกติการหัสพนักงาน
const usernameText = 'รหัสพนักงานต้องเป็นตัวเลข 2–6 หลัก';
// ▸ passwordDigits = จำนวนหลักของรหัสผ่าน
const passwordDigits = 6;
// ▸ managerDigits = จำนวนหลักขั้นต่ำของรหัสผ่านใหม่ของผู้จัดการ; maxDigits = ยาวสุด
/// A manager changes prices, accounts and money: a new password is longer.
/// Passwords set before this stay in use until they are changed.
const managerDigits = 8, maxDigits = 12;

// ▸ ตรวจรหัสผ่านใหม่ตามกติกา คืนข้อความปัญหา หรือ null ถ้าใช้ได้
// ▸ ↳ รับ: รหัสผ่านใหม่ และชื่อผู้ใช้ (ไม่บังคับ) | คืน: ข้อความปัญหา หรือ null
// ▸ ↳ ใช้กติกาเดียวกับที่ API ตรวจ เพื่อบอกผู้ใช้ก่อนส่ง
/// Why a new password cannot be used, or null. The same rule as the API's.
String? passwordProblem(
  String password, [
  String username = '',
  bool manager = false,
]) {
  final least = manager ? managerDigits : passwordDigits;
  if (!RegExp('^\\d{$least,$maxDigits}\$').hasMatch(password)) {
    return 'รหัสผ่าน${manager ? 'ผู้จัดการ' : ''}ต้องเป็นตัวเลข $least–$maxDigits หลัก';
  }
  // ▸ easy = รหัสผ่านที่เดาง่าย ไม่ให้ใช้
  const easy = {'123456', '654321', '012345', '543210', '123123', '112233'};
  if (RegExp(r'^(\d)\1+$').hasMatch(password) ||
      easy.contains(password) ||
      '01234567890123456789'.contains(password) ||
      '98765432109876543210'.contains(password)) {
    return 'รหัสผ่านนี้เดาง่ายเกินไป เลือกเลขชุดอื่น';
  }
  if (username.isNotEmpty && password == cleanUsername(username)) {
    return 'รหัสผ่านต้องไม่เหมือนรหัสพนักงาน';
  }
  return null;
}

// ▸ boxLabel = คำนำหน้าของ QR ป้ายกล่อง
/// The shop sticks two kinds of label of its own. A product on the shelf
/// carries a line barcode of its product code; a box in the stock room carries
/// a QR code of the same code with this in front.
const boxLabel = 'BOX:';

/// What a scanned label says: the product code, and whether it is a box's
/// label. Anything that is not a box label is a piece on the shelf: the shop's
/// own barcode or the factory's.
({String code, String place}) readLabel(String scanned) {
  final text = scanned.trim();
  return text.length > boxLabel.length &&
          text.substring(0, boxLabel.length).toUpperCase() == boxLabel
      ? (code: text.substring(boxLabel.length).trim(), place: 'box')
      : (code: text, place: 'shelf');
}

// ▸ แปลงสตางค์เป็นข้อความบาททศนิยมสองตำแหน่ง
String money(int cents) => (cents / 100).toStringAsFixed(2);

// ▸ จำนวนบนเชลฟ์ที่ขายได้จริง = บนเชลฟ์ ลบที่กันไว้ให้การเปลี่ยนสินค้า
/// What of an item can be sold or chosen from the shelf: what is there, less
/// the pieces kept aside for approved exchanges.
int shelfFree(Json p) => (p['shelf'] as int) - ((p['reserved'] as int?) ?? 0);

// ▸ แปลงราคาเป็นข้อความแบบที่คนพิมพ์ (220 หรือ 250.50)
/// A price as someone would type it: 220, or 250.50 when there are satang.
String plainMoney(int? cents) => cents == null
    ? ''
    : cents % 100 == 0
    ? '${cents ~/ 100}'
    : money(cents);
// ▸ แปลงข้อความที่พิมพ์เป็นจำนวนสตางค์ คืน null ถ้าไม่ใช่ตัวเลข
// ▸ ↳ รับ: ข้อความที่ผู้ใช้พิมพ์ | คืน: จำนวนสตางค์ (int) หรือ null
int? parseMoney(String input) {
  // People write 1,000 as often as 1000: commas between thousands are taken
  // out, anywhere else they make the text not a number.
  var text = input.trim();
  if (RegExp(r'^\d{1,3}(,\d{3})+(\.\d{1,2})?$').hasMatch(text)) {
    text = text.replaceAll(',', '');
  }
  if (!RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(text)) return null;
  final p = text.split('.');
  return int.parse(p[0]) * 100 +
      (p.length == 2 ? int.parse(p[1].padRight(2, '0')) : 0);
}

// ▸ ━━ ส่วน: ข้อผิดพลาด และที่เก็บข้อมูลลับของเครื่อง ━━
// ▸ ข้อผิดพลาดที่แอปตั้งใจบอกผู้ใช้เป็นข้อความ implements Exception เพื่อให้ throw และ catch ได้
class PosError implements Exception {
  const PosError(this.message);
  // ▸ message = ข้อความที่จะแสดง
  final String message;
  // ▸ ข้อความของข้อผิดพลาดเมื่อถูกแปลงเป็นข้อความ
  @override
  String toString() => message;
}

// ▸ สัญญา (abstract class) ของที่เก็บข้อมูลลับในเครื่อง ทำให้ชุดทดสอบใส่ของปลอมแทนได้
abstract class SecureVault {
  // ▸ สัญญา: อ่าน เขียน และลบค่าลับตามคีย์ (คลาสลูกต้องเขียนเอง)
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

// ▸ ที่เก็บข้อมูลลับของจริง ใช้ที่เก็บแบบเข้ารหัสของเครื่อง
class DeviceVault implements SecureVault {
  // ▸ _storage = ตัวเก็บแบบเข้ารหัสของแพ็กเกจ flutter_secure_storage
  final _storage = const FlutterSecureStorage();
  // ▸ อ่าน เขียน และลบค่าในที่เก็บแบบเข้ารหัสของเครื่อง
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

// ▸ ━━ ส่วน: PosStore — ข้อมูลของร้านและสถานะการเชื่อมต่อ ━━
// ▸ PosStore = สถานะของทั้งแอปและตัวเรียก API; extends ChangeNotifier เพื่อแจ้งหน้าจอให้วาดใหม่เมื่อข้อมูลเปลี่ยน
class PosStore extends ChangeNotifier {
  PosStore({
    Dio? client,
    SecureVault? vault,
    this.realtime = true,
    this.photoFolder,
  }) : _devicePhotos = client == null,
       api =
           client ??
           Dio(
             BaseOptions(
               baseUrl: endpoint,
               connectTimeout: const Duration(seconds: 30),
               receiveTimeout: const Duration(seconds: 90),
               sendTimeout: const Duration(seconds: 30),
               followRedirects: false,
             ),
           ),
       vault = vault ?? DeviceVault() {
    api.options.headers['X-App-Version'] = appVersion;
    if (client == null) configureCookieTransport(api);
  }

  // ▸ _apiUrl = ที่อยู่ของ API ที่กำหนดตอนคอมไพล์ (ว่าง = ที่อยู่เดียวกับหน้าเว็บ)
  /// Where the API is. The pages are handed out by the same service as the
  /// API, so in a browser it is the address of the page itself; API_URL names
  /// another one for development.
  static const _apiUrl = String.fromEnvironment('API_URL');
  // ▸ ที่อยู่ของ API: ค่าที่กำหนดไว้ หรือที่อยู่เดียวกับหน้าเว็บ หรือเครื่องตัวเองตอนพัฒนา
  static String get endpoint => _apiUrl.isNotEmpty
      ? _apiUrl
      : kIsWeb
      ? Uri.base.origin
      : 'http://127.0.0.1:3200';
  // ▸ ชื่อคีย์ที่ใช้เก็บข้อมูลในเครื่อง: การเข้าสู่ระบบ รายการค้าง ชื่อผู้ใช้ และร่างตะกร้า
  static const _sessionKey = 'cloud_session_v1';
  static const _pendingKey = 'cloud_pending_v1';
  static const _nameKey = 'username_v1';
  static const _cartKey = 'cart_draft_v1';
  // ▸ api = ตัวส่งคำขอ HTTP (แพ็กเกจ dio)
  final Dio api;
  // ▸ vault = ที่เก็บข้อมูลลับในเครื่อง
  final SecureVault vault;
  // ▸ realtime = ให้ต่อ WebSocket รับการแจ้งเปลี่ยนแปลงหรือไม่
  final bool realtime;
  // ▸ data = ข้อมูลของร้านชุดล่าสุดจากเซิร์ฟเวอร์ (สินค้า บิล ความเคลื่อนไหว)
  Json data = {'products': <Json>[], 'sales': <Json>[], 'movements': <Json>[]};
  // ▸ user = ผู้ใช้ที่เข้าสู่ระบบ, pending = คำสั่งที่ส่งแล้วแต่ยังไม่ทราบผล
  Json? user, pending;

  // ▸ savedName = รหัสพนักงานที่จำไว้ให้หน้าเข้าสู่ระบบ (ไม่เก็บรหัสผ่าน)
  /// The employee number last signed in with on this device: the sign-in
  /// page fills it in. The password is never kept.
  String? savedName;
  // ▸ _csrfToken = CSRF token เท่านั้น; session จริงอยู่ใน HttpOnly Cookie
  String? _csrfToken;
  // ▸ ธงสถานะของ store (เช่น กำลังทำงาน)
  bool busy = false,
      refreshing = false,
      online = false,
      live = false,
      restoring = false;
  // ▸ _disposed = store ถูกปิดแล้ว, _foreground = แอปอยู่ด้านหน้า
  bool _disposed = false, _foreground = true;
  // ▸ notice = ข้อความแจ้งผู้ใช้จาก store
  String? notice;

  // ▸ syncedAt = เวลาที่อ่านข้อมูลของร้านครบครั้งล่าสุด
  /// When the shop's data was last read in full from the server.
  DateTime? syncedAt;

  // ▸ liveLostAt = เวลาที่การเชื่อมต่อสดหลุด (null = ยังต่ออยู่)
  /// Since when the channel that brings other phones' changes at once has
  /// been down (null while it is up, or while nobody is signed in).
  DateTime? liveLostAt;

  // ▸ liveGrace = ช่วงผ่อนผันก่อนจะแจ้งว่าการเชื่อมต่อหลุด
  /// A short break of the live channel is normal (opening the app, a weak
  /// signal) and is not reported.
  static const liveGrace = Duration(seconds: 20);

  // ▸ การเชื่อมต่อสดหลุดนานเกินช่วงผ่อนผันหรือไม่ (ข้อมูลบนจออาจไม่ล่าสุด)
  /// Data is being read fine, but the live channel has been down for a
  /// while: what is on screen may be behind until the next refresh. Selling
  /// and saving still work, so this is said apart from "no connection".
  bool get liveBehind =>
      online &&
      user != null &&
      !live &&
      liveLostAt != null &&
      DateTime.now().difference(liveLostAt!) >= liveGrace;
  WebSocketChannel? _channel;
  // ▸ ตัวจับเวลา: ลองต่อใหม่ ส่งสัญญาณชีพ และเฝ้าการเชื่อมต่อสด
  Timer? _retry, _beat, _liveWatch;
  // ▸ _refreshTask = งานโหลดข้อมูลที่กำลังทำ กันไม่ให้โหลดซ้อนกัน
  Future<void>? _refreshTask;
  // ▸ ตำแหน่งของผู้ใช้ที่เข้าสู่ระบบ (null = ยังไม่เข้า)
  String? get role => user == null
      ? null
      : manager
      ? 'ผู้จัดการ'
      : 'พนักงาน';
  // ▸ ผู้ใช้เป็นผู้จัดการหรือไม่
  bool get manager => user?['role'] == 'manager';
  // ▸ รายการสินค้าทั้งหมดของร้าน
  List<Json> get products => (data['products'] as List).cast<Json>();

  // ▸ หมวดสินค้าที่มีสินค้าอยู่ ใช้กับตัวกรอง
  /// The categories that have a product, for the filter above the lists.
  List<String> get categories => {
    for (final p in products)
      if (p['category'] != null) '${p['category']}',
  }.toList()..sort();
  // ▸ บิลล่าสุด
  List<Json> get sales => (data['sales'] as List).cast<Json>();
  // ▸ ความเคลื่อนไหวสต็อกล่าสุด
  List<Json> get movements => (data['movements'] as List).cast<Json>();

  // ▸ ข้อมูลรอบของวัน: วันที่เปิดอยู่ และเวลาปิดรอบ
  /// The daily round: `open` is the business day being traded in, `today`
  /// the calendar day, `closes_at` when the system closes the round (17:00).
  Json? get businessDay => data['day'] as Json?;

  // ▸ วันของรอบที่กำลังขาย (หลัง 17:00 คือวันถัดไป)
  /// The business day being traded in. The system closes its round at 17:00
  /// and what is sold or recorded from then on belongs to the next day.
  String? get roundDay => businessDay?['open'] as String?;

  // ▸ ตอนนี้เลยเวลาปิดรอบ 17:00 แล้วหรือไม่
  /// It is past 17:00: the round of the calendar day is closed and sales now
  /// count for the next day.
  bool get afterClose =>
      businessDay != null && businessDay!['open'] != businessDay!['today'];
  // ▸ จำนวนรายการที่รออนุมัติ แยกตามชนิด
  Json? get approvals => data['approvals'] as Json?;
  // ▸ จำนวนรายการรออนุมัติรวม
  int get approvalCount =>
      (approvals?.values ?? const []).fold(0, (a, v) => a + (v as int));

  // ▸ จำนวนที่ขายได้จริงจากเชลฟ์ ไม่รวมของที่กันไว้ หรือรอยืนยันราคา
  int sellableShelf(Json product) {
    if (!priceReady(product)) return 0;
    final free = shelfFree(product);
    return free < 0 ? 0 : free;
  }

  // ▸ หาสินค้าจากรหัส
  Json product(String id) => products.firstWhere((p) => p['id'] == id);

  // ▸ สินค้าที่ป้ายที่สแกนได้ชี้ถึง (ป้ายเชลฟ์หรือป้ายกล่องของร้าน)
  /// The product a scanned label names: the shop's own shelf or box label,
  /// which carries the product code.
  Json? scannedProduct(String scanned) {
    final code = readLabel(scanned).code;
    return products.where((p) => p['id'] == code).firstOrNull;
  }

  // ▸ คำอธิบายของคำสั่งที่ยังไม่ทราบผล (ใช้แสดงในแถบรายการค้าง)
  String get pendingDescription => pending?['path'] == '/api/sales'
      ? 'รายการขายล่าสุดยังไม่รู้ผล กด “ตรวจผลรายการ” ก่อนขายใหม่'
      : 'รายการล่าสุดยังไม่รู้ผล กด “ตรวจผลรายการ” ก่อนบันทึกใหม่';
  // ▸ แจ้งหน้าจอทั้งหมดให้วาดใหม่ (ถ้า store ยังไม่ถูกปิด)
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  // ▸ ━━ ส่วน: เปิดแอป เข้าสู่ระบบ ออกจากระบบ ━━
  // ▸ สร้าง store และอ่านข้อมูลที่เครื่องจำไว้
  static Future<PosStore> load() async {
    final store = PosStore();
    await store.readSaved();
    return store;
  }

  DateTime? _lastActivity;
  void noteActivity() {
    if (_csrfToken == null ||
        user == null ||
        (_lastActivity != null &&
            DateTime.now().difference(_lastActivity!).inSeconds < 30)) {
      return;
    }
    _lastActivity = DateTime.now();
    unawaited(
      api
          .post(
            '/api/auth/activity',
            data: <String, dynamic>{},
            options: _options(),
          )
          .catchError((Object e) {
            _error(e);
            return Response<dynamic>(requestOptions: RequestOptions());
          }),
    );
  }

  // ▸ อ่านการเข้าสู่ระบบ รายการค้าง และชื่อผู้ใช้ที่จำไว้ในเครื่อง
  Future<void> readSaved() async {
    final raw = await vault.read(_sessionKey);
    final pendingRaw = await vault.read(_pendingKey);
    if (raw != null) {
      try {
        final saved = jsonDecode(raw);
        final token = saved is Map ? saved['csrf'] : null;
        if (token is! String || token.trim().isEmpty) {
          throw const FormatException('Invalid saved session');
        }
        _csrfToken = token;
      } catch (_) {
        // เซสชันเสียให้เข้าสู่ระบบใหม่ แต่ต้องเก็บรายการค้างไว้ตรวจผลเดิม
        _csrfToken = null;
        await vault.delete(_sessionKey);
      }
    }
    if (pendingRaw != null) pending = jsonDecode(pendingRaw) as Json;
    savedName = await vault.read(_nameKey);
  }

  // ▸ ตัวเลือกของคำขอ HTTP: ใส่บัตรผ่านและ Idempotency-Key
  Options _options({String? key}) => Options(
    headers: {
      if (_csrfToken != null) 'X-CSRF-Token': _csrfToken,
      'Idempotency-Key': ?key,
    },
  );
  // ▸ ตรวจการเข้าสู่ระบบที่จำไว้กับเซิร์ฟเวอร์ แล้วโหลดข้อมูลของร้าน
  // ▸ ↳ เรียกเมื่อ: เปิดแอปและมีการเข้าสู่ระบบที่จำไว้
  Future<void> restore() async {
    if (_csrfToken == null) return;
    final requestToken = _csrfToken;
    restoring = true;
    _emit();
    try {
      final response = await api.get('/api/auth/me', options: _options());
      if (requestToken != _csrfToken) return;
      if (response.data['csrf_token'] is String) {
        _csrfToken = response.data['csrf_token'];
      }
      user = Map<String, dynamic>.from(response.data['user']);
      await refresh();
      _connect();
      _keepAwake();
    } catch (e) {
      if (requestToken != _csrfToken) return;
      notice = _error(e);
    } finally {
      restoring = false;
      _emit();
    }
  }

  // ▸ เข้าสู่ระบบด้วยรหัสพนักงานและรหัสผ่าน แล้วจำบัตรผ่านไว้ในเครื่อง
  // ▸ ↳ รับ: รหัสพนักงาน และรหัสผ่าน | เรียกเมื่อ: กดปุ่มเข้าสู่ระบบ
  Future<void> login(String username, String password) async {
    if (busy) return;
    busy = true;
    notice = null;
    _emit();
    try {
      final name = cleanUsername(username);
      final response = await api.post(
        '/api/auth/login',
        data: {'username': name, 'password': password},
      );
      final token = response.data['csrf_token'] as String;
      await vault.write(_sessionKey, jsonEncode({'csrf': token}));
      _csrfToken = token;
      user = Map<String, dynamic>.from(response.data['user']);
      if (name != savedName) {
        savedName = name;
        await vault.write(_nameKey, name);
      }
      await refresh();
      _connect();
      _keepAwake();
    } catch (e) {
      throw PosError(_error(e));
    } finally {
      busy = false;
      _emit();
    }
  }

  // ▸ ━━ ส่วน: ร่างงานและตะกร้าที่จำไว้ในเครื่อง ━━
  // ▸ บันทึกร่างงานที่ทำค้างลงเครื่อง (null = ลบร่าง)
  /// Work typed on this phone and not sent yet (the numbers of a stock count,
  /// a list of goods being received), kept through closing the app. One draft
  /// per [name], and only for the person who typed it; null removes it.
  Future<void> saveDraft(String name, Object? value) async {
    if (user == null) return;
    final slot = 'draft_${user!['id']}_$name';
    if (value == null) return vault.delete(slot);
    await vault.write(slot, jsonEncode({'owner': user!['id'], 'value': value}));
  }

  // ▸ อ่านร่างที่คนเดียวกันนี้ทิ้งไว้
  /// The draft this same person left under [name], or null.
  Future<Object?> savedDraft(String name) async {
    if (user == null) return null;
    final raw = await vault.read('draft_${user!['id']}_$name');
    if (raw == null) return null;
    try {
      final draft = jsonDecode(raw) as Json;
      return draft['owner'] == user!['id'] ? draft['value'] : null;
    } catch (_) {
      return null;
    }
  }

  // ▸ บันทึกตะกร้าที่ค้างไว้ลงเครื่อง แยกตามผู้ใช้
  /// The bill being built, kept on the phone so that closing the app (or the
  /// phone restarting) does not lose it. It belongs to the person who built it.
  /// [names] are what the lines are called, so that a line whose product is
  /// deleted meanwhile can still be named when the cart is put back. Each
  /// person has their own slot on the phone.
  Future<void> saveCart(
    Map<String, int> cart, {
    Map<String, String> names = const {},
  }) async {
    if (user == null) return;
    if (cart.isEmpty) return vault.delete(_cartSlot(user!['id']));
    await vault.write(
      _cartSlot(user!['id']),
      jsonEncode({'owner': user!['id'], 'cart': cart, 'names': names}),
    );
  }

  // ▸ ชื่อช่องเก็บตะกร้าของผู้ใช้คนหนึ่ง
  String _cartSlot(Object? owner) => '${_cartKey}_$owner';

  // ▸ อ่านร่างตะกร้าดิบจากเครื่อง
  Future<Json?> _cartDraft() async {
    if (user == null) return null;
    final raw = await vault.read(_cartSlot(user!['id']));
    if (raw == null) return null;
    try {
      final draft = jsonDecode(raw) as Json;
      return draft['owner'] == user!['id'] ? draft : null;
    } catch (_) {
      return null;
    }
  }

  // ▸ ตะกร้าที่ผู้ใช้คนนี้ทิ้งไว้ (รหัสสินค้า → จำนวน)
  /// The cart left behind by this same person, or nothing.
  Future<Map<String, int>> savedCart() async {
    final draft = await _cartDraft();
    try {
      return {
        for (final e in ((draft?['cart'] as Map?) ?? {}).entries)
          '${e.key}': e.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  // ▸ ชื่อของแต่ละรายการในตะกร้าตอนที่เก็บไว้
  /// What each line of that cart was called when it was kept.
  Future<Map<String, String>> savedCartNames() async {
    final draft = await _cartDraft();
    return {
      for (final e in ((draft?['names'] as Map?) ?? {}).entries)
        '${e.key}': '${e.value}',
    };
  }

  // ▸ ออกจากระบบ และล้างข้อมูลการเข้าสู่ระบบในเครื่อง
  // ▸ ↳ keepCart = false จะลบตะกร้าที่จำไว้ด้วย
  /// Signs out. The unpaid cart stays on the phone for this person's next
  /// sign-in unless [keepCart] is false.
  Future<void> logout({bool keepCart = true}) async {
    if (busy) return;
    busy = true;
    _emit();
    final slot = user == null ? null : _cartSlot(user!['id']);
    try {
      await api.post('/api/auth/logout', data: {}, options: _options());
      await vault.delete(_sessionKey);
      if (!keepCart && slot != null) await vault.delete(slot);
      _clearSession();
    } on DioException catch (e) {
      if (e.response?.statusCode == 401 &&
          e.requestOptions.path != '/api/auth/login') {
        await vault.delete(_sessionKey);
        if (!keepCart && slot != null) await vault.delete(slot);
        _clearSession();
      } else {
        throw PosError(_error(e));
      }
    } finally {
      busy = false;
      _emit();
    }
  }

  // ▸ ล้างสถานะร้านทั้งกรณีออกจากระบบสำเร็จและเซสชันหมดอายุ
  void _clearSession() {
    _csrfToken = null;
    user = null;
    online = false;
    syncedAt = null;
    refreshing = false;
    _refreshTask = null;
    _disconnect();
    data = {'products': <Json>[], 'sales': <Json>[], 'movements': <Json>[]};
  }

  // ▸ ━━ ส่วน: โหลดข้อมูลของร้าน ━━
  // ▸ โหลดข้อมูลของร้านใหม่ (ถ้ากำลังโหลดอยู่ใช้งานเดิม)
  Future<void> refresh() {
    if (_refreshTask != null) return _refreshTask!;
    final task = _fetchState();
    _refreshTask = task;
    return task.whenComplete(() {
      if (identical(_refreshTask, task)) _refreshTask = null;
    });
  }

  // ▸ ขอข้อมูลของร้านทั้งหมดจาก GET /api/state
  Future<void> _fetchState() async {
    if (_csrfToken == null) return;
    final requestToken = _csrfToken;
    refreshing = true;
    _emit();
    try {
      final response = await api.get('/api/state', options: _options());
      if (requestToken != _csrfToken) return;
      final before = data['transfers'] == null ? null : qrReview;
      data = Map<String, dynamic>.from(response.data);
      // A new slip to check, seen on this refresh: the screen says so at once.
      if (before != null && qrReview > before) slipArrivals.value++;
      online = true;
      syncedAt = DateTime.now();
      notice = null;
    } catch (e) {
      // คำตอบของบัญชีก่อนหน้าไม่มีสิทธิ์เปลี่ยนสถานะของคนที่เข้าสู่ระบบใหม่
      if (requestToken != _csrfToken) return;
      refreshing = false;
      online = false;
      notice = _error(e);
      throw PosError(notice!);
    } finally {
      if (requestToken == _csrfToken) refreshing = false;
      _emit();
    }
  }

  // ▸ โหลดข้อมูลใหม่เงียบ ๆ ไม่แจ้งข้อผิดพลาด
  Future<void> refreshQuietly() async {
    try {
      await refresh();
    } catch (_) {}
  }

  // ▸ แปลงข้อผิดพลาดจากเซิร์ฟเวอร์หรือเครือข่ายเป็นข้อความภาษาไทย
  String _error(Object e) {
    if (e is PosError) return e.message;
    if (e is DioException) {
      if (e.response?.statusCode == 401 &&
          e.requestOptions.path != '/api/auth/login' &&
          _csrfToken != null &&
          e.requestOptions.headers['X-CSRF-Token'] == _csrfToken) {
        _clearSession();
        unawaited(vault.delete(_sessionKey));
        return 'เข้าสู่ระบบไว้นานเกินไป กรุณาเข้าสู่ระบบใหม่';
      }
      final body = e.response?.data;
      if (body is Map && body['error'] is String) {
        return body['error'] as String;
      }
      return 'เชื่อมต่อไม่สำเร็จ ตรวจอินเทอร์เน็ตแล้วลองใหม่ (ครั้งแรกของวันอาจต้องรอ 1–2 นาที)';
    }
    return 'ทำรายการไม่สำเร็จ กรุณาลองใหม่';
  }

  // ▸ ━━ ส่วน: ส่งคำสั่งเขียนข้อมูลแบบไม่บันทึกซ้ำ (รายการค้าง) ━━
  // ▸ ส่งคำสั่งที่เขียนข้อมูล: จำเป็นรายการค้างก่อนส่ง เพื่อไม่ให้บันทึกซ้ำเมื่อไม่ได้คำตอบ
  // ▸ ↳ รับ: เส้นทาง API และข้อมูลที่ส่ง | คืน: คำตอบของเซิร์ฟเวอร์ (Json)
  // ▸ ↳ ขั้นตอน: ตรวจว่าเข้าสู่ระบบ ไม่ได้กำลังบันทึก และไม่มีรายการค้าง → สร้างกุญแจใหม่ → จดลงเครื่อง → ส่ง
  Future<Json> _mutate(String path, Json body) async {
    if (user == null) throw const PosError('กรุณาเข้าสู่ระบบ');
    if (busy) throw const PosError('กำลังบันทึกรายการ');
    if (pending != null) throw PosError(pendingDescription);
    busy = true;
    _emit();
    try {
      final operation = {
        'key': const Uuid().v4(),
        'owner': user!['id'],
        'path': path,
        'body': body,
      };
      await vault.write(_pendingKey, jsonEncode(operation));
      pending = operation;
      return await _sendPending();
    } finally {
      busy = false;
      _emit();
    }
  }

  // ▸ ส่งคำสั่งที่ค้างอยู่อีกครั้ง
  // ▸ ↳ เรียกเมื่อ: ผู้ใช้กด "ตรวจผล" ของรายการที่ยังไม่ได้คำตอบ ใช้กุญแจเดิมจึงไม่บันทึกซ้ำ
  Future<Json> retryPending() async {
    if (busy) throw const PosError('กำลังบันทึกรายการ');
    if (pending == null) throw const PosError('ไม่มีรายการค้าง');
    if (user?['id'] != pending!['owner']) {
      throw const PosError('กรุณาเข้าสู่ระบบด้วยบัญชีที่ทำรายการค้างนี้');
    }
    busy = true;
    _emit();
    try {
      return await _sendPending();
    } finally {
      busy = false;
      _emit();
    }
  }

  // ▸ ส่งคำสั่งค้างไปที่เซิร์ฟเวอร์ด้วยกุญแจเดิม
  Future<Json> _sendPending() async {
    final operation = pending!;
    Json result;
    try {
      final response = await api.post(
        operation['path'] as String,
        data: operation['body'],
        options: _options(key: operation['key'] as String),
      );
      result = Map<String, dynamic>.from(response.data);
    } on DioException catch (e) {
      // These API statuses definitively reject the transaction. Timeouts/5xx remain pending.
      if ([400, 403, 404, 409, 422].contains(e.response?.statusCode)) {
        await _completePending(operation, rejected: true);
      }
      throw PosError(_error(e));
    }
    await _completePending(operation);
    final removedPhoto = RegExp(r'^/api/models/([^/]+)/image/delete$')
        .firstMatch(operation['path'] as String);
    if (removedPhoto != null && user?['id'] == operation['owner']) {
      _updateModelImage(removedPhoto.group(1)!, null);
    }
    // A failed refresh must not turn a committed sale into a failed checkout.
    await refreshQuietly();
    return result;
  }

  // ▸ ปิดรายการค้าง (สำเร็จหรือถูกปฏิเสธ) และลบออกจากเครื่อง
  Future<void> _completePending(Json operation, {bool rejected = false}) async {
    await vault.delete(_pendingKey);
    pending = null;
  }

  // ▸ ━━ ส่วน: ฟีเจอร์ขาย และจัดการสินค้า ━━
  // ▸ ส่งบิลขาย (ตะกร้า วิธีชำระ เงินที่รับ)
  // ▸ ↳ รับ: cart (รหัสสินค้า → จำนวน), location ที่หยิบ, method วิธีชำระ, received เงินที่รับ (สตางค์)
  // ▸ ↳ ตัวเลือก: confirmed, expectedPrices (ราคาที่เห็นบนจอ), paymentRecordId, locations (บรรทัดที่หยิบจากอีกที่)
  // ▸ ↳ ส่ง POST /api/sales ผ่าน _mutate | คืน: บิลที่บันทึกแล้ว
  /// [location] is where the bill is picked from; [locations] names the
  /// lines picked from the other place and is sent only when there are any.
  Future<Json> checkout(
    Map<String, int> cart,
    String location,
    String method,
    int received, {
    bool confirmed = false,
    Map<String, int>? expectedPrices,
    String? paymentRecordId,
    Map<String, String> locations = const {},
  }) async {
    final other = {
      for (final e in locations.entries)
        if (e.value != location && cart.containsKey(e.key)) e.key: e.value,
    };
    return _mutate('/api/sales', {
      'payment_record_id': ?paymentRecordId,
      'cart': cart,
      'location': location,
      if (other.isNotEmpty) 'locations': other,
      'method': method,
      'received': received,
      'confirmed': confirmed,
      'expectedPrices': ?expectedPrices,
    });
  }

  // ▸ เพิ่มสินค้าพร้อมหลายไซซ์ในคำขอเดียว
  // ▸ ↳ รับ: ข้อมูลสินค้าพร้อมรายการไซซ์ | เซิร์ฟเวอร์เป็นผู้สร้างรหัสสินค้า
  /// A product with all its sizes in one request; the server makes the codes.
  Future<Json> createProducts(Json body) =>
      _mutate('/api/products/batch', body);

  // ▸ แก้ชื่อ ราคา จุดเตือน หรือหมวดของทุกไซซ์ในรุ่น
  /// Name, price, alert point or category for every size of one product.
  Future<Json> updateModel(String modelId, Json changes) =>
      _mutate('/api/models/$modelId/update', changes);

  // ▸ ลบสินค้าหนึ่งสี/ไซซ์
  Future<Json> deleteProduct(String id) =>
      _mutate('/api/products/$id/delete', {});

  // ▸ ลบสินค้าทั้งรุ่น
  Future<Json> deleteModel(String modelId) =>
      _mutate('/api/models/$modelId/delete', {});

  // ▸ _photos = รูปสินค้าที่โหลดแล้ว (รหัสรุ่น → งานโหลดรูป)
  final _photos = <String, Future<Uint8List?>>{};

  // ▸ photoFolder = โฟลเดอร์เก็บรูปในเครื่อง (ถ้ากำหนด)
  /// Where downloaded photos stay between app starts. A store given its own
  /// client (tests) keeps them in memory unless it also names a folder.
  final Directory? photoFolder;
  // ▸ _devicePhotos = เก็บรูปลงเครื่องหรือไม่
  final bool _devicePhotos;
  // ▸ _photoDir = งานหาโฟลเดอร์เก็บรูป
  Future<Directory?>? _photoDir;
  // ▸ ━━ ส่วน: รูปสินค้า ━━
  // ▸ หาโฟลเดอร์เก็บรูปสินค้าในเครื่อง (หาครั้งเดียว)
  Future<Directory?> _photoStore() => _photoDir ??= () async {
    try {
      final dir =
          photoFolder ??
          (_devicePhotos
              ? Directory(
                  '${(await getApplicationSupportDirectory()).path}/product-photos',
                )
              : null);
      return await dir?.create(recursive: true);
    } catch (_) {
      return null;
    }
  }();

  // ▸ โหลดรูปของสินค้า (จำผลไว้ ไม่โหลดซ้ำ)
  // ▸ ↳ รับ: สินค้า | คืน: ไบต์ของรูป หรือ null เมื่อไม่มีรูปหรือโหลดไม่ได้ตอนนี้
  /// The photo named by a product's `image` tag: read from this device when
  /// it was downloaded before, else fetched once and kept. A changed photo
  /// has a new tag, so it is fetched again and replaces the old file. Null
  /// when it cannot be loaded right now.
  Future<Uint8List?> productImage(Json p) {
    final key = '${p['model_id']}:${p['image']}';
    return _photos.putIfAbsent(key, () async {
      String safe(Object? v) => '$v'.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final dir = await _photoStore();
      final name = safe(p['model_id']);
      final file = dir == null
          ? null
          : File('${dir.path}/$name.${safe(p['image'])}');
      try {
        if (file != null && await file.exists()) {
          final kept = await file.readAsBytes();
          if (kept.isNotEmpty) return kept;
        }
      } catch (_) {}
      try {
        final r = await api.get<List<int>>(
          '/api/models/${p['model_id']}/image',
          queryParameters: {'v': p['image']},
          options: _options().copyWith(responseType: ResponseType.bytes),
        );
        final bytes = Uint8List.fromList(r.data!);
        if (file != null) {
          try {
            await for (final old in dir!.list()) {
              if (old is File &&
                  old.uri.pathSegments.last.startsWith('$name.')) {
                await old.delete();
              }
            }
            await file.writeAsBytes(bytes, flush: true);
          } catch (_) {}
        }
        return bytes;
      } catch (_) {
        _photos.remove(key);
        return null;
      }
    });
  }

  // ▸ บันทึกรูปของรุ่นสินค้าขึ้นเซิร์ฟเวอร์
  // ▸ ↳ รับ: รหัสรุ่น และไบต์ของรูป JPEG/PNG (ทุกไซซ์ของรุ่นใช้รูปเดียวกัน)
  /// Stores one JPEG/PNG photo for a product (all its sizes share it).
  Future<void> setModelImage(String modelId, List<int> bytes) async {
    if (bytes.length > 500 * 1024) {
      throw const PosError('รูปใหญ่เกินไป ลองถ่ายใหม่หรือเลือกรูปอื่น');
    }
    final png = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50;
    final requestToken = _csrfToken;
    try {
      final response = await api.post(
        '/api/models/$modelId/image',
        data: Stream.fromIterable([bytes]),
        options: _options().copyWith(
          contentType: png ? 'image/png' : 'image/jpeg',
          headers: {
            if (_csrfToken != null) 'X-CSRF-Token': _csrfToken,
            'Idempotency-Key': const Uuid().v4(),
            if (!kIsWeb) Headers.contentLengthHeader: bytes.length,
          },
        ),
      );
      if (requestToken == _csrfToken && response.data['image'] is String) {
        _updateModelImage(modelId, response.data['image'] as String);
        _photos['$modelId:${response.data['image']}'] = Future.value(
          Uint8List.fromList(bytes),
        );
      }
    } catch (e) {
      throw PosError(_error(e));
    }
    await refreshQuietly();
  }

  // ▸ ใช้ผลบันทึกที่เซิร์ฟเวอร์ยืนยันแล้ว แม้โหลดข้อมูลร้านรอบถัดไปไม่ได้
  void _updateModelImage(String modelId, String? image) {
    for (final product in products.where((p) => p['model_id'] == modelId)) {
      if (image == null) {
        product.remove('image');
      } else {
        product['image'] = image;
      }
    }
    _photos.removeWhere((key, _) => key.startsWith('$modelId:'));
    _emit();
  }

  // ▸ เอารูปของรุ่นสินค้าออก แล้วโหลดสถานะล่าสุดทุกสี/ไซซ์
  Future<void> deleteModelImage(String modelId) async {
    await _mutate('/api/models/$modelId/image/delete', {});
  }

  // ▸ ━━ ส่วน: สต็อก — ย้ายของ และรับสินค้าเข้า ━━
  // ▸ ย้ายสินค้าระหว่างกล่องกับเชลฟ์
  // ▸ ↳ รับ: รายการ (สินค้า + จำนวน) และที่เก็บ | ส่ง POST /api/stock/transfers
  Future<Json> transferStock(List<Json> items, String location) =>
      _mutate('/api/stock/transfers', {'items': items, 'location': location});

  // ▸ รับสินค้าเข้าจากผู้ขาย พร้อมราคาซื้อ
  // ▸ ↳ รับ: รายการ (แต่ละบรรทัดมีที่เก็บ และราคาซื้อต่อชิ้น unit_cost), รหัสผู้ขาย, เลขที่ใบส่งของ (ไม่บังคับ)
  // ▸ ↳ ส่ง POST /api/stock/receipts | การจ่ายเงินผู้ขายบันทึกแยก โดยผู้จัดการ
  /// One goods receipt from a supplier. Every line names its own location
  /// and what one piece was bought for (`unit_cost`, in satang). Paying the
  /// supplier is not part of it: the manager records that apart.
  Future<Json> receiveStock(
    List<Json> items,
    String supplierId, [
    String invoiceNo = '',
  ]) => _mutate('/api/stock/receipts', {
    'supplier_id': supplierId,
    if (invoiceNo.isNotEmpty) 'supplier_invoice_no': invoiceNo,
    'items': items,
  });

  // ▸ ━━ ส่วน: ผู้ขาย (ซัพพลายเออร์) ━━
  // ▸ รายการผู้ขาย
  // Suppliers: who the shop buys from, and what it has paid them.
  Future<List<Json>> suppliers() => rows('/api/suppliers');

  // ▸ ผู้ขายหนึ่งราย พร้อมใบรับและการจ่ายเงิน
  /// A supplier with its receipts (cost, paid, status) and its payments.
  Future<Json> supplier(String id) => read('/api/suppliers/$id');
  // ▸ เพิ่มหรือแก้ผู้ขาย
  Future<Json> saveSupplier(Json body, {String? id}) => _mutate(
    id == null ? '/api/suppliers' : '/api/suppliers/$id/update',
    body,
  );

  // ▸ บันทึกจ่ายเงินผู้ขายสำหรับใบรับหนึ่งใบ
  /// The manager's record of money paid to a supplier for one receipt.
  Future<Json> paySupplier(Json body) =>
      _mutate('/api/suppliers/payments', body);
  // ▸ ยกเลิกรายการจ่ายเงินผู้ขาย
  Future<Json> cancelSupplierPayment(String id, String reason) =>
      _mutate('/api/suppliers/payments/$id/cancel', {'reason': reason});

  // ▸ ━━ ส่วน: รับโอนผ่าน QR ของร้าน และตรวจสลิป (SRS T02 F-08) ━━
  // ---- Money by transfer through the shop's own QR, checked by a person.
  // The bill is written by the server when a slip is confirmed; a QR shown or
  // a slip attached is not money.
  Json? get transfers => data['transfers'] as Json?;

  // ▸ ร้านตั้งค่า QR สำหรับรับโอนแล้วหรือยัง
  bool get storeQrSet => transfers?['qr'] == true;

  // ▸ เซิร์ฟเวอร์บอกชัดว่ายังไม่ได้ตั้ง QR (ไม่นับตอนที่ยังไม่รู้)
  /// The server says plainly that no shop QR is set (unknown is not "missing").
  bool get storeQrMissing => transfers != null && !storeQrSet;

  // ▸ จำนวนรายการโอนที่ยังต้องทำต่อ (แนบสลิป ตรวจสลิป หรือเงินที่ยังไม่มีบิล)
  int get qrFollow => (transfers?['follow'] as int?) ?? 0;

  // ▸ จำนวนรายการปรับปรุงรอบที่รอผู้จัดการอนุมัติ
  int get closeAdjustmentsPending => (transfers?['adjustments'] as int?) ?? 0;

  // ▸ จำนวนรายการโอนที่มีสลิปรอตรวจ
  int get qrReview => (transfers?['review'] as int?) ?? 0;

  // ▸ เพิ่มทีละหนึ่งทุกครั้งที่เห็นสลิปใหม่รอตรวจ (หน้าจอใช้แจ้งเตือนทันที)
  final slipArrivals = ValueNotifier<int>(0);

  // ▸ งานที่รอคนในร้านทำทั้งหมด (แสดงเป็นตัวเลขบนแท็บ "งานร้าน")
  // ▸ ↳ ทุกคน: รายการโอนที่ต้องทำต่อ การเปลี่ยนสินค้าที่อนุมัติแล้ว
  // ▸ ↳ ผู้จัดการเพิ่ม: งานรออนุมัติ และการปรับปรุงรอบที่ปิดแล้ว
  int get waitingWork =>
      qrFollow +
      exchangesApproved +
      (manager ? approvalCount + closeAdjustmentsPending : 0);

  // ▸ เริ่มรายการโอนสำหรับยอดของตะกร้า
  // ▸ ↳ รับ: cart, expectedPrices | ส่ง POST /api/transfers
  Future<Json> createQr(
    Map<String, int> cart, {
    Map<String, int>? expectedPrices,
  }) => _mutate('/api/transfers', {
    'cart': cart,
    'expectedPrices': ?expectedPrices,
  });
  // ▸ ข้อมูลรายการโอนหนึ่งรายการ (พร้อมสลิปทั้งหมด)
  Future<Json> qrPayment(String id) => read('/api/transfers/$id');
  // ▸ รายการโอน (เฉพาะที่ต้องทำต่อ หรือทั้งหมด)
  Future<List<Json>> qrPayments({bool follow = true}) =>
      rows('/api/transfers', {'follow': follow ? '1' : '0'});

  // ▸ แนบสลิปพร้อมยอด วันเวลาโอน และเลขอ้างอิงที่อ่านจากสลิป
  Future<Json> attachSlip(String id, Json body) =>
      _mutate('/api/transfers/$id/slips', body);

  // ▸ ผลการตรวจสลิป: PASS (ยืนยันรับเงิน) หรือ FAIL (พร้อมเหตุผล)
  Future<Json> reviewSlip(String id, Json body) =>
      _mutate('/api/transfers/$id/review', body);

  // ▸ ยกเลิกรายการโอนที่ยังไม่ยืนยัน (ต้องมีเหตุผล)
  Future<Json> qrCancel(String id, String reason) =>
      _mutate('/api/transfers/$id/cancel', {'reason': reason});

  // ▸ QR ของร้านที่ใช้อยู่ (null = ยังไม่ได้ตั้งค่า)
  Future<Json?> storeQr() async =>
      (await read('/api/store-qr'))['active'] as Json?;
  // ▸ ประวัติ QR ของร้าน (ผู้จัดการ)
  Future<List<Json>> storeQrHistory() => rows('/api/store-qr/history');
  // ▸ ตั้ง QR ใหม่ของร้าน (ผู้จัดการ) QR เดิมเลิกใช้แต่ยังเก็บประวัติ
  Future<Json> setStoreQr(Json body) => _mutate('/api/store-qr', body);

  // ▸ รูป QR ของร้าน ให้ลูกค้าสแกน
  // ▸ ↳ qrId = QR ที่รายการโอนนั้นใช้ (ไม่ใส่ = QR ที่ใช้อยู่ตอนนี้)
  Future<List<int>> storeQrImage([String? qrId]) =>
      _bytes('/api/store-qr/image', qrId == null ? null : {'id': qrId});

  // ▸ รูปสลิปของรายการโอน ให้ทุกคนที่ตรวจสลิปเปิดดูได้
  Future<List<int>> slipImage(String transferId, String slipId) =>
      _bytes('/api/transfers/$transferId/slips/$slipId/image');

  Future<List<int>> _bytes(String path, [Map<String, dynamic>? query]) async {
    try {
      final r = await api.get<List<int>>(
        path,
        queryParameters: query,
        options: _options().copyWith(responseType: ResponseType.bytes),
      );
      return r.data!;
    } on DioException catch (e) {
      // Asked for bytes, the error comes as bytes too: read the server's words
      // (for example a picture erased by the shop's retention policy, 410).
      final body = e.response?.data;
      if (body is List<int>) {
        Object? said;
        try {
          said = jsonDecode(utf8.decode(body, allowMalformed: true));
        } on FormatException {
          said = null;
        }
        if (said is Map && said['error'] is String) {
          throw PosError(said['error'] as String);
        }
      }
      throw PosError(_error(e));
    } catch (e) {
      throw PosError(_error(e));
    }
  }

  // ▸ รายการปรับปรุงรอบที่ปิดแล้ว (เงินโอนที่ยืนยันหลังปิดรอบ)
  Future<List<Json>> closeAdjustments({String? date, bool pending = false}) =>
      rows('/api/close-adjustments', {
        'date': ?date,
        'pending': pending ? '1' : '0',
      });
  // ▸ ผู้จัดการอนุมัติรายการปรับปรุงรอบ
  Future<Json> approveCloseAdjustment(String id) =>
      _mutate('/api/close-adjustments/$id/approve', {});

  // ▸ ━━ ส่วน: ข้อความแจ้งเรื่องข้อมูลส่วนบุคคล (DR-04/DR-05) ━━
  Future<Json> privacy() => read('/api/privacy');
  Future<Json> ackPrivacy(int version) =>
      _mutate('/api/privacy/ack', {'version': version});
  Future<Json> privacyHistory() => read('/api/privacy/history');
  Future<Json> savePrivacy(String body) =>
      _mutate('/api/privacy', {'body': body});

  // ▸ ส่งคำขอ POST ที่ถามซ้ำได้โดยไม่เปลี่ยนอะไร (ไม่ผ่านรายการค้าง)
  /// A request that may be repeated freely: asking for a status changes
  /// nothing by being asked twice.
  Future<Json> post(String path, [Json body = const {}]) async {
    try {
      final r = await api.post(path, data: body, options: _options());
      return Map<String, dynamic>.from(r.data);
    } catch (e) {
      throw PosError(_error(e));
    }
  }

  // ▸ ━━ ส่วน: สัปดาห์ การส่งมอบเงิน และเงินทอน ━━
  // ▸ ข้อมูลสัปดาห์จากเซิร์ฟเวอร์
  // ---- The week: its summary, the handover of money, and the change fund.
  Json? get weekState => data['week'] as Json?;

  // ▸ จำนวนสัปดาห์ที่ยังไม่ได้ส่งมอบเงิน
  /// Weeks that ended with their money not handed over yet.
  int get weeksWaiting => (weekState?['waiting'] as int?) ?? 0;

  // ▸ จำนวนการส่งมอบที่ผู้จัดการยังไม่ยืนยัน
  /// Handovers the manager has not confirmed yet.
  int get weeksToConfirm => (weekState?['to_confirm'] as int?) ?? 0;
  // ▸ รายการสัปดาห์
  Future<Json> weeks() => read('/api/weeks');
  // ▸ สรุปของหนึ่งสัปดาห์
  Future<Json> week(String start) => read('/api/weeks/$start');

  // ▸ ทำขั้นหนึ่งของสัปดาห์: ส่งมอบ ยกเลิก ยืนยัน นำฝาก หรือหักชดเชย
  /// handover, handover/cancel, confirm, deposits or compensations.
  Future<Json> weekStep(String start, String step, [Json body = const {}]) =>
      _mutate('/api/weeks/$start/$step', body);
  // ▸ ยกเลิกรายการนำฝาก
  Future<Json> cancelDeposit(String id, String reason) =>
      _mutate('/api/weeks/deposits/$id/cancel', {'reason': reason});

  // ▸ เงินทอนในลิ้นชักเทียบกับ 10,000 บาท และยอดที่ร้านค้างคืนผู้จัดการ
  /// The drawer against its change fund, and what the manager is still owed.
  Future<Json> changeFund() => read('/api/change-fund');

  // ▸ จ่ายคืนผู้จัดการ (จากลิ้นชักหรือโอน)
  // ▸ ↳ รับ: รายการที่ร้านค้าง, จำนวนเงิน, แหล่งเงิน (ลิ้นชัก/โอน), หมายเหตุ
  // ▸ ↳ เลือกเส้นทาง API ตามชนิด: เงินที่เติมลิ้นชัก (top_up) หรือเงินคืนลูกค้าที่จ่ายแทน
  /// The shop gives the manager back money they paid for it: a refund paid to
  /// a customer or money put into the drawer, in cash from the drawer or by a
  /// transfer from the shop's account.
  Future<Json> settleAdvance(
    Json advance,
    int amount,
    String from,
    String note,
  ) => _mutate(
    advance['kind'] == 'top_up'
        ? '/api/change-fund/top-ups/${advance['id']}/settle'
        : '/api/refunds/${advance['id']}/settle',
    {'amount': amount, 'paid_from': from, 'note': note},
  );
  // ▸ ผู้จัดการเติมเงินเข้าลิ้นชัก
  Future<Json> topUpChange(int amount, String note) =>
      _mutate('/api/change-fund/top-up', {'amount': amount, 'note': note});

  // ▸ ━━ ส่วน: เคลมผู้ขาย ━━
  // ▸ รายการเคลมผู้ขาย
  // Claims sent to suppliers: asked by anyone, approved by the manager.
  Future<List<Json>> claims({bool open = false, String? supplier}) =>
      rows('/api/claims', {'open': open ? '1' : '0', 'supplier': ?supplier});
  // ▸ เคลมหนึ่งรายการ
  Future<Json> claim(String id) => read('/api/claims/$id');

  // ▸ ของในใบรับที่ยังเคลมได้
  /// A damaged piece: its company, and the receipts it came in on with what
  /// of each can still be claimed.
  Future<Json> claimSource(String productId) =>
      read('/api/claims/source', {'product': productId});
  // ▸ ขอเคลม
  Future<Json> requestClaim(Json body) => _mutate('/api/claims', body);

  // ▸ ทำขั้นหนึ่งของเคลม: อนุมัติ ไม่อนุมัติ หรือส่งของ
  /// approve, reject (with a reason) or ship.
  Future<Json> claimStep(String id, String step, [Json body = const {}]) =>
      _mutate('/api/claims/$id/$step', body);

  // ▸ บันทึกผลเคลม (สิ่งที่ผู้ขายให้กลับมา)
  /// What the supplier gave back for a claim.
  Future<Json> settleClaim(String id, Json body) =>
      _mutate('/api/claims/$id/settlements', body);
  // ▸ ยกเลิกผลเคลม
  Future<Json> cancelClaimSettlement(String id, String reason) =>
      _mutate('/api/claims/settlements/$id/cancel', {'reason': reason});

  // ▸ ━━ ส่วน: รายงาน บัญชีพนักงาน และรายการบิล ━━
  // ▸ รายงานยอดขายรายวันของช่วงวันที่ และสินค้าขายดี
  /// Sales of each day from [from] to [to] (yyyy-mm-dd) and the best sellers.
  Future<Json> salesReport(String from, String to) =>
      read('/api/reports/sales', {'from': from, 'to': to});

  /// Starts the next business day after the last one was closed.

  // ▸ ยอดขายของวันนี้แยกตามวิธีชำระ
  Future<List<Json>> dayReport() async {
    final response = await api.get('/api/reports/day', options: _options());
    return (response.data['rows'] as List)
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  // ▸ แก้สินค้าหนึ่งสี/ไซซ์
  Future<Json> updateProduct(Json p) =>
      _mutate('/api/products/${p['id']}/update', p);

  // ▸ รายการบัญชีพนักงาน
  Future<List<Json>> users() => rows('/api/users');

  // ▸ เพิ่มหรือแก้บัญชีพนักงาน
  Future<Json> saveUser(Json body, {String? id}) =>
      _mutate(id == null ? '/api/users' : '/api/users/$id/update', body);

  // ▸ รายการบิลตามคำค้นและตัวกรอง
  // ▸ ↳ รับ: query คำค้น, method วิธีชำระ, before (โหลดหน้าถัดไป), day วันของรอบ
  Future<Json> history({
    String query = '',
    String? method,
    String? before,

    /// Only the bills of this business day (yyyy-mm-dd).
    String? day,
  }) async {
    final r = await api.get(
      '/api/sales',
      options: _options(),
      queryParameters: {
        'q': query,
        'method': ?method,
        'before': ?before,
        'day': ?day,
      },
    );
    return Map<String, dynamic>.from(r.data);
  }

  // ▸ ประวัติราคาของสินค้า
  Future<List<Json>> prices(String id) async {
    final r = await api.get('/api/products/$id/prices', options: _options());
    return (r.data['rows'] as List)
        .map((v) => Map<String, dynamic>.from(v))
        .toList();
  }

  // ▸ ━━ ส่วน: คำขอทั่วไป (อ่าน และสั่งงาน) ━━
  // ▸ ส่งคำขอ GET แล้วคืนข้อมูลเป็น Json
  // ▸ ↳ รับ: เส้นทาง และ query (ไม่บังคับ) | คืน: Json | ใช้กับคำขอที่อ่านอย่างเดียว
  Future<Json> read(String path, [Map<String, dynamic>? query]) async {
    try {
      final r = await api.get(
        path,
        options: _options(),
        queryParameters: query,
      );
      return Map<String, dynamic>.from(r.data);
    } catch (e) {
      throw PosError(_error(e));
    }
  }

  // ▸ ส่งคำขอ GET แล้วคืนเฉพาะรายการ rows
  Future<List<Json>> rows(String path, [Map<String, dynamic>? query]) async =>
      ((await read(path, query))['rows'] as List)
          .map((v) => Map<String, dynamic>.from(v))
          .toList();

  // ▸ ส่งคำสั่งที่เขียนข้อมูล ผ่านเส้นทางรายการค้างเดียวกับ _mutate
  // ▸ ↳ รับ: เส้นทาง และข้อมูล | ใช้กับคำสั่งของงานร้านที่ไม่มีเมธอดเฉพาะ
  /// Saves any V2/V3 command through the same idempotent pending-request path as sales.
  Future<Json> command(String path, [Json body = const {}]) =>
      _mutate(path, body);

  // ▸ ━━ ส่วน: เปลี่ยนสินค้า ━━
  // ▸ ข้อมูลการเปลี่ยนสินค้าจากเซิร์ฟเวอร์
  // ---- Exchanging goods (FR-15 to FR-20): asked with the bill, approved by
  // the manager, new goods kept aside on the shelf, finished with the
  // difference paid or given back.
  Json? get exchangeState => data['exchanges'] as Json?;

  // ▸ จำนวนคำขอเปลี่ยนที่รอผู้จัดการ
  /// Requests the manager has not decided yet.
  int get exchangesPending => (exchangeState?['pending'] as int?) ?? 0;

  // ▸ จำนวนรายการเปลี่ยนที่อนุมัติแล้วรอทำให้เสร็จ
  /// Approved exchanges that wait to be finished at the till.
  int get exchangesApproved => (exchangeState?['approved'] as int?) ?? 0;
  // ▸ สิทธิ์เปลี่ยนสินค้าของบิลหนึ่งใบ
  Future<Json> holdings(String document) =>
      read('/api/holdings', {'doc': document});

  // ▸ บิลที่ลูกค้านำมา พร้อมชิ้นที่ยังเปลี่ยนได้
  /// The bill a customer brings, with what can still be exchanged from it.
  Future<Json> exchangeSource(String document) =>
      read('/api/exchanges/source', {'doc': document});
  // ▸ รายการเปลี่ยนสินค้า
  Future<List<Json>> exchanges({String? status, bool open = false}) =>
      rows('/api/exchanges', {'status': ?status, 'open': open ? '1' : '0'});
  // ▸ รายการเปลี่ยนหนึ่งรายการ
  Future<Json> exchange(String id) => read('/api/exchanges/$id');
  // ▸ ขอเปลี่ยนสินค้า
  Future<Json> requestExchange(Json body) => _mutate('/api/exchanges', body);

  // ▸ ทำขั้นหนึ่งของการเปลี่ยน: อนุมัติ เลือกของ ยกเลิก หรือทำให้เสร็จ
  /// approve, reject (with a reason), items (the new goods), cancel, or
  /// complete (with the difference and how it is settled).
  Future<Json> exchangeStep(String id, String step, [Json body = const {}]) =>
      _mutate('/api/exchanges/$id/$step', body);

  // ▸ เริ่มรายการโอนสำหรับส่วนต่างที่ลูกค้าต้องจ่าย
  Future<Json> askQrForExchange(String id, int difference) =>
      _mutate('/api/transfers', {'exchange_id': id, 'difference': difference});
  // ▸ ━━ ส่วน: ลิ้นชักเงินสด ปิดรอบ และคืนเงิน ━━
  // ▸ รายการเงินลิ้นชักของวัน
  // Cash drawer, day close, refunds.
  Future<List<Json>> cash([String? date]) => rows('/api/cash', {'date': ?date});

  // ▸ ข้อมูลลิ้นชักของวัน (รายการ ยอดที่ควรมี ต้องนับครั้งแรกหรือไม่)
  /// The drawer entries of a day with `opening_needed`: whether the drawer
  /// has never been counted, so the first count is still to be made.
  Future<Json> drawer([String? date]) => read('/api/cash', {'date': ?date});
  // ▸ สรุปของหนึ่งวัน
  Future<Json> day(String date) => read('/api/days/$date');

  // ▸ รอบที่ปิดแล้วทั้งหมด พร้อมสถานะการนับ
  /// The rounds the system has closed, newest first, and where each stands:
  /// to be counted, counted and waiting for the manager, or confirmed.
  Future<Json> rounds() => read('/api/days');
  // ▸ รายการคืนเงิน
  Future<List<Json>> refunds({bool outstanding = false}) =>
      rows('/api/refunds', {'outstanding': outstanding ? '1' : '0'});
  // ▸ ━━ ส่วน: ตรวจนับ ประวัติ ป้ายสินค้า และรูปหลักฐาน ━━
  // ▸ รายการรอบตรวจนับ
  // Stock counts and activity.
  Future<List<Json>> counts({String? status}) =>
      rows('/api/counts', {'status': ?status});
  // ▸ ประวัติรายการ (ทีละหน้า)
  Future<Json> activity([String? before]) =>
      read('/api/activity', {'before': ?before});

  // ▸ ขอไฟล์ PDF ป้ายสินค้า
  // ▸ ↳ รับ: รายการ (สินค้า + จำนวนป้าย), place: 'shelf' = บาร์โค้ดเส้น, 'box' = QR | คืน: ไบต์ของไฟล์ PDF
  /// The label file for printing. [place] is where the labels will be stuck:
  /// 'shelf' gives line barcodes, 'box' gives QR codes that say "box".
  Future<List<int>> labels(
    List<Json> items, {
    String place = 'shelf',
    bool price = true,
  }) async {
    try {
      final r = await api.post<List<int>>(
        '/api/labels',
        data: {'items': items, 'place': place, 'price': price},
        options: _options().copyWith(responseType: ResponseType.bytes),
      );
      return r.data!;
    } catch (e) {
      throw PosError(_error(e));
    }
  }

  Future<List<int>> receiptPdf(String uuid) async {
    final session = _csrfToken;
    try {
      final response = await api.get<List<int>>(
        '/print/${Uri.encodeComponent(uuid)}/pdf',
        options: _options().copyWith(responseType: ResponseType.bytes),
      );
      final data = response.data;
      if (session != _csrfToken) throw const PosError('กรุณาเข้าสู่ระบบใหม่');
      if (response.headers.value('content-type')?.split(';').first !=
              'application/pdf' ||
          data == null ||
          data.length < 5 ||
          String.fromCharCodes(data.take(5)) != '%PDF-') {
        throw const PosError('ไฟล์ใบเสร็จไม่ถูกต้อง กรุณาลองใหม่');
      }
      return data;
    } catch (e) {
      if (e is DioException && e.response?.statusCode == 404) {
        throw const PosError('ไม่พบบิลนี้ กรุณาตรวจสอบเลขบิล');
      }
      throw PosError(_error(e));
    }
  }

  // ▸ อัปโหลดรูปหลักฐาน แล้วได้รหัสรูปกลับมา
  // ▸ ↳ รับ: ไบต์ของรูป JPEG/PNG | คืน: รหัสรูป ใช้แนบกับรายการ (เช่น คืนเงิน)
  /// Private evidence photo (JPEG/PNG); returns its id.
  Future<String> uploadEvidence(List<int> bytes) async {
    if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
      throw const PosError('แนบไฟล์ไม่เกิน 5 MB');
    }
    final pdf =
        bytes.length >= 5 &&
        utf8.decode(bytes.take(5).toList(), allowMalformed: true) == '%PDF-';
    final png = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50;
    try {
      final r = await api.post(
        '/api/evidence',
        data: Stream.fromIterable([bytes]),
        options: _options().copyWith(
          contentType: pdf
              ? 'application/pdf'
              : png
              ? 'image/png'
              : 'image/jpeg',
          headers: {
            if (_csrfToken != null) 'X-CSRF-Token': _csrfToken,
            if (!kIsWeb) Headers.contentLengthHeader: bytes.length,
          },
        ),
      );
      return r.data['id'] as String;
    } catch (e) {
      throw PosError(_error(e));
    }
  }

  // ▸ ดึงรูปหลักฐานตามรหัส
  Future<List<int>> evidence(String id) async {
    try {
      final r = await api.get<List<int>>(
        '/api/evidence/$id',
        options: _options().copyWith(responseType: ResponseType.bytes),
      );
      return r.data!;
    } catch (e) {
      throw PosError(_error(e));
    }
  }

  // ▸ ━━ ส่วน: การเชื่อมต่อสด และการปลุกเซิร์ฟเวอร์ ━━
  // ▸ บอก store ว่าแอปอยู่ด้านหน้าหรือถูกพับ (ต่อหรือหยุดการเชื่อมต่อสด)
  // ▸ ↳ active = true: โหลดข้อมูลเงียบ ๆ ต่อการเชื่อมต่อสด และเริ่มส่งสัญญาณกันเซิร์ฟเวอร์หลับ
  void foreground(bool active) {
    _foreground = active;
    if (active && user != null) {
      unawaited(refreshQuietly());
      _connect();
      _keepAwake();
    } else {
      _disconnect();
    }
    if (active) wake();
    _keepAwake();
  }

  // ▸ ปลุกเซิร์ฟเวอร์ตอนเปิดแอป (แผนฟรีหลับเมื่อไม่มีคนใช้)
  // ▸ ↳ เรียกเมื่อ: เปิดแอป ก่อนเข้าสู่ระบบ เพื่อให้เซิร์ฟเวอร์ตื่นทันใช้งาน
  /// Asks the server for nothing, so that it starts if it was asleep: the
  /// shop's server stops when nobody has used it for a while and takes about
  /// a minute to start again. Called when the app opens, before signing in.
  void wake() {
    if (_disposed) return;
    unawaited(api.get('/health').then((_) {}, onError: (_) {}));
  }

  // ▸ ส่งสัญญาณทุกสิบนาทีให้เซิร์ฟเวอร์ไม่หลับ
  /// While someone is signed in with the app in front, a small request
  /// every ten minutes keeps the server awake through a quiet hour.
  void _keepAwake() {
    final wanted = realtime && _foreground && !_disposed && user != null;
    if (wanted == (_beat != null)) return;
    _beat?.cancel();
    _beat = wanted
        ? Timer.periodic(const Duration(minutes: 10), (_) => wake())
        : null;
  }

  // ▸ ปิดการเชื่อมต่อสด (WebSocket)
  void _disconnect() {
    _retry?.cancel();
    _retry = null;
    _keepAwake();
    final channel = _channel;
    _channel = null;
    unawaited(channel?.sink.close());
    live = false;
    // Not watched while signed out or in the background.
    liveLostAt = null;
    _liveWatch?.cancel();
    _liveWatch = null;
  }

  // ▸ จดว่าการเชื่อมต่อสดหลุด และแจ้งหน้าจอเมื่อพ้นช่วงผ่อนผัน
  /// Starts counting how long the live channel has been down, and wakes the
  /// screens once the grace is over so that they can say so.
  void _liveDown() {
    if (liveLostAt != null) return;
    liveLostAt = DateTime.now();
    _liveWatch?.cancel();
    _liveWatch = Timer(liveGrace + const Duration(seconds: 1), _emit);
  }

  // ▸ เปิดการเชื่อมต่อสด (WebSocket) เพื่อรับแจ้งเมื่อข้อมูลเปลี่ยน
  void _connect() {
    if (!realtime ||
        !_foreground ||
        _disposed ||
        _csrfToken == null ||
        user == null ||
        _channel != null) {
      return;
    }
    _retry?.cancel();
    _liveDown();
    final channel = WebSocketChannel.connect(
      Uri.parse(
        '${api.options.baseUrl.replaceFirst('https:', 'wss:').replaceFirst('http:', 'ws:')}/ws',
      ),
    );
    _channel = channel;
    void disconnected() {
      if (_channel != channel) return;
      _channel = null;
      live = false;
      _liveDown();
      _emit();
      if (!_disposed && _foreground && user != null) {
        _retry = Timer(const Duration(seconds: 10), _connect);
      }
    }

    channel.stream.listen(
      (message) {
        if (_channel != channel) return;
        final body = jsonDecode(message as String) as Json;
        if (body['type'] == 'connected') {
          live = true;
          liveLostAt = null;
          _liveWatch?.cancel();
          _liveWatch = null;
          _emit();
          unawaited(refreshQuietly());
        }
        if (body['type'] == 'stock.changed') unawaited(refreshQuietly());
      },
      onError: (Object error) => disconnected(),
      onDone: disconnected,
    );
    unawaited(
      channel.ready
          .then((_) {
            if (_channel == channel) {
              channel.sink.add(jsonEncode({'csrf_token': _csrfToken}));
            }
          })
          .catchError((Object error) {
            disconnected();
          }),
    );
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    _disposed = true;
    slipArrivals.dispose();
    _disconnect();
    _beat?.cancel();
    _beat = null;
    api.close();
    super.dispose();
  }
}
