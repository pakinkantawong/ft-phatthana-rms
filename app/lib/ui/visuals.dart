// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   ภาพที่วาดด้วยโค้ด: โลโก้ ภาพสินค้าเมื่อไม่มีรูปถ่าย แถบสัดส่วน และแถบความคืบหน้าสามขั้น
// │ ■ ใครใช้
// │   ทุกหน้าของแอป (ไม่มีหน้าจอของตัวเอง)
// └────────────────────────────────────────────────────────────

// Drawn pictures: the logo, the product drawings used when there is no photo, and the three-step progress strip.
import 'package:flutter/material.dart';

/// Layout and motion constants shared across the app.
abstract final class AppLayout {
  // ▸ ระยะขอบซ้ายขวาของหน้า ตามความกว้างจอ
  static double gutter(BuildContext c) =>
      MediaQuery.sizeOf(c).width < 600 ? 20 : 32;
  // ▸ ความกว้างสูงสุดของแบบฟอร์ม และของเนื้อหาหน้า (บนจอกว้าง)
  static const formWidth = 660.0;
  static const contentWidth = 1120.0;
  // ▸ ระยะเวลาของภาพเคลื่อนไหว (เป็นศูนย์ถ้าผู้ใช้ปิดภาพเคลื่อนไหว)
  static Duration motion(BuildContext c, [int ms = 180]) =>
      MediaQuery.disableAnimationsOf(c)
      ? Duration.zero
      : Duration(milliseconds: ms);
  // ▸ ตั้งให้ตัวเลขกว้างเท่ากันทุกตัว ตัวเลขในคอลัมน์จึงตรงแนว
  static const numbers = [FontFeature.tabularFigures()];
}

// ▸ ━━ ส่วน: ปุ่มย้อนกลับ และการตอบสนองเมื่อกด ━━
// ▸ ปุ่ม "กลับ" ของแอป เป็น StatelessWidget เพราะแค่แสดงปุ่มและปิดหน้า ไม่มีค่าที่เปลี่ยน
class AppBackButton extends StatelessWidget {
  const AppBackButton({super.key});
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 8, top: 8, bottom: 8),
    // Flutter's own tooltip (Thai in the app), so screen readers name it; the
    // key is how tests find it in any language.
    child: Tooltip(
      message: MaterialLocalizations.of(context).backButtonTooltip,
      child: TextButton.icon(
        key: const Key('page-back'),
        style: TextButton.styleFrom(
          backgroundColor: Colors.white.withValues(alpha: .8),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        // maybePop honours PopScope, so a page that is saving cannot be left.
        onPressed: () => Navigator.maybePop(context),
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 17),
        // With very large text the word is wider than its place in the bar:
        // it is drawn smaller, whole, never cut ("กลั" was seen on the phone
        // at 200%).
        label: const FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('กลับ', softWrap: false),
        ),
      ),
    ),
  );
}

// ▸ ตัวหุ้มที่ดันเนื้อหาขึ้นเหนือแป้นพิมพ์ เป็น StatelessWidget เพราะคำนวณจากขนาดจอทุกครั้งที่วาด
class KeyboardDock extends StatelessWidget {
  const KeyboardDock({super.key, required this.child});
  // ▸ child = widget ที่ถูกหุ้ม
  final Widget child;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: child,
  );
}

// ▸ ทำให้ปุ่มยุบลงเล็กน้อยตอนกด เป็น StatefulWidget เพราะต้องจำว่ากำลังถูกกดอยู่หรือไม่
/// Keeps the Material button's keyboard/semantics behavior intact.
class PressFeedback extends StatefulWidget {
  const PressFeedback({super.key, required this.child, this.enabled = true});
  // ▸ child = ปุ่มที่ถูกหุ้ม, enabled = ให้มีเอฟเฟกต์หรือไม่
  final Widget child;
  final bool enabled;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<PressFeedback> createState() => _PressFeedbackState();
}

