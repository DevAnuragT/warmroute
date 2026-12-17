import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/api.dart';
import '../core/catalog.dart';
import '../core/l10n.dart';
import '../core/preferences.dart';
import '../features/auth/session.dart';
import '../features/missions/mission_detail.dart';
import 'theme.dart';

class NavItem {
  final String title;
  final String path;
  final IconData icon;
  const NavItem(this.title, this.path, this.icon);
}

List<NavItem> navigation(String role) => switch (role) {
  'VOLUNTEER' => const [
    NavItem('Home', '/volunteer/home', Icons.home_outlined),
    NavItem('Map', '/volunteer/map', Icons.map_outlined),
    NavItem('Missions', '/volunteer/missions', Icons.route_outlined),
    NavItem('Profile', '/profile', Icons.person_outline),
  ],
  'COORDINATOR' => const [
    NavItem('Overview', '/coordinator/overview', Icons.dashboard_outlined),
    NavItem('Inventory', '/coordinator/inventory', Icons.inventory_2_outlined),
    NavItem('Shelters', '/coordinator/shelters', Icons.home_work_outlined),
    NavItem('Missions', '/coordinator/missions', Icons.route_outlined),
    NavItem('Activity', '/coordinator/activity', Icons.history),
    NavItem('Lab', '/coordinator/lab', Icons.science_outlined),
    NavItem('Profile', '/profile', Icons.person_outline),
  ],
  _ => const [
    NavItem('Overview', '/shelter/home', Icons.home_work_outlined),
    NavItem('Incoming', '/shelter/incoming', Icons.local_shipping_outlined),
    NavItem('Profile', '/profile', Icons.person_outline),
  ],
};

class PageFrame extends StatelessWidget {
  final Widget child;
  const PageFrame({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final desktop = MediaQuery.sizeOf(context).width >= 1024;
    return SingleChildScrollView(
      padding: EdgeInsets.all(desktop ? 24 : 16),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1200),
          child: child,
        ),
      ),
    );
  }
}

