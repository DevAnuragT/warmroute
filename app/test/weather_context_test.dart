import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/app/weather_card.dart';
import 'package:warmroute/core/preferences.dart';
import 'package:warmroute/core/weather.dart';
import 'pending_writes_test.dart';

void main() {
  group('F20 Optional Weather Context', () {
    testWidgets(
      'renders timestamped Open-Meteo condition and localizes in Hindi',
      (tester) async {
        final weatherClient = MockClient((request) async {
          expect(request.url.host, 'api.open-meteo.com');
          return http.Response(
            jsonEncode({
              'current': {
                'time': '2026-12-17T13:30',
                'temperature_2m': 11.4,
                'apparent_temperature': 9.8,
                'wind_speed_10m': 7.5,
                'weather_code': 45,
              },
            }),
            200,
          );
        });

        final prefs = AppPreferences(store: MemoryPendingStore());
        final container = ProviderContainer(
          overrides: [
            weatherClientProvider.overrideWithValue(weatherClient),
            preferencesProvider.overrideWith((_) => prefs),
          ],
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(body: WeatherContextBanner()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('South Delhi weather · 11.4°C'),
          findsOneWidget,
        );
        expect(find.textContaining('Foggy'), findsOneWidget);
        await tester.tap(find.byType(ExpansionTile));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Source: Open-Meteo · 2026-12-17T13:30Z'),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'Context only — dispatch follows reported shelter demand',
          ),
          findsOneWidget,
        );

        // Switch to Hindi and confirm translated condition & advisory.
        await prefs.setLanguage(AppLanguage.hi);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('दक्षिण दिल्ली मौसम · 11.4°C'),
          findsOneWidget,
        );
        expect(find.textContaining('कोहरा'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      },
    );

    testWidgets('hides cleanly without failing when weather service errors', (
      tester,
    ) async {
      final failingClient = MockClient(
        (_) async => http.Response('upstream error', 503),
      );
      final container = ProviderContainer(
        overrides: [weatherClientProvider.overrideWithValue(failingClient)],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: WeatherContextBanner()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Card), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    });
  });
}
