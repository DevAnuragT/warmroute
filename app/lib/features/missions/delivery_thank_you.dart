import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../app/night.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/l10n.dart';

/// Displays a celebration dialog with an animated bowing thank-you character
/// when a shelter handover completes a delivery mission.
Future<void> showDeliveryThankYouDialog(
  BuildContext context,
  Json mission,
  AppStrings s, {
  Json? receipt,
}) => showDialog<void>(
  context: context,
  builder: (dialogContext) =>
      _DeliveryThankYouDialog(mission: mission, receipt: receipt, s: s),
);

class _DeliveryThankYouDialog extends StatelessWidget {
  final Json mission;
  final Json? receipt;
  final AppStrings s;
  const _DeliveryThankYouDialog({
    required this.mission,
    this.receipt,
    required this.s,
  });

  @override
  Widget build(BuildContext context) {
    final delivered = (mission['deliveredQty'] as num?)?.toInt() ?? 0;
    final actual = (receipt?['actualQty'] as num?)?.toInt() ?? 0;
    final qty = delivered > 0
        ? delivered
        : actual > 0
        ? actual
        : (mission['initialQty'] ?? 0);
    final item = s.enumLabel(mission['itemType']?.toString());
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ThankYouBowScene(size: 148),
            const SizedBox(height: 14),
            StatusChip(
              s.t('Delivery complete', 'वितरण पूरा हुआ'),
              icon: Icons.verified_outlined,
            ),
            const SizedBox(height: 10),
            Text(
              s.t(
                'Thank you for delivering warmth!',
                'गर्माहट पहुँचाने के लिए धन्यवाद!',
              ),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            Text(
              s.t(
                '$qty ${item.toLowerCase()}${qty == 1 ? '' : 's'} received safely at the shelter.',
                '$qty $item आश्रय स्थल पर सुरक्षित रूप से प्राप्त हुए।',
              ),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.check),
          label: Text(s.t('Done', 'पूर्ण')),
        ),
      ],
    );
  }
}

/// Compact inline thank-you celebration shown on completed mission details.
class DeliveryThankYouBanner extends StatelessWidget {
  final Json mission;
  final AppStrings strings;
  const DeliveryThankYouBanner({
    super.key,
    required this.mission,
    required this.strings,
  });

  @override
  Widget build(BuildContext context) {
    final qty = mission['deliveredQty'] ?? mission['initialQty'] ?? 0;
    final item = strings.enumLabel(mission['itemType']?.toString());
    final dark = isDarkTheme(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: dark
              ? [const Color(0xff123c31), const Color(0xff0b2921)]
              : [const Color(0xfffff8ea), const Color(0xffeaf4ee)],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: dark
              ? amberGlow.withValues(alpha: 0.45)
              : forest.withValues(alpha: 0.22),
        ),
      ),
      child: Row(
        children: [
          const ThankYouBowScene(size: 84),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusChip(
                  strings.t('Mission completed', 'मिशन पूरा हुआ'),
                  icon: Icons.verified_outlined,
                ),
                const SizedBox(height: 6),
                Text(
                  strings.t(
                    'Thank you for every warm handoff!',
                    'हर मदद के लिए धन्यवाद!',
                  ),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 3),
                Text(
                  strings.t(
                    '$qty ${item.toLowerCase()}${qty == 1 ? '' : 's'} delivered safely.',
                    '$qty $item सुरक्षित रूप से पहुँचाए गए।',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Animated vector character bowing gracefully with palms joined in gratitude.
class ThankYouBowScene extends StatefulWidget {
  final double size;
  const ThankYouBowScene({super.key, this.size = 140});

  @override
  State<ThankYouBowScene> createState() => _ThankYouBowSceneState();
}

class _ThankYouBowSceneState extends State<ThankYouBowScene>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final dark = isDarkTheme(context);
    return SizedBox.square(
      dimension: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final raw = reduceMotion ? 0.5 : _controller.value;
          final bow = _bowCurve(raw);
          final sparkle = reduceMotion ? 0.6 : raw;
          return CustomPaint(
            painter: _BowCharacterPainter(
              bow: bow,
              sparklePhase: sparkle,
              dark: dark,
            ),
          );
        },
      ),
    );
  }
}

double _bowCurve(double t) {
  // Perform two graceful bows (0->1->0, 0->1->0.18 gentle grateful rest).
  if (t < 0.5) {
    final p = t / 0.5;
    if (p < 0.36) return Curves.easeInOutCubic.transform(p / 0.36);
    if (p < 0.64) return 1.0;
    return 1.0 - Curves.easeInOutCubic.transform((p - 0.64) / 0.36);
  }
  final p = (t - 0.5) / 0.5;
  if (p < 0.36) return Curves.easeInOutCubic.transform(p / 0.36);
  if (p < 0.64) return 1.0;
  return 1.0 - 0.82 * Curves.easeInOutCubic.transform((p - 0.64) / 0.36);
}

class _BowCharacterPainter extends CustomPainter {
  final double bow;
  final double sparklePhase;
  final bool dark;
  const _BowCharacterPainter({
    required this.bow,
    required this.sparklePhase,
    required this.dark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final cx = s * 0.5;
    final hipY = s * 0.74;

    // Warm circular lantern halo behind the character.
    final haloRadius = s * (0.42 + bow * 0.04);
    final haloPaint = Paint()
      ..shader =
          RadialGradient(
            colors: [
              amberGlow.withValues(alpha: dark ? 0.28 : 0.34),
              mintGlow.withValues(alpha: dark ? 0.08 : 0.12),
              Colors.transparent,
            ],
            stops: const [0.0, 0.58, 1.0],
          ).createShader(
            Rect.fromCircle(center: Offset(cx, s * 0.46), radius: haloRadius),
          );
    canvas.drawCircle(Offset(cx, s * 0.46), haloRadius, haloPaint);

    // Subtle rising 4-point sparkles during the bow.
    _drawSparkle(
      canvas,
      Offset(s * 0.22, s * (0.28 - 0.05 * math.sin(sparklePhase * math.pi))),
      s * (0.045 + 0.02 * bow),
      amberGlow.withValues(alpha: 0.75 + 0.25 * bow),
    );
    _drawSparkle(
      canvas,
      Offset(
        s * 0.79,
        s * (0.24 - 0.04 * math.cos(sparklePhase * math.pi * 2)),
      ),
      s * (0.04 + 0.02 * bow),
      mintGlow.withValues(alpha: 0.65 + 0.3 * bow),
    );
    _drawSparkle(
      canvas,
      Offset(s * 0.72, s * (0.14 - 0.03 * math.sin(sparklePhase * math.pi))),
      s * 0.03,
      amberGlow.withValues(alpha: 0.5 + 0.35 * bow),
    );

    // Grounded contact shadow.
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx + s * 0.02 * bow, s * 0.89),
        width: s * (0.36 + 0.05 * bow),
        height: s * 0.075,
      ),
      Paint()..color = midnight.withValues(alpha: dark ? 0.45 : 0.16),
    );