class AppShell extends ConsumerWidget {
  final String path;
  final Widget child;
  const AppShell({super.key, required this.path, required this.child});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final s = ref.watch(preferencesProvider).strings;
    final dark = isDarkTheme(context);
    final items = navigation(session.role)
        .where(
          (item) =>
              item.path != '/coordinator/lab' ||
              session.profile?['labEnabled'] == true,
        )
        .toList();
    var selected = items.indexWhere((i) => i.path == path);
    if (selected < 0) {
      selected = items.indexWhere((i) => path.startsWith('${i.path}/'));
    }
    if (selected < 0) selected = 0;
    final current = selected;
    return LayoutBuilder(
      builder: (context, box) {
        final desktop = box.maxWidth >= 1024;
        final coordinatorMenu = session.role == 'COORDINATOR' && !desktop;
        final tablet = box.maxWidth >= 600 && !desktop && !coordinatorMenu;
        final body = SafeArea(
          child: Column(
            children: [
              Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(
                  horizontal: desktop ? 24 : 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  border: Border(
                    bottom: BorderSide(color: borderColor(context)),
                  ),
                ),
                child: Row(
                  children: [
                    if (coordinatorMenu)
                      Builder(
                        builder: (context) => IconButton(
                          tooltip: s.t('Workspace menu', 'कार्यक्षेत्र मेनू'),
                          icon: const Icon(Icons.menu),
                          onPressed: () => Scaffold.of(context).openDrawer(),
                        ),
                      ),
                    if (!desktop)
                      const Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Brand(),
                        ),
                      )
                    else
                      Expanded(
                        child: Text(
                          s.navTitle(items[current].title),
                          style: TextStyle(
                            color: primaryAccent(context),
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    IconButton(
                      tooltip: s.myProfile,
                      onPressed: () => context.go('/profile'),
                      icon: const Icon(Icons.account_circle_outlined),
                    ),
                  ],
                ),
              ),
              _ForegroundAlertBanner(
                currentPath: path,
                role: session.role,
                s: s,
              ),
              Expanded(child: child),
            ],
          ),
        );
        return Scaffold(
          drawer: coordinatorMenu
              ? Drawer(
                  child: SafeArea(
                    child: ListView(
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Brand(),
                        ),
                        for (final item in items)
                          ListTile(
                            leading: Icon(item.icon),
                            title: Text(s.navTitle(item.title)),
                            selected: item.path == items[current].path,
                            onTap: () {
                              Navigator.of(context).pop();
                              context.go(item.path);
                            },
                          ),
                      ],
                    ),
                  ),
                )
              : null,
          body: Row(
            children: [
              if (desktop)
                Container(
                  width: 232,
                  color: dark ? darkSurface : forest,
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Brand(light: true),
                          ),
                          const SizedBox(height: 24),
                          Text(
                            s.workspace,
                            style: const TextStyle(
                              color: Color(0xffb9cec3),
                              fontSize: 12,
                              letterSpacing: 1.4,
                            ),
                          ),
                          const SizedBox(height: 12),
                          for (var n = 0; n < items.length; n++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Material(
                                color: n == current
                                    ? const Color(0xff30564a)
                                    : (dark ? darkSurface : forest),
                                borderRadius: BorderRadius.circular(10),
                                child: ListTile(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  leading: Icon(
                                    items[n].icon,
                                    color: n == current ? orange : Colors.white,
                                  ),
                                  title: Text(
                                    s.navTitle(items[n].title),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  onTap: () => context.go(items[n].path),
                                ),
                              ),
                            ),
                          const Spacer(),
                          const Divider(color: Color(0xff537165)),
                          Text(
                            session.profile?['name']?.toString() ?? '',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            s.enumLabel(session.role).replaceAll('_', ' '),
                            style: const TextStyle(
                              color: Color(0xffb9cec3),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (tablet)
                NavigationRail(
                  selectedIndex: current,
                  labelType: NavigationRailLabelType.all,
                  onDestinationSelected: (n) => context.go(items[n].path),
                  destinations: [
                    for (final item in items)
                      NavigationRailDestination(
                        icon: Icon(item.icon),
                        label: Text(s.navTitle(item.title)),
                      ),
                  ],
                ),
              Expanded(child: body),
            ],
          ),
          bottomNavigationBar: !desktop && !tablet && !coordinatorMenu
              ? NavigationBar(
                  selectedIndex: current,
                  onDestinationSelected: (n) => context.go(items[n].path),
                  destinations: [
                    for (final item in items)
                      NavigationDestination(
                        icon: Icon(item.icon),
                        label: s.navTitle(item.title),
                      ),
                  ],
                )
              : null,
        );
      },
    );
  }
}

class _ForegroundAlertBanner extends ConsumerWidget {
  final String currentPath, role;
  final AppStrings s;
  const _ForegroundAlertBanner({
    required this.currentPath,
    required this.role,
    required this.s,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap = ref.watch(catalogProvider('/missions')).valueOrNull;
    if (snap == null) return const SizedBox.shrink();
    Json? urgent;
    String? message;
    for (final m in snap.items) {
      if (role == 'VOLUNTEER' &&
          m['planChange'] != null &&
          m['planVersion'] != m['acknowledgedVersion']) {
        urgent = m;
        message = s.urgentPlanAlert;
        break;
      }
      if (role == 'SHELTER_MANAGER' &&
          (m['pendingReceipts'] as List? ?? const []).isNotEmpty) {
        urgent = m;
        message = s.urgentReceiptAlert;
        break;
      }
      if (role == 'COORDINATOR' &&
          ((m['unassignedQty'] as num? ?? 0) > 0 || m['exception'] != null)) {
        urgent = m;
        message = s.urgentExceptionAlert;
        break;
      }
    }
    if (urgent == null || message == null) return const SizedBox.shrink();
    final target = missionRoute(role, urgent['missionId'].toString());
    if (currentPath == target) return const SizedBox.shrink();

    return Material(
      color: isDarkTheme(context)
          ? const Color(0xFF422813)
          : const Color(0xFFFFF3E0),
      child: InkWell(
        onTap: () => context.go(target),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              const Icon(Icons.notifications_active_outlined, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '$message · ${urgent['missionId']}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
