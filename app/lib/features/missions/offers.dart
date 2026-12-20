import '../../app/night.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/async_view.dart';
import '../../app/actions.dart';
import '../../app/theme.dart';
import '../../app/weather_card.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../../core/preferences.dart';
import '../map/external_maps.dart';

String label(Object? value) => (value ?? '')
    .toString()
    .toLowerCase()
    .replaceFirstMapped(RegExp(r'^.'), (m) => m.group(0)!.toUpperCase());

class OffersPage extends ConsumerStatefulWidget {
  const OffersPage({super.key});
  @override
  ConsumerState<OffersPage> createState() => _OffersPageState();
}

class _OffersPageState extends ConsumerState<OffersPage> {
  String? item;
  String? urgency;
  @override
  Widget build(BuildContext context) {
    final s = ref.watch(preferencesProvider).strings;
    final query = Uri(
      queryParameters: {'itemType': ?item, 'urgency': ?urgency},
    ).query;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NightScene(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              18,
              16,
              MediaQuery.sizeOf(context).width >= 720 ? 180 : 94,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.volunteerWorkspace,
                  style: const TextStyle(
                    color: amberGlow,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  s.t('Delhi winter relief', 'दिल्ली शीतकालीन राहत'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 22,
                    color: ivory,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        const VolunteerSummary(),
        FilledButton.icon(
          onPressed: () => context.go('/volunteer/map'),
          icon: const Icon(Icons.near_me_outlined),
          label: Text(s.t('View network map', 'नेटवर्क मानचित्र देखें')),
        ),
        const WeatherContextBanner(),
        const SizedBox(height: 12),
        Text(s.nearbyMissions, style: Theme.of(context).textTheme.titleLarge),
        CatalogView(
          onRefresh: () => ref.invalidate(resourceProvider('/dashboard')),
          filters: Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              DropdownButton<String>(
                style: Theme.of(context).textTheme.titleSmall,
                underline: const SizedBox.shrink(),
                hint: Text(s.allItems),
                value: item,
                items: [
                  DropdownMenuItem(value: '', child: Text(s.allItems)),
                  DropdownMenuItem(value: 'BLANKET', child: Text(s.blankets)),
                  DropdownMenuItem(value: 'JACKET', child: Text(s.jackets)),
                ],
                onChanged: (v) => setState(() => item = v == '' ? null : v),
              ),
              DropdownButton<String>(
                style: Theme.of(context).textTheme.titleSmall,
                underline: const SizedBox.shrink(),
                hint: Text(s.allUrgency),
                value: urgency,
                items: [
                  DropdownMenuItem(value: '', child: Text(s.allUrgency)),
                  DropdownMenuItem(
                    value: 'HIGH',
                    child: Text(s.enumLabel('HIGH')),
                  ),
                  DropdownMenuItem(
                    value: 'MEDIUM',
                    child: Text(s.enumLabel('MEDIUM')),
                  ),
                  DropdownMenuItem(
                    value: 'LOW',
                    child: Text(s.enumLabel('LOW')),
                  ),
                ],
                onChanged: (v) => setState(() => urgency = v == '' ? null : v),
              ),
            ],
          ),
          path: '/offers${query.isEmpty ? '' : '?$query'}',
          paginated: true,
          builder: (context, rows) {
            if (rows.isEmpty) {
              final dashboard = ref.watch(resourceProvider('/dashboard'));
              final data = dashboard.valueOrNull?.data;
              final demands = (data?['demand'] as List? ?? const [])
                  .whereType<Json>();
              final covered =
                  query.isEmpty &&
                  data != null &&
                  demands.isNotEmpty &&
                  !dashboard.hasError &&
                  dashboard.valueOrNull?.stale == false &&
                  demands.every(
                    (row) => (row['uncoveredNeed'] as num? ?? 0) == 0,
                  );
              return Column(
                children: [
                  StatePanel(
                    icon: covered
                        ? Icons.check_circle_outline
                        : Icons.inventory_2_outlined,
                    title: covered
                        ? s.t('Network demand covered', 'नेटवर्क की मांग पूरी')
                        : s.t('No available missions', 'कोई मिशन उपलब्ध नहीं'),
                    text: covered
                        ? s.t(
                            'All reported needs are covered. New pickups will appear here when shelters need supplies.',
                            'सभी दर्ज ज़रूरतों की व्यवस्था हो गई है। नई मांग आने पर पिकअप यहाँ दिखेंगे।',
                          )
                        : s.t(
                            'No pickups match right now. Offers appear as bundles and shelter needs change.',
                            'अभी कोई पिकअप उपलब्ध नहीं है। बंडल और आश्रय की मांग बदलने पर मिशन दिखेंगे।',
                          ),
                  ),
                  TextButton(
                    onPressed: () => context.go('/volunteer/map'),
                    child: Text(
                      s.t('See network status', 'नेटवर्क की स्थिति देखें'),
                    ),
                  ),
                ],
              );
            }
            return LayoutBuilder(
              builder: (context, box) {
                final columns = box.maxWidth >= 990
                    ? 3
                    : box.maxWidth >= 720
                    ? 2
                    : 1;
                return Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    for (final offer in rows)
                      SizedBox(
                        width: (box.maxWidth - 12 * (columns - 1)) / columns,
                        child: OfferCard(offer: offer),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class VolunteerSummary extends ConsumerWidget {
  const VolunteerSummary({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(resourceProvider('/dashboard'));
    final error = state.error is ApiFailure ? state.error as ApiFailure : null;
    final snap = error != null && error.status >= 400 && error.status < 500
        ? null
        : state.valueOrNull;
    final data = snap?.data;
    final offline = state.hasError || (snap?.stale ?? false);
    final s = ref.watch(preferencesProvider).strings;
    final missions = (data?['activeMissions'] as List? ?? const [])
        .whereType<Json>()
        .toList();
    final demand = (data?['demand'] as List? ?? const []).whereType<Json>();
    final uncovered = demand.fold<int>(
      0,
      (sum, d) => sum + (d['uncoveredNeed'] as int? ?? 0),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offline)
          ReadStatus(
            updated: snap?.updated,
            failure: error ?? snap?.failure,
            busy: state.isLoading,
            refresh: () => ref.invalidate(resourceProvider('/dashboard')),
          ),
        if (data == null && !state.hasError) const LinearProgressIndicator(),
        if (data != null) ...[
          Row(
            children: [
              for (final entry in [
                (
                  ReliefIcon.blankets,
                  uncovered,
                  s.t('items needed', 'वस्तुओं की ज़रूरत'),
                ),
                (
                  ReliefIcon.shelter,
                  data['operatingShelters'] ?? '–',
                  s.t('open shelters', 'सक्रिय आश्रय'),
                ),
              ])
                Expanded(
                  child: Row(
                    children: [
                      ReliefArt(entry.$1, size: 46),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.$2.toString(),
                              style: Theme.of(context).textTheme.headlineLarge,
                            ),
                            Text(
                              entry.$3,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          for (final m in missions)
            Card(
              child: ListTile(
                leading: const ReliefArt(ReliefIcon.van, size: 46),
                title: Text(
                  m['planChange'] != null &&
                          m['planVersion'] != m['acknowledgedVersion']
                      ? "${s.planUpdated} · v${m['planVersion']}"
                      : s.t('Active mission', 'सक्रिय मिशन'),
                ),
                subtitle: Text(
                  "${m['initialQty']} ${s.enumLabel(m['itemType'])}${s.hi ? '' : 's'} · ${s.enumLabel(m['status'])}",
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: offline
                    ? null
                    : () => context.go(
                        '/volunteer/missions/${Uri.encodeComponent(m['missionId'].toString())}',
                      ),
              ),
            ),
        ],
      ],
    );
  }
}

class OfferCard extends ConsumerWidget {
  final Json offer;
  const OfferCard({super.key, required this.offer});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    final point = offer['point'] as Json? ?? {};
    final shelter = offer['shelter'] as Json? ?? {};
    void view() => context.go(
      '/volunteer/offer/${Uri.encodeComponent(offer['bundleId'].toString())}?shelterId=${Uri.encodeQueryComponent(shelter['shelterId'].toString())}',
      extra: offer,
    );
    return Theme(
      data: warmTheme(),
      child: Builder(
        builder: (context) => Card(
          color: ivory,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: view,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (offer['itemType'] == 'BLANKET')
                        const ReliefArt(ReliefIcon.blankets, size: 38),
                      Text(
                        "${offer['quantity']} ${s.enumLabel(offer['itemType'])}${s.hi ? '' : 's'}",
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      StatusChip(
                        "${s.enumLabel(offer['urgency'])} ${s.t('urgency', 'प्राथमिकता')}",
                        icon: Icons.flag_outlined,
                        warning: offer['urgency'] == 'HIGH',
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  for (final pickup in [true, false])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Icon(
                            pickup
                                ? Icons.trip_origin
                                : Icons.location_on_outlined,
                            size: 15,
                            color: pickup
                                ? const Color(0xffdb882d)
                                : primaryAccent(context),
                            semanticLabel: pickup
                                ? s.t('Pickup', 'पिकअप')
                                : s.t('Shelter', 'आश्रय'),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              (pickup ? point : shelter)['name']?.toString() ??
                                  '',
                              style: TextStyle(
                                fontSize: 13,
                                color: inkColor(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (offer['distanceKm'] is num ||
                      offer['routeDistanceKm'] is num)
                    Text(
                      [
                        if (offer['distanceKm'] is num)
                          "${(offer['distanceKm'] as num).toStringAsFixed(1)} km ${s.t('to pickup', 'पिकअप तक')}",
                        if (offer['routeDistanceKm'] is num)
                          "${(offer['routeDistanceKm'] as num).toStringAsFixed(1)} km ${s.routeLeg}",
                      ].join(' · '),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                s.viewMission,
                                style: TextStyle(
                                  color: primaryAccent(context),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 15,
                              color: primaryAccent(context),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: s.directions,
                        onPressed: () => openExternalMaps(
                          originLat: toDouble(point['lat']),
                          originLng: toDouble(point['lng']),
                          destLat: toDouble(shelter['lat']),
                          destLng: toDouble(shelter['lng']),
                          query:
                              "${shelter['name'] ?? ''} ${shelter['address'] ?? ''}",
                        ),
                        icon: const Icon(Icons.directions_outlined),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LocationLine extends StatelessWidget {
  final IconData icon;
  final String caption;
  final String name;
  const LocationLine({
    super.key,
    required this.icon,
    required this.caption,
    required this.name,
  });
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, color: primaryAccent(context), size: 22),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              caption,
              style: TextStyle(color: mutedColor(context), fontSize: 12),
            ),
            Text(
              name,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: inkColor(context),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class OfferDetail extends ConsumerStatefulWidget {
  final String bundleId;
  final String? shelterId;
  final Json? initial;
  const OfferDetail({
    super.key,
    required this.bundleId,
    this.shelterId,
    this.initial,
  });
  @override
  ConsumerState<OfferDetail> createState() => _OfferDetailState();
}

class _OfferDetailState extends ConsumerState<OfferDetail> {
  Future<void> claim(Json offer) async {
    final s = ref.read(preferencesProvider).strings;
    final result = await runAction(
      context,
      ref,
      title: s.claimMission,
      path: '/missions/claim',
      description: s.hi
          ? "${offer['point']['name']} से ${offer['shelter']['name']} के लिए ${offer['quantity']} ${s.enumLabel(offer['itemType'])} आरक्षित करें?"
          : "Reserve ${offer['quantity']} ${s.enumLabel(offer['itemType'])}${s.hi ? '' : 's'} from ${offer['point']['name']} for ${offer['shelter']['name']}?",
      base: {
        'pointId': offer['point']['pointId'],
        'bundleId': offer['bundleId'],
        'shelterId': offer['shelter']['shelterId'],
        'expectedBundleVersion': offer['bundleVersion'],
      },
    );
    if (result != null && mounted) {
      context.go(
        '/volunteer/missions/${Uri.encodeComponent(result['missionId'].toString())}',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(preferencesProvider).strings;
    final value = ref.watch(catalogProvider('/offers'));
    final stale = value.valueOrNull?.stale ?? false;
    final rows = value.valueOrNull?.items;
    Json? offer;
    if (rows != null) {
      for (final row in rows) {
        if (row['bundleId'] == widget.bundleId &&
            (widget.shelterId == null ||
                row['shelter']['shelterId'] == widget.shelterId)) {
          offer = row;
          break;
        }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => context.go('/volunteer/home'),
            icon: const Icon(Icons.arrow_back),
            label: Text(s.t('Back to missions', 'मिशनों पर वापस जाएँ')),
          ),
        ),
        PageHeading(
          eyebrow: s.volunteerWorkspace,
          title: s.t('Mission preview', 'मिशन का विवरण'),
          subtitle: s.t(
            'Review the pickup and shelter before reserving.',
            'आरक्षण से पहले पिकअप और आश्रय जाँचें।',
          ),
        ),
        const SizedBox(height: 20),
        if (stale)
          ReadStatus(
            updated: value.valueOrNull?.updated,
            busy: value.isLoading,
            refresh: () => ref.invalidate(catalogProvider('/offers')),
          ),
        if (value.isLoading && rows == null)
          const Center(child: CircularProgressIndicator())
        else if (value.hasError)
          StatePanel(
            icon: Icons.cloud_off_outlined,
            title: 'Unable to verify availability',
            text: 'Refresh before claiming this bundle.',
            retry: () => ref.invalidate(catalogProvider('/offers')),
          )
        else if (offer == null)
          const StatePanel(
            icon: Icons.info_outline,
            title: 'Offer unavailable',
            text:
                'This bundle is no longer available. Browse current missions.',
          )
        else ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "${offer['quantity']} ${s.enumLabel(offer['itemType'])}${s.hi ? '' : 's'}",
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  StatusChip(
                    "${s.enumLabel(offer['urgency'])} ${s.t('urgency', 'प्राथमिकता')}",
                    icon: Icons.flag_outlined,
                    warning: offer['urgency'] == 'HIGH',
                  ),
                  const SizedBox(height: 16),
                  LocationLine(
                    icon: Icons.location_on_outlined,
                    caption: s.t('Pickup', 'पिकअप'),
                    name:
                        "${offer['point']['name']} · ${offer['point']['address']}",
                  ),
                  const SizedBox(height: 12),
                  LocationLine(
                    icon: Icons.volunteer_activism_outlined,
                    caption: s.t('Destination', 'गंतव्य'),
                    name:
                        "${offer['shelter']['name']} · ${offer['shelter']['address']}",
                  ),
                  const SizedBox(height: 12),
                  Text(
                    "${s.t('Uncovered need', 'बाकी ज़रूरत')} · ${offer['uncoveredNeed']}",
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: value.isLoading || stale ? null : () => claim(offer!),
            child: Text(s.claimMission),
          ),
        ],
      ],
    );
  }
}

class MissionsPage extends StatelessWidget {
  final Json? claimed;
  const MissionsPage({super.key, this.claimed});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const PageHeading(
        eyebrow: 'Volunteer workspace',
        title: 'My missions',
        subtitle: 'Review your active and previous deliveries.',
      ),
      const SizedBox(height: 20),
      if (claimed != null)
        Card(
          child: ListTile(
            leading: Icon(
              Icons.check_circle_outline,
              color: primaryAccent(context),
            ),
            title: Text(
              '${claimed!['initialQty']} ${label(claimed!['itemType'])}s reserved',
            ),
            subtitle: Text(
              'Mission ${claimed!['missionId']} · ${label(claimed!['status'])}',
            ),
          ),
        ),
      CatalogView(
        path: '/missions',
        builder: (context, rows) => rows.isEmpty
            ? const StatePanel(
                icon: Icons.route_outlined,
                title: 'No missions yet',
                text: 'Browse available missions to get started.',
              )
            : Column(
                children: [
                  for (final row in rows)
                    Card(
                      child: ListTile(
                        title: Text(
                          '${row['initialQty']} ${label(row['itemType'])}s',
                        ),
                        subtitle: Text(
                          '${row['missionId']} · ${label(row['status'])}',
                        ),
                      ),
                    ),
                ],
              ),
      ),
      OutlinedButton(
        onPressed: () => context.go('/volunteer/home'),
        child: const Text('Browse missions'),
      ),
    ],
  );
}