// ▸ State ของ PressFeedback
class _PressFeedbackState extends State<PressFeedback> {
  // ▸ down = นิ้วกำลังกดอยู่หรือไม่
  bool down = false;
  // ▸ เลิกสถานะกดเมื่อปล่อยนิ้ว
  void reset(PointerEvent _) {
    if (down) setState(() => down = false);
  }

  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: widget.enabled ? (_) => setState(() => down = true) : null,
    onPointerUp: reset,
    onPointerCancel: reset,
    child: AnimatedScale(
      scale: down && widget.enabled ? .975 : 1,
      duration: AppLayout.motion(context, 100),
      curve: Curves.easeOutCubic,
      child: widget.child,
    ),
  );
}

// ▸ ━━ ส่วน: ภาพวาด (CustomPainter) ━━
// ▸ ภาพประกอบของร้านที่วาดด้วยโค้ด เป็น StatelessWidget เพราะวาดจากค่าที่รับมาเท่านั้น
class ShopIllustration extends StatelessWidget {
  const ShopIllustration({
    super.key,
    this.scene = 'sale',
    this.width = 130,
    this.height = 105,
  });
  // ▸ scene = ชื่อฉากที่จะวาด
  final String scene;
  // ▸ width, height = ขนาดของภาพ
  final double width, height;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: width,
      height: height,
      child: CustomPaint(painter: _ScenePainter(scene)),
    ),
  );
}

// ▸ รูปสินค้าที่วาดขึ้นแทนรูปถ่าย เป็น StatelessWidget
class ProductArt extends StatelessWidget {
  const ProductArt({super.key, required this.kind, this.label = ''});
  // ▸ kind = แบบของรูป (เสื้อ กางเกง ฯลฯ) เลือกจากตัวเลข
  final int kind;
  // ▸ label = ข้อความที่ใช้กำหนดรูป/ตัวอักษรบนรูป
  final String label;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      painter: _GarmentPainter(kind, label),
      size: const Size.square(96),
    ),
  );
}

