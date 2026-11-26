import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/store.dart';

import 'helpers/fakes.dart';

void main() {
  for (final badSession in ['{broken', '[]', '{"token":42}']) {
    test(
      'damaged saved session does not prevent opening login or discard pending work: $badSession',
      () async {
        final vault = MemoryVault();
        vault.values['cloud_session_v1'] = badSession;
        final operation = {
          'key': 'keep-key',
          'owner': 'staff-id',
          'path': '/api/sales',
          'body': {
            'cart': {'SKU': 1},
          },
        };
        vault.values['cloud_pending_v1'] = jsonEncode(operation);
        final store = PosStore(vault: vault, realtime: false);
        addTearDown(store.dispose);
        await store.readSaved();
        expect(store.user, isNull);
        expect(store.pending, operation);
        expect(vault.values['cloud_pending_v1'], jsonEncode(operation));
        expect(vault.values['cloud_session_v1'], isNull);
      },
    );
  }

  test(
    'pending sale survives restart and retries the same idempotency key',
    () async {
      final vault = MemoryVault();
      final keys = <String>[];
      var attempts = 0;
      Future<ResponseBody> handler(RequestOptions request) async {
        if (request.path == '/api/auth/login') {
          return reply({'csrf_token': 'secret-token', 'user': user});
        }
        if (request.path == '/api/auth/me') return reply({'user': user});
        if (request.path == '/api/state') return reply(state);
        if (request.path == '/api/sales') {
          keys.add(request.headers['Idempotency-Key'] as String);
          attempts++;
          if (attempts == 1) {
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.receiveTimeout,
            );
          }
          return reply({'id': 'FT-00001', 'total': 100, 'change': 0}, 201);
        }
        throw StateError(request.path);
      }

      final client = Dio()..httpClientAdapter = Adapter(handler);
      final first = PosStore(client: client, vault: vault, realtime: false);
      await first.login('staff', 'password');
      await expectLater(
        first.checkout({'SKU': 1}, 'shelf', 'เงินสด', 100),
        throwsA(isA<PosError>()),
      );
      expect(first.pending, isNotNull);
      await expectLater(
        first.checkout({'OTHER': 1}, 'shelf', 'เงินสด', 100),
        throwsA(isA<PosError>()),
      );
      expect(attempts, 1);
      first.dispose();
      final second = PosStore(
        client: Dio()..httpClientAdapter = Adapter(handler),
        vault: vault,
        realtime: false,
      );
      await second.readSaved();
      await second.restore();
      final receipt = await second.retryPending();
      expect(receipt['id'], 'FT-00001');
      expect(keys.length, 2);
      expect(keys[0], keys[1]);
      expect(second.pending, isNull);
      second.dispose();
    },
  );
  test('committed sale remains successful even when refresh fails', () async {
    var refreshes = 0;
    final store = PosStore(
      vault: MemoryVault(),
      realtime: false,
      client: Dio()
        ..httpClientAdapter = Adapter((r) async {
          if (r.path == '/api/auth/login') {
            return reply({'csrf_token': 'token', 'user': user});
          }
          if (r.path == '/api/state') {
            if (++refreshes > 1) {
              throw DioException(
                requestOptions: r,
                type: DioExceptionType.connectionError,
              );
            }
            return reply(state);
          }
          return reply({'id': 'FT-00002'}, 201);
        }),
    );
    await store.login('staff', 'pw');
    expect(
      (await store.checkout({'SKU': 1}, 'shelf', 'เงินสด', 100))['id'],
      'FT-00002',
    );
    expect(store.pending, isNull);
    expect(store.online, false);
    store.dispose();
  });
  test(
    'stock rejection clears pending without altering local inventory',
    () async {
      final store = PosStore(
        vault: MemoryVault(),
        realtime: false,
        client: Dio()
          ..httpClientAdapter = Adapter((r) async {
            if (r.path == '/api/auth/login') {
              return reply({'csrf_token': 'token', 'user': user});
            }
            if (r.path == '/api/state') return reply(state);
            return reply({'error': 'สินค้าไม่พอ'}, 409);
          }),
      );
      await store.login('staff', 'pw');
      await expectLater(
        store.transferStock([
          {'id': 'SKU', 'quantity': 3},
        ], 'box'),
        throwsA(isA<PosError>()),
      );
      expect(store.pending, isNull);
      expect(store.products, isEmpty);
      store.dispose();
    },
  );
  test(
    'another user cannot retry the original users pending request',
    () async {
      final vault = MemoryVault();
      await vault.write(
        'cloud_pending_v1',
        jsonEncode({
          'key': 'key',
          'owner': 'someone-else',
          'path': '/api/sales',
          'body': {},
        }),
      );
      final store = PosStore(
        vault: vault,
        realtime: false,
        client: Dio()
          ..httpClientAdapter = Adapter(
            (r) async => r.path == '/api/auth/login'
                ? reply({'csrf_token': 'token', 'user': user})
                : reply(state),
          ),
      );
      await store.readSaved();
      await store.login('staff', 'pw');
      await expectLater(store.retryPending(), throwsA(isA<PosError>()));
      expect(store.pending, isNotNull);
      store.dispose();
    },
  );

  test(
    'the app says its version with every request, and it is the released one',
    () async {
      // pubspec.yaml and the constant sent to the server must not drift apart.
      final declared = RegExp(
        r'^version:\s*(\d+\.\d+\.\d+)\+',
        multiLine: true,
      ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
      expect(appVersion, declared);
      final seen = <String, Object?>{};
      final store = PosStore(
        vault: MemoryVault(),
        realtime: false,
        client: Dio()
          ..httpClientAdapter = Adapter((r) async {
            seen[r.path] = r.headers['X-App-Version'];
            if (r.path == '/api/auth/login') {
              return reply({'csrf_token': 't', 'user': user});
            }
            return reply(state);
          }),
      );
      await store.login('staff', 'pw');
      await store.read('/api/cash');
      expect(seen, {
        '/api/auth/login': appVersion,
        '/api/state': appVersion,
        '/api/cash': appVersion,
      });
      store.dispose();
    },
  );

  test(
    'pages the server calls too old are shown what the server says',
    () async {
      final store = PosStore(
        vault: MemoryVault(),
        realtime: false,
        client: Dio()
          ..httpClientAdapter = Adapter(
            (r) async => reply({
              'error': 'หน้าเว็บนี้เป็นรุ่นเก่า กรุณาปิดหน้านี้แล้วเปิดใหม่ จากนั้นเข้าสู่ระบบอีกครั้ง',
            }, 426),
          ),
      );
      await expectLater(
        store.login('staff', 'pw'),
        throwsA(
          isA<PosError>().having(
            (e) => e.message,
            'message',
            contains('กรุณาปิดหน้านี้แล้วเปิดใหม่'),
          ),
        ),
      );
      expect(store.user, isNull);
      store.dispose();
    },
  );

  test(
    'waking the server asks for its health and never fails the app',
    () async {
      final asked = <String>[];
      var fail = false;
      final store = PosStore(
        vault: MemoryVault(),
        realtime: false,
        client: Dio()
          ..httpClientAdapter = Adapter((r) async {
            asked.add(r.path);
            if (fail) {
              throw DioException(
                requestOptions: r,
                type: DioExceptionType.connectionTimeout,
              );
            }
            return reply({'status': 'ok'});
          }),
      );
      store.wake();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(asked, ['/health']);
      // The server is still asleep: nothing is thrown, nothing is shown.
      fail = true;
      store.wake();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(asked, ['/health', '/health']);
      expect(store.notice, isNull);
      // Coming to the front wakes it too.
      fail = false;
      store.foreground(true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(asked.length, 3);
      store.dispose();
      store.wake();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(asked.length, 3);
    },
  );
}
