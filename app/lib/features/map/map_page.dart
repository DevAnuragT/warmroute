import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../../core/preferences.dart';
import 'external_maps.dart';

class _ReferencePoint {
  final String id, label;
  final double? lat, lng;
  const _ReferencePoint(this.id, this.label, this.lat, this.lng);
}

const _referencePoints = [
  _ReferencePoint('none', 'Route leg only', null, null),
  _ReferencePoint('green-park', 'Green Park Hub', 28.5597, 77.2069),
  _ReferencePoint('hauz-khas', 'Hauz Khas Metro', 28.5433, 77.2067),
  _ReferencePoint('aiims', 'AIIMS Gate', 28.5672, 77.2100),
];

class _MapPin {
  final String id, title, subtitle;
  final bool isPoint;
  final double lat, lng;
  const _MapPin({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.isPoint,
    required this.lat,
    required this.lng,
  });
}

class _RouteEdge {
  final _MapPin from;
  final _MapPin to;
  final double km;
  const _RouteEdge(this.from, this.to, this.km);
}

class VolunteerMapPage extends ConsumerStatefulWidget {
  const VolunteerMapPage({super.key});
  @override
  ConsumerState<VolunteerMapPage> createState() => _VolunteerMapPageState();
}

class _VolunteerMapPageState extends ConsumerState<VolunteerMapPage> {
  String refId = 'none';
  String? selectedId;

  _ReferencePoint get _selectedRef => _referencePoints.firstWhere(
    (r) => r.id == refId,
    orElse: () => _referencePoints.first,
  );

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(preferencesProvider).strings;
    final origin = _selectedRef;
    final offerPath = origin.lat != null && origin.lng != null
        ? '/offers?lat=${origin.lat}&lng=${origin.lng}'
        : '/offers';
    final pointsSnap = ref.watch(catalogProvider('/collection-points'));
    final sheltersSnap = ref.watch(catalogProvider('/shelters'));
    final points = pointsSnap.valueOrNull?.items ?? const <Json>[];
    final shelters = sheltersSnap.valueOrNull?.items ?? const <Json>[];

    final pins = <_MapPin>[];
    final pointById = <String, _MapPin>{};
    final shelterById = <String, _MapPin>{};

