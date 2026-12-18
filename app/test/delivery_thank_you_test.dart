import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/app/theme.dart';
import 'package:warmroute/core/api.dart';
import 'package:warmroute/core/pending_provider.dart';
import 'package:warmroute/core/pending_writes.dart';
import 'package:warmroute/core/preferences.dart';
import 'package:warmroute/core/read_cache.dart';
import 'package:warmroute/features/auth/session.dart';
import 'package:warmroute/features/missions/delivery_thank_you.dart';
import 'package:warmroute/features/missions/mission_detail.dart';
import 'pending_writes_test.dart';
import 'role_routing_and_ui_test.dart';

void main() {
  testWidgets(
    'confirming final handover opens thank-you bow dialog and completed mission renders celebration banner',
    (tester) async {
      var completed = false;
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/me')) {
          return http.Response(
            jsonEncode({
              'orgId': 'south-delhi',
              'workspaceId': 'demo',
              'userId': 'mgr-1',
              'role': 'SHELTER_MANAGER',
              'assignedShelterIds': ['aiims-demo'],
            }),
            200,
          );
        }
        if (path == '/v1/missions/m-1' && request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'missionId': 'm-1',
              'pointId': 'green-park',
              'itemType': 'BLANKET',
              'status': completed ? 'COMPLETED' : 'IN_TRANSIT',
              'initialQty': 40,
              'remainingCargo': completed ? 0 : 40,
              'deliveredQty': completed ? 40 : 0,
              'returnedQty': 0,
              'version': completed ? 2 : 1,
              'planVersion': 1,
              'acknowledgedVersion': 1,
              'stops': [
                {
                  'stopId': 'stop-1',
                  'shelterId': 'aiims-demo',
                  'remainingQty': completed ? 0 : 40,
                  'deliveredQty': completed ? 40 : 0,
                },
              ],
              'pendingReceipts': completed
                  ? const []
                  : [
                      {
                        'receiptId': 'rcpt-1',
                        'shelterId': 'aiims-demo',
                        'planVersion': 1,
                      },
                    ],
              'receipts': [
                {
                  'receiptId': 'rcpt-1',
                  'shelterId': 'aiims-demo',
                  'proposedQty': 40,
                  'status': completed ? 'CONFIRMED' : 'PENDING',
                  if (completed) 'actualQty': 40,
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/receipts/rcpt-1/confirm') &&
            request.method == 'POST') {
          completed = true;
          return http.Response(
            jsonEncode({
              'mission': {
                'missionId': 'm-1',
                'itemType': 'BLANKET',
                'status': 'COMPLETED',
                'initialQty': 40,
                // Shelter-manager Mission.For view omits completed stops, so deliveredQty is 0 here.
                'deliveredQty': 0,
              },
              'receipt': {'receiptId': 'rcpt-1', 'actualQty': 40},
            }),
            200,
          );
        }
        if (path.endsWith('/collection-points')) {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'pointId': 'green-park',
                  'name': 'Green Park Collection Point · Demo',
                  'address': 'Green Park, New Delhi',
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/shelters')) {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'shelterId': 'aiims-demo',
                  'name': 'AIIMS Night Shelter · Demo',
                  'address': 'Near AIIMS, New Delhi',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'items': const []}), 200);
      });

      final api = ApiClient(
        client,
        ({bool refresh = false}) async => jwtWithSub('mgr-1'),
        'https://example.com/v1',
      );
      final container = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(api),
          readCacheStoreProvider.overrideWithValue(MemoryPendingStore()),
          pendingWritesProvider.overrideWithValue(
            PendingWrites(
              'south-delhi\u001fdemo\u001fmgr-1',
              'mgr-1',
              api,
              store: MemoryPendingStore(),
            ),
          ),
          sessionProvider.overrideWith(
            (_) => TestSessionController(api, SessionPhase.approved, {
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
          container: container,
          child: MaterialApp(
            theme: warmDarkTheme(),
            home: const Scaffold(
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
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(find.text('Thank you for delivering warmth!'), findsOneWidget);
      expect(
        find.text('40 blankets received safely at the shelter.'),
        findsOneWidget,
      );
      expect(find.byType(ThankYouBowScene), findsWidgets);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // Reloaded completed mission displays the inline celebration banner cleanly.
      expect(find.text('Thank you for every warm handoff!'), findsOneWidget);
      expect(find.text('40 blankets delivered safely.'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets('thank-you dialog supports Hindi localization cleanly', (
    tester,
  ) async {
    final prefs = AppPreferences(store: MemoryPendingStore());
    await prefs.setLanguage(AppLanguage.hi);
    await tester.pumpWidget(
      MaterialApp(
        theme: warmTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showDeliveryThankYouDialog(context, {
                  'itemType': 'BLANKET',
                  'deliveredQty': 10,
                }, prefs.strings),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('गर्माहट पहुँचाने के लिए धन्यवाद!'), findsOneWidget);
    expect(find.byType(ThankYouBowScene), findsOneWidget);
    await tester.tap(find.text('पूर्ण'));
    await tester.pumpAndSettle();
  });
}
