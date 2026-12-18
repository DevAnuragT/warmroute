import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warmroute/app/theme.dart';
import 'package:warmroute/core/l10n.dart';
import 'package:warmroute/core/preferences.dart';
import 'package:warmroute/features/auth/sign_in.dart';
import 'package:warmroute/features/lab/claim_results.dart';

void main() {
  test('Both authentication forms reject malformed addresses', () {
    for (final invalid in [
      '@',
      'a@',
      '@example.org',
      'a b@example.org',
      'a@b@c.org',
      'a@.org',
      'a@host',
      'a@host..org',
      'a@-host.org',
      'a..b@example.org',
    ]) {
      expect(validSignInEmail(invalid), isFalse, reason: invalid);
    }
    expect(validSignInEmail(' volunteer+one@north.example.org '), isTrue);
  });
  for (final dark in [true, false]) {
    testWidgets(
      'Claim result uses server outcome and fits narrow screens, dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? warmDarkTheme() : warmTheme(),
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
                child: const SingleChildScrollView(
                  padding: EdgeInsets.all(16),
                  child: ClaimResults(
                    strings: AppStrings(AppLanguage.en),
                    runId: 'demo',
                    attempts: [
                      {
                        'actor': 'lab-volunteer-01',
                        'statusCode': 409,
                        'code': 'BUNDLE_TAKEN',
                        'durationMs': 15,
                      },
                      {
                        'actor': 'lab-volunteer-02',
                        'statusCode': 201,
                        'durationMs': 146,
                      },
                      {
                        'actor': 'lab-volunteer-03',
                        'statusCode': 503,
                        'code': 'UNAVAILABLE',
                        'durationMs': 0,
                      },
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.text('3 attempts · 1 reservation'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Volunteer 02')).dy,
          lessThan(tester.getTopLeft(find.text('Volunteer 01')).dy),
        );
        expect(find.text('Already taken'), findsOneWidget);
        expect(find.text('Unsuccessful'), findsOneWidget);
        expect(find.textContaining('HTTP'), findsNothing);
        await tester.tap(find.text('Technical details'));
        await tester.pumpAndSettle();
        expect(find.textContaining('HTTP 409'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
