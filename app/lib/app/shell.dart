import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../features/auth/session.dart';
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
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(bottom: BorderSide(color: Color(0xffdce3dc))),
                ),
                child: Row(
                  children: [
                    if (coordinatorMenu)
                      Builder(
                        builder: (context) => IconButton(
                          tooltip: 'Workspace menu',
                          icon: const Icon(Icons.menu),
                          onPressed: () => Scaffold.of(context).openDrawer(),
                        ),
                      ),
                    if (!desktop)
                      const Brand()
                    else
                      Text(
                        items[current].title,
                        style: const TextStyle(
                          color: forest,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'My profile',
                      onPressed: () => context.go('/profile'),
                      icon: const Icon(Icons.account_circle_outlined),
                    ),
                  ],
                ),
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
                            title: Text(item.title),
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
                  color: forest,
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
                          const Text(
                            'WORKSPACE',
                            style: TextStyle(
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
                                    : forest,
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
                                    items[n].title,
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
                            session.role.replaceAll('_', ' '),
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
                        label: Text(item.title),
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
                        label: item.title,
                      ),
                  ],
                )
              : null,
        );
      },
    );
  }
}
