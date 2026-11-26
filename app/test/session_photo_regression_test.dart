import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ft_rms/store.dart';

import 'helpers/fakes.dart';

void main() {
  test('late restored session cannot resurrect a logged-out user', () async {
    final response = Completer<ResponseBody>();
    final started = Completer<void>();
    final vault = MemoryVault();
    final store = PosStore(
      vault: vault,
      realtime: false,
      client: Dio()
        ..httpClientAdapter = Adapter((r) async {
          if (r.path == '/api/auth/login') {
            return reply({'csrf_token': 'old', 'user': user});
          }
          if (r.path == '/api/auth/me') {
            started.complete();
            return response.future;
          }
          if (r.path == '/api/state') return reply(state);
          return reply({'ok': true});
        }),
    );
    addTearDown(store.dispose);
    await store.login('01', 'test');
    final restoring = store.restore();
    await started.future;
    await store.logout();
    response.complete(reply({'user': user}));
    await restoring;
    expect(store.user, isNull);
    expect(store.online, isFalse);
  });

  test(
    'late 401 from a drawer read cannot sign out the next employee',
    () async {
      final response = Completer<ResponseBody>();
      final started = Completer<void>();
      final store = PosStore(
        vault: MemoryVault(),
        realtime: false,
        client: Dio()
          ..httpClientAdapter = Adapter((r) async {
            if (r.path == '/api/auth/login') {
              final owner = (r.data as Map)['username'];
              return reply({
                'csrf_token': owner,
                'user': {'id': owner, 'role': 'staff'},
              });
            }
            if (r.path == '/api/state') return reply(state);
            if (r.path == '/api/cash') {
              started.complete();
              return response.future;
            }
            return reply({'ok': true});
          }),
      );
      addTearDown(store.dispose);
      await store.login('01', 'test');
      final reading = expectLater(store.drawer(), throwsA(isA<PosError>()));
      await started.future;
      await store.logout();
      await store.login('02', 'test');
      response.complete(reply({'error': 'expired'}, 401));
      await reading;
      expect(store.user?['id'], '02');
      expect(store.online, isTrue);
    },
  );

  for (final status in [200, 401]) {
    test(
      'late state response $status cannot replace or sign out the next user',
      () async {
        final oldResponse = Completer<ResponseBody>();
        final oldStarted = Completer<void>();
        var delayOld = false;
        final store = PosStore(
          vault: MemoryVault(),
          realtime: false,
          client: Dio()
            ..httpClientAdapter = Adapter((r) async {
              if (r.path == '/api/auth/login') {
                final owner = (r.data as Map)['username'];
                return reply({
                  'csrf_token': owner,
                  'user': {'id': owner, 'role': 'staff', 'name': owner},
                });
              }
              if (r.path == '/api/state') {
                final owner = r.headers['X-CSRF-Token'];
                if (delayOld && owner == '01') {
                  oldStarted.complete();
                  return oldResponse.future;
                }
                return reply({...state, 'marker': owner});
              }
              return reply({'ok': true});
            }),
        );
        addTearDown(store.dispose);
        await store.login('01', 'test');
        delayOld = true;
        Object? oldError;
        final refresh = store.refresh().catchError((Object e) {
          oldError = e;
        });
        await oldStarted.future;
        await store.logout();
        final nextLogin = store.login('02', 'test');
        await Future<void>.delayed(Duration.zero);
        oldResponse.complete(
          reply(
            status == 200 ? {...state, 'marker': 'old'} : {'error': 'expired'},
            status,
          ),
        );
        await nextLogin;
        await refresh;
        expect(oldError, isNull);
        expect(store.user?['id'], '02');
        expect(store.data['marker'], '02');
        expect(store.online, isTrue);
      },
    );
  }

  test(
    'logout with expired session clears displayed shop data and online status',
    () async {
      final store = PosStore(
        vault: MemoryVault(),
        realtime: false,
        client: Dio()
          ..httpClientAdapter = Adapter((r) async {
            if (r.path == '/api/auth/login') {
              return reply({'csrf_token': 'test', 'user': user});
            }
            if (r.path == '/api/state') {
              return reply({
                ...state,
                'products': [
                  {'id': 'private-product'},
                ],
              });
            }
            return reply({'error': 'expired'}, 401);
          }),
      );
      addTearDown(store.dispose);
      await store.login('01', 'test');
      await store.logout();
      expect(store.user, isNull);
      expect(store.online, isFalse);
      expect(store.syncedAt, isNull);
      expect(store.products, isEmpty);
    },
  );

  test(
    'expired state refresh clears shop data as well as the session',
    () async {
      var expired = false;
      final store = PosStore(
        vault: MemoryVault(),
        realtime: false,
        client: Dio()
          ..httpClientAdapter = Adapter((r) async {
            if (r.path == '/api/auth/login') {
              return reply({'csrf_token': 'test', 'user': user});
            }
            if (expired) return reply({'error': 'expired'}, 401);
            return reply({
              ...state,
              'products': [
                {'id': 'private-product'},
              ],
            });
          }),
      );
      addTearDown(store.dispose);
      await store.login('01', 'test');
      expired = true;
      await expectLater(store.refresh(), throwsA(isA<PosError>()));
      expect(store.user, isNull);
      expect(store.products, isEmpty);
      expect(store.syncedAt, isNull);
      expect(store.refreshing, isFalse);
      expect(store.online, isFalse);
    },
  );

  for (final remove in [false, true]) {
    test(
      'confirmed photo ${remove ? 'removal' : 'upload'} stays visible when state refresh fails',
      () async {
        var reads = 0;
        final store = PosStore(
          vault: MemoryVault(),
          realtime: false,
          client: Dio()
            ..httpClientAdapter = Adapter((r) async {
              if (r.path == '/api/auth/login') {
                return reply({
                  'csrf_token': 'test',
                  'user': {...user, 'role': 'manager'},
                });
              }
              if (r.path == '/health') return reply({'api': appVersion});
              if (r.path == '/api/state') {
                if (++reads > 1) {
                  throw DioException(
                    requestOptions: r,
                    type: DioExceptionType.connectionError,
                  );
                }
                return reply({
                  ...state,
                  'products': [
                    {
                      'id': 'A',
                      'model_id': 'M1',
                      'image': 'old-photo',
                      'shelf': 3,
                    },
                    {
                      'id': 'B',
                      'model_id': 'M1',
                      'image': 'old-photo',
                      'shelf': 4,
                    },
                    {
                      'id': 'C',
                      'model_id': 'M2',
                      'image': 'other-photo',
                      'shelf': 5,
                    },
                  ],
                });
              }
              return reply(remove ? {'ok': true} : {'image': 'new-photo'});
            }),
        );
        addTearDown(store.dispose);
        await store.login('01', 'test');
        if (remove) {
          await store.deleteModelImage('M1');
        } else {
          await store.setModelImage('M1', [0xff, 0xd8, 0xff]);
        }
        expect(store.products.take(2).map((p) => p['image']), [
          remove ? null : 'new-photo',
          remove ? null : 'new-photo',
        ]);
        expect(store.products.map((p) => p['shelf']), [3, 4, 5]);
        expect(store.products.last['image'], 'other-photo');
        expect(store.online, isFalse);
        expect(store.pending, isNull);
      },
    );
  }
}
