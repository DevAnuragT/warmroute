import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/core/api.dart';
import 'package:warmroute/core/pending_provider.dart';
import 'package:warmroute/core/pending_writes.dart';
import 'package:warmroute/core/read_cache.dart';
import 'package:warmroute/features/auth/session.dart';
import 'package:warmroute/features/missions/handover_qr.dart';
import 'package:warmroute/features/missions/mission_detail.dart';
import 'pending_writes_test.dart';
import 'role_routing_and_ui_test.dart';

void main() {
  testWidgets(
    'Volunteer opens handover QR dialog and ShelterManager confirms with QR or manual fallback',
    (tester) async {
      final postedBodies = <String, Json>{};
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/me')) {
          final token = (request.headers['Authorization'] ?? '').replaceFirst(
            'Bearer ',
            '',
          );
          final payload =
              jsonDecode(
                    utf8.decode(
                      base64Url.decode(
                        base64Url.normalize(token.split('.')[1]),
                      ),
                    ),
                  )
                  as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'orgId': 'south-delhi',
              'workspaceId': 'demo',
              'userId': payload['sub'],
            }),
            200,
          );
        }
        if (request.method == 'GET' &&
            request.url.path.endsWith('/missions/m-1')) {
          return http.Response(
            jsonEncode(missionPayload(status: 'IN_TRANSIT')),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path.endsWith('/qr')) {
          return http.Response(
            jsonEncode({
              'mission': missionPayload(status: 'IN_TRANSIT'),
              'receipt': {
                'receiptId': 'rcpt-1',
                'handoverCodeExpiresAt': '2026-12-17T13:15:00Z',
              },
              'handoverCode': 'WR-ABCD123456',
              'handoverPayload':
                  'warmroute://handover?missionId=m-1&receiptId=rcpt-1&planVersion=1&code=WR-ABCD123456',
            }),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path.endsWith('/confirm')) {
          postedBodies['confirm'] =
              jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'mission': missionPayload(status: 'COMPLETED'),
              'receipt': {'receiptId': 'rcpt-1', 'verificationMethod': 'QR'},
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final api = ApiClient(
        client,
        ({bool refresh = false}) async => jwtWithSub('vol-1'),
        'https://api.example.test/v1',
      );
      final store = MemoryPendingStore();
      final volContainer = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(api),
          readCacheStoreProvider.overrideWithValue(store),
          pendingWritesProvider.overrideWithValue(
            PendingWrites(
              'south-delhi\u001fdemo\u001fvol-1',
              'vol-1',
              api,
              store: store,
            ),
          ),
          sessionProvider.overrideWith(
            (_) => TestSessionController(api, SessionPhase.approved, {
              'userId': 'vol-1',
              'orgId': 'south-delhi',
              'workspaceId': 'demo',
              'role': 'VOLUNTEER',
            }),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: volContainer,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: MissionDetail(id: 'm-1')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Show / refresh handover QR'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show / refresh handover QR'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(find.byType(QrMatrixView), findsOneWidget);
      expect(find.text('WR-ABCD123456'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox.shrink());
      volContainer.dispose();
      await tester.pump(const Duration(milliseconds: 1));

      // Now sign in as ShelterManager and confirm with the scanned code.
      final mgrApi = ApiClient(
        client,
        ({bool refresh = false}) async => jwtWithSub('mgr-1'),
        'https://api.example.test/v1',
      );
      final mgrStore = MemoryPendingStore();
      final mgrContainer = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(mgrApi),
          readCacheStoreProvider.overrideWithValue(mgrStore),
          pendingWritesProvider.overrideWithValue(
            PendingWrites(
              'south-delhi\u001fdemo\u001fmgr-1',
              'mgr-1',
              mgrApi,
              store: mgrStore,
            ),
          ),
          sessionProvider.overrideWith(
            (_) => TestSessionController(mgrApi, SessionPhase.approved, {
              'userId': 'mgr-1',
              'orgId': 'south-delhi',
              'workspaceId': 'demo',
              'role': 'SHELTER_MANAGER',
              'assignedShelterIds': ['aiims-demo'],
            }),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: mgrContainer,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: MissionDetail(id: 'm-1')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Confirm receipt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm receipt'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Actual quantity received'),
        '40',
      );
      await tester.enterText(
        find.widgetWithText(
          TextField,
          'Handover QR / code (leave blank for manual fallback)',
        ),
        'WR-ABCD123456',
      );
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(postedBodies['confirm']?['actualQty'], 40);
      expect(postedBodies['confirm']?.containsKey('handoverCode'), isTrue);
      expect(postedBodies['confirm']?['handoverCode'], 'WR-ABCD123456');
      expect(find.text('Thank you for delivering warmth!'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // Also verify manual fallback omits handoverCode cleanly when left blank.
      postedBodies.clear();
      await tester.ensureVisible(find.text('Confirm receipt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm receipt'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Actual quantity received'),
        '15',
      );
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(postedBodies['confirm']?['actualQty'], 15);
      expect(postedBodies['confirm']?.containsKey('handoverCode'), isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      mgrContainer.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
