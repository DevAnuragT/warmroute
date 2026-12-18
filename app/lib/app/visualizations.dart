import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/api.dart';
import '../core/l10n.dart';
import '../core/preferences.dart';
import 'night.dart';
import 'theme.dart';

const _custodyKeys = ['available', 'reserved', 'inTransit', 'delivered'];
const _custodyColors = [mintGlow, amberGlow, iceGlow, Color(0xffc8e8c8)];

int _quantity(Object? value) => (value is num ? value.toInt() : 0);

/// Actual custody quantities from the latest stock snapshot.
class CustodyBar extends StatelessWidget {
  final Json batch;
  final AppStrings strings;
  const CustodyBar({
    super.key,
    required this.batch,
    this.strings = const AppStrings(AppLanguage.en),
  });

  @override
  Widget build(BuildContext context) {
    final values = _custodyKeys.map((key) => _quantity(batch[key])).toList();
    final sum = values.fold(0, (sum, value) => sum + value);
    final donated = _quantity(batch['donatedQty']);
    final total = math.max(donated, sum);
    final labels = [
      strings.t('Available', 'उपलब्ध'),
      strings.t('Reserved', 'आरक्षित'),
      strings.t('In transit', 'मार्ग में'),
      strings.t('Delivered', 'वितरित'),
    ];
    final dark = isDarkTheme(context);
    final colors = dark
        ? _custodyColors
        : const [
            Color(0xff277052),
            Color(0xffc16b19),
            Color(0xff216b88),
            Color(0xff6c8764),
          ];
    final fractions = values
        .map((value) => total > 0 ? value / total : 0.0)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: TweenAnimationBuilder<List<double>>(
            tween: _FractionsTween(end: fractions),
            duration: reliefMotion(context, 600),
            curve: Curves.easeOutCubic,
            builder: (context, frame, _) => ExcludeSemantics(
              child: SizedBox(
                height: 14,
                child: CustomPaint(
                  painter: _CustodyPainter(frame, colors, borderColor(context)),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 20,
          runSpacing: 10,
          children: [
            for (var i = 0; i < values.length; i++)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    batch[_custodyKeys[i]]?.toString() ?? '—',
                    style: Theme.of(
                      context,
                    ).textTheme.headlineMedium?.copyWith(color: colors[i]),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: colors[i],
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        labels[i],
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _FractionsTween extends Tween<List<double>> {
  _FractionsTween({required List<double> end})
    : super(begin: List.filled(end.length, 0), end: end);
  @override
  List<double> lerp(double t) => [
    for (var i = 0; i < end!.length; i++) begin![i] + (end![i] - begin![i]) * t,
  ];
}

class _CustodyPainter extends CustomPainter {
  final List<double> fractions;
  final List<Color> colors;
  final Color track;
  const _CustodyPainter(this.fractions, this.colors, this.track);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = track;
    canvas.drawRect(Offset.zero & size, paint);
    var x = 0.0;
    for (var i = 0; i < fractions.length; i++) {
      final width = size.width * fractions[i].clamp(0.0, 1.0);
      canvas.drawRect(
        Rect.fromLTWH(x, 0, width, size.height),
        paint..color = colors[i],
      );
      x += width;
    }
  }

  @override
  bool shouldRepaint(_CustodyPainter oldDelegate) =>
      oldDelegate.fractions != fractions ||
      oldDelegate.colors != colors ||
      oldDelegate.track != track;
}

/// A schematic of the saved mission's cargo allocation. Every number comes
/// from the mission, including when allocation falls outside a shelter stop.
class Redistribution extends StatelessWidget {
  final Json mission;
  final AppStrings strings;
  final String Function(Object?)? shelterName;

  const Redistribution({
    super.key,
    required this.mission,
    this.strings = const AppStrings(AppLanguage.en),
    this.shelterName,
  });

  String _name(Object? id) {
    if (shelterName != null) return shelterName!(id);
    for (final location
        in (mission['locations'] as List? ?? const []).whereType<Json>()) {
      if (location['shelterId'] == id) {
        return location['name']?.toString() ?? id.toString();
      }
    }
    return id.toString();
  }

  @override
  Widget build(BuildContext context) {
    final stops = (mission['stops'] as List? ?? const []).whereType<Json>();
    final initial = _quantity(mission['initialQty']);
    final reserved = mission['status'] == 'RESERVED';
    final cancelled = mission['status'] == 'CANCELLED';
    final remaining = reserved ? initial : _quantity(mission['remainingCargo']);
    final delivered = _quantity(mission['deliveredQty']);
    final returned = _quantity(mission['returnedQty']);
    final unassigned = _quantity(mission['unassignedQty']);
    final change = mission['planChange'] is Json
        ? mission['planChange'] as Json
        : null;
    final destinations = [
      if (cancelled)
        _Allocation(
          strings.t('Reservation released', 'आरक्षण जारी किया गया'),
          initial,
          mintGlow,
          ReliefIcon.hub,
        ),
      for (final stop in stops)
        if (_quantity(stop['remainingQty']) > 0)
          _Allocation(
            _name(stop['shelterId']),
            _quantity(stop['remainingQty']),
            iceGlow,
            ReliefIcon.shelter,
          ),
      if (unassigned > 0)
        _Allocation(
          strings.t('Unassigned', 'अनावंटित'),
          unassigned,
          amberGlow,
          ReliefIcon.van,
        ),
      if (delivered > 0)
        _Allocation(
          strings.t('Delivered', 'वितरित'),
          delivered,
          mintGlow,
          ReliefIcon.shelter,
        ),
      if (returned > 0)
        _Allocation(
          strings.t('Returned', 'वापस'),
          returned,
          amberGlow,
          ReliefIcon.hub,
        ),
    ];
    final balanced =
        destinations.fold(0, (sum, part) => sum + part.qty) == initial &&
        remaining + delivered + returned + (cancelled ? initial : 0) == initial;
    final units = strings.hi
        ? strings.enumLabel(mission['itemType'])
        : switch (mission['itemType']) {
            'BLANKET' => initial == 1 ? 'blanket' : 'blankets',
            'JACKET' => initial == 1 ? 'jacket' : 'jackets',
            _ => strings.enumLabel(mission['itemType']),
          };
    final textTheme = Theme.of(context).textTheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: midnight,
        border: Border.all(color: const Color(0xff30584b)),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              change != null
                  ? strings.t('Revised delivery plan', 'संशोधित वितरण योजना')
                  : strings.t('Cargo allocation', 'सामग्री आवंटन'),
              style: textTheme.titleLarge?.copyWith(color: ivory),
            ),
            if (change != null)
              Text(
                strings.t(
                  'Plan v${change['previousVersion']} → v${mission['planVersion']}',
                  'योजना v${change['previousVersion']} → v${mission['planVersion']}',
                ),
                style: textTheme.bodySmall?.copyWith(color: iceGlow),
              ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ReliefArt(
                  mission['itemType'] == 'BLANKET'
                      ? ReliefIcon.blankets
                      : ReliefIcon.van,
                  size: 74,
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$initial $units',
                        style: textTheme.headlineMedium?.copyWith(color: ivory),
                      ),
                      Text(
                        reserved
                            ? strings.t('Reserved cargo', 'आरक्षित सामग्री')
                            : strings.t('Original cargo', 'मूल सामग्री'),
                        style: textTheme.bodySmall?.copyWith(color: ivory),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (destinations.isNotEmpty) ...[
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = math.min(
                    destinations.length,
                    constraints.maxWidth >= 470
                        ? 3
                        : constraints.maxWidth >= 225
                        ? 2
                        : 1,
                  );
                  final width =
                      (constraints.maxWidth - 8 * (columns - 1)) / columns;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TweenAnimationBuilder<double>(
                        key: ValueKey(
                          '${mission['missionId']}:${mission['planVersion']}',
                        ),
                        tween: Tween(begin: 0, end: 1),
                        duration: reliefMotion(context, 660),
                        curve: Curves.easeOutCubic,
                        builder: (context, progress, _) => CustomPaint(
                          painter: _BranchPainter(columns, progress),
                          child: const SizedBox(height: 35),
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          for (var i = 0; i < destinations.length; i++)
                            SizedBox(
                              width: width,
                              child: _AllocationTile(destinations[i], i),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ],
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  balanced ? Icons.check_circle : Icons.warning_amber,
                  color: balanced ? mintGlow : amberGlow,
                  size: 17,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    balanced
                        ? strings.t(
                            'Cargo accounted for · $initial',
                            'सामग्री का हिसाब · $initial',
                          )
                        : strings.t(
                            'Cargo totals differ',
                            'सामग्री की मात्रा में अंतर',
                          ),
                    style: textTheme.titleSmall?.copyWith(
                      color: balanced ? mintGlow : amberGlow,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Allocation {
  final String name;
  final int qty;
  final Color color;
  final ReliefIcon icon;
  const _Allocation(this.name, this.qty, this.color, this.icon);
}

class _AllocationTile extends StatelessWidget {
  final _Allocation part;
  final int index;
  const _AllocationTile(this.part, this.index);
  @override
  Widget build(BuildContext context) {
    final color = index % 2 == 1 && part.color == iceGlow
        ? mintGlow
        : part.color;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        border: Border.all(color: color.withValues(alpha: .45)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ReliefArt(part.icon, size: 44),
            AnimatedSwitcher(
              duration: reliefMotion(context),
              child: Text(
                '${part.qty}',
                key: ValueKey(part.qty),
                style: Theme.of(
                  context,
                ).textTheme.headlineMedium?.copyWith(color: color),
              ),
            ),
            Text(
              part.name,
              textAlign: TextAlign.center,
              style: const TextStyle(color: ivory, fontSize: 12, height: 1.2),
            ),
          ],
        ),
      ),
    );
  }
}

class _BranchPainter extends CustomPainter {
  final int count;
  final double progress;
  const _BranchPainter(this.count, this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final branches = math.min(3, count);
    final middle = size.width / 2;
    for (var i = 0; i < branches; i++) {
      final target = (i + .5) * size.width / branches;
      final route = Path()
        ..moveTo(middle, 0)
        ..cubicTo(
          middle,
          size.height * .7,
          target,
          size.height * .2,
          target,
          size.height,
        );
      final color = i % 2 == 0 ? iceGlow : mintGlow;
      final metric = route.computeMetrics().first;
      final paint = Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(metric.extractPath(0, metric.length * progress), paint);
      if (progress > .95) {
        canvas.drawPath(
          Path()
            ..moveTo(target - 4, size.height - 5)
            ..lineTo(target, size.height)
            ..lineTo(target + 4, size.height - 5),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BranchPainter oldDelegate) =>
      oldDelegate.count != count || oldDelegate.progress != progress;
}
