import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/store.dart';
import 'package:ft_rms/ui/admin.dart';
import 'package:ft_rms/ui/reports.dart';

import 'helpers/fakes.dart';
import 'v2_test.dart' show Fake, show;

// Found on the phone on 8 Oct 2026: a list that is read again inside
// setState() handed the request itself back to setState. A debug build
// refuses that, and the list stayed as it was.
void main() {
  Json account(String id, String code, String name) => {
    'id': id,
    'username': code,
    'name': name,
    'role': 'staff',
    'active': true,
    'version': 1,
    'locked': false,
  };

  testWidgets('an account saved from the list is in the list at once', (
    t,
  ) async {
    final f = Fake();
    final rows = [account('u1', '01', 'ผู้จัดการร้าน')];
    f.routes['/api/users'] = (r) {
      if (r.method != 'POST') return {'rows': rows};
      rows.add(account('u2', '${r.data['username']}', '${r.data['name']}'));
      return rows.last;
    };
    await show(t, UsersPage(store: f.store));
    expect(find.text('พนักงาน · รหัสพนักงาน 07'), findsNothing);
    await t.tap(find.text('เพิ่มบัญชี'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('user-name')), 'สมชาย');
    await t.enterText(find.byKey(const Key('user-username')), '07');
    await t.enterText(find.byKey(const Key('user-password')), '482913');
    await t.tap(find.text('บันทึกบัญชี'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('สมชาย'), findsOneWidget);
    expect(find.text('พนักงาน · รหัสพนักงาน 07'), findsOneWidget);
  });

  testWidgets('the account list is read again after a failure', (t) async {
    final f = Fake();
    var down = true;
    f.routes['/api/users'] = (_) => down
        ? reply({'error': 'เซิร์ฟเวอร์ไม่ตอบ'}, 500)
        : {
            'rows': [account('u1', '01', 'ผู้จัดการร้าน')],
          };
    await show(t, UsersPage(store: f.store));
    expect(find.text('ผู้จัดการร้าน'), findsNothing);
    down = false;
    await t.tap(find.byKey(const Key('retry-load')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('ผู้จัดการร้าน'), findsOneWidget);
  });

  testWidgets("today's sales are read again after a failure", (t) async {
    final f = Fake();
    var down = true;
    f.routes['/api/reports/day'] = (_) => down
        ? reply({'error': 'เซิร์ฟเวอร์ไม่ตอบ'}, 500)
        : {
            'rows': [
              {'method': 'เงินสด', 'bills': 2, 'total': '36000'},
            ],
          };
    await show(
      t,
      Scaffold(
        body: SingleChildScrollView(child: SalesSummary(store: f.store)),
      ),
    );
    expect(find.text('เปิดยอดขายวันนี้ไม่สำเร็จ'), findsOneWidget);
    down = false;
    await t.tap(find.text('ลองใหม่'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('2 บิล'), findsOneWidget);
  });
}
