import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/app/actions.dart';
import 'package:warmroute/app/router.dart';
import 'package:warmroute/core/api.dart';
import 'package:warmroute/core/pending_provider.dart';
import 'package:warmroute/core/pending_writes.dart';
import 'package:warmroute/features/auth/session.dart';
import 'package:warmroute/features/missions/mission_detail.dart';
import 'package:warmroute/features/profile/profile.dart';
import 'pending_writes_test.dart';

class TestSessionController extends SessionController {
  TestSessionController(
    super.api,
    SessionPhase initialPhase,
    Json? initialProfile,
  ) {
    phase = initialPhase;
    profile = initialProfile;
  }
}

Json missionPayload({
  String status = 'RESERVED',
  int planVersion = 1,
  int acknowledgedVersion = 1,
  Map<String, dynamic>? planChange,
  Map<String, dynamic>? exception,
}) => {
  'missionId': 'm-1',
  'status': status,
  'expiresAt': status == 'RESERVED' ? '2026-12-17T13:00:00Z' : null,
  'itemType': 'BLANKET',
  'initialQty': 40,
  'remainingCargo': status == 'RESERVED' ? 0 : 40,
  'deliveredQty': 0,
  'returnedQty': 0,
  'unassignedQty': 0,
  'version': 2,
  'planVersion': planVersion,
  'acknowledgedVersion': acknowledgedVersion,
  'pointId': 'green-park',
  'pickupPoint': {
    'pointId': 'green-park',
    'name': 'Green Park Hub',
    'address': 'Block A, Green Park',
  },
  'locations': [
    {
      'shelterId': 'aiims-demo',
      'name': 'AIIMS Night Shelter',
      'address': 'Ring Road Gate 2',
    },
  ],
  'stops': [
    {
      'stopId': 'stop-1',
      'shelterId': 'aiims-demo',
      'remainingQty': 40,
      'deliveredQty': 0,
    },
  ],
  'pendingReceipts': status == 'IN_TRANSIT'
      ? [
          {
            'receiptId': 'rcpt-1',
            'planVersion': planVersion,
            'shelterId': 'aiims-demo',
            'stopId': 'stop-1',
          },
        ]
      : const [],
  'receipts': status == 'IN_TRANSIT'
      ? [
          {
            'receiptId': 'rcpt-1',
            'shelterId': 'aiims-demo',
            'proposedQty': 40,
            'status': 'PENDING',
          },
        ]
      : const [],
  'planChange': ?planChange,
  'exception': ?exception,
};

