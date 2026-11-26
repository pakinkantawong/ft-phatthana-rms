// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   จุดเริ่มของแอป: อ่านสิ่งที่เครื่องจำไว้ แล้วแสดงหน้าเข้าสู่ระบบหรือหน้าร้าน
// │ ■ ขั้นตอนหลัก
// │   main → PosStore.load (อ่านข้อมูลในเครื่อง) → runApp(PosApp)
// └────────────────────────────────────────────────────────────

// Starts the app: reads what the phone remembers, then shows the sign-in page or the shop.
import 'dart:async';

import 'package:flutter/material.dart';

import 'store.dart';
import 'ui/app.dart';
export 'ui/app.dart' show PosApp;

// ▸ main: จุดเริ่มของแอป โหลดข้อมูลที่เครื่องจำไว้แล้วแสดงแอป
// ▸ ↳ เรียกเมื่อ: เปิดแอปหรือเปิดหน้าเว็บ (Flutter เรียกเองครั้งเดียว)
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    // ▸ store = ตัวกลางของทั้งแอป (สถานะ + การเรียก API) สร้างครั้งเดียวที่นี่แล้วส่งต่อให้ทุกหน้า
    final store = await PosStore.load();
    // ▸ PosApp คือ widget รากของทั้งแอป รับ store ไปใช้ทุกหน้า
    runApp(PosApp(store: store));
    unawaited(store.restore());
  } catch (_) {
    runApp(
      // ▸ MaterialApp + Scaffold แบบง่ายที่สุด ใช้เฉพาะตอนโหลดข้อมูลไม่สำเร็จ เพราะตอนนั้นยังไม่มี store ให้หน้าปกติใช้
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'เปิดข้อมูลแอปไม่สำเร็จ\nกรุณาปิดแล้วเปิดแอปอีกครั้ง',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
