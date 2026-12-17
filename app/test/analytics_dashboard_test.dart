import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/core/api.dart';
import 'package:warmroute/features/auth/session.dart';
import 'package:warmroute/features/dashboard/dashboard.dart';

class _TestSessionController extends SessionController {
  _TestSessionController(super.api, Json initialProfile) {
    phase = SessionPhase.approved;
    profile = initialProfile;
  }
}

void main() {
  testWidgets(
    'Dashboard renders Impact analytics and updates query for date range',
    (tester) async {
      final seenPaths = <String>[];
      final client = MockClient((request) async {
        seenPaths.add(request.url.toString());
        final hasDates = request.url.queryParameters.containsKey('startDate');
        return http.Response(
          jsonEncode({
            'updatedAt': '2026-12-17T12:00:00Z',
            'stock': [
              {
                'itemType': 'BLANKET',
                'available': 10,
                'reserved': 0,
                'inTransit': 0,
                'delivered': hasDates ? 15 : 40,
              },
            ],
            'stockByPoint': const [],
            'demand': const [],
            'activeMissionCount': 0,
            'operatingShelters': 1,
            'exceptionCount': 0,
            'activeMissions': const [],
            'recentEvents': const [],
            'analytics': {
              'deliveredQty': hasDates ? 15 : 40,
              'deliveredEvents': hasDates ? 1 : 3,
              'returnedQty': 5,
              'claimedQty': 60,
              'cancelledCount': 1,
              'expiredCount': 2,
              'exceptionCount': 1,
              'outstandingNeed': 90,
              'committedNeed': 30,
              'uncoveredNeed': 60,
              'byDate': [
                {
                  'date': '2026-12-17',
                  'deliveredQty': hasDates ? 15 : 40,
                  'deliveredEvents': hasDates ? 1 : 3,
                  'returnedQty': 5,
                  'claimedQty': 60,
                  'expiredCount': 2,
                  'cancelledCount': 1,
                },
              ],
            },
          }),
          200,
        );
      });

      final api = ApiClient(
        client,
        ({bool refresh = false}) async => 'test-token',
        'https://api.example.test/v1',
      );
      final container = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(api),
          sessionProvider.overrideWith(
            (ref) => _TestSessionController(api, {
              'userId': 'coord-1',
              'role': 'COORDINATOR',
              'scope': 'south-delhi#demo',
              'email': 'coord@warmroute.example',
            }),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: DashboardPage())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Impact analytics'), findsOneWidget);
      expect(find.text('Confirmed delivered'), findsOneWidget);
      expect(find.text('Uncovered need'), findsOneWidget);
      expect(find.text('2026-12-17'), findsOneWidget);
      expect(find.text('15'), findsNothing);

      // Select 'Last 7 days' date filter and verify query params + updated total.
      await tester.tap(find.text('All dates'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Last 7 days').last);
      await tester.pumpAndSettle();

      expect(
        seenPaths.any(
          (p) => p.contains('startDate=') && p.contains('endDate='),
        ),
        isTrue,
      );
      expect(find.text('15'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
