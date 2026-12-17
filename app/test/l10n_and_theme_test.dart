import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:warmroute/app/router.dart';
import 'package:warmroute/app/theme.dart';
import 'package:warmroute/core/api.dart';
import 'package:warmroute/core/l10n.dart';
import 'package:warmroute/core/pending_provider.dart';
import 'package:warmroute/core/pending_writes.dart';
import 'package:warmroute/core/preferences.dart';
import 'package:warmroute/features/auth/session.dart';
import 'pending_writes_test.dart';
import 'role_routing_and_ui_test.dart';

void main() {
  const baseUrl = 'https://api.example.test/v1';

  group('AppPreferences and AppStrings', () {
    test(
      'persists language and theme mode and handles storage failures',
      () async {
        final store = MemoryPendingStore();
        final prefs = AppPreferences(store: store);

        expect(prefs.language, AppLanguage.en);
        expect(prefs.themeMode, ThemeMode.light);

        await prefs.setLanguage(AppLanguage.hi);
        await prefs.setThemeMode(ThemeMode.dark);

        final reloaded = AppPreferences(store: store);
        await reloaded.load();
        expect(reloaded.language, AppLanguage.hi);
        expect(reloaded.themeMode, ThemeMode.dark);

        store.failRead = true;
        final fallback = AppPreferences(store: store);
        await fallback.load();
        expect(fallback.language, AppLanguage.en);
        expect(fallback.themeMode, ThemeMode.light);
      },
    );

    test(
      'translates core status, role, and nav labels while keeping raw fallback',
      () {
        const hi = AppStrings(AppLanguage.hi);
        expect(hi.enumLabel('BLANKET'), 'कंबल');
        expect(hi.enumLabel('IN_TRANSIT'), 'मार्ग में');
        expect(hi.enumLabel('VOLUNTEER'), 'स्वयंसेवक');
        expect(hi.navTitle('Missions'), 'मिशन');
        expect(hi.enumLabel('CUSTOM_CODE'), 'Custom_code');
      },
    );
  });

  group('Hindi localization and Dark Mode UI', () {
    Future<void> pumpWithWidth(WidgetTester tester, double width) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final api = ApiClient(
        MockClient((req) async {
          if (req.url.path == '/v1/dashboard') {
            return http.Response(
              jsonEncode({
                'updatedAt': '2026-12-17T12:00:00Z',
                'stock': [
                  {
                    'itemType': 'BLANKET',
                    'available': 50,
                    'reserved': 0,
                    'inTransit': 0,
                    'delivered': 0,
                  },
                ],
                'activeMissionCount': 0,
                'exceptionCount': 0,
                'operatingShelters': 2,
                'demand': [],
                'stockByPoint': [],
                'activeMissions': [],
                'recentEvents': [],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'items': []}), 200);
        }),
        ({bool refresh = false}) async => jwtWithSub('coord-1'),
        baseUrl,
      );
      final session = TestSessionController(api, SessionPhase.approved, {
        'userId': 'coord-1',
        'orgId': 'south-delhi',
        'workspaceId': 'demo',
        'name': 'Demo Coordinator',
        'role': 'COORDINATOR',
        'labEnabled': true,
      });
      final prefs = AppPreferences(store: MemoryPendingStore());
      final writes = PendingWrites(
        'south-delhi\u001fdemo\u001fcoord-1',
        'coord-1',
        api,
        store: MemoryPendingStore(),
      );

      final container = ProviderContainer(
        overrides: [
          apiProvider.overrideWithValue(api),
          sessionProvider.overrideWith((_) => session),
          preferencesProvider.overrideWith((_) => prefs),
          pendingWritesProvider.overrideWithValue(writes),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, ref, _) {
              final currentPrefs = ref.watch(preferencesProvider);
              return MaterialApp.router(
                theme: warmTheme(),
                darkTheme: warmDarkTheme(),
                themeMode: currentPrefs.themeMode,
                routerConfig: ref.watch(routerProvider),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      container.read(routerProvider).go('/profile');
      await tester.pumpAndSettle();

      expect(find.text('My profile'), findsOneWidget);

      await tester.tap(find.text('हिन्दी'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('डार्क'));
      await tester.pumpAndSettle();

      expect(find.text('मेरी प्रोफ़ाइल'), findsOneWidget);
      expect(find.text('साइन आउट'), findsOneWidget);
      expect(find.text('Demo Coordinator'), findsWidgets);
      expect(find.text('समन्वयक'), findsWidgets);

      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(
        Theme.of(
          tester.element(find.byType(Scaffold).first),
        ).scaffoldBackgroundColor,
        darkPaper,
      );
      expect(
        Theme.of(tester.element(find.byType(Card).first)).colorScheme.surface,
        darkSurface,
      );
      expect(scaffold, isNotNull);

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    }

    testWidgets(
      'switches to Hindi and Dark Mode cleanly on narrow mobile (360px)',
      (tester) async {
        await pumpWithWidth(tester, 360);
      },
    );

    testWidgets('switches to Hindi and Dark Mode cleanly on desktop (1280px)', (
      tester,
    ) async {
      await pumpWithWidth(tester, 1280);
    });
  });
}
