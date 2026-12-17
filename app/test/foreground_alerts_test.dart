import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/app/actions.dart';
import 'package:warmroute/app/router.dart';
import 'package:warmroute/core/api.dart';
import 'package:warmroute/core/read_cache.dart';
import 'package:warmroute/features/auth/session.dart';
import 'pending_writes_test.dart';
import 'role_routing_and_ui_test.dart';

void main() {
  test('validateCoordinatePair enforces paired and bounded decimals', () {
    expect(validateCoordinatePair({'name': 'A'}), {'name': 'A'});
    expect(validateCoordinatePair({'lat': 28.5, 'lng': 77.2}), {
      'lat': 28.5,
      'lng': 77.2,
    });
    expect(() => validateCoordinatePair({'lat': 28.5}), throwsFormatException);
    expect(
      () => validateCoordinatePair({'lat': 95.0, 'lng': 77.2}),
      throwsFormatException,
    );
  });

  testWidgets(
    'F15 Foreground alert banner notifies volunteer of unacknowledged plan update and opens mission',
    (tester) async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/missions/m-alert')) {
          return http.Response(
            jsonEncode(
              missionPayload(
                status: 'IN_TRANSIT',
                planVersion: 2,
                acknowledgedVersion: 1,
                planChange: {'reason': 'Demand reduced', 'previousVersion': 1},
              )..['missionId'] = 'm-alert',
            ),
            200,
          );
        }
        if (request.url.path.endsWith('/missions')) {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'missionId': 'm-alert',
                  'status': 'IN_TRANSIT',
                  'planVersion': 2,
                  'acknowledgedVersion': 1,
                  'planChange': {'reason': 'Demand reduced'},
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
        ({bool refresh = false}) async => jwtWithSub('vol-1'),
        'https://api.example.test/v1',
      );
      final store = MemoryPendingStore();
      final container = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(api),
          readCacheStoreProvider.overrideWithValue(store),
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
          container: container,
          child: MaterialApp.router(
            routerConfig: container.read(routerProvider),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Delivery plan updated — tap to acknowledge · m-alert'),
        findsOneWidget,
      );

      await tester.tap(
        find.text('Delivery plan updated — tap to acknowledge · m-alert'),
      );
      await tester.pumpAndSettle();

      expect(
        container.read(routerProvider).routeInformationProvider.value.uri.path,
        '/volunteer/missions/m-alert',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
