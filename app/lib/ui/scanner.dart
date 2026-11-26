// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   หน้ากล้องที่อ่านป้ายของร้าน (บาร์โค้ดเส้นบนสินค้า QR บนกล่อง) และบาร์โค้ดจากโรงงาน
// │ ■ ใครใช้
// │   ถูกเรียกจากหน้าขาย หน้าสต็อก และหน้าแก้สินค้า ผ่านฟังก์ชัน scanBarcode
// └────────────────────────────────────────────────────────────

// The camera page that reads the shop's labels: a line barcode on a shelf piece, a QR code on a
// box.
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../platform/scan_setup.dart';
import 'theme.dart';

// ▸ scanOverride = ตัวอ่านปลอมที่ชุดทดสอบใส่แทนกล้อง (ปกติเป็น null)
/// Tests put a reader here in place of the camera: it answers what the camera
/// would have read.
@visibleForTesting
Future<String?> Function(BuildContext context)? scanOverride;

// ▸ เปิดกล้องสแกน คืนข้อความในป้าย หรือ null ถ้าเลิก
// ▸ ↳ รับ: context และ hint (ข้อความใต้ภาพกล้อง) | คืน: ข้อความในป้าย หรือ null เมื่อเลิก
/// Opens the camera and gives back what the label says, or null when the
/// person gave up. [hint] is the line under the camera picture.
Future<String?> scanBarcode(BuildContext context, {String? hint}) =>
    scanOverride != null
    ? scanOverride!(context)
    : Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (_) => ScannerPage(hint: hint)),
      );

// ▸ ผลของการสแกนหนึ่งครั้งในโหมดสแกนต่อเนื่อง: ข้อความที่แสดง และสำเร็จหรือไม่
/// What one scan in a row of scans did, said under the camera: the product
/// and how many there are now, or why nothing was added.
typedef ScanResult = ({String message, bool ok});

// ▸ scanManyOverride = ตัวสแกนปลอมของชุดทดสอบสำหรับโหมดสแกนต่อเนื่อง
/// Tests put a reader here in place of the camera for [scanMany]: it calls
/// back with the codes the camera would have read.
@visibleForTesting
Future<void> Function(
  BuildContext context,
  Future<ScanResult> Function(String code) onCode,
)?
scanManyOverride;

// ▸ เปิดกล้องแบบสแกนต่อเนื่อง: ทุกป้ายที่อ่านได้ถูกส่งให้ onCode กล้องเปิดค้างจนกดเสร็จ
// ▸ ↳ ป้ายเดิมที่ยังอยู่หน้ากล้องไม่ถูกนับซ้ำ ต้องเอาออกจากกล้องก่อนแล้วสแกนใหม่
/// Keeps the camera open and hands every label read to [onCode], one piece
/// at a time, until the person is done. A label that stays in front of the
/// camera is read once: it counts again only after it has left the picture.
Future<void> scanMany(
  BuildContext context, {
  required Future<ScanResult> Function(String code) onCode,
  String? hint,
}) => scanManyOverride != null
    ? scanManyOverride!(context, onCode)
    : Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => ScannerPage(hint: hint, onCode: onCode),
        ),
      );

// ▸ ScannerPage เป็น StatefulWidget เพราะต้องถือตัวควบคุมกล้องไว้ตลอดอายุหน้า และเปิด/ปิดกล้องตามสถานะของแอป
class ScannerPage extends StatefulWidget {
  const ScannerPage({super.key, this.hint, this.onCode});
  // ▸ hint = ข้อความแนะนำใต้ภาพกล้อง หน้าที่เปิดกำหนดเองได้
  final String? hint;