void main() {
  const baseUrl = 'https://api.example.test/v1';

  group('Role routing', () {
    test('homeFor maps each role to its workspace home', () {
      expect(homeFor('VOLUNTEER'), '/volunteer/home');
      expect(homeFor('COORDINATOR'), '/coordinator/overview');
      expect(homeFor('SHELTER_MANAGER'), '/shelter/home');
      expect(homeFor('UNKNOWN'), '/access');
    });

    testWidgets(
      'blocks volunteer from coordinator routes and gates lab by entitlement',
      (tester) async {
        final api = ApiClient(
          MockClient((_) async => http.Response('{"items":[]}', 200)),
          ({bool refresh = false}) async => jwtWithSub('u-1'),
          baseUrl,
        );
        final volunteerSession =
            TestSessionController(api, SessionPhase.approved, {
              'userId': 'u-1',
              'orgId': 'south-delhi',
              'workspaceId': 'demo',
              'name': 'Asha',
              'role': 'VOLUNTEER',
              'labEnabled': false,
            });

        final container = ProviderContainer(
          overrides: [
            apiProvider.overrideWithValue(api),
            sessionProvider.overrideWith((_) => volunteerSession),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              routerConfig: container.read(routerProvider),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final router = container.read(routerProvider);
        expect(
          router.routeInformationProvider.value.uri.path,
          '/volunteer/home',
        );

        router.go('/coordinator/overview');
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          '/volunteer/home',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));

        final coordSession = TestSessionController(api, SessionPhase.approved, {
          'userId': 'c-1',
          'orgId': 'south-delhi',
          'workspaceId': 'demo',
          'name': 'Kabir',
          'role': 'COORDINATOR',
          'labEnabled': false,
        });
        final coordContainer = ProviderContainer(
          overrides: [
            apiProvider.overrideWithValue(api),
            sessionProvider.overrideWith((_) => coordSession),
          ],
        );
        addTearDown(coordContainer.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: coordContainer,
            child: MaterialApp.router(
              routerConfig: coordContainer.read(routerProvider),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final coordRouter = coordContainer.read(routerProvider);
        coordRouter.go('/coordinator/lab');
        await tester.pumpAndSettle();
        expect(
          coordRouter.routeInformationProvider.value.uri.path,
          '/coordinator/overview',
        );

        // Dispose containers before FakeAsync checks pending polling timers.
        await tester.pumpWidget(const SizedBox.shrink());
        coordContainer.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      },
    );
  });

  group('MissionDetail role actions and navigation', () {
    Future<ProviderContainer> pumpMissionApp(
      WidgetTester tester, {
      required Json profile,
      required Json mission,
    }) async {
      final api = ApiClient(
        MockClient((req) async {
          if (req.url.path == '/v1/missions/m-1') {
            return http.Response(jsonEncode(mission), 200);
          }
          if (req.url.path == '/v1/missions/m-1/receipts') {
            return http.Response(
              jsonEncode({'items': mission['receipts'] ?? []}),
              200,
            );
          }
          return http.Response(jsonEncode({'items': []}), 200);
        }),
        ({bool refresh = false}) async =>
            jwtWithSub(profile['userId'].toString()),
        baseUrl,
      );
      final session = TestSessionController(
        api,
        SessionPhase.approved,
        profile,
      );
      final store = MemoryPendingStore();
      final writes = PendingWrites(
        '${profile['orgId']}\u001f${profile['workspaceId']}\u001f${profile['userId']}',
        profile['userId'].toString(),
        api,
        store: store,
      );

      final container = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(api),
          sessionProvider.overrideWith((_) => session),
          pendingWritesProvider.overrideWithValue(writes),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: container.read(routerProvider),
          ),
        ),
      );
      await tester.pumpAndSettle();
      container
          .read(routerProvider)
          .go(missionRoute(profile['role'].toString(), 'm-1'));
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('coordinator sees cancel but not pickup on RESERVED mission', (
      tester,
    ) async {
      final container = await pumpMissionApp(
        tester,
        profile: {
          'userId': 'coord-1',
          'orgId': 'south-delhi',
          'workspaceId': 'demo',
          'name': 'Coordinator',
          'role': 'COORDINATOR',
        },
        mission: missionPayload(status: 'RESERVED'),
      );

      expect(find.text('Cancel reservation'), findsOneWidget);
      expect(find.text('Confirm physical pickup'), findsNothing);
      expect(
        find.textContaining(
          'Reservation expires · Thu, Dec 17 · ${TimeOfDay.fromDateTime(DateTime.parse("2026-12-17T13:00:00Z").toLocal()).format(tester.element(find.byType(MissionDetail)))}',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Green Park Hub · Block A, Green Park'),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    });

    testWidgets(
      'volunteer sees pickup, revised plan acknowledgement, and shelter addresses',
      (tester) async {
        final container = await pumpMissionApp(
          tester,
          profile: {
            'userId': 'vol-1',
            'orgId': 'south-delhi',
            'workspaceId': 'demo',
            'name': 'Volunteer',
            'role': 'VOLUNTEER',
          },
          mission: missionPayload(
            status: 'IN_TRANSIT',
            planVersion: 2,
            acknowledgedVersion: 1,
            planChange: {
              'reason': 'AIIMS now needs 10 units.',
              'previousVersion': 1,
              'previousStops': [
                {'shelterId': 'aiims-demo', 'remainingQty': 40},
              ],
              'previousUnassignedQty': 0,
            },
          ),
        );

        expect(find.text('Plan updated'), findsOneWidget);
        expect(find.text('Accept updated plan'), findsOneWidget);
        expect(find.text('Request receipt'), findsNothing);
        expect(
          find.textContaining('AIIMS Night Shelter · Ring Road Gate 2'),
          findsWidgets,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump();
      },
    );

    testWidgets('shelter manager back button navigates to /shelter/incoming', (
      tester,
    ) async {
      final api = ApiClient(
        MockClient((req) async {
          if (req.url.path == '/v1/missions/m-1') {
            return http.Response(
              jsonEncode(missionPayload(status: 'IN_TRANSIT')),
              200,
            );
          }
          return http.Response(jsonEncode({'items': []}), 200);
        }),
        ({bool refresh = false}) async => jwtWithSub('sm-1'),
        baseUrl,
      );
      final session = TestSessionController(api, SessionPhase.approved, {
        'userId': 'sm-1',
        'orgId': 'south-delhi',
        'workspaceId': 'demo',
        'name': 'Shelter Manager',
        'role': 'SHELTER_MANAGER',
        'assignedShelterIds': ['aiims-demo'],
      });
      final container = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(api),
          sessionProvider.overrideWith((_) => session),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: container.read(routerProvider),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final router = container.read(routerProvider);
      router.go('/shelter/missions/m-1');
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'Incoming'));
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        '/shelter/incoming',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    });

    testWidgets(
      'MissionList highlights unacknowledged plan updates and exceptions',
      (tester) async {
        final api = ApiClient(
          MockClient((req) async {
            if (req.url.path == '/v1/missions') {
              return http.Response(
                jsonEncode({
                  'items': [
                    missionPayload(
                      status: 'IN_TRANSIT',
                      planVersion: 2,
                      acknowledgedVersion: 1,
                      planChange: {
                        'reason': 'AIIMS now needs 10 units.',
                        'previousVersion': 1,
                      },
                      exception: {
                        'type': 'RECEIPT_DISCREPANCY',
                        'notes': 'Count mismatch',
                      },
                    ),
                  ],
                }),
                200,
              );
            }
            return http.Response(jsonEncode({'items': []}), 200);
          }),
          ({bool refresh = false}) async => jwtWithSub('vol-1'),
          baseUrl,
        );
        final session = TestSessionController(api, SessionPhase.approved, {
          'userId': 'vol-1',
          'orgId': 'south-delhi',
          'workspaceId': 'demo',
          'name': 'Volunteer',
          'role': 'VOLUNTEER',
        });
        final container = ProviderContainer(
          overrides: [
            apiProvider.overrideWithValue(api),
            sessionProvider.overrideWith((_) => session),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              routerConfig: container.read(routerProvider),
            ),
          ),
        );
        await tester.pumpAndSettle();
        container.read(routerProvider).go('/volunteer/missions');
        await tester.pumpAndSettle();

        expect(
          find.text('Plan updated · acknowledgement required'),
          findsOneWidget,
        );
        expect(find.text('Coordinator attention'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump();
      },
    );
  });

  group('Ambiguous write recovery', () {
    testWidgets(
      'ProfilePage resumes pending request with original key and payload',
      (tester) async {
        final store = MemoryPendingStore();
        var attempts = 0;
        final keys = <String?>[];
        final api = ApiClient(
          MockClient((req) async {
            if (req.url.path == '/v1/me') {
              return http.Response(
                jsonEncode({
                  'orgId': 'south-delhi',
                  'workspaceId': 'demo',
                  'userId': 'vol-1',
                }),
                200,
              );
            }
            if (req.url.path == '/v1/missions/claim') {
              attempts++;
              keys.add(req.headers['Idempotency-Key']);
              if (attempts == 1) {
                return http.Response(
                  jsonEncode({'code': 'UNAVAILABLE', 'message': 'Timed out'}),
                  503,
                );
              }
              return http.Response(
                jsonEncode({'missionId': 'm-9', 'status': 'RESERVED'}),
                201,
              );
            }
            return http.Response(jsonEncode({'items': []}), 200);
          }),
          ({bool refresh = false}) async => jwtWithSub('vol-1'),
          baseUrl,
        );
        final writes = PendingWrites(
          'south-delhi\u001fdemo\u001fvol-1',
          'vol-1',
          api,
          store: store,
        );
        final session = TestSessionController(api, SessionPhase.approved, {
          'userId': 'vol-1',
          'orgId': 'south-delhi',
          'workspaceId': 'demo',
          'name': 'Volunteer',
          'role': 'VOLUNTEER',
        });

        final container = ProviderContainer(
          overrides: [
            apiProvider.overrideWithValue(api),
            sessionProvider.overrideWith((_) => session),
            pendingWritesProvider.overrideWithValue(writes),
          ],
        );
        addTearDown(container.dispose);

        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, _) => Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => Column(
                    children: [
                      ElevatedButton(
                        onPressed: () => runAction(
                          context,
                          ref,
                          title: 'Claim mission',
                          path: '/missions/claim',
                          base: const {'bundleId': 'b-1'},
                        ),
                        child: const Text('Trigger claim'),
                      ),
                      const Expanded(
                        child: SingleChildScrollView(child: ProfilePage()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/volunteer/missions/:id',
              builder: (_, state) =>
                  Scaffold(body: Text('Mission ${state.pathParameters['id']}')),
            ),
          ],
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Trigger claim'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Retry sends the same request.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        expect(find.text('Claim mission'), findsOneWidget);
        await tester.ensureVisible(find.text('Claim mission'));
        await tester.tap(find.text('Claim mission'));
        await tester.pumpAndSettle();

        expect(find.text('Review pending request'), findsOneWidget);
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(attempts, 2);
        expect(keys[0], isNotNull);
        expect(keys[0], keys[1]);
        expect(
          router.routeInformationProvider.value.uri.path,
          '/volunteer/missions/m-9',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
