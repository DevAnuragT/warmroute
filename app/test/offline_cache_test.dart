import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/core/api.dart';
import 'package:warmroute/core/read_cache.dart';
import 'package:warmroute/features/auth/session.dart';
import 'package:warmroute/features/dashboard/dashboard.dart';
import 'package:warmroute/features/missions/mission_detail.dart';
import 'package:warmroute/features/missions/offers.dart';
import 'pending_writes_test.dart';
import 'role_routing_and_ui_test.dart';

void main() {
  group('F18 Scoped ReadCache', () {
    test('isolates entries across users/roles and clears on signOut', () async {
      final store = MemoryPendingStore();
      final volProfile = {
        'userId': 'u-1',
        'orgId': 'south-delhi',
        'workspaceId': 'demo',
        'role': 'VOLUNTEER',
      };
      final otherUserProfile = {
        'userId': 'u-2',
        'orgId': 'south-delhi',
        'workspaceId': 'demo',
        'role': 'VOLUNTEER',
      };
      final coordRoleProfile = {
        'userId': 'u-1',
        'orgId': 'south-delhi',
        'workspaceId': 'demo',
        'role': 'COORDINATOR',
      };

      final volId = ReadCache.identityFromProfile(volProfile)!;
      final otherId = ReadCache.identityFromProfile(otherUserProfile)!;
      final coordId = ReadCache.identityFromProfile(coordRoleProfile)!;

      final volCache = ReadCache(volId.scopeKey, volId.userId, store: store);
      final otherCache = ReadCache(
        otherId.scopeKey,
        otherId.userId,
        store: store,
      );
      final coordCache = ReadCache(
        coordId.scopeKey,
        coordId.userId,
        store: store,
      );

      await volCache.saveResource('/missions/m-1', {'missionId': 'm-1'});
      await otherCache.saveResource('/missions/m-1', {'missionId': 'm-other'});

      expect(
        (await volCache.loadResource('/missions/m-1'))?.data['missionId'],
        'm-1',
      );
      expect(
        (await otherCache.loadResource('/missions/m-1'))?.data['missionId'],
        'm-other',
      );
      expect(await coordCache.loadResource('/missions/m-1'), isNull);

      // Lab paths are never cached.
      await volCache.saveResource('/lab/runs/r-1', {'stage': 'READY'});
      expect(await volCache.loadResource('/lab/runs/r-1'), isNull);

      // Sign-out clears only the signing-out user's cache.
      final api = ApiClient(
        MockClient((_) async => http.Response('{}', 200)),
        ({bool refresh = false}) async => 'token',
        'https://api.example.test/v1',
      );
      final session = SessionController(api, cacheStore: store)
        ..profile = volProfile
        ..phase = SessionPhase.approved;
      await session.signOut();

      expect(session.phase, SessionPhase.signedOut);
      expect(session.profile, isNull);
      expect(await volCache.loadResource('/missions/m-1'), isNull);
      expect(
        (await otherCache.loadResource('/missions/m-1'))?.data['missionId'],
        'm-other',
      );
    });

    test('evicts oldest entry beyond maxEntries', () async {
      final store = MemoryPendingStore();
      final cache = ReadCache(
        'org\u001fws\u001fVOLUNTEER',
        'u-1',
        store: store,
      );
      for (var i = 0; i <= ReadCache.maxEntries + 2; i++) {
        await cache.saveResource('/missions/m-$i', {'id': i});
      }
      expect(await cache.loadResource('/missions/m-0'), isNull);
      expect(await cache.loadResource('/missions/m-1'), isNull);
      expect(
        (await cache.loadResource(
          '/missions/m-${ReadCache.maxEntries + 2}',
        ))?.data['id'],
        ReadCache.maxEntries + 2,
      );
    });
  });

  group('F18 Offline read-only UI', () {
    testWidgets(
      'CatalogView and MissionDetail serve scoped cache offline with disabled mutations',
      (tester) async {
        final store = MemoryPendingStore();
        var online = true;
        var denied = false;
        final volProfile = {
          'userId': 'u-1',
          'orgId': 'south-delhi',
          'workspaceId': 'demo',
          'role': 'VOLUNTEER',
        };
        final client = MockClient((request) async {
          if (denied) return http.Response('{}', 403);
          if (!online) {
            throw const SocketException('offline');
          }
          if (request.url.path.endsWith('/offers')) {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'bundleId': 'b-1',
                    'pointId': 'pt-1',
                    'point': {'pointId': 'pt-1', 'name': 'Green Park Hub'},
                    'shelterId': 'sh-1',
                    'shelter': {
                      'shelterId': 'sh-1',
                      'name': 'AIIMS Night Shelter',
                    },
                    'itemType': 'BLANKET',
                    'quantity': 40,
                    'urgency': 'HIGH',
                    'uncoveredNeed': 40,
                    'bundleVersion': 1,
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/dashboard')) {
            return http.Response(
              jsonEncode({
                'updatedAt': '2026-12-17T12:00:00Z',
                'stock': const [],
                'stockByPoint': const [],
                'demand': const [],
                'activeMissionCount': 0,
                'operatingShelters': 1,
                'exceptionCount': 0,
                'activeMissions': const [],
                'recentEvents': const [],
                'analytics': const {'byDate': []},
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/missions/m-1')) {
            return http.Response(
              jsonEncode(missionPayload(status: 'RESERVED')),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final api = ApiClient(
          client,
          ({bool refresh = false}) async => 'token',
          'https://api.example.test/v1',
        );

        // Phase 1: load while online to warm the scoped read cache.
        final warmContainer = ProviderContainer(
          overrides: [
            apiProvider.overrideWithValue(api),
            readCacheStoreProvider.overrideWithValue(store),
            sessionProvider.overrideWith(
              (_) =>
                  TestSessionController(api, SessionPhase.approved, volProfile),
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: warmContainer,
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      OffersPage(),
                      MissionDetail(id: 'm-1'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('View mission'), findsOneWidget);
        expect(find.text('Confirm physical pickup'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        warmContainer.dispose();
        await tester.pump(const Duration(milliseconds: 1));

        // Phase 2: simulate cold restart while offline with same scoped store.
        online = false;
        final coldContainer = ProviderContainer(
          overrides: [
            apiProvider.overrideWithValue(api),
            readCacheStoreProvider.overrideWithValue(store),
            sessionProvider.overrideWith(
              (_) =>
                  TestSessionController(api, SessionPhase.approved, volProfile),
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: coldContainer,
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      OffersPage(),
                      MissionDetail(id: 'm-1'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Cached content displays with explicit 'Offline — read only' indicator.
        expect(find.text('Offline — read only'), findsWidgets);
        expect(find.textContaining('AIIMS Night Shelter'), findsWidgets);

        // View mission button inside CatalogView is wrapped by IgnorePointer when offline.
        final viewIgnore = tester.widget<IgnorePointer>(
          find
              .ancestor(
                of: find.text('View mission'),
                matching: find.byType(IgnorePointer),
              )
              .first,
        );
        expect(viewIgnore.ignoring, isTrue);

        // Mission action buttons are explicitly disabled when offline/stale.
        final pickupButton = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Confirm physical pickup'),
        );
        expect(pickupButton.onPressed, isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        coldContainer.dispose();
        denied = true;
        final revoked = ProviderContainer(
          overrides: [
            apiProvider.overrideWithValue(api),
            readCacheStoreProvider.overrideWithValue(store),
            sessionProvider.overrideWith(
              (_) =>
                  TestSessionController(api, SessionPhase.approved, volProfile),
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: revoked,
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      OffersPage(),
                      MissionDetail(id: 'm-1'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Offline — read only'), findsNothing);
        expect(find.textContaining('AIIMS Night Shelter'), findsNothing);
        expect(find.text('Confirm physical pickup'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        revoked.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      },
    );

    testWidgets(
      'DashboardPage disables navigation links when cached offline snapshot is stale',
      (tester) async {
        final store = MemoryPendingStore();
        final coordProfile = {
          'userId': 'c-1',
          'orgId': 'south-delhi',
          'workspaceId': 'demo',
          'role': 'COORDINATOR',
        };
        final identity = ReadCache.identityFromProfile(coordProfile)!;
        await ReadCache(
          identity.scopeKey,
          identity.userId,
          store: store,
        ).saveResource('/dashboard', {
          'updatedAt': '2026-12-17T11:30:00Z',
          'stock': const [],
          'stockByPoint': const [],
          'demand': const [],
          'activeMissionCount': 1,
          'operatingShelters': 1,
          'exceptionCount': 1,
          'activeMissions': [
            {
              'missionId': 'm-cached',
              'status': 'RESERVED',
              'remainingCargo': 0,
            },
          ],
          'recentEvents': const [],
          'analytics': const {'deliveredQty': 25, 'byDate': []},
        });

        final api = ApiClient(
          MockClient((_) async => throw const SocketException('offline')),
          ({bool refresh = false}) async => 'token',
          'https://api.example.test/v1',
        );
        final container = ProviderContainer(
          overrides: [
            apiProvider.overrideWithValue(api),
            readCacheStoreProvider.overrideWithValue(store),
            sessionProvider.overrideWith(
              (_) => TestSessionController(
                api,
                SessionPhase.approved,
                coordProfile,
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(child: DashboardPage()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Offline — read only'), findsOneWidget);
        expect(find.text('25'), findsOneWidget);
        final reviewBtn = tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, 'Review exceptions'),
        );
        expect(reviewBtn.onPressed, isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      },
    );
  });
}