  // ▸ onCode = โหมดสแกนต่อเนื่อง (null = อ่านป้ายเดียวแล้วปิด)
  /// Scanning one piece after another: each label read goes here and the
  /// camera stays open. Null reads one label and closes.
  final Future<ScanResult> Function(String code)? onCode;
  // ▸ createState: บอก Flutter ว่าใช้คลาส State ตัวไหนคู่กับ widget นี้
  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

// ▸ State ของหน้า; with WidgetsBindingObserver ทำให้รู้เมื่อแอปถูกพับหรือกลับมา (เพื่อหยุดหรือเริ่มกล้อง)
class _ScannerPageState extends State<ScannerPage> with WidgetsBindingObserver {
  // ▸ controller = ตัวควบคุมกล้อง: เริ่ม หยุด ไฟฉาย และรูปแบบบาร์โค้ดที่ให้อ่าน
  // The shop's labels are Code 128 lines and QR codes, and only those are
  // read: a factory's barcode is not taken for a label, and the camera has
  // less to look for.
  late final controller = MobileScannerController(
    autoStart: false,
    // In a row of scans the same label is read again for the next piece, so
    // repeats are let through and told apart below.
    detectionSpeed: widget.onCode == null
        ? DetectionSpeed.noDuplicates
        : DetectionSpeed.normal,
    formats: const [BarcodeFormat.qrCode, BarcodeFormat.code128],
  );
  // ▸ found = อ่านได้แล้วหรือยัง กันไม่ให้ส่งผลกลับซ้ำเมื่อกล้องเห็นหลายรหัส
  bool found = false;

  // ▸ โหมดสแกนต่อเนื่อง: ป้ายที่เห็นล่าสุด เวลาที่เห็น ผลล่าสุด และจำนวนครั้งที่สแกน
  /// A row of scans: the label last seen and when, so one that stays in the
  /// picture is not counted twice; what the last scan did; how many were read.
  String? _lastCode;
  DateTime _lastSeen = DateTime(2000);
  ScanResult? _result;
  int _reads = 0;

  // ▸ _asking = กำลังรอผู้ใช้ตอบ (เช่น เลือกไซซ์) ระหว่างนี้ไม่อ่านป้ายใหม่
  /// A question is open (which size): no label is read until it is answered.
  bool _asking = false;

  // ▸ รับป้ายหนึ่งป้ายในโหมดสแกนต่อเนื่อง
  /// One label in a row of scans. The same label counts again only once it
  /// has been out of the picture for a moment.
  Future<void> _one(String code) async {
    if (_asking) return;
    final now = DateTime.now();
    final again =
        code == _lastCode &&
        now.difference(_lastSeen) < const Duration(milliseconds: 1200);
    _lastCode = code;
    _lastSeen = now;
    if (again) return;
    _asking = true;
    final ScanResult result;
    try {
      result = await widget.onCode!(code);
    } finally {
      _asking = false;
    }
    // The label stays in front of the camera while a size is chosen: it is
    // counted once, not again when the question closes.
    _lastSeen = DateTime.now();
    if (!mounted) return;
    setState(() {
      _result = result;
      if (result.ok) _reads++;
    });
  }