    // Stable lower tunic / standing base.
    final basePath = RRect.fromRectAndCorners(
      Rect.fromCenter(
        center: Offset(cx, s * 0.80),
        width: s * 0.25,
        height: s * 0.15,
      ),
      topLeft: Radius.circular(s * 0.05),
      topRight: Radius.circular(s * 0.05),
      bottomLeft: Radius.circular(s * 0.08),
      bottomRight: Radius.circular(s * 0.08),
    );
    canvas.drawRRect(basePath, Paint()..color = const Color(0xff10332b));

    // Pivoting upper body (graceful forward bow from hips).
    canvas.save();
    canvas.translate(cx, hipY);
    canvas.rotate(bow * 0.27);

    // Emerald relief vest / coat.
    final vestRect = RRect.fromRectAndRadius(
      Rect.fromLTRB(-s * 0.15, -s * 0.29, s * 0.15, s * 0.03),
      Radius.circular(s * 0.09),
    );
    canvas.drawRRect(
      vestRect,
      Paint()..color = dark ? const Color(0xff1a5a49) : forest,
    );
    canvas.drawRRect(
      vestRect,
      Paint()
        ..color = mintGlow.withValues(alpha: dark ? 0.45 : 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, s * 0.012),
    );

    // Warm amber scarf draped around collar (signature relief motif).
    final scarf = RRect.fromRectAndRadius(
      Rect.fromLTRB(-s * 0.125, -s * 0.30, s * 0.125, -s * 0.195),
      Radius.circular(s * 0.06),
    );
    canvas.drawRRect(scarf, Paint()..color = amberGlow);
    // Short scarf tail.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(-s * 0.09, -s * 0.24, -s * 0.015, -s * 0.10),
        Radius.circular(s * 0.035),
      ),
      Paint()..color = const Color(0xfff09d38),
    );

    // Curved sleeves bringing hands together in a Namaste thank-you gesture.
    final handsY = -s * (0.145 + 0.045 * bow);
    final sleevePaint = Paint()
      ..color = dark ? const Color(0xff1f6956) : const Color(0xff1c4d43)
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.068
      ..strokeCap = StrokeCap.round;

    final leftArm = Path()
      ..moveTo(-s * 0.125, -s * 0.23)
      ..quadraticBezierTo(-s * 0.17, -s * 0.09, -s * 0.025, handsY + s * 0.02);
    final rightArm = Path()
      ..moveTo(s * 0.125, -s * 0.23)
      ..quadraticBezierTo(s * 0.17, -s * 0.09, s * 0.025, handsY + s * 0.02);
    canvas.drawPath(leftArm, sleevePaint);
    canvas.drawPath(rightArm, sleevePaint);

    // Joined palms (Anjali / Namaste).
    final palmPaint = Paint()..color = const Color(0xffe5ae84);
    final joinedHands = Path()
      ..moveTo(0, handsY - s * 0.06)
      ..quadraticBezierTo(
        s * 0.052,
        handsY - s * 0.01,
        s * 0.032,
        handsY + s * 0.05,
      )
      ..lineTo(-s * 0.032, handsY + s * 0.05)
      ..quadraticBezierTo(-s * 0.052, handsY - s * 0.01, 0, handsY - s * 0.06)
      ..close();
    canvas.drawPath(joinedHands, palmPaint);
    canvas.drawLine(
      Offset(0, handsY - s * 0.048),
      Offset(0, handsY + s * 0.045),
      Paint()
        ..color = const Color(0xffba7d54)
        ..strokeWidth = math.max(1.0, s * 0.01),
    );

    // Head with secondary gentle nod.
    canvas.save();
    canvas.translate(0, -s * 0.305);
    canvas.rotate(bow * 0.16);

    // Neck.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(-s * 0.035, -s * 0.03, s * 0.035, s * 0.04),
        Radius.circular(s * 0.02),
      ),
      Paint()..color = const Color(0xffd7996e),
    );

    final headCenter = Offset(0, -s * 0.125);
    final headRadius = s * 0.128;

    // Hair back & rounded crown.
    canvas.drawCircle(
      Offset(0, headCenter.dy - s * 0.016),
      headRadius * 1.07,
      Paint()..color = const Color(0xff1e2421),
    );

    // Ears.
    canvas.drawCircle(
      Offset(-headRadius * 0.96, headCenter.dy + s * 0.01),
      s * 0.026,
      Paint()..color = const Color(0xffd7996e),
    );
    canvas.drawCircle(
      Offset(headRadius * 0.96, headCenter.dy + s * 0.01),
      s * 0.026,
      Paint()..color = const Color(0xffd7996e),
    );

    // Face.
    canvas.drawCircle(
      headCenter,
      headRadius,
      Paint()..color = const Color(0xffe5ae84),
    );

    // Hair fringe across forehead.
    final hairCap = Path()
      ..addArc(
        Rect.fromCircle(
          center: Offset(0, headCenter.dy - s * 0.008),
          radius: headRadius * 1.04,
        ),
        math.pi * 1.02,
        math.pi * 0.96,
      )
      ..quadraticBezierTo(
        s * 0.03,
        headCenter.dy - headRadius * 0.35,
        -headRadius * 0.98,
        headCenter.dy - s * 0.01,
      )
      ..close();
    canvas.drawPath(hairCap, Paint()..color = const Color(0xff1e2421));

    // Warm cheek blush.
    final blushPaint = Paint()..color = const Color(0x55ff7c6b);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(-s * 0.068, headCenter.dy + s * 0.028),
        width: s * 0.042,
        height: s * 0.024,
      ),
      blushPaint,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(s * 0.068, headCenter.dy + s * 0.028),
        width: s * 0.042,
        height: s * 0.024,
      ),
      blushPaint,
    );

    // Happy curved closed eyes (peaceful grateful expression).
    final featurePaint = Paint()
      ..color = const Color(0xff231f20)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.3, s * 0.015)
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(-s * 0.046, headCenter.dy + s * 0.002),
        width: s * 0.038,
        height: s * 0.026,
      ),
      math.pi * 1.15,
      math.pi * 0.7,
      false,
      featurePaint,
    );
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(s * 0.046, headCenter.dy + s * 0.002),
        width: s * 0.038,
        height: s * 0.026,
      ),
      math.pi * 1.15,
      math.pi * 0.7,
      false,
      featurePaint,
    );

    // Gentle warm smile.
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(0, headCenter.dy + s * 0.042),
        width: s * 0.056,
        height: s * 0.034,
      ),
      math.pi * 0.15,
      math.pi * 0.7,
      false,
      featurePaint,
    );

    canvas.restore(); // head
    canvas.restore(); // torso
  }

  void _drawSparkle(Canvas canvas, Offset c, double r, Color color) {
    final p = Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
      ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
      ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r)
      ..close();
    canvas.drawPath(p, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_BowCharacterPainter old) =>
      old.bow != bow || old.sparklePhase != sparklePhase || old.dark != dark;
}
