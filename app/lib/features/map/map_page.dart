import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../app/night.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../../core/l10n.dart';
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
  final double? lat, lng;
  final int? quantity;
  final bool urgent;
  const _MapPin({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.isPoint,
    this.lat,
    this.lng,
    this.quantity,
    this.urgent = false,
  });

  Color get color => isPoint
      ? amberGlow
      : urgent
      ? const Color(0xffff947f)
      : mintGlow;
}

class _RouteEdge {
  final String from, to;
  final int quantity;
  final bool active, inTransit;
  const _RouteEdge(
    this.from,
    this.to,
    this.quantity, {
    this.active = false,
    this.inTransit = false,
  });
}

List<Json> _rows(Object? rows) =>
    (rows as List? ?? const []).whereType<Json>().toList();

int _sum(List<Json> rows, String key) => rows.fold<int>(
  0,
  (total, row) => total + ((row[key] as num?)?.toInt() ?? 0),
);

class _NetworkData {
  final List<_MapPin> pins;
  final List<_RouteEdge> edges;
  const _NetworkData(this.pins, this.edges);

  factory _NetworkData.build(
    List<Json> points,
    List<Json> shelters,
    List<Json> offers,
    Json dashboard, {
    required bool coordinator,
  }) {
    final locations = <String, Json>{};
    for (final p in points) {
      locations['pt:${p['pointId']}'] = p;
    }
    for (final sh in shelters) {
      locations['sh:${sh['shelterId']}'] = sh;
    }
    for (final offer in offers) {
      if (offer['point'] case final Json point) {
        locations.putIfAbsent('pt:${point['pointId']}', () => point);
      }
      if (offer['shelter'] case final Json shelter) {
        locations.putIfAbsent('sh:${shelter['shelterId']}', () => shelter);
      }
    }
    final stock = _rows(dashboard['stockByPoint']);
    final demands = _rows(dashboard['demand']);
    for (final row in stock) {
      locations.putIfAbsent('pt:${row['pointId']}', () => row);
    }
    for (final row in demands.where((row) => row['open'] != false)) {
      locations.putIfAbsent('sh:${row['shelterId']}', () => row);
    }
    final pins = <_MapPin>[];
    for (final entry in locations.entries) {
      final row = entry.value;
      final isPoint = entry.key.startsWith('pt:');
      final id = entry.key.substring(3);
      final localDemand = demands
          .where((d) => d['shelterId'].toString() == id)
          .toList();
      final shelterDemand = localDemand.isEmpty
          ? _rows(row['demands'])
          : localDemand;
      final stockRows = stock
          .where((p) => p['pointId'].toString() == id)
          .toList();
      final proposed = <String, Json>{
        for (final offer in offers)
          if ((offer['point'] as Json?)?['pointId']?.toString() == id)
            offer['bundleId'].toString(): offer,
      }.values.toList();
      final offerNeeds = <String, Json>{
        for (final offer in offers)
          if ((offer['shelter'] as Json?)?['shelterId']?.toString() == id)
            offer['itemType'].toString(): offer,
      }.values.toList();
      final needRows = shelterDemand.isEmpty ? offerNeeds : shelterDemand;
      pins.add(
        _MapPin(
          id: entry.key,
          title: (row['name'] ?? id).toString(),
          subtitle: (row['address'] ?? '').toString(),
          isPoint: isPoint,
          lat: toDouble(row['lat']),
          lng: toDouble(row['lng']),
          quantity: isPoint
              ? coordinator
                    ? stockRows.isEmpty
                          ? null
                          : _sum(stockRows, 'available')
                    : proposed.isEmpty
                    ? null
                    : _sum(proposed, 'quantity')
              : needRows.isEmpty
              ? null
              : _sum(needRows, 'uncoveredNeed'),
          urgent:
              !isPoint &&
              needRows.any(
                (d) => d['urgency'] == 'HIGH' && _sum([d], 'uncoveredNeed') > 0,
              ),
        ),
      );
    }
    pins.sort((a, b) => a.id.compareTo(b.id));
    final active = <_RouteEdge>[];
    for (final mission in _rows(dashboard['activeMissions'])) {
      for (final stop in _rows(mission['stops'])) {
        final quantity = _sum([stop], 'remainingQty');
        if (quantity > 0) {
          active.add(
            _RouteEdge(
              'pt:${mission['pointId']}',
              'sh:${stop['shelterId']}',
              quantity,
              active: true,
              inTransit: mission['status'] == 'IN_TRANSIT',
            ),
          );
        }
      }
    }
    final proposed = <String, List<Json>>{};
    for (final offer in offers) {
      final from = 'pt:${(offer['point'] as Json?)?['pointId']}';
      final to = 'sh:${(offer['shelter'] as Json?)?['shelterId']}';
      proposed.putIfAbsent('$from|$to', () => []).add(offer);
    }
    return _NetworkData(pins, [
      for (final entry in proposed.entries)
        if (!active.any((e) => '${e.from}|${e.to}' == entry.key))
          _RouteEdge(
            entry.key.split('|').first,
            entry.key.split('|').last,
            _sum(entry.value, 'quantity'),
          ),
      ...active,
    ]);
  }
}

