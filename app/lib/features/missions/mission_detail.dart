import '../../app/visualizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/actions.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../../core/preferences.dart';
import '../auth/session.dart';
import '../map/external_maps.dart';
import 'delivery_thank_you.dart';
import 'handover_qr.dart';
import 'offers.dart';

String missionPath(String id) => '/missions/${Uri.encodeComponent(id)}';
String missionRoute(String role, String id) =>
    '/${role == 'VOLUNTEER'
        ? 'volunteer'
        : role == 'SHELTER_MANAGER'
        ? 'shelter'
        : 'coordinator'}/missions/${Uri.encodeComponent(id)}';

class MissionList extends ConsumerStatefulWidget {
  final String? claimedId;
  final bool initialExceptions;
  const MissionList({
    super.key,
    this.claimedId,
    this.initialExceptions = false,
  });
  @override
  ConsumerState<MissionList> createState() => _MissionListState();
}

class _MissionListState extends ConsumerState<MissionList> {
  bool history = false;
  late bool exceptions = widget.initialExceptions;
  String item = '';
  @override
  Widget build(BuildContext context) {
    final role = ref.watch(sessionProvider).role;
    final s = ref.watch(preferencesProvider).strings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          eyebrow: role == 'VOLUNTEER'
              ? s.volunteerWorkspace
              : role == 'SHELTER_MANAGER'
              ? s.shelterWorkspace
              : s.coordinatorWorkspace,
          title: role == 'VOLUNTEER'
              ? s.myMissions
              : role == 'SHELTER_MANAGER'
              ? s.incomingDeliveries
              : s.navTitle('Missions'),
          subtitle: s.missionsSub,
        ),
        const SizedBox(height: 16),
        if (widget.claimedId != null)
          OutlinedButton.icon(
            onPressed: () => context.go(missionRoute(role, widget.claimedId!)),
            icon: const Icon(Icons.check_circle_outline),
            label: Text(
              s.t(
                'Claim confirmed · View mission',
                'आरक्षण पुष्ट · मिशन देखें',
              ),
            ),
          ),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: false, label: Text(s.active)),
                ButtonSegment(value: true, label: Text(s.history)),
              ],
              selected: {history},
              onSelectionChanged: (s) => setState(() {
                history = s.first;
                exceptions = false;
              }),
            ),
            DropdownButton<String>(
              value: item,
              items: [
                DropdownMenuItem(value: '', child: Text(s.allItems)),
                DropdownMenuItem(value: 'BLANKET', child: Text(s.blankets)),
                DropdownMenuItem(value: 'JACKET', child: Text(s.jackets)),
              ],
              onChanged: (v) => setState(() => item = v ?? ''),
            ),
            if (role == 'COORDINATOR')
              FilterChip(
                label: Text(s.exceptions),
                selected: exceptions,
                onSelected: (v) => setState(() {
                  exceptions = v;
                  history = false;
                }),
              ),
          ],
        ),
        CatalogView(
          path: '/missions${item.isEmpty ? '' : '?itemType=$item'}',
          builder: (context, rows) {
            final assigned =
                ref.read(sessionProvider).profile?['assignedShelterIds']
                    as List? ??
                const [];
            final matching = rows
                .where(
                  (m) =>
                      (m['status'] == 'COMPLETED' ||
                              m['status'] == 'CANCELLED') ==
                          history &&
                      (!exceptions ||
                          m['exception'] != null ||
                          (m['unassignedQty'] ?? 0) > 0 ||
                          (m['pendingReceipts'] as List? ?? const []).any(
                            (p) => p['planVersion'] != m['planVersion'],
                          )),
                )
                .toList();
            final visible = role == 'SHELTER_MANAGER'
                ? matching
                      .where(
                        (m) =>
                            (m['stops'] as List? ?? const []).any(
                              (s) => assigned.contains(s['shelterId']),
                            ) ||
                            (m['pendingReceipts'] as List? ?? const []).any(
                              (s) => assigned.contains(s['shelterId']),
                            ),
                      )
                      .toList()
                : matching;
            if (visible.isEmpty) {
              return StatePanel(
                icon: Icons.route_outlined,
                title: history
                    ? s.t('No past missions', 'कोई पुराना मिशन नहीं')
                    : exceptions
                    ? s.t('No exceptions', 'कोई समस्या नहीं')
                    : role == 'SHELTER_MANAGER'
                    ? s.t('No incoming deliveries', 'कोई डिलीवरी नहीं')
                    : s.t('No active missions', 'कोई सक्रिय मिशन नहीं'),
                text: history
                    ? s.t(
                        'Completed and cancelled missions appear here.',
                        'पूरे और रद्द किए गए मिशन यहाँ दिखेंगे।',
                      )
                    : exceptions
                    ? s.t(
                        'No missions need your attention.',
                        'किसी मिशन में मदद की ज़रूरत नहीं है।',
                      )
                    : role == 'VOLUNTEER'
                    ? s.t(
                        'Choose a pickup to start your first route.',
                        'मार्ग शुरू करने के लिए पिकअप चुनें।',
                      )
                    : s.t(
                        'New reservations will appear here automatically.',
                        'नए आरक्षण यहाँ अपने आप दिखेंगे।',
                      ),
              );
            }
            return Column(
              children: [
                for (final m in visible)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        m['exception'] != null ||
                                (m['planChange'] != null &&
                                    m['planVersion'] !=
                                        m['acknowledgedVersion']) ||
                                (m['unassignedQty'] ?? 0) > 0 ||
                                (m['pendingReceipts'] as List? ?? const []).any(
                                  (p) => p['planVersion'] != m['planVersion'],
                                )
                            ? Icons.warning_amber
                            : Icons.route_outlined,
                        color: primaryAccent(context),
                      ),
                      title: Text(
                        '${m['initialQty']} ${s.enumLabel(m['itemType'])}${s.hi ? '' : 's'}',
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            [
                              s.enumLabel(m['status']),
                              if (m['status'] == 'IN_TRANSIT')
                                "${m['remainingCargo']} ${s.t('remaining', 'शेष')}",
                              m['missionId'],
                            ].join(' · '),
                          ),
                          if (m['planChange'] != null &&
                              m['planVersion'] != m['acknowledgedVersion'])
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: StatusChip(
                                s.planAckRequired,
                                warning: true,
                                icon: Icons.warning_amber,
                              ),
                            ),
                          if (m['exception'] != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: StatusChip(
                                s.coordinatorAttention,
                                warning: true,
                                icon: Icons.warning_amber,
                              ),
                            ),
                        ],
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.go(
                        missionRoute(role, m['missionId'].toString()),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        if (role == 'VOLUNTEER')
          OutlinedButton(
            onPressed: () => context.go('/volunteer/home'),
            child: Text(s.t('Browse missions', 'मिशन खोजें')),
          ),
      ],
    );
  }
}