  // ▸ initState: ทำครั้งเดียวตอน widget ถูกสร้าง ใช้ตั้งค่าเริ่มต้น
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) startCamera();
    });
  }

  // ▸ เตรียมตัวอ่านบาร์โค้ดแล้วเปิดกล้อง
  // ▸ ↳ เรียกเมื่อ: เปิดหน้า (หลังวาดเฟรมแรก) | เรียก prepareScanner ก่อนเปิดกล้อง
  Future<void> startCamera() async {
    try {
      // In a browser: which reader, and where its script comes from.
      await prepareScanner();
      await controller.start();
    } catch (_) {
      /* MobileScanner shows its error state. */
    }
  }

  // ▸ ถูกเรียกเมื่อแอปเปลี่ยนสถานะ (พับ กลับมา)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!controller.value.hasCameraPermission) return;
    if (state == AppLifecycleState.resumed && !found) {
      startCamera();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      controller.stop();
    }
  }

  // ▸ dispose: ทำตอน widget ถูกปิด ใช้คืนทรัพยากร (ตัวควบคุม ตัวจับเวลา)
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    super.dispose();
  }

  // ▸ ใช้ Scaffold ตรง ๆ (ไม่ใช้ PageFrame) เพราะหน้านี้เป็นหน้ากล้องเต็มจอ ไม่มีแถบสถานะการบันทึกหรือปุ่มล่างแบบหน้างานทั่วไป
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      // Room for the word beside the arrow, as on every other page.
      leadingWidth: 104,
      leading: const AppBackButton(),
      title: const Text('สแกนสินค้า'),
      actions: [
        // ▸ ValueListenableBuilder วาดปุ่มไฟฉายใหม่เองเมื่อสถานะของกล้องเปลี่ยน โดยไม่ต้อง setState ทั้งหน้า
        // A browser cannot switch the phone's light: no button then.
        ValueListenableBuilder<MobileScannerState>(
          valueListenable: controller,
          builder: (_, state, _) => state.torchState == TorchState.unavailable
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: 'เปิด / ปิดไฟฉาย',
                  onPressed: controller.toggleTorch,
                  icon: const Icon(Icons.flash_on_outlined),
                ),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: PageBackdrop(
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(24),
                  child: ColoredBox(
                    color: const Color(0xFF0B1C2E),
                    // ▸ Stack ซ้อน widget ทับกัน: ภาพกล้องอยู่ล่าง กรอบเล็งอยู่บน
                    child: Stack(
                      alignment: Alignment.center,
                      fit: StackFit.expand,
                      children: [
                        MobileScanner(
                          controller: controller,
                          useAppLifecycleState: false,
                          onDetect: (capture) {
                            for (final barcode in capture.barcodes) {
                              final code = barcode.rawValue;
                              if (widget.onCode != null) {
                                if (code != null && code.isNotEmpty) {
                                  _one(code);
                                }
                                break;
                              }
                              if (!found && code != null && code.isNotEmpty) {
                                found = true;
                                controller.stop();
                                Navigator.pop(context, code);
                                break;
                              }
                            }
                          },
                          errorBuilder: (context, error) => ColoredBox(
                            color: canvas,
                            child: EmptyState(
                              'เปิดกล้องไม่สำเร็จ',
                              'พิมพ์ค้นหาแทนได้เลย หรืออนุญาตให้เว็บนี้ใช้กล้อง: แตะรูปแม่กุญแจหน้าที่อยู่เว็บ → กล้อง → อนุญาต แล้วเปิดหน้านี้ใหม่',
                              icon: Icons.no_photography_outlined,
                              action: FilledButton(
                                key: const Key('scan-type-instead'),
                                onPressed: () => Navigator.pop(context),
                                child: const Text('ค้นหาด้วยชื่อหรือรหัสแทน'),
                              ),
                            ),
                          ),
                        ),
                        IgnorePointer(
                          child: Center(
                            child: Container(
                              width: 270,
                              height: 170,
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: const Color(0xFFF3E4C9),
                                  width: 2.5,
                                ),
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_result != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: Panel(
                  key: const Key('scan-result'),
                  color: _result!.ok ? brandTint : warningTint,
                  child: Text(
                    _result!.message,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
              child: Text(
                widget.hint ??
                    'วางบาร์โค้ดของสินค้า หรือคิวอาร์โค้ดของกล่อง ในกรอบ',
                key: const Key('scan-hint'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: muted, height: 1.7),
              ),
            ),
            // A row of scans ends when the person says so.
            if (widget.onCode != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                child: FilledButton(
                  key: const Key('scan-done'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                  ),
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    _reads == 0
                        ? 'เสร็จ กลับไปที่รายการ'
                        : 'เสร็จ สแกนแล้ว $_reads ชิ้น',
                  ),
                ),
              )
            else
              // A way on when the label is torn or the light is poor.
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                child: OutlinedButton.icon(
                  key: const Key('scan-give-up'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.search),
                  label: const Text('สแกนไม่ติด ค้นหาด้วยชื่อหรือรหัสแทน'),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
