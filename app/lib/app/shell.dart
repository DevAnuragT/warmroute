import 'package:flutter/services.dart';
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
    NavItem(
      'Approvals',
      '/coordinator/approvals',
      Icons.person_add_alt_1_outlined,
    ),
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
  final double maxWidth;
  final EdgeInsetsGeometry? padding;
  const PageFrame({
    super.key,
    required this.child,
    this.maxWidth = 1200,
    this.padding,
  });
  @override
  Widget build(BuildContext context) {
    final desktop = MediaQuery.sizeOf(context).width >= 1024;
    return SingleChildScrollView(
      padding: padding ?? EdgeInsets.all(desktop ? 24 : 16),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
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
    if (path.startsWith('/shelter/missions')) {
      selected = items.indexWhere((i) => i.path == '/shelter/incoming');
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
                  vertical: 4,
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
                  width: 202,
                  color: dark ? darkSurface : forest,
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: ListView(
                        primary: false,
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
                                    ? const Color(0xff513b20)
                                    : (dark ? darkSurface : forest),
                                borderRadius: BorderRadius.circular(10),
                                child: ListTile(
                                  dense: true,
                                  minLeadingWidth: 20,
                                  horizontalTitleGap: 10,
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
                          const SizedBox(height: 24),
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
              ? _BottomTabs(items: items, current: current, strings: s)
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

class _BottomTabs extends StatelessWidget {
  final List<NavItem> items;
  final int current;
  final AppStrings strings;
  const _BottomTabs({
    required this.items,
    required this.current,
    required this.strings,
  });

  @override
  Widget build(BuildContext context) {
    final background = Theme.of(context).scaffoldBackgroundColor;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        systemNavigationBarColor: background,
        systemNavigationBarDividerColor: background,
        systemNavigationBarIconBrightness: isDarkTheme(context)
            ? Brightness.light
            : Brightness.dark,
      ),
      child: Material(
        color: background,
        child: SafeArea(
          top: false,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: borderColor(context))),
            ),
            child: Row(
              children: [
                for (final (index, item) in items.indexed)
                  Expanded(child: _tab(context, item, index == current)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, NavItem item, bool selected) {
    final color = selected
        ? (isDarkTheme(context) ? orange : forest)
        : mutedColor(context);
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: () => context.go(item.path),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(3, 0, 3, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 26,
                height: 3,
                decoration: BoxDecoration(
                  color: selected ? color : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 7),
              Icon(item.icon, color: color, size: 20),
              const SizedBox(height: 3),
              Text(
                strings.navTitle(item.title),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