// ▸ ตัววาดรูปสินค้า ใช้ CustomPainter เพราะวาดเส้นและสีลงผืนผ้าใบเองโดยตรง
class _GarmentPainter extends CustomPainter {
  _GarmentPainter(this.kind, this.label);
  final int kind;
  final String label;
  // ▸ paint: วาดรูปลงบนผืนผ้าใบ
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 100, size.height / 100);
    c.drawCircle(
      const Offset(62, 35),
      29,
      Paint()..color = Colors.white.withValues(alpha: .55),
    );
    c.drawOval(
      const Rect.fromLTWH(24, 82, 54, 7),
      Paint()..color = const Color(0xFF182532).withValues(alpha: .09),
    );
    if (kind == 0 || (kind == 2 && !label.contains('กางเกง'))) {
      final path = Path()
        ..moveTo(34, 20)
        ..lineTo(20, 27)
        ..lineTo(9, 44)
        ..lineTo(25, 53)
        ..lineTo(31, 43)
        ..lineTo(31, 81)
        ..quadraticBezierTo(50, 86, 70, 81)
        ..lineTo(70, 43)
        ..lineTo(76, 53)
        ..lineTo(92, 44)
        ..lineTo(81, 27)
        ..lineTo(66, 20)
        ..close();
      c.drawShadow(
        path,
        const Color(0xFF425161).withValues(alpha: .18),
        3,
        false,
      );
      c.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: kind == 0
                ? [Colors.white, const Color(0xFFF0F1E9)]
                : [const Color(0xFFB6CBD9), const Color(0xFF698FA9)],
          ).createShader(const Rect.fromLTWH(10, 20, 82, 65)),
      );
      c.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF746775).withValues(alpha: .22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      c.drawPath(
        Path()
          ..moveTo(34, 20)
          ..lineTo(43, 36)
          ..lineTo(50, 28)
          ..lineTo(57, 36)
          ..lineTo(66, 20)
          ..quadraticBezierTo(50, 31, 34, 20),
        Paint()
          ..color = kind == 0
              ? const Color(0xFFE4E5D7)
              : const Color(0xFF47728D),
      );
      c.drawLine(
        const Offset(50, 30),
        const Offset(50, 79),
        Paint()
          ..color = const Color(0xFFBAC0C7)
          ..strokeWidth = .8,
      );
      for (double y = 41; y < 73; y += 10) {
        c.drawCircle(
          Offset(51, y),
          1,
          Paint()..color = const Color(0xFF909DAA),
        );
      }
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(57, 42, 9, 10),
          const Radius.circular(1),
        ),
        Paint()
          ..color = kind == 0
              ? const Color(0xFFE3E4D9)
              : const Color(0xFF7195AC),
      );
    } else if (kind == 1 || label.contains('กางเกง')) {
      final skirt = label.contains('กระโปรง');
      final p = skirt
          ? (Path()
              ..moveTo(33, 24)
              ..lineTo(68, 24)
              ..lineTo(82, 79)
              ..quadraticBezierTo(50, 88, 19, 79)
              ..close())
          : (Path()
              ..moveTo(27, 24)
              ..lineTo(74, 24)
              ..lineTo(80, 78)
              ..lineTo(55, 81)
              ..lineTo(51, 49)
              ..lineTo(46, 81)
              ..lineTo(21, 78)
              ..close());
      c.drawShadow(p, const Color(0xFF302D47).withValues(alpha: .17), 3, false);
      c.drawPath(
        p,
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0xFF62728E), Color(0xFF2F405D)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ).createShader(const Rect.fromLTWH(20, 24, 60, 58)),
      );
      c.drawLine(
        const Offset(28, 30),
        const Offset(73, 30),
        Paint()
          ..color = const Color(0xFF96A0B1)
          ..strokeWidth = 1.2,
      );
      if (skirt) {
        for (double x = 36; x < 67; x += 7) {
          c.drawLine(
            Offset(x, 31),
            Offset(x + (x - 50) * .5, 79),
            Paint()
              ..color = const Color(0xFF21364D).withValues(alpha: .35)
              ..strokeWidth = 1.4,
          );
        }
      } else {
        c.drawLine(
          const Offset(32, 34),
          const Offset(28, 47),
          Paint()
            ..color = const Color(0xFF99A5B7)
            ..strokeWidth = 1.2,
        );
        c.drawLine(
          const Offset(69, 34),
          const Offset(73, 47),
          Paint()
            ..color = const Color(0xFF99A5B7)
            ..strokeWidth = 1.2,
        );
      }
      c.drawCircle(
        const Offset(51, 27),
        1.6,
        Paint()..color = const Color(0xFFD5D6C8),
      );
    } else {
      for (final dx in [0.0, 22.0]) {
        final p = Path()
          ..moveTo(29 + dx, 22)
          ..lineTo(46 + dx, 22)
          ..lineTo(46 + dx, 63)
          ..quadraticBezierTo(47 + dx, 73, 39 + dx, 78)
          ..lineTo(25 + dx, 85)
          ..quadraticBezierTo(14 + dx, 87, 15 + dx, 76)
          ..lineTo(28 + dx, 62)
          ..close();
        c.drawPath(
          p,
          Paint()..color = dx == 0 ? const Color(0xFFE4E5DA) : Colors.white,
        );
        c.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = const Color(0xFFBDC5CD)
            ..strokeWidth = 1,
        );
        c.drawLine(
          Offset(30 + dx, 29),
          Offset(45 + dx, 29),
          Paint()
            ..color = const Color(0xFF305A85)
            ..strokeWidth = 3,
        );
      }
    }
    c.restore();
  }

  // ▸ shouldRepaint: บอกว่าต้องวาดใหม่หรือไม่เมื่อค่าเปลี่ยน
  @override
  bool shouldRepaint(covariant _GarmentPainter old) =>
      old.kind != kind || old.label != label;
}

