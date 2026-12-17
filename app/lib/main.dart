import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'core/preferences.dart';
import 'features/auth/session.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: WarmRouteApp()));
}

class WarmRouteApp extends ConsumerStatefulWidget {
  const WarmRouteApp({super.key});
  @override
  ConsumerState<WarmRouteApp> createState() => _WarmRouteAppState();
}

class _WarmRouteAppState extends ConsumerState<WarmRouteApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() {
      ref.read(preferencesProvider).load();
      ref.read(sessionProvider).initialize();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Refresh visible catalog queries after returning to the app.
      // Polling also resumes automatically for watched queries.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(preferencesProvider);
    return MaterialApp.router(
      title: 'WarmRoute',
      debugShowCheckedModeBanner: false,
      theme: warmTheme(),
      darkTheme: warmDarkTheme(),
      themeMode: prefs.themeMode,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
