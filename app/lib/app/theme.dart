import 'package:flutter/material.dart';

const forest = Color(0xff163d35);
const orange = Color(0xfff4a261);
const paper = Color(0xfff8f5ee);
const ink = Color(0xff17251f);
const muted = Color(0xff52645d);

const darkPaper = Color(0xff101c18);
const darkSurface = Color(0xff1b2b24);
const darkInk = Color(0xfff4f5ef);
const darkMuted = Color(0xffb4c7bd);
const darkForest = Color(0xff52b788);

bool isDarkTheme(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

Color primaryAccent(BuildContext context) =>
    isDarkTheme(context) ? darkForest : forest;

Color inkColor(BuildContext context) => isDarkTheme(context) ? darkInk : ink;

Color mutedColor(BuildContext context) =>
    isDarkTheme(context) ? darkMuted : muted;

Color borderColor(BuildContext context) =>
    isDarkTheme(context) ? const Color(0xff2c4037) : const Color(0xffdce3dc);

ThemeData warmTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: forest).copyWith(
    primary: forest,
    secondary: orange,
    surface: Colors.white,
    onSurface: ink,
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

ThemeData warmDarkTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: forest,
        brightness: Brightness.dark,
      ).copyWith(
        primary: darkForest,
        onPrimary: darkPaper,
        secondary: orange,
        onSecondary: ink,
        surface: darkSurface,
        onSurface: darkInk,
        error: const Color(0xffe56b6f),
      );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: darkPaper,
    dividerColor: const Color(0xff2c4037),
    textTheme: const TextTheme(
      headlineLarge: TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w700,
        color: darkInk,
      ),
      headlineMedium: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        color: darkInk,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: darkInk,
      ),
      bodyLarge: TextStyle(fontSize: 16, color: darkInk),
      bodyMedium: TextStyle(fontSize: 14, color: darkMuted),
    ),
    cardTheme: CardThemeData(
      color: darkSurface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xff2c4037)),
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
      filled: true,
      fillColor: darkSurface,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: darkForest,
        foregroundColor: darkPaper,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: darkInk,
        side: const BorderSide(color: Color(0xff3c594c)),
      ),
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
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            'WarmRoute',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.8,
              color: light ? Colors.white : primaryAccent(context),
            ),
          ),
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
        style: TextStyle(
          color: mutedColor(context),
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
        style: Theme.of(
          context,
        ).textTheme.bodyLarge?.copyWith(color: mutedColor(context)),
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
          Icon(icon, color: primaryAccent(context), size: 30),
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
  Widget build(BuildContext context) {
    final dark = isDarkTheme(context);
    final fg = warning
        ? (dark ? const Color(0xfff6c177) : const Color(0xff925410))
        : (dark ? const Color(0xff9ad1b4) : forest);
    final bg = warning
        ? (dark ? const Color(0xff3d2a12) : const Color(0xfffff2dd))
        : (dark ? const Color(0xff1d382e) : const Color(0xffe6f1e9));
    return Chip(
      avatar: Icon(icon, size: 17, color: fg),
      label: Text(
        label,
        style: TextStyle(fontWeight: FontWeight.w600, color: fg),
      ),
      backgroundColor: bg,
      side: BorderSide.none,
    );
  }
}
