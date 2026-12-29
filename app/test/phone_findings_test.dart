import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart' hide Fake;
import 'package:ft_rms/ui/admin.dart';
import 'package:ft_rms/ui/inventory.dart';
import 'package:ft_rms/ui/qr_pay.dart';

import 'helpers/fakes.dart' show reply;

import 'package:ft_rms/ui/operations.dart';
import 'package:ft_rms/ui/theme.dart';

import 'ui_flow_test.dart' show loadPreviewFonts;
import 'v2_test.dart' show Fake;

// What the owner's phone showed on 8 Oct 2026 (393 x 873, text at 145%, the
// keyboard open) and widget tests at the default size had not: see also the
// day-close test in v2_test.dart.
void main() {
  setUpAll(loadPreviewFonts);

  /// A page on a screen like that phone's.
  Future<void> phone(
    WidgetTester t,
    Widget page, {
    double scale = 1.45,
    Size size = const Size(393, 873),
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetViewInsets);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: posTheme(),
        builder: readableText,
        home: page,
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> keyboard(WidgetTester t, double height) async {
    t.view.viewInsets = FakeViewPadding(bottom: height);
    await t.pumpAndSettle();
  }

  testWidgets('money dialog keeps both fields reachable above the keyboard', (
    t,
  ) async {
    await phone(
      t,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => askMoney(
              context,
              'เติมเงินเข้าลิ้นชัก (เงินทอนขาดอยู่ ฿500)',
              maxAmount: 50000,
              needReason: false,
            ),
            child: const Text('เติมเงิน'),
          ),
        ),
      ),
      size: const Size(360, 740),
    );
    await t.tap(find.text('เติมเงิน'));
    await t.pumpAndSettle();
    await keyboard(t, 310);
    for (final key in ['amount', 'money-reason']) {
      final field = find.byKey(Key(key));
      await t.ensureVisible(field);
      await t.pumpAndSettle();
      expect(field.hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('money-save')).hitTestable(), findsOneWidget);
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('accounts keep retry visible when the server fails', (t) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/users'] = (_) => reply({'error': 'server unavailable'}, 500);
    await phone(t, UsersPage(store: f.store), size: const Size(360, 740));
    expect(find.textContaining('DioException'), findsNothing);
    expect(find.byKey(const Key('retry-load')).hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('transfer title is readable without competing with the action', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    f.routes['/api/transfers'] = (_) => {'rows': []};
    await phone(
      t,
      QrFollowPage(store: f.store),
      size: const Size(320, 640),
      scale: 2,
    );
    final title = t.renderObject<RenderParagraph>(find.text('ติดตามรายการโอน'));
    expect(title.didExceedMaxLines, isFalse);
    expect(
      find.byKey(const Key('open-late-money')).hitTestable(),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'while typing with large text, the "how to" row gives its room to the page',
    (t) async {
      final f = Fake();
      addTearDown(f.store.dispose);
      await phone(t, BulkTransferPage(store: f.store));
      expect(find.byKey(const Key('page-help')), findsOneWidget);
      final before = t.getRect(find.text('ย้ายจาก')).top;
      await keyboard(t, 302);
      expect(find.byKey(const Key('page-help')), findsNothing);
      expect(t.getRect(find.text('ย้ายจาก')).top, lessThan(before));
      // The keyboard closed: the button is back, word and all.
      await keyboard(t, 0);
      expect(find.text('วิธีทำ'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('the direction of a move reads on one line each at large text', (
    t,
  ) async {
    final f = Fake();
    addTearDown(f.store.dispose);
    await phone(t, BulkTransferPage(store: f.store));
    final choice = find.byKey(const Key('stock-location'));
    expect(t.widget<SegmentedButton<String>>(choice).showSelectedIcon, false);
    final there = t.getSize(find.text('กล่อง → เชลฟ์')).height;
    final back = t.getSize(find.text('เชลฟ์ → กล่อง')).height;
    expect(there, back, reason: 'the chosen side must not wrap onto two lines');
    // The chosen side is said by more than its tint.
    FontWeight? weight(String words) =>
        t.widget<Text>(find.text(words)).style!.fontWeight;
    expect(weight('กล่อง → เชลฟ์'), FontWeight.w700);
    expect(weight('เชลฟ์ → กล่อง'), FontWeight.w400);
    await t.tap(find.text('เชลฟ์ → กล่อง'));
    await t.pumpAndSettle();
    expect(weight('เชลฟ์ → กล่อง'), FontWeight.w700);
    expect(t.takeException(), isNull);

    // At the usual text size the tick stays.
    await phone(t, BulkTransferPage(store: f.store), scale: 1);
    expect(t.widget<SegmentedButton<String>>(choice).showSelectedIcon, true);
  });

  testWidgets('the word on the back button is whole at 200% text', (t) async {
    // Seen on the phone at 200%: "กลั", the last letter cut by the title.
    await phone(
      t,
      Scaffold(
        appBar: AppBar(leadingWidth: 104, leading: const AppBackButton()),
      ),
      scale: 2,
    );
    final button = t.getRect(find.byKey(const Key('page-back')));
    final word = t.getRect(find.text('กลับ'));
    expect(word.left, greaterThanOrEqualTo(button.left));
    expect(word.right, lessThanOrEqualTo(button.right));
    expect(word.top, greaterThanOrEqualTo(button.top));
    expect(word.bottom, lessThanOrEqualTo(button.bottom));
    // And it was laid out in full: the word has all the width it needs (it
    // is drawn smaller to fit, not cut).
    final drawn = t.renderObject<RenderParagraph>(find.text('กลับ'));
    expect(
      drawn.size.width,
      greaterThanOrEqualTo(drawn.getMaxIntrinsicWidth(double.infinity) - .5),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('short facts wrap as wholes: no number alone on a line', (
    t,
  ) async {
    Future<void> at(double width) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: const Pieces(['บนเชลฟ์ 8', 'ในกล่อง 10']),
            ),
          ),
        ),
      ),
    );
    await at(600);
    // The dot goes with the fact after it: a wrapped line starts with it,
    // and none is left hanging at the end of a line.
    final shelf = find.text('บนเชลฟ์ 8'), box = find.text(' · ในกล่อง 10');
    final line = t.getSize(box).height;
    expect(t.getRect(box).top, t.getRect(shelf).top);
    // Too narrow for both: the second fact moves down whole.
    await at(t.getSize(shelf).width + t.getSize(box).width - 20);
    expect(t.getRect(box).top, greaterThan(t.getRect(shelf).top));
    expect(t.getSize(box).height, line);
    expect(t.getSize(shelf).height, line);
    expect(
      t.widget<Pieces>(find.byType(Pieces)).text,
      'บนเชลฟ์ 8 · ในกล่อง 10',
    );
  });

  test("a record's reference is said in the shop's words", () {
    expect(referenceLabel('2026-10-09'), 'รอบวันที่ 9 ต.ค. 2569');
    expect(
      referenceLabel('2026-10-08 r1'),
      'รอบวันที่ 8 ต.ค. 2569 นับครั้งที่ 1',
    );
    expect(referenceLabel('CASH-3'), 'รายการเงินลิ้นชักที่ 3');
    // Numbers that are printed on documents stay as they are.
    expect(referenceLabel('FT-00008'), 'FT-00008');
    expect(referenceLabel('GR-00002'), 'GR-00002');
    expect(referenceLabel('WW001'), 'WW001');
    // Codes only the system uses are left out.
    expect(referenceLabel('PDF'), isNull);
    expect(referenceLabel('3f2c1a9e-7b1d-4e55-9a10-0c2d6f1b7a44'), isNull);
    expect(referenceLabel(null), isNull);
  });
}
