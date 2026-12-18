import '../features/auth/approvals.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/api.dart';
import '../features/auth/session.dart';
import '../features/auth/sign_in.dart';
import '../features/inventory/inventory.dart';
import '../features/dashboard/dashboard.dart';
import '../features/lab/lab.dart';
import '../features/map/map_page.dart';
import '../features/missions/mission_detail.dart';
import '../features/missions/offers.dart';
import '../features/profile/profile.dart';
import '../features/shelters/shelters.dart';
import 'shell.dart';

String homeFor(String role) => switch (role) {
  'VOLUNTEER' => '/volunteer/home',
  'COORDINATOR' => '/coordinator/overview',
  'SHELTER_MANAGER' => '/shelter/home',
  _ => '/access',
};

final routerProvider = Provider<GoRouter>((ref) {
  final session = ref.read(sessionProvider);
  String? pendingLocation;
  final router = GoRouter(
    refreshListenable: session,
    redirect: (context, state) {
      final path = state.uri.path;
      final auth = path == '/sign-in' || path == '/access' || path == '/';
      switch (session.phase) {
        case SessionPhase.loading:
          if (!auth) pendingLocation = state.uri.toString();
          return path == '/' ? null : '/';
        case SessionPhase.unconfigured:
        case SessionPhase.access:
          return path == '/access' ? null : '/access';
        case SessionPhase.signedOut:
          if (!auth) pendingLocation = state.uri.toString();
          return path == '/sign-in' ? null : '/sign-in';
        case SessionPhase.approved:
          if (auth) {
            final destination = pendingLocation;
            pendingLocation = null;
            return destination ?? homeFor(session.role);
          }
          if (path == '/profile') return null;
          if (path.startsWith('/coordinator/lab') &&
              session.profile?['labEnabled'] != true) {
            return homeFor(session.role);
          }
          final prefix = switch (session.role) {
            'VOLUNTEER' => '/volunteer/',
            'COORDINATOR' => '/coordinator/',
            'SHELTER_MANAGER' => '/shelter/',
            _ => '',
          };
          return prefix.isNotEmpty && path.startsWith(prefix)
              ? null
              : homeFor(session.role);
      }
    },
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
      GoRoute(path: '/sign-in', builder: (_, _) => const SignInPage()),
      GoRoute(path: '/access', builder: (_, _) => const AccessPage()),
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(path: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: '/profile',
            builder: (_, _) =>
                const PageFrame(maxWidth: 760, child: ProfilePage()),
          ),
          GoRoute(
            path: '/volunteer/home',
            builder: (_, _) => const PageFrame(child: OffersPage()),
          ),
          GoRoute(
            path: '/volunteer/map',
            builder: (context, _) => PageFrame(
              maxWidth: 1000,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: const VolunteerMapPage(),
            ),
          ),
          GoRoute(
            path: '/volunteer/offer/:bundleId',
            builder: (_, state) => PageFrame(
              maxWidth: 760,
              child: OfferDetail(
                key: ValueKey(state.uri.toString()),
                bundleId: state.pathParameters['bundleId']!,
                shelterId: state.uri.queryParameters['shelterId'],
                initial: state.extra is Json ? state.extra as Json : null,
              ),
            ),
          ),
          GoRoute(
            path: '/volunteer/missions',
            builder: (_, state) => PageFrame(
              maxWidth: 760,
              child: MissionList(
                claimedId: state.extra is Json
                    ? (state.extra as Json)['missionId']?.toString()
                    : null,
              ),
            ),
          ),
          for (final role in ['volunteer', 'coordinator', 'shelter']) ...[
            if (role != 'volunteer')
              GoRoute(
                path: '/$role/missions',
                builder: (_, state) => PageFrame(
                  child: MissionList(
                    initialExceptions:
                        state.uri.queryParameters['exceptions'] == 'true',
                  ),
                ),
              ),
            GoRoute(
              path: '/$role/missions/:id',
              builder: (_, state) => PageFrame(
                maxWidth: 760,
                child: MissionDetail(id: state.pathParameters['id']!),
              ),
            ),
          ],
          GoRoute(
            path: '/coordinator/approvals',
            builder: (_, _) =>
                const PageFrame(maxWidth: 760, child: ApprovalsPage()),
          ),
          GoRoute(
            path: '/coordinator/overview',
            builder: (_, _) => const PageFrame(child: DashboardPage()),
          ),
          GoRoute(
            path: '/coordinator/activity',
            builder: (_, _) => const PageFrame(child: ActivityPage()),
          ),
          GoRoute(
            path: '/coordinator/lab',
            builder: (_, _) => const PageFrame(maxWidth: 760, child: LabPage()),
          ),
          GoRoute(
            path: '/coordinator/lab/:id',
            builder: (_, state) => PageFrame(
              maxWidth: 760,
              child: LabRunPage(id: state.pathParameters['id']!),
            ),
          ),
          GoRoute(
            path: '/shelter/incoming',
            builder: (_, _) =>
                const PageFrame(maxWidth: 760, child: MissionList()),
          ),
          GoRoute(
            path: '/coordinator/inventory',
            builder: (_, _) => const PageFrame(child: InventoryPage()),
          ),
          GoRoute(
            path: '/coordinator/shelters',
            builder: (_, _) => const PageFrame(child: SheltersPage()),
          ),
          GoRoute(
            path: '/shelter/home',
            builder: (_, _) =>
                const PageFrame(child: SheltersPage(assignedOnly: true)),
          ),
        ],
      ),
    ],
    errorBuilder: (_, _) =>
        const Scaffold(body: Center(child: Text('Page unavailable.'))),
  );
  ref.onDispose(router.dispose);
  return router;
});