// ▸ ตัววาดภาพประกอบฉากต่าง ๆ ใช้ CustomPainter เช่นกัน
class _ScenePainter extends CustomPainter {
  _ScenePainter(this.scene);
  final String scene;
  // ▸ paint: วาดรูปลงบนผืนผ้าใบ
  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.scale(s.width / 160, s.height / 125);
    c.drawOval(
      const Rect.fromLTWH(10, 14, 141, 96),
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFE7E8D7), Color(0xFFF4F4EC)],
        ).createShader(const Rect.fromLTWH(10, 14, 140, 96)),
    );
    c.drawCircle(
      const Offset(136, 17),
      5,
      Paint()..color = const Color(0xFF4A8ACA),
    );
    c.drawCircle(
      const Offset(20, 90),
      3,
      Paint()..color = const Color(0xFF265381),
    );
    c.drawOval(
      const Rect.fromLTWH(26, 105, 114, 10),
      Paint()..color = const Color(0xFF364D63).withValues(alpha: .1),
    );
    if (scene == 'return' || scene == 'paper' || scene == 'recovery') {
      final paper = RRect.fromRectAndRadius(
        const Rect.fromLTWH(37, 18, 79, 92),
        const Radius.circular(7),
      );
      c.drawRRect(paper, Paint()..color = Colors.white);
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(48, 30, 45, 9),
          const Radius.circular(3),
        ),
        Paint()..color = const Color(0xFF265381),
      );
      for (double y = 51; y < 90; y += 12) {
        c.drawLine(
          Offset(48, y),
          Offset(100, y),
          Paint()
            ..color = const Color(0xFFE3E4CF)
            ..strokeWidth = 3,
        );
      }
      if (scene == 'return') {
        c.drawArc(
          const Rect.fromLTWH(78, 63, 54, 40),
          -.7,
          4.8,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6
            ..strokeCap = StrokeCap.round
            ..color = const Color(0xFF265381),
        );
        c.drawPath(
          Path()
            ..moveTo(78, 85)
            ..lineTo(78, 101)
            ..lineTo(93, 96),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5
            ..strokeCap = StrokeCap.round
            ..color = const Color(0xFF265381),
        );
      } else if (scene == 'recovery') {
        c.drawCircle(
          const Offset(113, 83),
          24,
          Paint()..color = const Color(0xFF32755E),
        );
        c.drawLine(
          const Offset(113, 68),
          const Offset(113, 84),
          Paint()
            ..color = Colors.white
            ..strokeWidth = 4
            ..strokeCap = StrokeCap.round,
        );
        c.drawLine(
          const Offset(113, 84),
          const Offset(124, 90),
          Paint()
            ..color = Colors.white
            ..strokeWidth = 4
            ..strokeCap = StrokeCap.round,
        );
      } else {
        c.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(99, 64, 36, 50),
            const Radius.circular(6),
          ),
          Paint()..color = const Color(0xFF265381),
        );
        c.drawRect(
          const Rect.fromLTWH(105, 70, 24, 31),
          Paint()..color = const Color(0xFFF6F6EF),
        );
        c.drawCircle(const Offset(117, 107), 2, Paint()..color = Colors.white);
        c.drawPath(
          Path()
            ..moveTo(71, 87)
            ..lineTo(89, 87)
            ..moveTo(83, 81)
            ..lineTo(89, 87)
            ..lineTo(83, 93),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..color = const Color(0xFF32755E),
        );
      }
    } else if (scene == 'stock' || scene == 'transfer') {
      void box(double x, double y, double w, double h) {
        final path = Path()
          ..moveTo(x, y + 8)
          ..lineTo(x + w * .7, y)
          ..lineTo(x + w, y + 10)
          ..lineTo(x + w, y + h)
          ..lineTo(x + w * .3, y + h + 8)
          ..lineTo(x, y + h - 2)
          ..close();
        c.drawPath(path, Paint()..color = const Color(0xFFD99183));
        c.drawPath(
          Path()
            ..moveTo(x, y + 8)
            ..lineTo(x + w * .3, y + 18)
            ..lineTo(x + w, y + 10)
            ..lineTo(x + w * .7, y)
            ..close(),
          Paint()..color = const Color(0xFFF0C6B4),
        );
        c.drawPath(
          Path()
            ..moveTo(x + w * .3, y + 18)
            ..lineTo(x + w, y + 10)
            ..lineTo(x + w, y + h)
            ..lineTo(x + w * .3, y + h + 8)
            ..close(),
          Paint()..color = const Color(0xFFE6AE99),
        );
        c.drawLine(
          Offset(x + w * .5, y + 3),
          Offset(x + w * .76, y + 13),
          Paint()
            ..color = const Color(0xFFF9EAD6)
            ..strokeWidth = 6,
        );
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x + w * .43, y + 26, w * .32, 13),
            const Radius.circular(2),
          ),
          Paint()..color = Colors.white.withValues(alpha: .85),
        );
      }

      box(25, 52, 59, 43);
      box(81, 67, 51, 35);
      box(48, 20, 49, 30);
    } else if (scene == 'receipt' || scene == 'approve') {
      final paper = Path()
        ..moveTo(43, 17)
        ..lineTo(115, 17)
        ..lineTo(115, 102)
        ..lineTo(108, 96)
        ..lineTo(101, 102)
        ..lineTo(94, 96)
        ..lineTo(87, 102)
        ..lineTo(80, 96)
        ..lineTo(73, 102)
        ..lineTo(66, 96)
        ..lineTo(59, 102)
        ..lineTo(52, 96)
        ..lineTo(43, 102)
        ..close();
      c.drawShadow(
        paper,
        const Color(0xFF253546).withValues(alpha: .2),
        4,
        false,
      );
      c.drawPath(paper, Paint()..color = Colors.white);
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(55, 32, 44, 7),
          const Radius.circular(3),
        ),
        Paint()..color = const Color(0xFF265381),
      );
      for (double y = 51; y < 86; y += 11) {
        c.drawLine(
          Offset(55, y),
          Offset(y == 84 ? 84 : 100, y),
          Paint()
            ..color = const Color(0xFFE1E2CE)
            ..strokeWidth = 3,
        );
      }
      c.drawCircle(
        const Offset(115, 88),
        19,
        Paint()..color = const Color(0xFF32755E),
      );
      c.drawPath(
        Path()
          ..moveTo(106, 88)
          ..lineTo(112, 94)
          ..lineTo(124, 81),
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    } else {
      final bag = Path()
        ..moveTo(51, 40)
        ..lineTo(112, 40)
        ..lineTo(122, 102)
        ..quadraticBezierTo(83, 113, 41, 102)
        ..close();
      c.drawShadow(
        bag,
        const Color(0xFF1B3C5D).withValues(alpha: .2),
        4,
        false,
      );
      c.drawPath(
        bag,
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0xFF4A8ACA), Color(0xFF214A72)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ).createShader(const Rect.fromLTWH(41, 40, 80, 67)),
      );
      c.drawPath(
        Path()
          ..moveTo(65, 44)
          ..lineTo(65, 33)
          ..cubicTo(65, 12, 99, 12, 99, 33)
          ..lineTo(99, 44),
        Paint()
          ..color = const Color(0xFF24507B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round,
      );
      // The shop's letters on the bag: F.T.
      final letters = Paint()
        ..color = Colors.white.withValues(alpha: .9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      c.drawPath(
        Path()
          ..moveTo(77, 69)
          ..lineTo(66, 69)
          ..lineTo(66, 88)
          ..moveTo(66, 78)
          ..lineTo(74, 78)
          ..moveTo(87, 69)
          ..lineTo(103, 69)
          ..moveTo(95, 69)
          ..lineTo(95, 88),
        letters,
      );
      c.drawCircle(
        const Offset(81, 88),
        2.2,
        Paint()..color = Colors.white.withValues(alpha: .9),
      );
    }
    c.restore();
  }

  // ▸ shouldRepaint: บอกว่าต้องวาดใหม่หรือไม่เมื่อค่าเปลี่ยน
  @override
  bool shouldRepaint(covariant _ScenePainter old) => old.scene != scene;
}

