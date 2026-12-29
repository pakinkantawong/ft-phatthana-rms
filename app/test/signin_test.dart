import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/admin.dart';
import 'package:ft_rms/ui/app.dart';

import 'helpers/fakes.dart';
import 'v2_test.dart' show Fake, show;

/// A shop server that takes any sign-in, or refuses it with [refusal].
({PosStore store, List<Json> sent, MemoryVault vault}) signIn({
  String? refusal,
  int status = 401,
  String? remembered,
}) {
  final vault = MemoryVault();
  if (remembered != null) vault.values['username_v1'] = remembered;
  final sent = <Json>[];
  final store = PosStore(
    vault: vault,
    realtime: false,
    client: Dio()
      ..httpClientAdapter = Adapter((r) async {
        if (r.path == '/api/auth/login') {
          sent.add(Map<String, dynamic>.from(r.data));
          if (refusal != null) return reply({'error': refusal}, status);
          return reply({'csrf_token': 'token', 'user': user});
        }
        if (r.path == '/api/state') return reply(state);
        return reply({'status': 'ok', 'api': '2.0.0'});
      }),
  );
  addTearDown(store.dispose);
  return (store: store, sent: sent, vault: vault);
}

TextField field(WidgetTester t, String key) =>
    t.widget<TextField>(find.byKey(Key(key)));
String typed(WidgetTester t, String key) => field(t, key).controller!.text;

const account = <String, dynamic>{
  'id': 'u1',
  'username': '07',
  'name': 'สมชาย',
  'role': 'staff',
  'active': true,
  'version': 3,
};

