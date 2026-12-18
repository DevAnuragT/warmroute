import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/app/router.dart';
import 'package:warmroute/app/theme.dart';
import 'package:warmroute/core/api.dart';
import 'package:warmroute/core/read_cache.dart';
import 'package:warmroute/features/auth/session.dart';
import 'package:warmroute/features/map/external_maps.dart';
import 'package:warmroute/features/map/map_page.dart';
import 'pending_writes_test.dart';
import 'role_routing_and_ui_test.dart';

void main() {
  group('F14 External maps & Haversine', () {
    test('computes straight-line distance and builds Google Maps URIs', () {
      final km = haversineKm(28.5597, 77.2069, 28.5672, 77.2100);
      expect(km, inInclusiveRange(0.7, 1.1));

      final dir = externalMapsUri(
        originLat: 28.5597,
        originLng: 77.2069,
        destLat: 28.5672,
        destLng: 77.2100,
        query: 'AIIMS',
      );
      expect(dir.path, '/maps/dir/');
      expect(dir.queryParameters['origin'], '28.5597,77.2069');
      expect(dir.queryParameters['destination'], '28.5672,77.21');

      final fallback = externalMapsUri(query: 'AIIMS Night Shelter');
      expect(fallback.path, '/maps/search/');
      expect(fallback.queryParameters['query'], 'AIIMS Night Shelter');
    });
  });

  group('F14 VolunteerMapPage', () {
    testWidgets(
      'renders spatial pins, route proximity, and updates /offers on reference hub selection',
      (tester) async {
        final seenUrls = <String>[];
        final client = MockClient((request) async {
          seenUrls.add(request.url.toString());
          if (request.url.path.endsWith('/collection-points')) {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'pointId': 'green-park',
                    'name': 'Green Park Collection Point · Demo',
                    'address': 'Green Park, New Delhi',
                    'lat': 28.5597,
                    'lng': 77.2069,
                    'open': true,
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/shelters')) {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'shelterId': 'aiims-demo',
                    'name': 'AIIMS Night Shelter · Demo',
                    'address': 'Near AIIMS, New Delhi',
                    'lat': 28.5672,
                    'lng': 77.2100,
                    'open': true,
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/offers')) {
            final hasCoords = request.url.queryParameters.containsKey('lat');
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'bundleId': 'blankets-40',
                    'itemType': 'BLANKET',
                    'quantity': 40,
                    'urgency': 'HIGH',
                    'uncoveredNeed': 40,
                    'routeDistanceKm': 0.89,
                    if (hasCoords) 'distanceKm': 1.82,
                    'point': {
                      'pointId': 'green-park',
                      'name': 'Green Park Collection Point · Demo',
                      'address': 'Green Park, New Delhi',
                      'lat': 28.5597,
                      'lng': 77.2069,
                    },
                    'shelter': {
                      'shelterId': 'aiims-demo',
                      'name': 'AIIMS Night Shelter · Demo',
                      'address': 'Near AIIMS, New Delhi',
                      'lat': 28.5672,
                      'lng': 77.2100,
                    },
                  },
                ],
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
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(child: VolunteerMapPage()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Network map & proximity'), findsOneWidget);
        expect(find.text('Collection point'), findsOneWidget);
        expect(find.text('Open shelter'), findsOneWidget);
        expect(find.textContaining('0.9 km route leg'), findsOneWidget);
        expect(find.text('Directions'), findsOneWidget);

        // Select 'Hauz Khas Metro' reference hub and verify /offers?lat=...&lng=... query.
        await tester.tap(find.text('Route leg only'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hauz Khas Metro').last);
        await tester.pumpAndSettle();

        expect(
          seenUrls.any(
            (u) => u.contains('lat=28.5433') && u.contains('lng=77.2067'),
          ),
          isTrue,
        );
        expect(find.textContaining('1.8 km to pickup'), findsWidgets);

        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      },
    );

    testWidgets(
      'falls back cleanly to list-first mode when coordinates are absent',
      (tester) async {
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/collection-points')) {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'pointId': 'pt-1',
                    'name': 'Hub Without GPS',
                    'address': 'Sector 1',
                    'open': true,
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/shelters')) {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'shelterId': 'sh-1',
                    'name': 'Shelter Without GPS',
                    'address': 'Sector 2',
                    'open': true,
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

        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final router = container.read(routerProvider)..go('/volunteer/map');
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(theme: warmTheme(), routerConfig: router),
          ),
        );
        for (final width in [320.0, 390.0, 1280.0]) {
          tester.view.physicalSize = Size(width, 844);
          await tester.pumpAndSettle();
          final rect = tester.getRect(find.byType(VolunteerMapPage));
          if (width < 600) {
            expect(rect.left, 10);
            expect(width - rect.right, 10);
          } else {
            expect(rect.width, 1000);
          }
        }

        expect(find.text('No active routes'), findsOneWidget);
        expect(find.text('Pickup · Hub Without GPS'), findsOneWidget);
        expect(find.text('Shelter · Shelter Without GPS'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      },
    );
  });
}