String _expiryTime(BuildContext context, String raw) {
  final at = DateTime.tryParse(raw)?.toLocal();
  if (at == null) return raw;
  final day = MaterialLocalizations.of(context).formatMediumDate(at);
  return '$day · ${TimeOfDay.fromDateTime(at).format(context)}';
}

class MissionDetail extends ConsumerWidget {
  final String id;
  const MissionDetail({super.key, required this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(sessionProvider).role;
    final str = ref.watch(preferencesProvider).strings;
    final path = missionPath(id);
    final state = ref.watch(resourceProvider(path));
    final snap = state.valueOrNull;
    final m = snap?.data;
    final offline = state.hasError || (snap?.stale ?? false);
    final valid = m != null && !offline && !state.isLoading;
    final version = m?['version'];
    final plan = m?['planVersion'];
    final stops = (m?['stops'] as List? ?? const []).whereType<Json>().toList();
    final pending = (m?['pendingReceipts'] as List? ?? const [])
        .whereType<Json>()
        .toList();
    final receipts = (m?['receipts'] as List? ?? const [])
        .whereType<Json>()
        .toList();
    final locations = (m?['locations'] as List? ?? const [])
        .whereType<Json>()
        .toList();
    Json? locationMeta(Object? id) {
      for (final l in locations) {
        if (l['shelterId'] == id) return l;
      }
      return null;
    }

    String location(Object? id) {
      final l = locationMeta(id);
      if (l != null) return "${l['name']} · ${l['address']}";
      return id.toString();
    }

    final assigned =
        ref.read(sessionProvider).profile?['assignedShelterIds'] as List? ??
        const [];
    Future<Json?> action(
      String title,
      String suffix, {
      Json base = const {},
      List<FieldSpec> fields = const [],
      Json Function(Json)? transform,
    }) => runAction(
      context,
      ref,
      title: title,
      path: '$path/$suffix',
      base: base,
      fields: fields,
      transform: transform,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => context.go(
              role == 'SHELTER_MANAGER'
                  ? '/shelter/incoming'
                  : missionRoute(role, '').replaceFirst(RegExp(r'/$'), ''),
            ),
            icon: const Icon(Icons.arrow_back),
            label: Text(
              str.navTitle(role == 'SHELTER_MANAGER' ? 'Incoming' : 'Missions'),
            ),
          ),
        ),
        PageHeading(
          eyebrow: str.physicalCustody,
          title: str.missionDetail,
          subtitle: str.missionDetailSub,
        ),
        const SizedBox(height: 16),
        if (offline)
          ReadStatus(
            updated: snap?.updated,
            busy: state.isLoading,
            refresh: () => ref.invalidate(resourceProvider(path)),
          ),
        if (m == null && !state.hasError)
          const Center(child: CircularProgressIndicator()),
        if (m != null) ...[
          if (m['planChange'] case final Json change)
            Card(
              color: const Color(0xfffff4e2),
              child: Theme(
                data: warmTheme(),
                child: ExpansionTile(
                  leading: const Icon(Icons.alt_route_rounded, color: forest),
                  title: Text(
                    str.planUpdated,
                    style: const TextStyle(
                      color: ink,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    change['reason']?.toString() ?? '',
                    style: const TextStyle(color: muted),
                  ),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  children: [
                    Text(
                      "${str.t('Previous plan', 'पिछली योजना')} · v${change['previousVersion']}",
                    ),
                    for (final stop
                        in (change['previousStops'] as List? ?? const [])
                            .whereType<Json>())
                      Text(
                        "${location(stop['shelterId'])} · ${stop['remainingQty']}",
                      ),
                    if (change['previousUnassignedQty'] != null)
                      Text(
                        "${str.t('Unassigned previously', 'पहले अनावंटित')} · ${change['previousUnassignedQty']}",
                      ),
                  ],
                ),
              ),
            ),
          if (m['status'] == 'IN_TRANSIT' || m['status'] == 'RESERVED') ...[
            Redistribution(mission: m, strings: str),
            if (role == 'VOLUNTEER' && m['status'] == 'IN_TRANSIT')
              if (m['acknowledgedVersion'] != plan)
                FilledButton(
                  onPressed: !valid
                      ? null
                      : () => action(
                          'Accept updated plan',
                          'acknowledge',
                          base: {'planVersion': plan},
                        ),
                  child: Text(str.acceptUpdatedPlan),
                ),

            const SizedBox(height: 12),
          ],
          if (m['status'] == 'COMPLETED')
            DeliveryThankYouBanner(mission: m, strings: str),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        "${m['initialQty']} ${str.enumLabel(m['itemType'])}${str.hi ? '' : 's'}",
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      StatusChip(
                        str.enumLabel(m['status']),
                        icon: m['status'] == 'IN_TRANSIT'
                            ? Icons.local_shipping_outlined
                            : m['status'] == 'COMPLETED'
                            ? Icons.check_circle_outline
                            : m['status'] == 'RESERVED'
                            ? Icons.schedule
                            : Icons.info_outline,
                      ),
                    ],
                  ),
                  SelectableText(
                    "${str.t('Mission', 'मिशन')} · $id",
                    style: TextStyle(fontSize: 12, color: mutedColor(context)),
                  ),
                  const Divider(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          m['pickupPoint'] is Json
                              ? "Pickup · ${m['pickupPoint']['name']} · ${m['pickupPoint']['address']}"
                              : "Pickup point · ${m['pointId']}",
                        ),
                      ),
                      if (m['pickupPoint'] is Json)
                        IconButton(
                          tooltip: str.openInMaps,
                          icon: const Icon(Icons.directions_outlined),
                          onPressed: () => openExternalMaps(
                            destLat: toDouble(m['pickupPoint']['lat']),
                            destLng: toDouble(m['pickupPoint']['lng']),
                            query:
                                "${m['pickupPoint']['name']} ${m['pickupPoint']['address']}",
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (m['status'] != 'RESERVED')
                    Wrap(
                      spacing: 22,
                      runSpacing: 6,
                      children: [
                        for (final entry in {
                          'remainingCargo': str.t('Remaining', 'शेष'),
                          'deliveredQty': str.t('Delivered', 'वितरित'),
                          'returnedQty': str.t('Returned', 'वापस'),
                        }.entries)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "${m[entry.key] ?? 0}",
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              Text(
                                entry.value,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: mutedColor(context),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  if (m['status'] == 'IN_TRANSIT')
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        m['acknowledgedVersion'] == plan
                            ? str.t(
                                'Plan $plan accepted',
                                'योजना $plan स्वीकृत',
                              )
                            : str.t(
                                'Plan $plan needs review',
                                'योजना $plan की समीक्षा करें',
                              ),
                      ),
                    ),
                  if (m['status'] == 'RESERVED' &&
                      m['expiresAt'] != null &&
                      m['expiresAt'].toString().isNotEmpty)
                    Text(
                      "${str.t('Reservation expires', 'आरक्षण समाप्ति')} · ${_expiryTime(context, m['expiresAt'])}",
                      style: TextStyle(color: mutedColor(context)),
                    ),
                ],
              ),
            ),
          ),
          if (m['exception'] is Json)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const StatusChip(
                      'Coordinator attention',
                      warning: true,
                      icon: Icons.warning_amber,
                    ),
                    Text(label(m['exception']['type']).replaceAll('_', ' ')),
                    Text(m['exception']['notes'].toString()),
                    Text(
                      'Reported by ${m['exception']['reportedBy']} · ${m['exception']['reportedAt']}',
                    ),
                    if (m['exception']['actualQty'] != null)
                      Text(
                        'Observed quantity · ${m['exception']['actualQty']}',
                      ),
                    if (m['exception']['receiptId'] != null)
                      Text('Receipt · ${m['exception']['receiptId']}'),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          Text(
            str.t('Current stops', 'वर्तमान पड़ाव'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          for (final s in stops)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            location(s['shelterId']),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (locationMeta(s['shelterId']) case final Json loc)
                          IconButton(
                            tooltip: str.directions,
                            icon: const Icon(Icons.directions_outlined),
                            onPressed: () => openExternalMaps(
                              originLat: m['pickupPoint'] is Json
                                  ? toDouble(m['pickupPoint']['lat'])
                                  : null,
                              originLng: m['pickupPoint'] is Json
                                  ? toDouble(m['pickupPoint']['lng'])
                                  : null,
                              destLat: toDouble(loc['lat']),
                              destLng: toDouble(loc['lng']),
                              query: "${loc['name']} ${loc['address']}",
                            ),
                          ),
                      ],
                    ),
                    Text(
                      'Remaining ${s['remainingQty']} · Delivered ${s['deliveredQty']}',
                    ),
                    if (role == 'VOLUNTEER' &&
                        m['status'] == 'IN_TRANSIT' &&
                        m['acknowledgedVersion'] == plan &&
                        s['remainingQty'] > 0 &&
                        pending.every((p) => p['planVersion'] == plan) &&
                        !pending.any((p) => p['shelterId'] == s['shelterId']))
                      OutlinedButton(
                        onPressed: !valid
                            ? null
                            : () async {
                                final res = await action(
                                  'Request receipt',
                                  'receipts',
                                  base: {
                                    'stopId': s['stopId'],
                                    'planVersion': plan,
                                  },
                                  fields: [
                                    FieldSpec(
                                      'proposedQty',
                                      'Quantity handed over',
                                      number: true,
                                      initial: '${s['remainingQty']}',
                                    ),
                                  ],
                                  transform: (b) {
                                    if (b['proposedQty'] <= 0 ||
                                        b['proposedQty'] > s['remainingQty']) {
                                      throw const FormatException();
                                    }
                                    return b;
                                  },
                                );
                                if (res != null && context.mounted) {
                                  await showHandoverQrDialog(context, res, str);
                                }
                              },
                        child: Text(str.requestReceipt),
                      ),
                  ],
                ),
              ),
            ),
          if ((m['unassignedQty'] ?? 0) > 0)
            StatusChip(
              "${str.t('Unassigned cargo', 'बिना आवंटन का सामान')} · ${m['unassignedQty']}",
              warning: true,
              icon: Icons.warning_amber,
            ),
          ExpansionTile(
            title: Text(str.t('Receipt history', 'रसीदों का इतिहास')),
            children: [
              CatalogView(
                path: '$path/receipts',
                builder: (context, rows) => rows.isEmpty
                    ? const Text('No receipts recorded.')
                    : Column(
                        children: [
                          for (final r in rows)
                            ListTile(
                              title: Text(
                                '${label(r['status'])} · ${location(r['shelterId'])}',
                              ),
                              subtitle: Text(
                                'Proposed ${r['proposedQty']} · Actual ${r['actualQty'] ?? 'Pending'}'
                                '${r['verificationMethod'] == null ? '' : ' · ${r['verificationMethod']}'}'
                                ' · ${r['receiptId']}',
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
          if (pending.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              str.t('Pending receipts', 'लंबित रसीदें'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            for (final p in pending)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StatusChip(
                        str.t('Awaiting receipt', 'रसीद की प्रतीक्षा'),
                        warning: true,
                        icon: Icons.schedule,
                      ),
                      Text('${location(p['shelterId'])} · ${p['receiptId']}'),
                      if (receipts
                          .where((r) => r['receiptId'] == p['receiptId'])
                          .isNotEmpty)
                        Text(
                          'Proposed quantity · ${receipts.firstWhere((r) => r['receiptId'] == p['receiptId'])['proposedQty']}',
                        ),
                      if (p['planVersion'] != plan)
                        const StatusChip(
                          'Plan changed · coordinator resolution required',
                          warning: true,
                          icon: Icons.warning_amber,
                        ),
                      if ((role == 'VOLUNTEER' || role == 'COORDINATOR') &&
                          p['planVersion'] == plan)
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 4),
                          child: OutlinedButton.icon(
                            onPressed: !valid
                                ? null
                                : () async {
                                    final res = await action(
                                      str.handoverQrTitle,
                                      'receipts/${Uri.encodeComponent(p['receiptId'].toString())}/qr',
                                    );
                                    if (res != null && context.mounted) {
                                      await showHandoverQrDialog(
                                        context,
                                        res,
                                        str,
                                      );
                                    }
                                  },
                            icon: const Icon(Icons.qr_code_2),
                            label: Text(str.showHandoverQr),
                          ),
                        ),
                      if ((role == 'COORDINATOR' ||
                              (role == 'SHELTER_MANAGER' &&
                                  assigned.contains(p['shelterId']))) &&
                          p['planVersion'] == plan)
                        FilledButton(
                          onPressed: !valid
                              ? null
                              : () async {
                                  final res = await action(
                                    'Confirm physical receipt',
                                    'receipts/${Uri.encodeComponent(p['receiptId'].toString())}/confirm',
                                    base: {'planVersion': p['planVersion']},
                                    fields: [
                                      const FieldSpec(
                                        'actualQty',
                                        'Actual quantity received',
                                        number: true,
                                      ),
                                      FieldSpec(
                                        'handoverCode',
                                        str.handoverCodeOptional,
                                        optional: true,
                                      ),
                                    ],
                                    transform: (b) {
                                      final matches = receipts.where(
                                        (r) => r['receiptId'] == p['receiptId'],
                                      );
                                      if (b['actualQty'] <= 0 ||
                                          (matches.isNotEmpty &&
                                              b['actualQty'] >
                                                  matches
                                                      .first['proposedQty'])) {
                                        throw const FormatException();
                                      }
                                      return b;
                                    },
                                  );
                                  final doneMission = res?['mission'];
                                  if (context.mounted &&
                                      doneMission is Json &&
                                      doneMission['status'] == 'COMPLETED') {
                                    await showDeliveryThankYouDialog(
                                      context,
                                      doneMission,
                                      str,
                                      receipt: res?['receipt'] is Json
                                          ? res!['receipt'] as Json
                                          : null,
                                    );
                                  }
                                },
                          child: Text(str.confirmReceipt),
                        ),
                      if (role == 'COORDINATOR')
                        OutlinedButton(
                          onPressed: !valid
                              ? null
                              : () async {
                                  final res = await action(
                                    'Resolve receipt',
                                    'resolve-receipt',
                                    base: {
                                      'receiptId': p['receiptId'],
                                      'expectedVersion': version,
                                    },
                                    fields: const [
                                      FieldSpec(
                                        'actualQty',
                                        'Verified physical quantity',
                                        number: true,
                                      ),
                                      FieldSpec(
                                        'reason',
                                        'Reason for resolution',
                                        multiline: true,
                                      ),
                                    ],
                                    transform: (b) => {
                                      ...b,
                                      'handoverConfirmed': b['actualQty'] > 0,
                                    },
                                  );
                                  final doneMission = res?['mission'];
                                  if (context.mounted &&
                                      doneMission is Json &&
                                      doneMission['status'] == 'COMPLETED') {
                                    await showDeliveryThankYouDialog(
                                      context,
                                      doneMission,
                                      str,
                                      receipt: res?['receipt'] is Json
                                          ? res!['receipt'] as Json
                                          : null,
                                    );
                                  }
                                },
                          child: const Text('Resolve verified handover'),
                        ),
                      if (role == 'SHELTER_MANAGER' &&
                          assigned.contains(p['shelterId']))
                        OutlinedButton(
                          onPressed: !valid
                              ? null
                              : () => action(
                                  'Report discrepancy',
                                  'exceptions',
                                  base: {
                                    'type': 'RECEIPT_DISCREPANCY',
                                    'receiptId': p['receiptId'],
                                  },
                                  fields: const [
                                    FieldSpec(
                                      'actualQty',
                                      'Observed quantity',
                                      number: true,
                                    ),
                                    FieldSpec(
                                      'notes',
                                      'Describe the handover',
                                      multiline: true,
                                    ),
                                  ],
                                ),
                          child: const Text('Report discrepancy'),
                        ),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: 16),
          if ((role == 'VOLUNTEER' || role == 'COORDINATOR') &&
              m['status'] == 'RESERVED') ...[
            if (role == 'VOLUNTEER')
              FilledButton(
                onPressed: !valid
                    ? null
                    : () => action(
                        'Confirm physical pickup',
                        'pickup',
                        base: {'expectedVersion': version},
                      ),
                child: Text(str.confirmPhysicalPickup),
              ),
            OutlinedButton(
              onPressed: !valid
                  ? null
                  : () => action(
                      'Cancel reservation',
                      'cancel',
                      base: {'expectedVersion': version},
                    ),
              child: Text(str.cancelReservation),
            ),
          ],
          if (role == 'VOLUNTEER' && m['status'] == 'IN_TRANSIT') ...[
            OutlinedButton(
              onPressed: !valid
                  ? null
                  : () => action(
                      'Request coordinator help',
                      'exceptions',
                      base: {'type': 'RETURN_REQUESTED'},
                      fields: const [
                        FieldSpec(
                          'notes',
                          'Return request details',
                          multiline: true,
                        ),
                      ],
                    ),
              child: const Text('Request return / contact coordinator'),
            ),
          ],
          if (role == 'COORDINATOR' && m['status'] == 'IN_TRANSIT') ...[
            OutlinedButton(
              onPressed: !valid
                  ? null
                  : () => action(
                      'Reassign cargo',
                      'reassign',
                      base: {'expectedVersion': version},
                      fields: const [
                        FieldSpec('shelterId', 'Target shelter ID'),
                        FieldSpec('qty', 'Quantity', number: true),
                      ],
                    ),
              child: const Text('Reassign cargo'),
            ),
            OutlinedButton(
              onPressed: !valid || pending.isNotEmpty
                  ? null
                  : () => action(
                      'Confirm physical return',
                      'return',
                      base: {
                        'expectedVersion': version,
                        'returnConfirmed': true,
                      },
                      fields: [
                        const FieldSpec(
                          'unassignedQty',
                          'Returned unassigned quantity',
                          number: true,
                          initial: '0',
                        ),
                        for (final s in stops.where(
                          (s) => s['remainingQty'] > 0,
                        ))
                          FieldSpec(
                            'stop_${s['stopId']}',
                            'Returned from ${location(s['shelterId'])}',
                            number: true,
                            initial: '0',
                          ),
                      ],
                      transform: (b) {
                        final allocations = [
                          for (final s in stops.where(
                            (s) => s['remainingQty'] > 0,
                          ))
                            if (b['stop_${s['stopId']}'] > 0)
                              {
                                'stopId': s['stopId'],
                                'quantity': b['stop_${s['stopId']}'],
                              },
                        ];
                        final qty =
                            (b['unassignedQty'] as int) +
                            allocations.fold<int>(
                              0,
                              (n, a) => n + (a['quantity'] as int),
                            );
                        if (qty <= 0) throw const FormatException();
                        return {
                          'expectedVersion': version,
                          'returnConfirmed': true,
                          'quantity': qty,
                          'unassignedQty': b['unassignedQty'],
                          'stops': allocations,
                        };
                      },
                    ),
              child: const Text('Confirm physical return'),
            ),
          ],
        ],
      ],
    );
  }
}