void main() {
  test('an employee number is 2–6 digits', () {
    for (final good in ['01', '07', '123456']) {
      expect(usernameRule.hasMatch(good), true, reason: good);
    }
    for (final bad in ['', '7', '1234567', 'staff', '0a', '0 7']) {
      expect(usernameRule.hasMatch(bad), false, reason: bad);
    }
    expect(cleanUsername(' 07 '), '07');
  });

  test('a password is six digits or more, eight for a manager, and not an easy one', () {
    for (final bad in ['', '12345', '4829130571264', 'abcdef', '12 456']) {
      expect(
        passwordProblem(bad),
        'รหัสผ่านต้องเป็นตัวเลข 6–12 หลัก',
        reason: bad,
      );
    }
    for (final easy in [
      '000000',
      '999999',
      '123456',
      '654321',
      '112233',
      '12345678',
    ]) {
      expect(passwordProblem(easy), contains('เดาง่าย'), reason: easy);
    }
    expect(
      passwordProblem('482913', '482913'),
      'รหัสผ่านต้องไม่เหมือนรหัสพนักงาน',
    );
    expect(passwordProblem('482913', '07'), isNull);
    expect(
      passwordProblem('4829130', '01', true),
      'รหัสผ่านผู้จัดการต้องเป็นตัวเลข 8–12 หลัก',
    );
    expect(passwordProblem('48291305', '01', true), isNull);
  });

  testWidgets('sign-in takes an employee number and a 6-digit password', (
    t,
  ) async {
    final s = signIn();
    var entered = 0;
    await show(t, LoginPage(store: s.store, onLogin: () => entered++));
    expect(find.text('รหัสพนักงาน'), findsOneWidget);
    expect(find.text('รหัสผ่าน'), findsOneWidget);
    // Both are typed on the number pad.
    for (final key in ['username', 'password']) {
      expect(field(t, key).keyboardType, TextInputType.number);
    }
    // Only digits are taken, and no more than fit: a manager's password may be longer.
    await t.enterText(find.byKey(const Key('username')), 'staff07x');
    expect(typed(t, 'username'), '07');
    await t.enterText(find.byKey(const Key('password')), '12345678901234');
    expect(typed(t, 'password'), '123456789012');

    await t.enterText(find.byKey(const Key('password')), '4829');
    await t.tap(find.byKey(const Key('login')));
    await t.pump();
    expect(
      find.text('กรอกรหัสพนักงาน และรหัสผ่านให้ครบ อย่างน้อย 6 หลัก'),
      findsOneWidget,
    );
    expect(s.sent, isEmpty);

    await t.enterText(find.byKey(const Key('password')), '482913');
    await t.tap(find.byKey(const Key('login')));
    await t.pumpAndSettle();
    expect(s.sent, [
      {'username': '07', 'password': '482913'},
    ]);
    expect(entered, 1);
    // The device keeps the number for next time, never the password.
    expect(s.vault.values['username_v1'], '07');
    expect(s.vault.values.values.any((v) => v.contains('482913')), false);
  });

  testWidgets('the number last used is filled in; the password is hidden '
      'until asked for', (t) async {
    final s = signIn(remembered: '07');
    await s.store.readSaved();
    await show(t, LoginPage(store: s.store, onLogin: () {}));
    expect(typed(t, 'username'), '07');
    expect(typed(t, 'password'), '');
    expect(field(t, 'password').obscureText, true);
    // A worded button, not an eye to guess at.
    expect(find.text('แสดง'), findsOneWidget);
    await t.tap(find.byKey(const Key('password-show')));
    await t.pump();
    expect(field(t, 'password').obscureText, false);
    expect(find.text('ซ่อน'), findsOneWidget);
    // Someone else signs in on the same device: the number follows them.
    await t.enterText(find.byKey(const Key('username')), '08');
    await t.enterText(find.byKey(const Key('password')), '905172');
    await t.tap(find.byKey(const Key('login')));
    await t.pumpAndSettle();
    expect(s.vault.values['username_v1'], '08');
  });

  testWidgets('something kept that is not a number is not filled in', (
    t,
  ) async {
    // It could not be corrected on the number pad.
    final s = signIn(remembered: 'manager');
    await s.store.readSaved();
    await show(t, LoginPage(store: s.store, onLogin: () {}));
    expect(typed(t, 'username'), '');
  });

  testWidgets('a refused sign-in shows the reason and empties the password', (
    t,
  ) async {
    const words =
        'รหัสพนักงานหรือรหัสผ่านไม่ถูกต้อง กดผิดอีก 2 ครั้งบัญชีจะพัก 5 นาที';
    final s = signIn(refusal: words);
    await show(t, LoginPage(store: s.store, onLogin: () => fail('signed in')));
    await t.enterText(find.byKey(const Key('username')), '07');
    await t.enterText(find.byKey(const Key('password')), '111222');
    await t.tap(find.byKey(const Key('login')));
    await t.pumpAndSettle();
    expect(find.text(words), findsOneWidget);
    expect(typed(t, 'password'), '');
    expect(typed(t, 'username'), '07');
    // A number that did not sign in is not remembered.
    expect(s.vault.values.containsKey('username_v1'), false);
  });

  testWidgets('a locked account says how long to wait', (t) async {
    const words =
        'กดรหัสผ่านผิดหลายครั้ง บัญชีนี้พักชั่วคราว ลองใหม่ในอีก 5 นาที';
    final s = signIn(refusal: words, status: 429);
    await show(t, LoginPage(store: s.store, onLogin: () => fail('signed in')));
    await t.enterText(find.byKey(const Key('username')), '07');
    await t.enterText(find.byKey(const Key('password')), '482913');
    await t.tap(find.byKey(const Key('login')));
    await t.pumpAndSettle();
    expect(find.text(words), findsOneWidget);
  });

  testWidgets('the sign-in page tells what to do about a forgotten password', (
    t,
  ) async {
    final s = signIn();
    await show(t, LoginPage(store: s.store, onLogin: () {}));
    expect(
      find.text('ลืมรหัสผ่าน: แจ้งผู้จัดการให้ตั้งรหัสใหม่ให้'),
      findsOneWidget,
    );
    // One way to sign in, nothing to choose between.
    expect(find.byKey(const Key('legacy-login')), findsNothing);
    expect(find.textContaining('ชื่อผู้ใช้'), findsNothing);
  });

  testWidgets('account form asks for a name, a number and a 6-digit password', (
    t,
  ) async {
    final f = Fake();
    await show(t, UserEditor(store: f.store));
    Future<void> save() async {
      await t.tap(find.text('บันทึกบัญชี'));
      await t.pumpAndSettle();
    }

    // A mistake is said at the field it is about, not under the form.
    String? at(String key) => field(t, key).decoration!.errorText;

    await save();
    expect(at('user-name'), 'กรอกชื่อที่แสดงในบิล');
    expect(at('user-username'), isNull);
    await t.enterText(find.byKey(const Key('user-name')), 'สมชาย');
    await save();
    expect(at('user-name'), isNull);
    expect(at('user-username'), usernameText);
    await t.enterText(find.byKey(const Key('user-username')), 'a7');
    expect(typed(t, 'user-username'), '7');
    await save();
    expect(at('user-username'), usernameText);
    await t.enterText(find.byKey(const Key('user-username')), '07');
    await save();
    expect(at('user-username'), isNull);
    expect(at('user-password'), 'รหัสผ่านต้องเป็นตัวเลข 6–12 หลัก');
    await t.enterText(find.byKey(const Key('user-password')), '111111');
    await save();
    expect(at('user-password'), contains('เดาง่าย'));
    expect(find.byKey(const Key('user-error')), findsNothing);
    expect(f.posts, isEmpty);

    await t.enterText(find.byKey(const Key('user-password')), '482913');
    await save();
    expect(f.posts.single.path, '/api/users');
    expect(f.posts.single.data, {
      'username': '07',
      'name': 'สมชาย',
      'role': 'staff',
      'active': true,
      'password': '482913',
    });
  });

  testWidgets('an account is edited without a new password', (t) async {
    final f = Fake();
    await show(t, UserEditor(store: f.store, initial: account));
    expect(typed(t, 'user-username'), '07');
    expect(find.text('รหัสผ่านใหม่ (ไม่เปลี่ยนให้เว้นว่าง)'), findsOneWidget);
    await t.enterText(find.byKey(const Key('user-name')), 'สมชาย ใจดี');
    await t.tap(find.text('บันทึกบัญชี'));
    await t.pumpAndSettle();
    expect(f.posts.single.path, '/api/users/u1/update');
    expect(f.posts.single.data['username'], '07');
    expect(f.posts.single.data['version'], 3);
    expect(f.posts.single.data.containsKey('password'), false);
  });

  testWidgets('a new password for an account follows the same rule', (t) async {
    final f = Fake();
    await show(t, UserEditor(store: f.store, initial: account));
    await t.enterText(find.byKey(const Key('user-password')), '12345');
    await t.tap(find.text('บันทึกบัญชี'));
    await t.pumpAndSettle();
    expect(f.posts, isEmpty);
    await t.enterText(find.byKey(const Key('user-password')), '905172');
    await t.tap(find.text('บันทึกบัญชี'));
    await t.pumpAndSettle();
    expect(f.posts.single.data['password'], '905172');
  });

  testWidgets('the account list shows employee numbers and a lock', (t) async {
    final f = Fake();
    Json row(String id, String username, String name, {bool locked = false}) =>
        {
          'id': id,
          'username': username,
          'name': name,
          'role': id == 'u1' ? 'manager' : 'staff',
          'active': true,
          'version': 1,
          'locked': locked,
        };
    f.routes['/api/users'] = (_) => {
      'rows': [
        row('u1', '01', 'ผู้จัดการร้าน'),
        row('u2', '02', 'สมศรี', locked: true),
      ],
    };
    await show(t, UsersPage(store: f.store));
    expect(find.text('ผู้จัดการ · รหัสพนักงาน 01'), findsOneWidget);
    expect(find.text('พนักงาน · รหัสพนักงาน 02'), findsOneWidget);
    expect(find.text('พักชั่วคราว'), findsOneWidget);
    expect(find.text('ใช้งาน'), findsOneWidget);
    await t.tap(find.text('สมศรี'));
    await t.pumpAndSettle();
    expect(find.textContaining('กดรหัสผ่านผิด 5 ครั้ง'), findsOneWidget);
  });
}