class VolunteerMapPage extends ConsumerStatefulWidget {
  const VolunteerMapPage({super.key});
  @override
  ConsumerState<VolunteerMapPage> createState() => _VolunteerMapPageState();
}

class _VolunteerMapPageState extends ConsumerState<VolunteerMapPage> {
  String refId = 'none';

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
    final routes = ref.watch(catalogProvider(offerPath));
    final readOnly = routes.hasError || (routes.valueOrNull?.stale ?? false);
    final pointsSnap = ref.watch(catalogProvider('/collection-points'));
    final sheltersSnap = ref.watch(catalogProvider('/shelters'));
    final points = pointsSnap.valueOrNull?.items ?? const <Json>[];
    final shelters = sheltersSnap.valueOrNull?.items ?? const <Json>[];

    final dashboard = ref.watch(resourceProvider('/dashboard'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.hi ? 'मार्ग और दूरी' : s.networkMap,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 6),
        CatalogView(
          filters: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${s.referenceOrigin}:',
                style: TextStyle(color: mutedColor(context)),
              ),
              DropdownButton<String>(
                style: Theme.of(context).textTheme.titleSmall,
                underline: const SizedBox.shrink(),
                value: refId,
                items: [
                  for (final r in _referencePoints)
                    DropdownMenuItem(
                      value: r.id,
                      child: Text(
                        r.id == 'none'
                            ? s.t(r.label, 'केवल मार्ग की दूरी')
                            : r.label,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => refId = v ?? 'none'),
              ),
            ],
          ),
          onRefresh: () {
            ref.invalidate(catalogProvider('/collection-points'));
            ref.invalidate(catalogProvider('/shelters'));
            ref.invalidate(resourceProvider('/dashboard'));
          },
          path: offerPath,
          builder: (context, offers) {
            final data = _NetworkData.build(
              points,
              shelters,
              offers,
              dashboard.valueOrNull?.data ?? const {},
              coordinator: false,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (data.pins.isNotEmpty) ...[
                  _NetworkCanvasCard(
                    data: data,
                    readOnly:
                        readOnly ||
                        pointsSnap.hasError ||
                        sheltersSnap.hasError ||
                        dashboard.hasError ||
                        (pointsSnap.valueOrNull?.stale ?? false) ||
                        (sheltersSnap.valueOrNull?.stale ?? false) ||
                        (dashboard.valueOrNull?.stale ?? false),
                    coordinator: false,
                  ),
                  const SizedBox(height: 16),
                ],
                Text(
                  s.t('Active routes', 'सक्रिय मार्ग'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (data.pins.every((p) => p.lat == null || p.lng == null) &&
                    offers.isNotEmpty)
                  Text(
                    s.t(
                      'Addresses only · No map coordinates',
                      'केवल पते उपलब्ध हैं',
                    ),
                    style: TextStyle(color: mutedColor(context), fontSize: 13),
                  ),
                const SizedBox(height: 8),
                if (offers.isEmpty)
                  Text(
                    s.t('No active routes', 'कोई सक्रिय मार्ग नहीं'),
                    style: TextStyle(color: mutedColor(context)),
                  ),
                for (final o in offers)
                  _OfferProximityTile(offer: o, readOnly: readOnly),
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
                    readOnly: readOnly,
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
                    readOnly: readOnly,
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

/// Shared schematic network for coordinator operations.
class CoordinatorMap extends ConsumerWidget {
  const CoordinatorMap({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final points = ref.watch(catalogProvider('/collection-points'));
    final shelters = ref.watch(catalogProvider('/shelters'));
    final dashboard = ref.watch(resourceProvider('/dashboard'));
    final s = ref.watch(preferencesProvider).strings;
    final data = _NetworkData.build(
      points.valueOrNull?.items ?? const [],
      shelters.valueOrNull?.items ?? const [],
      const [],
      dashboard.valueOrNull?.data ?? const {},
      coordinator: true,
    );
    final offline =
        [points, shelters, dashboard].any((r) => r.hasError) ||
        (points.valueOrNull?.stale ?? false) ||
        (shelters.valueOrNull?.stale ?? false) ||
        (dashboard.valueOrNull?.stale ?? false);
    return _NetworkCanvasCard(
      coordinator: true,
      data: data,
      readOnly: offline,
      loading: [points, shelters, dashboard].any((r) => r.isLoading),
      onRefresh: () {
        ref.invalidate(catalogProvider('/collection-points'));
        ref.invalidate(catalogProvider('/shelters'));
        ref.invalidate(resourceProvider('/dashboard'));
      },
      title: s.t('Relief network', 'राहत नेटवर्क'),
    );
  }
}

class _NetworkCanvasCard extends ConsumerStatefulWidget {
  final _NetworkData data;
  final bool coordinator, readOnly, loading;
  final VoidCallback? onRefresh;
  final String? title;

  const _NetworkCanvasCard({
    required this.data,
    required this.coordinator,
    required this.readOnly,
    this.loading = false,
    this.onRefresh,
    this.title,
  });

  @override
  ConsumerState<_NetworkCanvasCard> createState() => _NetworkCanvasCardState();
}

class _NetworkCanvasCardState extends ConsumerState<_NetworkCanvasCard> {
  final TransformationController _transform = TransformationController();
  String? _selectedId;
  String? _focusedId;

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _zoom(double factor) {
    final scale = (_transform.value.getMaxScaleOnAxis() * factor).clamp(
      1.0,
      3.0,
    );
    _transform.value = Matrix4.identity()..scaleByDouble(scale, scale, 1, 1);
  }

  void _select(_MapPin pin) {
    setState(() => _selectedId = pin.id);
    final s = ref.read(preferencesProvider).strings;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: ivory,
      builder: (context) {
        return Theme(
          data: warmTheme(),
          child: Builder(
            builder: (context) => SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        ReliefArt(
                          pin.isPoint ? ReliefIcon.hub : ReliefIcon.shelter,
                          size: 64,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pin.title,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              if (pin.subtitle.isNotEmpty) Text(pin.subtitle),
                              if (pin.quantity != null)
                                Text(
                                  _quantityLabel(pin, s),
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (pin.urgent)
                      Text(
                        s.t('High need', 'अत्यधिक आवश्यकता'),
                        style: const TextStyle(
                          color: Color(0xffa33f23),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    const SizedBox(height: 12),
                    if (!widget.readOnly)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.directions_outlined),
                        label: Text(s.openInMaps),
                        onPressed: () => openExternalMaps(
                          destLat: pin.lat,
                          destLng: pin.lng,
                          query: '${pin.title} ${pin.subtitle}',
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ).whenComplete(() {
      if (mounted) setState(() => _selectedId = null);
    });
  }

  String _quantityLabel(_MapPin pin, AppStrings s) {
    if (pin.quantity == null) {
      return pin.isPoint ? s.t('Pickup', 'पिकअप') : s.t('Shelter', 'आश्रय');
    }
    return pin.isPoint
        ? '${pin.quantity} ${widget.coordinator ? s.t('available', 'उपलब्ध') : s.t('offered', 'प्रस्तावित')}'
        : '${pin.quantity} ${s.t('needed', 'ज़रूरत')}';
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(preferencesProvider).strings;
    final pins = widget.data.pins;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Container(
        color: midnight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title ?? s.t('Relief network', 'राहत नेटवर्क'),
                          style: const TextStyle(
                            color: ivory,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          s.t(
                            'Schematic routes · No live GPS',
                            'सांकेतिक मार्ग · लाइव GPS नहीं',
                          ),
                          style: const TextStyle(color: iceGlow, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onRefresh != null)
                    IconButton(
                      tooltip: s.t('Refresh network', 'नेटवर्क ताज़ा करें'),
                      onPressed: widget.onRefresh,
                      color: ivory,
                      icon: const Icon(Icons.refresh),
                    ),
                ],
              ),
            ),
            if (widget.readOnly)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                child: Text(
                  s.t(
                    'Network data may be out of date',
                    'नेटवर्क डेटा पुराना हो सकता है',
                  ),
                  style: const TextStyle(color: amberGlow, fontSize: 12),
                ),
              ),
            SizedBox(
              height: widget.coordinator
                  ? 430
                  : (MediaQuery.sizeOf(context).height * .60).clamp(440, 630),
              child: LayoutBuilder(
                builder: (context, box) {
                  final view = Size(box.maxWidth, box.maxHeight);
                  final size = Size(
                    math.max(260.0, view.width),
                    pins.length > 3
                        ? math.max(view.height, pins.length * 132.0 + 40)
                        : view.height,
                  );
                  final hubs = pins.where((p) => p.isPoint).toList();
                  final shelters = pins.where((p) => !p.isPoint).toList();
                  final locations = <String, Offset>{};
                  for (final (i, p) in hubs.indexed) {
                    locations[p.id] = Offset(
                      size.width * .21,
                      size.height *
                          (.25 + .49 * i / math.max(1, hubs.length - 1)),
                    );
                  }
                  for (final (i, p) in shelters.indexed) {
                    locations[p.id] = Offset(
                      size.width * (i.isEven ? .76 : .66),
                      size.height *
                          (.45 + .42 * i / math.max(1, shelters.length - 1)),
                    );
                  }
                  if (pins.length > 3) {
                    final ordered = [...hubs, ...shelters];
                    for (final (i, pin) in ordered.indexed) {
                      locations[pin.id] = Offset(
                        size.width *
                            (pin.isPoint
                                ? .23
                                : i.isEven
                                ? .72
                                : .55),
                        100 + i * 132.0,
                      );
                    }
                  }
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      InteractiveViewer(
                        transformationController: _transform,
                        constrained: false,
                        minScale: 1,
                        maxScale: 3,
                        child: SizedBox.fromSize(
                          size: size,
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: Image.asset(
                                  'assets/night/map.png',
                                  fit: BoxFit.cover,
                                  excludeFromSemantics: true,
                                ),
                              ),
                              Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: midnight.withValues(alpha: .50),
                                  ),
                                ),
                              ),
                              Positioned.fill(
                                child: TweenAnimationBuilder<double>(
                                  key: ValueKey(
                                    widget.data.edges
                                        .map(
                                          (e) =>
                                              '${e.from}:${e.to}:${e.quantity}:${e.active}',
                                        )
                                        .join(';'),
                                  ),
                                  duration: reliefMotion(context, 650),
                                  tween: Tween(begin: 0, end: 1),
                                  curve: Curves.easeOutCubic,
                                  builder: (context, progress, child) =>
                                      CustomPaint(
                                        painter: _NetworkRoutes(
                                          widget.data.edges,
                                          locations,
                                          _selectedId,
                                          progress,
                                        ),
                                      ),
                                ),
                              ),
                              for (final source
                                  in widget.data.edges
                                      .where(
                                        (edge) =>
                                            edge.inTransit &&
                                            locations.containsKey(edge.from) &&
                                            locations.containsKey(edge.to),
                                      )
                                      .map((edge) => edge.from)
                                      .toSet())
                                Positioned(
                                  left:
                                      locations[source]!.dx +
                                      size.width * .14 -
                                      23,
                                  top:
                                      locations[source]!.dy +
                                      (pins.length > 3
                                          ? 58
                                          : size.height * .20) -
                                      24,
                                  child: Tooltip(
                                    message: s.t(
                                      'In-transit cargo on assigned routes',
                                      'निर्धारित मार्गों पर परिवहन में सामग्री',
                                    ),
                                    child: Column(
                                      children: [
                                        const ReliefArt(
                                          ReliefIcon.van,
                                          size: 46,
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: midnight,
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Text(
                                            '${widget.data.edges.where((e) => e.from == source && e.inTransit).fold<int>(0, (sum, e) => sum + e.quantity)} ${s.t('units', 'इकाइयाँ')}',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              color: iceGlow,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              for (final pin in pins)
                                _marker(pin, locations[pin.id]!, size, s),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Column(
                          children: [
                            _MapTool(
                              tooltip: s.t('Zoom in', 'बड़ा करें'),
                              icon: Icons.add,
                              onPressed: () => _zoom(1.25),
                            ),
                            const SizedBox(height: 4),
                            _MapTool(
                              tooltip: s.t('Zoom out', 'छोटा करें'),
                              icon: Icons.remove,
                              onPressed: () => _zoom(.8),
                            ),
                            const SizedBox(height: 4),
                            _MapTool(
                              tooltip: s.t('Reset map', 'मानचित्र रीसेट करें'),
                              icon: Icons.center_focus_strong,
                              onPressed: () =>
                                  _transform.value = Matrix4.identity(),
                            ),
                          ],
                        ),
                      ),
                      if (pins.isEmpty)
                        Center(
                          child: Container(
                            margin: const EdgeInsets.all(32),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: midnight,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              widget.loading
                                  ? s.t(
                                      'Loading network…',
                                      'नेटवर्क लोड हो रहा है…',
                                    )
                                  : s.t(
                                      'No network locations available',
                                      'नेटवर्क स्थान उपलब्ध नहीं हैं',
                                    ),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: ivory),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 9, 14, 12),
              child: Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  _LegendDot(
                    color: amberGlow,
                    label: s.t('Collection point', 'संग्रह केंद्र'),
                  ),
                  _LegendDot(
                    color: mintGlow,
                    label: s.t('Open shelter', 'खुला आश्रय'),
                  ),
                  _LegendDot(
                    color: const Color(0xffff947f),
                    label: s.t('High need', 'अत्यधिक आवश्यकता'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _marker(_MapPin pin, Offset anchor, Size size, AppStrings s) {
    final selected = pin.id == _selectedId;
    final focused = pin.id == _focusedId;
    final width = math.min(size.width * .47, 144.0);
    final iconLeft = anchor.dx - 30;
    final labelLeft =
        (anchor.dx +
                (pin.isPoint
                    ? 10
                    : anchor.dy > size.height * .7
                    ? 8
                    : -width + 20))
            .clamp(4.0, size.width - width - 4);
    final left = math.min(iconLeft, labelLeft);
    final right = math.max(iconLeft + 60, labelLeft + width);
    return Positioned(
      left: left,
      top: anchor.dy - 94,
      width: right - left,
      height: 124,
      child: Semantics(
        button: true,
        label: '${pin.title}, ${_quantityLabel(pin, s)}',
        child: InkWell(
          onTap: () => _select(pin),
          focusColor: pin.color.withValues(alpha: .22),
          onFocusChange: (hasFocus) {
            if (hasFocus) {
              setState(() => _focusedId = pin.id);
            } else if (_focusedId == pin.id) {
              setState(() => _focusedId = null);
            }
          },
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            children: [
              Positioned(
                left: labelLeft - left,
                top: 0,
                child: Container(
                  width: width,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: midnight.withValues(alpha: .96),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: focused
                          ? ivory
                          : pin.color.withValues(alpha: selected ? 1 : .65),
                      width: focused
                          ? 3
                          : selected
                          ? 2
                          : 1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: pin.color.withValues(alpha: .12),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.0,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pin.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: ivory,
                            fontSize: 12,
                            height: 1.1,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _quantityLabel(pin, s),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: pin.color,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: iconLeft - left,
                top: 64,
                width: 60,
                height: 60,
                child: Container(
                  decoration: BoxDecoration(
                    boxShadow: [
                      BoxShadow(
                        color: pin.color.withValues(alpha: .24),
                        blurRadius: 22,
                        spreadRadius: 2,
                      ),
                    ],
                    shape: BoxShape.circle,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (pin.urgent)
                        TweenAnimationBuilder<double>(
                          key: ValueKey(pin.quantity),
                          duration: reliefMotion(context, 1200),
                          tween: Tween(begin: 0, end: 1),
                          builder: (context, t, _) => Transform.scale(
                            scale: 1 + .20 * math.sin(t * math.pi),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: pin.color.withValues(alpha: .74),
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ReliefArt(
                        pin.isPoint ? ReliefIcon.hub : ReliefIcon.shelter,
                        size: 60,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MapTool extends StatelessWidget {
  const _MapTool({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => Material(
    color: midnight.withValues(alpha: .9),
    borderRadius: BorderRadius.circular(9),
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      color: ivory,
      icon: Icon(icon, size: 20),
    ),
  );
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
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 5),
      Text(label, style: const TextStyle(color: ivory, fontSize: 11)),
    ],
  );
}

class _NetworkRoutes extends CustomPainter {
  final List<_RouteEdge> edges;
  final Map<String, Offset> positions;
  final String? selectedId;
  final double progress;

  _NetworkRoutes(this.edges, this.positions, this.selectedId, this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    for (final edge in edges) {
      final from = positions[edge.from], to = positions[edge.to];
      if (from == null || to == null) continue;
      final highlighted =
          selectedId == null ||
          selectedId == edge.from ||
          selectedId == edge.to;
      final branch = Offset(
        from.dx + size.width * .24,
        from.dy + (positions.length > 3 ? 66 : size.height * .24),
      );
      final path = Path()
        ..moveTo(from.dx, from.dy)
        ..quadraticBezierTo(from.dx - 12, branch.dy - 26, branch.dx, branch.dy)
        ..cubicTo(
          branch.dx + 34,
          branch.dy + 24,
          to.dx - 45,
          to.dy + 12,
          to.dx,
          to.dy,
        );
      final color = edge.active ? amberGlow : mintGlow;
      final line = Paint()
        ..color = color.withValues(alpha: highlighted ? .92 : .26)
        ..strokeWidth = highlighted ? 2.8 : 1.6
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      for (final metric in path.computeMetrics()) {
        final length = metric.length * progress;
        final visible = metric.extractPath(0, length);
        canvas.drawPath(
          visible,
          Paint()
            ..color = color.withValues(alpha: .20)
            ..strokeWidth = 10
            ..style = PaintingStyle.stroke
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
        if (edge.active) {
          canvas.drawPath(visible, line);
        } else {
          for (var start = 0.0; start < length; start += 10) {
            canvas.drawPath(
              metric.extractPath(start, math.min(start + 5, length)),
              line,
            );
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _NetworkRoutes old) => true;
}

class _OfferProximityTile extends ConsumerWidget {
  final Json offer;
  final bool readOnly;
  const _OfferProximityTile({required this.offer, required this.readOnly});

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
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  "${offer['quantity']} ${s.enumLabel(offer['itemType'])}${s.hi ? '' : 's'}",
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  "${s.enumLabel(offer['urgency'])} ${s.t('urgency', 'प्राथमिकता')}",
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: primaryAccent(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            for (final pickup in [true, false])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Icon(
                      pickup ? Icons.trip_origin : Icons.location_on_outlined,
                      size: 17,
                      color: pickup
                          ? const Color(0xffdb882d)
                          : primaryAccent(context),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        (pickup ? p['name'] : sh['name'])?.toString() ?? '–',
                      ),
                    ),
                  ],
                ),
              ),
            if (pickupKm != null || routeKm != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 26),
                child: Text(
                  [
                    if (pickupKm != null)
                      "${pickupKm.toStringAsFixed(1)} km ${s.t('to pickup', 'पिकअप तक')}",
                    if (routeKm != null)
                      "${routeKm.toStringAsFixed(1)} km ${s.routeLeg}",
                  ].join(' · '),
                  style: TextStyle(color: mutedColor(context), fontSize: 13),
                ),
              ),
            if (!readOnly) ...[
              const SizedBox(height: 4),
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
                  FilledButton(
                    onPressed: () => context.go(
                      '/volunteer/offer/${Uri.encodeComponent(offer['bundleId'].toString())}?shelterId=${Uri.encodeQueryComponent(sh['shelterId'].toString())}',
                      extra: offer,
                    ),
                    child: Text(s.viewMission),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DirectoryLocationTile extends ConsumerWidget {
  final String title, subtitle, kindLabel;
  final bool readOnly;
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
    required this.readOnly,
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
        trailing: readOnly
            ? null
            : IconButton(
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
