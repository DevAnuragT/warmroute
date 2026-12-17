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
        PageHeading(
          eyebrow: s.volunteerWorkspace,
          title: s.nearbyMissions,
          subtitle: s.nearbyMissionsSub,
        ),
        const SizedBox(height: 20),
        const WeatherContextBanner(),
        const VolunteerSummary(),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            DropdownButton<String>(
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
                DropdownMenuItem(value: 'LOW', child: Text(s.enumLabel('LOW'))),
              ],
              onChanged: (v) => setState(() => urgency = v == '' ? null : v),
            ),
          ],
        ),
        CatalogView(
          path: '/offers${query.isEmpty ? '' : '?$query'}',
          builder: (context, rows) {
            if (rows.isEmpty) {
              return StatePanel(
                icon: Icons.inventory_2_outlined,
                title: s.t('No available missions', 'कोई मिशन उपलब्ध नहीं'),
                text: s.t(
                  'Check back as bundles and shelter needs change.',
                  'बंडल और आश्रय आवश्यकताएँ बदलने पर पुनः जांचें।',
                ),
              );
            }
            return Column(
              children: [
                for (final offer in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: OfferCard(offer: offer),
                  ),
              ],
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
    final snap = state.valueOrNull;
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
          StatePanel(
            icon: Icons.cloud_off_outlined,
            title: data != null ? s.offlineReadOnly : 'Summary unavailable',
            text: data == null
                ? state.error.toString()
                : '${s.cachedSnapshotLabel} · ${data['updatedAt'] ?? ''}',
            retry: () => ref.invalidate(resourceProvider('/dashboard')),
          ),
        if (data == null && !state.hasError) const LinearProgressIndicator(),
        if (data != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Relief network',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Text(
                    '$uncovered uncovered items · ${data['operatingShelters']} operating shelters',
                  ),
                  Text(
                    state.hasError
                        ? 'Stale snapshot · ${data['updatedAt']}'
                        : 'Updated · ${data['updatedAt']}',
                    style: TextStyle(color: mutedColor(context), fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          for (final m in missions)
            Card(
              child: ListTile(
                leading: Icon(
                  m['planChange'] != null &&
                          m['planVersion'] != m['acknowledgedVersion']
                      ? Icons.warning_amber
                      : Icons.route_outlined,
                  color: primaryAccent(context),
                ),
                title: Text(
                  m['planChange'] != null &&
                          m['planVersion'] != m['acknowledgedVersion']
                      ? 'Mission plan updated · v${m['planVersion']}'
                      : 'Active mission',
                ),
                subtitle: Text(
                  "${m['initialQty']} ${label(m['itemType'])}s · ${label(m['status'])}",
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: state.hasError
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${offer['quantity']} ${s.enumLabel(offer['itemType'])}${s.hi ? '' : 's'}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                StatusChip(
                  '${s.enumLabel(offer['urgency'])} ${s.t('urgency', 'प्राथमिकता')}',
                  icon: Icons.flag_outlined,
                  warning: offer['urgency'] == 'HIGH',
                ),
              ],
            ),
            const SizedBox(height: 12),
            LocationLine(
              icon: Icons.location_on_outlined,
              caption: s.t('Pickup', 'पिकअप'),
              name: point['name']?.toString() ?? '',
            ),
            const SizedBox(height: 8),
            LocationLine(
              icon: Icons.volunteer_activism_outlined,
              caption: s.t('Shelter', 'आश्रय'),
              name: shelter['name']?.toString() ?? '',
            ),
            if (offer['distanceKm'] is num || offer['routeDistanceKm'] is num)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  [
                    if (offer['distanceKm'] is num)
                      '${(offer['distanceKm'] as num).toStringAsFixed(1)} km ${s.t('estimated distance', 'अनुमानित दूरी')}',
                    if (offer['routeDistanceKm'] is num)
                      '${(offer['routeDistanceKm'] as num).toStringAsFixed(1)} km ${s.routeLeg}',
                  ].join(' · '),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => context.go(
                    '/volunteer/offer/${Uri.encodeComponent(offer['bundleId'].toString())}?shelterId=${Uri.encodeQueryComponent(shelter['shelterId'].toString())}',
                    extra: offer,
                  ),
                  icon: const Icon(Icons.arrow_forward),
                  label: Text(s.viewMission),
                ),
                TextButton.icon(
                  onPressed: () => openExternalMaps(
                    originLat: toDouble(point['lat']),
                    originLng: toDouble(point['lng']),
                    destLat: toDouble(shelter['lat']),
                    destLng: toDouble(shelter['lng']),
                    query:
                        "${shelter['name'] ?? ''} ${shelter['address'] ?? ''}",
                  ),
                  icon: const Icon(Icons.directions_outlined, size: 18),
                  label: Text(s.directions),
                ),
              ],
            ),
          ],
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
    final result = await runAction(
      context,
      ref,
      title: 'Claim mission',
      path: '/missions/claim',
      description:
          "Reserve ${offer['quantity']} ${label(offer['itemType'])}s from ${offer['point']['name']} for ${offer['shelter']['name']}?",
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
    final value = ref.watch(catalogProvider('/offers'));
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
            label: const Text('Back to missions'),
          ),
        ),
        const PageHeading(
          eyebrow: 'Volunteer workspace',
          title: 'Mission preview',
          subtitle: 'Review the pickup and shelter before reserving.',
        ),
        const SizedBox(height: 20),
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
                    "${offer['quantity']} ${label(offer['itemType'])}s",
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  StatusChip(
                    "${label(offer['urgency'])} urgency",
                    icon: Icons.flag_outlined,
                    warning: offer['urgency'] == 'HIGH',
                  ),
                  const SizedBox(height: 16),
                  LocationLine(
                    icon: Icons.location_on_outlined,
                    caption: 'Pickup',
                    name:
                        "${offer['point']['name']} · ${offer['point']['address']}",
                  ),
                  const SizedBox(height: 12),
                  LocationLine(
                    icon: Icons.volunteer_activism_outlined,
                    caption: 'Destination',
                    name:
                        "${offer['shelter']['name']} · ${offer['shelter']['address']}",
                  ),
                  const SizedBox(height: 12),
                  Text("Uncovered need: ${offer['uncoveredNeed']}"),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: value.isLoading ? null : () => claim(offer!),
            child: const Text('Claim mission'),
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
