import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/core/api.dart';
import 'package:warmroute/core/pending_writes.dart';

class MemoryPendingStore implements PendingStore {
  final Map<String, String> values = {};
  bool failRead = false;
  bool failWrite = false;
  bool corruptAfterWrite = false;

  @override
  Future<String?> read(String key) async {
    if (failRead) throw StateError('read failure');
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    if (failWrite) throw StateError('write failure');
    values[key] = corruptAfterWrite ? 'corrupted' : value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

String jwtWithSub(String sub) {
  final header = base64Url
      .encode(utf8.encode('{"alg":"none"}'))
      .replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode(jsonEncode({'sub': sub})))
      .replaceAll('=', '');
  return '$header.$payload.sig';
}

void main() {
  const userId = 'vol-1';
  const scope = 'south-delhi\u001fdemo\u001fvol-1';
  const baseUrl = 'https://api.example.test/v1';

  group('ApiClient', () {
    test(
      'propagates idempotency key and verifies identity and scope',
      () async {
        final seenHeaders = <Map<String, String>>[];
        final client = MockClient((req) async {
          seenHeaders.add(req.headers);
          if (req.url.path == '/v1/me') {
            return http.Response(
              jsonEncode({
                'orgId': 'south-delhi',
                'workspaceId': 'demo',
                'userId': userId,
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'missionId': 'm-1'}), 201);
        });
        final api = ApiClient(
          client,
          ({bool refresh = false}) async => jwtWithSub(userId),
          baseUrl,
        );

        final result = await api.request(
          '/missions/claim',
          method: 'POST',
          body: {'bundleId': 'b-1'},
          key: 'uuid-123',
          expectedUserId: userId,
          expectedScope: const ['south-delhi', 'demo', userId],
        );

        expect(result['missionId'], 'm-1');
        expect(seenHeaders.length, 2);
        expect(seenHeaders[1]['Idempotency-Key'], 'uuid-123');
      },
    );

    test('blocks retry when signed-in user or scope changes', () async {
      final client = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'orgId': 'south-delhi',
            'workspaceId': 'other-ws',
            'userId': userId,
          }),
          200,
        );
      });
      final wrongUserApi = ApiClient(
        client,
        ({bool refresh = false}) async => jwtWithSub('different-user'),
        baseUrl,
      );
      await expectLater(
        wrongUserApi.request(
          '/missions/claim',
          method: 'POST',
          expectedUserId: userId,
        ),
        throwsA(
          isA<ApiFailure>().having((e) => e.code, 'code', 'IDENTITY_CHANGED'),
        ),
      );

      final wrongScopeApi = ApiClient(
        client,
        ({bool refresh = false}) async => jwtWithSub(userId),
        baseUrl,
      );
      await expectLater(
        wrongScopeApi.request(
          '/missions/claim',
          method: 'POST',
          expectedUserId: userId,
          expectedScope: const ['south-delhi', 'demo', userId],
        ),
        throwsA(
          isA<ApiFailure>().having((e) => e.code, 'code', 'SCOPE_CHANGED'),
        ),
      );
    });

    test(
      'refreshes token once on 401 and guards pagination cursor loops',
      () async {
        var refreshCalls = 0;
        final client = MockClient((req) async {
          if (req.url.path == '/v1/me') {
            if (req.headers['Authorization'] == 'Bearer old') {
              return http.Response('', 401);
            }
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response(
            jsonEncode({
              'items': [
                {'id': '1'},
              ],
              'nextCursor': 'same-cursor',
            }),
            200,
          );
        });
        final api = ApiClient(client, ({bool refresh = false}) async {
          if (refresh) refreshCalls++;
          return refresh ? 'fresh' : 'old';
        }, baseUrl);

        final me = await api.request('/me');
        expect(me['ok'], true);
        expect(refreshCalls, 1);

        final pages = await api.pages('/offers?itemType=BLANKET');
        expect(pages.length, 2);
      },
    );
  });

  group('PendingWrites', () {
    test(
      'retains request on transient failure, retries with same key, and clears on success',
      () async {
        final store = MemoryPendingStore();
        var attempts = 0;
        final keys = <String?>[];
        final client = MockClient((req) async {
          if (req.url.path == '/v1/me') {
            return http.Response(
              jsonEncode({
                'orgId': 'south-delhi',
                'workspaceId': 'demo',
                'userId': userId,
              }),
              200,
            );
          }
          attempts++;
          keys.add(req.headers['Idempotency-Key']);
          if (attempts == 1) {
            return http.Response(
              jsonEncode({'code': 'UNAVAILABLE', 'message': 'Try again'}),
              503,
            );
          }
          return http.Response(
            jsonEncode({'missionId': 'm-1', 'status': 'RESERVED'}),
            201,
          );
        });
        final api = ApiClient(
          client,
          ({bool refresh = false}) async => jwtWithSub(userId),
          baseUrl,
        );
        final writes = PendingWrites(scope, userId, api, store: store);
        const entry = PendingWrite(
          '/missions/claim',
          'POST',
          'key-1',
          'Claim mission',
          {'bundleId': 'b-1'},
        );

        await expectLater(
          writes.send(entry),
          throwsA(isA<ApiFailure>().having((e) => e.status, 'status', 503)),
        );
        expect(await writes.list(), hasLength(1));
        expect((await writes.lookup('POST', '/missions/claim'))?.key, 'key-1');

        // Different key for the same pending slot must fail closed.
        await expectLater(
          writes.send(
            const PendingWrite(
              '/missions/claim',
              'POST',
              'key-2',
              'Claim mission',
              {'bundleId': 'b-2'},
            ),
          ),
          throwsA(isA<PendingStorageFailure>()),
        );

        final result = await writes.send(entry);
        expect(result['missionId'], 'm-1');
        expect(keys, ['key-1', 'key-1']);
        expect(await writes.list(), isEmpty);
      },
    );

    test('clears pending entry on definitive 400/409/422 conflict', () async {
      final store = MemoryPendingStore();
      final client = MockClient((req) async {
        if (req.url.path == '/v1/me') {
          return http.Response(
            jsonEncode({
              'orgId': 'south-delhi',
              'workspaceId': 'demo',
              'userId': userId,
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({'code': 'BUNDLE_TAKEN', 'message': 'Already claimed'}),
          409,
        );
      });
      final api = ApiClient(
        client,
        ({bool refresh = false}) async => jwtWithSub(userId),
        baseUrl,
      );
      final writes = PendingWrites(scope, userId, api, store: store);

      await expectLater(
        writes.send(
          const PendingWrite(
            '/missions/claim',
            'POST',
            'key-1',
            'Claim mission',
            {'bundleId': 'b-1'},
          ),
        ),
        throwsA(isA<ApiFailure>().having((e) => e.status, 'status', 409)),
      );
      expect(await writes.list(), isEmpty);
    });

    test(
      'fails closed when secure storage read or write verification fails',
      () async {
        final store = MemoryPendingStore()..corruptAfterWrite = true;
        var networkCalled = false;
        final client = MockClient((req) async {
          networkCalled = true;
          return http.Response('{}', 200);
        });
        final api = ApiClient(
          client,
          ({bool refresh = false}) async => jwtWithSub(userId),
          baseUrl,
        );
        final writes = PendingWrites(scope, userId, api, store: store);

        await expectLater(
          writes.send(
            const PendingWrite(
              '/missions/claim',
              'POST',
              'key-1',
              'Claim mission',
              {'bundleId': 'b-1'},
            ),
          ),
          throwsA(isA<PendingStorageFailure>()),
        );
        expect(networkCalled, isFalse);

        store.corruptAfterWrite = false;
        store.failRead = true;
        await expectLater(writes.list(), throwsA(isA<PendingStorageFailure>()));
      },
    );
  });
}
