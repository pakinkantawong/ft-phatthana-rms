import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:ft_rms/store.dart';

class MemoryVault implements SecureVault {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class Adapter implements HttpClientAdapter {
  Adapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions) handler;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => options.path == '/api/auth/activity'
      ? Future.value(reply({'ok': true}))
      : handler(options);
  @override
  void close({bool force = false}) {}
}

ResponseBody reply(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);
const state = {'products': [], 'sales': [], 'movements': []};
const user = {'id': 'staff-id', 'role': 'staff', 'name': 'พนักงาน'};
