import 'package:flutter/material.dart';

const amberGlow = Color(0xffffb355),
    mintGlow = Color(0xff88e8af),
    iceGlow = Color(0xff87dafa),
    ivory = Color(0xfffff4e2),
    midnight = Color(0xff041d17);
Duration reliefMotion(BuildContext context, [int ms = 360]) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: ms);

enum ReliefIcon { blankets, hub, shelter, van }

class ReliefArt extends StatelessWidget {
  const ReliefArt(this.icon, {super.key, this.size = 56});
  final ReliefIcon icon;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: ClipRect(
      child: OverflowBox(
        maxWidth: size * 2,
        maxHeight: size * 2,
        alignment: const [
          Alignment.topLeft,
          Alignment.topRight,
          Alignment.bottomLeft,
          Alignment.bottomRight,
        ][icon.index],
        child: Image.asset(
          'assets/night/icons.png',
          width: size * 2,
          height: size * 2,
          fit: BoxFit.fill,
          excludeFromSemantics: true,
        ),
      ),
    ),
  );
}

class NightScene extends StatelessWidget {
  final Widget child;
  const NightScene({super.key, required this.child});
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(18),
    child: Stack(
      children: [
        Positioned.fill(
          child: Image.asset(
            'assets/night/delhi.png',
            fit: BoxFit.cover,
            alignment: const Alignment(.4, 0),
            excludeFromSemantics: true,
          ),
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [midnight.withValues(alpha: .75), Colors.transparent],
              ),
            ),
          ),
        ),
        DefaultTextStyle.merge(
          style: const TextStyle(color: ivory),
          child: child,
        ),
      ],
    ),
  );
}
