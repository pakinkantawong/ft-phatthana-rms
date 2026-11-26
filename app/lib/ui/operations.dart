// ┌─ คำอธิบายไฟล์ (ภาษาไทย) ────────────────────────────────────────
// │ ■ ฟีเจอร์
// │   รวมงานร้านที่ไม่ใช่การขายเป็นไลบรารีเดียว แยกเป็นไฟล์ละงานในโฟลเดอร์ operations/
// │   ไฟล์ย่อยใช้ "part of" จึงใช้ import และตัวช่วยของไฟล์นี้ร่วมกันได้
// └────────────────────────────────────────────────────────────

// The shop jobs other than selling. One library, split into a file per job under operations/.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_selector/file_selector.dart';

import '../platform/save_file.dart';

import '../store.dart';
import 'theme.dart';
import 'scanner.dart';
import 'checkout.dart';
import 'inventory.dart';
import 'payments.dart';
import 'products.dart';
import 'qr_pay.dart';

part 'operations/shared.dart';
part 'operations/exchange.dart';
part 'operations/cancel_sale.dart';
part 'operations/drawer.dart';
part 'operations/day_summary.dart';
part 'operations/refund.dart';
part 'operations/counts.dart';
part 'operations/approvals.dart';
part 'operations/activity.dart';
part 'operations/claims.dart';
part 'operations/weekly.dart';
