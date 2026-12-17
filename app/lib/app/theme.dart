import 'package:flutter/material.dart';

const forest = Color(0xff163d35);
const orange = Color(0xfff4a261);
const paper = Color(0xfff8f5ee);
const ink = Color(0xff17251f);
const muted = Color(0xff52645d);

ThemeData warmTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: forest).copyWith(
    primary: forest,
    secondary: orange,
    surface: Colors.white,
    error: const Color(0xffc94141),
    onSecondary: ink,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: paper,
    textTheme: const TextTheme(
      headlineLarge: TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      headlineMedium: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      bodyLarge: TextStyle(fontSize: 16, color: ink),
      bodyMedium: TextStyle(fontSize: 14, color: muted),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xffdce3dc)),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      filled: true,
      fillColor: Colors.white,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: forest,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
    ),
  );
}

class Brand extends StatelessWidget {
  final bool light;
  const Brand({super.key, this.light = false});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: orange,
          borderRadius: BorderRadius.circular(11),
        ),
        child: const Icon(Icons.alt_route_rounded, color: forest, size: 26),
      ),
      const SizedBox(width: 10),
      Text(
        'WarmRoute',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.8,
          color: light ? Colors.white : forest,
        ),
      ),
    ],
  );
}

class PageHeading extends StatelessWidget {
  final String eyebrow;
  final String title;
  final String subtitle;
  const PageHeading({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
  });
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        eyebrow.toUpperCase(),
        style: const TextStyle(
          color: muted,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
        ),
      ),
      const SizedBox(height: 8),
      Text(title, style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 6),
      Text(
        subtitle,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: muted),
      ),
    ],
  );
}

class StatePanel extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback? retry;
  const StatePanel({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.retry,
  });
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: forest, size: 30),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(text),
          if (retry != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh'),
            ),
          ],
        ],
      ),
    ),
  );
}

class StatusChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool warning;
  const StatusChip(
    this.label, {
    super.key,
    this.icon = Icons.check_circle_outline,
    this.warning = false,
  });
  @override
  Widget build(BuildContext context) => Chip(
    avatar: Icon(
      icon,
      size: 17,
      color: warning ? const Color(0xff925410) : forest,
    ),
    label: Text(
      label,
      style: TextStyle(
        fontWeight: FontWeight.w600,
        color: warning ? const Color(0xff925410) : forest,
      ),
    ),
    backgroundColor: warning
        ? const Color(0xfffff2dd)
        : const Color(0xffe6f1e9),
    side: BorderSide.none,
  );
}