// ▸ ━━ ส่วน: ชิ้นส่วนแสดงผล: หัวหน้า แถบสัดส่วน ความคืบหน้า ━━
// ▸ ส่วนหัวของหน้า (ชื่อ คำอธิบาย ภาพประกอบ) เป็น StatelessWidget
class PageLead extends StatelessWidget {
  const PageLead({
    super.key,
    required this.title,
    required this.subtitle,
    this.scene = 'sale',
  });
  // ▸ title = หัวเรื่อง, subtitle = คำอธิบาย, scene = ภาพประกอบ
  final String title, subtitle, scene;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      const SizedBox(width: 12),
      ShopIllustration(scene: scene, width: 84, height: 76),
    ],
  );
}

// ▸ แถบแสดงสัดส่วนของสองค่า เป็น StatelessWidget
class DistributionBar extends StatelessWidget {
  const DistributionBar({
    super.key,
    required this.first,
    required this.second,
    required this.firstLabel,
    required this.secondLabel,
  });
  // ▸ first, second = ค่าสองค่าที่เทียบกัน
  final int first, second;
  // ▸ firstLabel, secondLabel = ป้ายของแต่ละค่า
  final String firstLabel, secondLabel;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        label: '$firstLabel $first, $secondLabel $second',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 10,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: first + second == 0
                  ? [
                      Expanded(
                        child: ColoredBox(color: const Color(0xFFE5E6DE)),
                      ),
                    ]
                  : [
                      if (first > 0)
                        Expanded(
                          flex: first,
                          child: const ColoredBox(color: Color(0xFF25527F)),
                        ),
                      if (second > 0)
                        Expanded(
                          flex: second,
                          child: const ColoredBox(color: Color(0xFFA7C2DE)),
                        ),
                    ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 16,
        runSpacing: 8,
        children: [
          _legend(firstLabel, const Color(0xFF25527F)),
          _legend(secondLabel, const Color(0xFFA7C2DE)),
        ],
      ),
    ],
  );
  // ▸ สร้างคำอธิบายสีของแถบสัดส่วน
  Widget _legend(String name, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 7),
      Text(
        name,
        style: const TextStyle(fontSize: 15, color: Color(0xFF6C5D6A)),
      ),
    ],
  );
}

