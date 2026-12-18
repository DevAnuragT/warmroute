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
import 'package:warmroute/core/read_cache.dart';
import 'package:warmroute/features/auth/approvals.dart';
import 'package:warmroute/features/auth/session.dart';
import 'package:warmroute/features/auth/sign_in.dart';
import 'package:warmroute/features/profile/profile.dart';
import 'pending_writes_test.dart';

void main() {
  testWidgets(
    'registration requires six digits and handles an incorrect OTP without granting access',
    (tester) async {
      final session = _ConfirmationSession();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sessionProvider.overrideWith((_) => session)],
          child: MaterialApp(theme: warmDarkTheme(), home: const SignInPage()),
        ),
      );
      await tester.ensureVisible(find.text('Create an account'));
      await tester.tap(find.text('Create an account'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'New volunteer');
      await tester.enterText(fields.at(1), 'new@example.org');
      await tester.enterText(fields.at(2), 'Test-12');
      await tester.ensureVisible(find.text('Create account'));
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(session.confirmationEmail, isNull);
      expect(find.textContaining('Use 8+ characters'), findsOneWidget);
      await tester.enterText(fields.at(2), 'Test-123');
      await tester.ensureVisible(find.text('Create account'));
      await tester.tap(find.text('Create account'));
      await tester.pumpAndSettle();
      expect(find.text('Verify your email'), findsOneWidget);
      expect(find.textContaining('Resend code in'), findsOneWidget);
      await tester.enterText(fields, '12');
      await tester.tap(find.text('Verify email'));
      await tester.pumpAndSettle();
      expect(session.submitted, isNull);
      await tester.enterText(fields, '123456');
      await tester.tap(find.text('Verify email'));
      await tester.pumpAndSettle();
      expect(session.submitted, '123456');
      expect(find.text('Incorrect verification code'), findsOneWidget);
      expect(session.profile, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'applicant identities stay online and ID tokens stay on enrollment',
    () async {
      expect(ReadCache.cacheablePath('/access-requests?cursor=two'), isFalse);
      await expectLater(
        ApiClient().request('/me', useIdToken: true),
        throwsArgumentError,
      );
    },
  );
  for (final status in ['PENDING', 'DENIED', 'APPROVED']) {
    test(
      'enrollment status $status cannot grant access without an approved profile',
      () async {
        var profileReads = 0;
        final calls = <String>[];
        final api = ApiClient(
          MockClient((r) async {
            calls.add('${r.method} ${r.url.path}');
            if (r.method == 'POST') {
              expect(jsonDecode(r.body), isEmpty);
              return http.Response(jsonEncode({'status': status}), 200);
            }
            profileReads++;
            if (profileReads == 1) {
              return http.Response('{"code":"ACCESS_NOT_APPROVED"}', 403);
            }
            return http.Response('{"role":"VOLUNTEER","userId":"member"}', 200);
          }),
          ({bool refresh = false}) async => jwtWithSub('member'),
          'https://example.org/v1',
        );
        final session = SessionController(api);
        await session.loadProfile();
        expect(calls, [
          'GET /v1/me',
          'POST /v1/access-requests',
          if (status == 'APPROVED') 'GET /v1/me',
        ]);
        expect(
          session.phase,
          status == 'APPROVED' ? SessionPhase.approved : SessionPhase.access,
        );
        if (status != 'APPROVED') {
          expect(session.profile, isNull);
          expect(session.accessStatus, status);
        }
      },
    );
  }
  for (final approve in [true, false]) {
    testWidgets(
      'coordinator confirms ${approve ? "approval" : "denial"} with original version',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        http.Request? decision;
        final api = ApiClient(
          MockClient((r) async {
            if (r.url.path.endsWith('/me')) {
              return http.Response(
                '{"orgId":"org","workspaceId":"pilot","userId":"coord"}',
                200,
              );
            }
            if (r.url.path.endsWith('/shelters')) {
              return http.Response(
                '{"items":[{"name":"Delhi Shelter","shelterId":"delhi","open":true}]}',
                200,
              );
            }
            if (r.method == 'GET') {
              return http.Response(
                jsonEncode({
                  'items': [
                    if (decision == null)
                      {
                        'sub': 'applicant',
                        'email': 'applicant@example.org',
                        'name': 'Test Volunteer',
                        'version': 3,
                      },
                  ],
                }),
                200,
              );
            }
            decision = r;
            return http.Response('{}', 200);
          }),
          ({bool refresh = false}) async => jwtWithSub('coord'),
          'https://example.org/v1',
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              apiProvider.overrideWithValue(api),
              pendingWritesProvider.overrideWithValue(
                PendingWrites(
                  'org\u001fpilot\u001fcoord',
                  'coord',
                  api,
                  store: MemoryPendingStore(),
                ),
              ),
            ],
            child: MaterialApp(
              theme: warmDarkTheme(),
              home: const Scaffold(
                body: SingleChildScrollView(child: ApprovalsPage()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(approve ? 'Approve' : 'Deny'));
        await tester.pumpAndSettle();
        if (approve) {
          expect(find.text('Assign a shelter'), findsOneWidget);
          expect(
            find.text('Select the shelter Test Volunteer will manage.'),
            findsOneWidget,
          );
          expect(find.text('Open'), findsOneWidget);
          await tester.tap(find.text('Delhi Shelter'));
          await tester.pumpAndSettle();
        }
        expect(decision, isNull);
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(decision?.url.path, '/v1/access-requests/applicant/decision');
        expect(decision?.headers['Idempotency-Key'], isNotEmpty);
        expect(jsonDecode(decision!.body), {
          'version': 3,
          if (approve) 'shelterId': 'delhi',
          'decision': approve ? 'APPROVE' : 'DENY',
        });
        expect(find.text('All caught up'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'volunteer requests shelter manager promotion from profile and refreshes promoted role',
    (tester) async {
      var promoted = false;
      var promotionRequested = false;
      final calls = <String>[];
      final api = ApiClient(
        MockClient((r) async {
          calls.add('${r.method} ${r.url.path}');
          if (r.url.path.endsWith('/me')) {
            return http.Response(
              jsonEncode({
                'userId': 'vol1',
                'name': 'Maya Volunteer',
                'role': promoted ? 'SHELTER_MANAGER' : 'VOLUNTEER',
                'orgId': 'org',
                'workspaceId': 'pilot',
                if (promoted) 'assignedShelterIds': ['delhi'],
              }),
              200,
            );
          }
          if (r.method == 'POST' &&
              r.url.path.endsWith('/access-requests/shelter-manager')) {
            expect(jsonDecode(r.body), isEmpty);
            promotionRequested = true;
            return http.Response(
              jsonEncode({'status': promoted ? 'APPROVED' : 'PENDING'}),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
        ({bool refresh = false}) async => jwtWithSub('vol1'),
        'https://example.org/v1',
      );
      final session = SessionController(api);
      await session.loadProfile();
      expect(session.role, 'VOLUNTEER');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionProvider.overrideWith((_) => session),
            apiProvider.overrideWithValue(api),
            pendingWritesProvider.overrideWithValue(
              PendingWrites(
                'org\u001fpilot\u001fvol1',
                'vol1',
                api,
                store: MemoryPendingStore(),
              ),
            ),
          ],
          child: MaterialApp(
            theme: warmDarkTheme(),
            home: const Scaffold(
              body: SingleChildScrollView(child: ProfilePage()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Shelter manager role'), findsOneWidget);
      await tester.tap(find.text('Request shelter manager role'));
      await tester.pumpAndSettle();
      expect(promotionRequested, isTrue);
      expect(session.shelterManagerRequestStatus, 'PENDING');
      expect(
        find.textContaining('Shelter manager request pending'),
        findsOneWidget,
      );
      expect(find.text('Request shelter manager role'), findsNothing);

      // Refresh while still volunteer keeps polling the promotion endpoint.
      await tester.tap(find.text('Refresh role'));
      await tester.pumpAndSettle();
      expect(
        calls.where((c) => c == 'POST /v1/access-requests/shelter-manager'),
        hasLength(2),
      );
      expect(session.role, 'VOLUNTEER');

      // Once approved on the server, Refresh role switches the session to SHELTER_MANAGER.
      promoted = true;
      await tester.tap(find.text('Refresh role'));
      await tester.pumpAndSettle();
      expect(session.role, 'SHELTER_MANAGER');
      expect(find.text('Shelter manager role'), findsNothing);
    },
  );
}

class _ConfirmationSession extends SessionController {
  _ConfirmationSession() : super(ApiClient()) {
    phase = SessionPhase.signedOut;
  }
  String? submitted;
  @override
  bool get hasConfirmationPassword => true;
  @override
  Future<void> signUp(String name, String email, String password) async {
    confirmationEmail = email;
    resendAvailableAt = DateTime.now().add(const Duration(seconds: 60));
    notifyListeners();
  }

  @override
  Future<void> confirmRegistration(String code, String password) async {
    submitted = code;
    message = 'Incorrect verification code';
    notifyListeners();
  }
}
