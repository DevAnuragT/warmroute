import 'package:flutter/material.dart';

const forest = Color(0xff163d35);
const orange = Color(0xffffb355);
const paper = Color(0xfff8f5ee);
const ink = Color(0xff17251f);
const muted = Color(0xff52645d);

const darkPaper = Color(0xff041d17);
const darkSurface = Color(0xff0d3027);
const darkInk = Color(0xfffff6e7);
const darkMuted = Color(0xffb4c7bd);
const darkForest = Color(0xff88e8af);

bool isDarkTheme(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

Color primaryAccent(BuildContext context) =>
    isDarkTheme(context) ? darkForest : forest;

Color inkColor(BuildContext context) => isDarkTheme(context) ? darkInk : ink;

Color mutedColor(BuildContext context) =>
    isDarkTheme(context) ? darkMuted : muted;

Color borderColor(BuildContext context) =>
    isDarkTheme(context) ? const Color(0xff2c4037) : const Color(0xffdce3dc);

ThemeData warmTheme() => _theme(false);
ThemeData warmDarkTheme() => _theme(true);

ThemeData _theme(bool dark) {
  final fg = dark ? darkInk : ink;
  final secondary = dark ? darkMuted : muted;
  final primary = dark ? darkForest : forest;
  final surface = dark ? darkSurface : Colors.white;
  final line = dark ? const Color(0xff32483c) : const Color(0xffdce3dc);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: forest,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: primary,
        onPrimary: dark ? darkPaper : Colors.white,
        secondary: orange,
        onSecondary: ink,
        surface: surface,
        onSurface: fg,
        error: dark ? const Color(0xffe56b6f) : const Color(0xffb13232),
      );
  final corner = RoundedRectangleBorder(borderRadius: BorderRadius.circular(9));
  const button = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w600,
    letterSpacing: 0,
  );
  const padding = EdgeInsets.symmetric(horizontal: 14, vertical: 8);
  TextStyle type(
    double size,
    FontWeight weight, {
    Color? color,
    double tracking = 0,
  }) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color ?? fg,
    letterSpacing: tracking,
    height: 1.32,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: scheme.brightness,
    scaffoldBackgroundColor: dark ? darkPaper : paper,
    dividerColor: line,
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 16),
    iconTheme: IconThemeData(color: secondary, size: 20),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        iconSize: 19,
        minimumSize: const Size.square(48),
      ),
    ),
    textTheme: TextTheme(
      headlineLarge: type(24, FontWeight.w700, tracking: -0.5),
      headlineMedium: type(22, FontWeight.w700, tracking: -0.45),
      titleLarge: type(16, FontWeight.w700, tracking: -0.2),
      titleMedium: type(14, FontWeight.w600),
      titleSmall: type(13, FontWeight.w600),
      bodyLarge: type(14, FontWeight.w400),
      bodyMedium: type(13, FontWeight.w400, color: secondary),
      bodySmall: type(12, FontWeight.w400, color: secondary),
      labelLarge: button,
      labelMedium: type(12, FontWeight.w500),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        shape: corner,
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        selectedBackgroundColor: primary,
        selectedForegroundColor: scheme.onPrimary,
        side: BorderSide(
          color: dark ? const Color(0xff456656) : const Color(0xffb7c9bf),
        ),
        textStyle: button,
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      margin: const EdgeInsets.symmetric(vertical: 3),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: line),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: line),
      ),
      titleTextStyle: type(16, FontWeight.w700, tracking: -0.2),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(9),
        borderSide: BorderSide(
          color: dark ? const Color(0xff506c60) : const Color(0xffbacbc2),
        ),
      ),
      filled: true,
      fillColor: surface,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: corner,
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        minimumSize: const Size(44, 36),
        padding: padding,
        iconSize: 16,
        backgroundColor: orange,
        foregroundColor: ink,
        textStyle: button,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: corner,
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        minimumSize: const Size(44, 36),
        padding: padding,
        iconSize: 16,
        side: BorderSide(
          color: dark ? const Color(0xff456656) : const Color(0xffb7c9bf),
        ),
        foregroundColor: dark ? fg : primary,
        textStyle: button,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: corner,
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.padded,
        minimumSize: const Size(40, 34),
        iconSize: 16,
        textStyle: button,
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
      const CustomPaint(size: Size(39, 30), painter: _Mark()),
      const SizedBox(width: 10),
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            'WarmRoute',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.55,
              color: light ? darkInk : inkColor(context),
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
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!compact) ...[
          Text(
            eyebrow.toUpperCase(),
            style: TextStyle(
              color: mutedColor(context),
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: eyebrow.contains(RegExp(r'[A-Za-z]')) ? 1.3 : 0,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        if (!compact) ...[
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: mutedColor(context)),
          ),
        ],
      ],
    );
  }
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 20,
          backgroundColor: primaryAccent(context).withValues(alpha: 0.09),
          child: Icon(icon, color: primaryAccent(context), size: 21),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(text, style: TextStyle(color: mutedColor(context))),
            ],
          ),
        ),
        if (retry != null)
          IconButton(
            tooltip: MaterialLocalizations.of(
              context,
            ).refreshIndicatorSemanticLabel,
            onPressed: retry,
            icon: const Icon(Icons.refresh),
          ),
      ],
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
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: fg,
                  fontSize: 11.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Mark extends CustomPainter {
  const _Mark();
  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()
      ..color = orange
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 3.2;
    canvas.drawPath(
      Path()
        ..moveTo(1, 15)
        ..lineTo(18, 6)
        ..lineTo(29, 12)
        ..lineTo(12, 21)
        ..close(),
      brush,
    );
    brush.style = PaintingStyle.stroke;
    canvas.drawPath(
      Path()
        ..moveTo(2, 21)
        ..quadraticBezierTo(5, 20, 11, 25)
        ..quadraticBezierTo(13, 27, 17, 24)
        ..lineTo(32, 16),
      brush,
    );
    canvas.drawCircle(const Offset(33, 6), 4, brush);
    canvas.drawLine(const Offset(33, 10), const Offset(33, 12), brush);
  }

  @override
  bool shouldRepaint(_Mark oldDelegate) => false;
}