    for (final p in points) {
      final lat = toDouble(p['lat']);
      final lng = toDouble(p['lng']);
      if (lat != null && lng != null) {
        final pin = _MapPin(
          id: 'pt:${p['pointId']}',
          title: (p['name'] ?? p['pointId']).toString(),
          subtitle: (p['address'] ?? '').toString(),
          isPoint: true,
          lat: lat,
          lng: lng,
        );
        pins.add(pin);
        pointById[p['pointId'].toString()] = pin;
      }
    }
    for (final sh in shelters) {
      final lat = toDouble(sh['lat']);
      final lng = toDouble(sh['lng']);
      if (lat != null && lng != null) {
        final pin = _MapPin(
          id: 'sh:${sh['shelterId']}',
          title: (sh['name'] ?? sh['shelterId']).toString(),
          subtitle: (sh['address'] ?? '').toString(),
          isPoint: false,
          lat: lat,
          lng: lng,
        );
        pins.add(pin);
        shelterById[sh['shelterId'].toString()] = pin;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          eyebrow: s.volunteerWorkspace,
          title: s.networkMap,
          subtitle: s.networkMapSub,
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${s.referenceOrigin}:',
              style: TextStyle(color: mutedColor(context)),
            ),
            DropdownButton<String>(
              value: refId,
              items: [
                for (final r in _referencePoints)
                  DropdownMenuItem(value: r.id, child: Text(r.label)),
              ],
              onChanged: (v) => setState(() => refId = v ?? 'none'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        CatalogView(
          path: offerPath,
          builder: (context, offers) {
            final edges = <_RouteEdge>[];
            for (final o in offers) {
              final p = o['point'] is Json ? o['point'] as Json : const {};
              final sh = o['shelter'] is Json ? o['shelter'] as Json : const {};
              final from =
                  pointById[p['pointId']?.toString()] ??
                  (toDouble(p['lat']) != null && toDouble(p['lng']) != null
                      ? _MapPin(
                          id: 'pt:${p['pointId']}',
                          title: (p['name'] ?? '').toString(),
                          subtitle: (p['address'] ?? '').toString(),
                          isPoint: true,
                          lat: toDouble(p['lat'])!,
                          lng: toDouble(p['lng'])!,
                        )
                      : null);
              final to =
                  shelterById[sh['shelterId']?.toString()] ??
                  (toDouble(sh['lat']) != null && toDouble(sh['lng']) != null
                      ? _MapPin(
                          id: 'sh:${sh['shelterId']}',
                          title: (sh['name'] ?? '').toString(),
                          subtitle: (sh['address'] ?? '').toString(),
                          isPoint: false,
                          lat: toDouble(sh['lat'])!,
                          lng: toDouble(sh['lng'])!,
                        )
                      : null);
              if (from != null && !pins.any((x) => x.id == from.id)) {
                pins.add(from);
              }
              if (to != null && !pins.any((x) => x.id == to.id)) {
                pins.add(to);
              }
              if (from != null && to != null) {
                final leg =
                    toDouble(o['routeDistanceKm']) ??
                    haversineKm(from.lat, from.lng, to.lat, to.lng);
                edges.add(_RouteEdge(from, to, leg));
              }
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pins.isEmpty)
                  StatePanel(
                    icon: Icons.map_outlined,
                    title: s.t(
                      'Coordinates unavailable — list-first mode active',
                      'निर्देशांक उपलब्ध नहीं — सूची दृश्य सक्रिय',
                    ),
                    text: s.t(
                      'Points and shelters without coordinates still support external map search by address below.',
                      'निर्देशांक के बिना भी पते से बाहरी मानचित्र खोज नीचे उपलब्ध है।',
                    ),
                  )
                else
                  _NetworkCanvasCard(
                    pins: pins,
                    edges: edges,
                    origin: origin.lat != null && origin.lng != null
                        ? origin
                        : null,
                    selectedId: selectedId,
                    onSelect: (id) => setState(() => selectedId = id),
                  ),
                const SizedBox(height: 16),
                Text(
                  s.t(
                    'Active offer routes & proximity',
                    'सक्रिय ऑफ़र मार्ग और दूरी',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (offers.isEmpty)
                  StatePanel(
                    icon: Icons.inventory_2_outlined,
                    title: s.t('No active routes', 'कोई सक्रिय मार्ग नहीं'),
                    text: s.t(
                      'Check collection points and shelters below.',
                      'नीचे संग्रह केंद्र और आश्रय देखें।',
                    ),
                  ),
                for (final o in offers) _OfferProximityTile(offer: o),
                const SizedBox(height: 16),
                Text(
                  s.t(
                    'Collection points & open shelters',
                    'संग्रह केंद्र और खुले आश्रय',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                for (final p in points)
                  _DirectoryLocationTile(
                    title: (p['name'] ?? p['pointId']).toString(),
                    subtitle: (p['address'] ?? '').toString(),
                    kindLabel: s.t('Pickup', 'पिकअप'),
                    isPoint: true,
                    lat: toDouble(p['lat']),
                    lng: toDouble(p['lng']),
                    refOrigin: origin,
                  ),
                for (final sh in shelters)
                  _DirectoryLocationTile(
                    title: (sh['name'] ?? sh['shelterId']).toString(),
                    subtitle: (sh['address'] ?? '').toString(),
                    kindLabel: s.t('Shelter', 'आश्रय'),
                    isPoint: false,
                    lat: toDouble(sh['lat']),
                    lng: toDouble(sh['lng']),
                    refOrigin: origin,
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _NetworkCanvasCard extends ConsumerWidget {
  final List<_MapPin> pins;
  final List<_RouteEdge> edges;
  final _ReferencePoint? origin;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  const _NetworkCanvasCard({
    required this.pins,
    required this.edges,
    required this.origin,
    required this.selectedId,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                _LegendDot(
                  color: const Color(0xFFD97706),
                  label: s.t('Collection point', 'संग्रह केंद्र'),
                ),
                _LegendDot(
                  color: primaryAccent(context),
                  label: s.t('Open shelter', 'खुला आश्रय'),
                ),
                if (origin != null)
                  _LegendDot(color: Colors.blueAccent, label: origin!.label),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              height: 240,
              decoration: BoxDecoration(
                color: isDarkTheme(context)
                    ? const Color(0xFF13221C)
                    : const Color(0xFFF3F6F4),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: borderColor(context)),
              ),
              child: CustomPaint(
                size: Size.infinite,
                painter: _NetworkCanvasPainter(
                  pins: pins,
                  edges: edges,
                  origin: origin,
                  selectedId: selectedId,
                  dark: isDarkTheme(context),
                  shelterColor: primaryAccent(context),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final pin in pins)
                  ChoiceChip(
                    selected: selectedId == pin.id,
                    label: Text(pin.title),
                    onSelected: (_) => onSelect(pin.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot({required this.color, required this.label});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(fontSize: 12)),
    ],
  );
}

class _NetworkCanvasPainter extends CustomPainter {
  final List<_MapPin> pins;
  final List<_RouteEdge> edges;
  final _ReferencePoint? origin;
  final String? selectedId;
  final bool dark;
  final Color shelterColor;
  const _NetworkCanvasPainter({
    required this.pins,
    required this.edges,
    required this.origin,
    required this.selectedId,
    required this.dark,
    required this.shelterColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final allLat = [
      for (final p in pins) p.lat,
      if (origin?.lat != null) origin!.lat!,
    ];
    final allLng = [
      for (final p in pins) p.lng,
      if (origin?.lng != null) origin!.lng!,
    ];
    if (allLat.isEmpty) return;

    var minLat = allLat.reduce(math.min);
    var maxLat = allLat.reduce(math.max);
    var minLng = allLng.reduce(math.min);
    var maxLng = allLng.reduce(math.max);
    if ((maxLat - minLat).abs() < 0.002) {
      minLat -= 0.005;
      maxLat += 0.005;
    }
    if ((maxLng - minLng).abs() < 0.002) {
      minLng -= 0.005;
      maxLng += 0.005;
    }
    const pad = 28.0;
    Offset project(double lat, double lng) {
      final nx = (lng - minLng) / (maxLng - minLng);
      final ny = 1 - (lat - minLat) / (maxLat - minLat);
      return Offset(
        pad + nx * (size.width - pad * 2),
        pad + ny * (size.height - pad * 2),
      );
    }

    // Subtle metric grid.
    final gridPaint = Paint()
      ..color = (dark ? Colors.white : Colors.black).withValues(alpha: 0.07)
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final y = size.height * i / 4;
      final x = size.width * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }

    // Route edges + straight-line km label.
    final edgePaint = Paint()
      ..color = shelterColor.withValues(alpha: 0.65)
      ..strokeWidth = 2;
    for (final e in edges) {
      final p1 = project(e.from.lat, e.from.lng);
      final p2 = project(e.to.lat, e.to.lng);
      canvas.drawLine(p1, p2, edgePaint);
      final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
      final tp = TextPainter(
        text: TextSpan(
          text: '${e.km.toStringAsFixed(1)} km',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: dark ? const Color(0xFFDCE5DF) : const Color(0xFF1F302A),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, mid - Offset(tp.width / 2, tp.height + 2));
    }

    if (origin?.lat != null && origin?.lng != null) {
      final o = project(origin!.lat!, origin!.lng!);
      canvas.drawCircle(o, 7, Paint()..color = Colors.blueAccent);
    }

    for (final pin in pins) {
      final pos = project(pin.lat, pin.lng);
      final selected = selectedId == pin.id;
      final color = pin.isPoint ? const Color(0xFFD97706) : shelterColor;
      if (selected) {
        canvas.drawCircle(
          pos,
          14,
          Paint()..color = color.withValues(alpha: 0.25),
        );
      }
      canvas.drawCircle(pos, 8, Paint()..color = color);
      canvas.drawCircle(
        pos,
        8,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: pin.title.split('·').first.trim(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
            color: dark ? const Color(0xFFF4F5EF) : const Color(0xFF101C18),
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: 140);
      final dx = (pos.dx - tp.width / 2).clamp(4.0, size.width - tp.width - 4);
      final dy = (pos.dy + 11).clamp(4.0, size.height - tp.height - 4);
      tp.paint(canvas, Offset(dx, dy));
    }
  }

  @override
  bool shouldRepaint(covariant _NetworkCanvasPainter old) => true;
}

class _OfferProximityTile extends ConsumerWidget {
  final Json offer;
  const _OfferProximityTile({required this.offer});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    final p = offer['point'] as Json? ?? const {};
    final sh = offer['shelter'] as Json? ?? const {};
    final pLat = toDouble(p['lat']);
    final pLng = toDouble(p['lng']);
    final sLat = toDouble(sh['lat']);
    final sLng = toDouble(sh['lng']);
    final pickupKm = toDouble(offer['distanceKm']);
    final routeKm =
        toDouble(offer['routeDistanceKm']) ??
        (pLat != null && pLng != null && sLat != null && sLng != null
            ? haversineKm(pLat, pLng, sLat, sLng)
            : null);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${offer['quantity']} ${s.enumLabel(offer['itemType'])}${s.hi ? '' : 's'} · ${p['name'] ?? ''} → ${sh['name'] ?? ''}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              [
                if (pickupKm != null)
                  '${pickupKm.toStringAsFixed(1)} km ${s.t('to pickup', 'पिकअप तक')}',
                if (routeKm != null)
                  '${routeKm.toStringAsFixed(1)} km ${s.routeLeg}',
                '${s.enumLabel(offer['urgency'])} ${s.t('urgency', 'प्राथमिकता')}',
              ].join(' · '),
              style: TextStyle(color: mutedColor(context)),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => openExternalMaps(
                    originLat: pLat,
                    originLng: pLng,
                    destLat: sLat,
                    destLng: sLng,
                    query: '${sh['name'] ?? ''} ${sh['address'] ?? ''}',
                  ),
                  icon: const Icon(Icons.directions_outlined, size: 18),
                  label: Text(s.directions),
                ),
                FilledButton.tonal(
                  onPressed: () => context.go(
                    '/volunteer/offer/${Uri.encodeComponent(offer['bundleId'].toString())}?shelterId=${Uri.encodeQueryComponent(sh['shelterId'].toString())}',
                    extra: offer,
                  ),
                  child: Text(s.viewMission),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DirectoryLocationTile extends ConsumerWidget {
  final String title, subtitle, kindLabel;
  final bool isPoint;
  final double? lat, lng;
  final _ReferencePoint refOrigin;
  const _DirectoryLocationTile({
    required this.title,
    required this.subtitle,
    required this.kindLabel,
    required this.isPoint,
    required this.lat,
    required this.lng,
    required this.refOrigin,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    final km =
        refOrigin.lat != null &&
            refOrigin.lng != null &&
            lat != null &&
            lng != null
        ? haversineKm(refOrigin.lat!, refOrigin.lng!, lat!, lng!)
        : null;
    return Card(
      child: ListTile(
        leading: Icon(
          isPoint ? Icons.location_on_outlined : Icons.night_shelter_outlined,
          color: isPoint ? const Color(0xFFD97706) : primaryAccent(context),
        ),
        title: Text('$kindLabel · $title'),
        subtitle: Text(
          '$subtitle${km == null ? '' : ' · ${km.toStringAsFixed(1)} km'}',
        ),
        trailing: IconButton(
          tooltip: s.openInMaps,
          icon: const Icon(Icons.open_in_new),
          onPressed: () => openExternalMaps(
            destLat: lat,
            destLng: lng,
            query: '$title $subtitle',
          ),
        ),
      ),
    );
  }
}