// ▸ แถบขั้นตอน ขอ → อนุมัติ → เสร็จ เป็น StatelessWidget
class RequestProgress extends StatelessWidget {
  const RequestProgress({super.key, required this.step});
  // ▸ step = ขั้นปัจจุบัน (0–2)
  final int step;
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (int i = 0; i < 3; i++)
          Expanded(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Divider(
                        color: i == 0
                            ? Colors.transparent
                            : const Color(0xFFE1E2CC),
                      ),
                    ),
                    Container(
                      width: 27,
                      height: 27,
                      decoration: BoxDecoration(
                        color: i <= step
                            ? const Color(0xFF265381)
                            : Colors.white,
                        border: Border.all(color: const Color(0xFFE1E2CC)),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        i < step
                            ? Icons.check_rounded
                            : [
                                Icons.edit_outlined,
                                Icons.fact_check_outlined,
                                Icons.done_all_rounded,
                              ][i],
                        size: 15,
                        color: i <= step
                            ? Colors.white
                            : const Color(0xFF8B949D),
                      ),
                    ),
                    Expanded(
                      child: Divider(
                        color: i == 2
                            ? Colors.transparent
                            : const Color(0xFFE1E2CC),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  ['กรอกข้อมูล', 'รออนุมัติ', 'เสร็จ'][i],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: i == step ? FontWeight.w600 : FontWeight.w400,
                    color: i == step
                        ? const Color(0xFF265381)
                        : const Color(0xFF786A76),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

// ▸ เครื่องหมาย "สำเร็จ" เป็น StatelessWidget
class SuccessStamp extends StatelessWidget {
  const SuccessStamp({super.key});
  // ▸ build: สร้างหน้าจอของ widget นี้ ถูกเรียกใหม่ทุกครั้งที่ค่าเปลี่ยน
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: .85, end: 1),
    duration: AppLayout.motion(context, 260),
    curve: Curves.easeOutCubic,
    builder: (_, value, child) => Transform.scale(scale: value, child: child),
    child: const ShopIllustration(scene: 'receipt', width: 112, height: 88),
  );
}
