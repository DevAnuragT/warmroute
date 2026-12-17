import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/actions.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../auth/session.dart';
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          eyebrow: role == 'VOLUNTEER'
              ? 'Volunteer workspace'
              : role == 'SHELTER_MANAGER'
              ? 'Shelter workspace'
              : 'Coordinator workspace',
          title: role == 'VOLUNTEER'
              ? 'My missions'
              : role == 'SHELTER_MANAGER'
              ? 'Incoming deliveries'
              : 'Missions',
          subtitle: 'Review custody, delivery plans and receipts.',
        ),
        const SizedBox(height: 16),
        if (widget.claimedId != null)
          OutlinedButton.icon(
            onPressed: () => context.go(missionRoute(role, widget.claimedId!)),
            icon: const Icon(Icons.check_circle_outline),
            label: const Text('Claim confirmed · View mission'),
          ),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Active')),
                ButtonSegment(value: true, label: Text('History')),
              ],
              selected: {history},
              onSelectionChanged: (s) => setState(() {
                history = s.first;
                exceptions = false;
              }),
            ),
            DropdownButton<String>(
              value: item,
              items: const [
                DropdownMenuItem(value: '', child: Text('All items')),
                DropdownMenuItem(value: 'BLANKET', child: Text('Blankets')),
                DropdownMenuItem(value: 'JACKET', child: Text('Jackets')),
              ],
              onChanged: (v) => setState(() => item = v ?? ''),
            ),
            if (role == 'COORDINATOR')
              FilterChip(
                label: const Text('Exceptions'),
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
              return const StatePanel(
                icon: Icons.route_outlined,
                title: 'No missions',
                text: 'Missions will appear here when available.',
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
                        color: forest,
                      ),
                      title: Text(
                        '${m['initialQty']} ${label(m['itemType'])}s',
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${label(m['status'])} · ${m['remainingCargo'] ?? m['initialQty']} remaining · ${m['missionId']}',
                          ),
                          if (m['planChange'] != null &&
                              m['planVersion'] != m['acknowledgedVersion'])
                            const Padding(
                              padding: EdgeInsets.only(top: 6),
                              child: StatusChip(
                                'Plan updated · acknowledgement required',
                                warning: true,
                                icon: Icons.warning_amber,
                              ),
                            ),
                          if (m['exception'] != null)
                            const Padding(
                              padding: EdgeInsets.only(top: 6),
                              child: StatusChip(
                                'Coordinator attention',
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
            child: const Text('Browse missions'),
          ),
      ],
    );
  }
}

class MissionDetail extends ConsumerWidget {
  final String id;
  const MissionDetail({super.key, required this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(sessionProvider).role;
    final path = missionPath(id);
    final state = ref.watch(resourceProvider(path));
    final m = state.valueOrNull;
    final valid = m != null && !state.hasError && !state.isLoading;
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
    String location(Object? id) {
      for (final l in locations) {
        if (l['shelterId'] == id) return "${l['name']} · ${l['address']}";
      }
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
            label: const Text('Missions'),
          ),
        ),
        const PageHeading(
          eyebrow: 'Physical custody',
          title: 'Mission detail',
          subtitle: 'Confirm physical handovers only when they occur.',
        ),
        const SizedBox(height: 16),
        if (state.hasError)
          StatePanel(
            icon: Icons.cloud_off_outlined,
            title: 'Unable to refresh',
            text: state.error.toString(),
            retry: () => ref.invalidate(resourceProvider(path)),
          ),
        if (m == null && !state.hasError)
          const Center(child: CircularProgressIndicator()),
        if (m != null) ...[
          Text(
            state.hasError
                ? 'Showing last successful update'
                : state.isLoading
                ? 'Refreshing…'
                : 'Updated from server',
            style: const TextStyle(color: muted),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StatusChip(label(m['status'])),
                  Text(
                    '${m['initialQty']} ${label(m['itemType'])}s',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  Text('Mission · $id', style: const TextStyle(color: muted)),
                  Text(
                    m['pickupPoint'] is Json
                        ? "Pickup · ${m['pickupPoint']['name']} · ${m['pickupPoint']['address']}"
                        : "Pickup point · ${m['pointId']}",
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Remaining ${m['remainingCargo']} · Delivered ${m['deliveredQty']} · Returned ${m['returnedQty']}',
                  ),
                  Text('Plan $plan · Acknowledged ${m['acknowledgedVersion']}'),
                ],
              ),
            ),
          ),
          if (m['planChange'] is Json)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const StatusChip(
                      'Plan updated',
                      warning: true,
                      icon: Icons.warning_amber,
                    ),
                    Text(m['planChange']['reason'].toString()),
                    Text(
                      'Previous plan · v${m['planChange']['previousVersion']}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    for (final s
                        in (m['planChange']['previousStops'] as List? ??
                            const []))
                      Text(
                        '${location(s['shelterId'])} · ${s['remainingQty']}',
                      ),
                    Text(
                      'Unassigned previously · ${m['planChange']['previousUnassignedQty']}',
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
          Text('Current stops', style: Theme.of(context).textTheme.titleLarge),
          for (final s in stops)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      location(s['shelterId']),
                      style: const TextStyle(fontWeight: FontWeight.bold),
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
                            : () => action(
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
                              ),
                        child: const Text('Request receipt'),
                      ),
                  ],
                ),
              ),
            ),
          Text('Unassigned cargo · ${m['unassignedQty']}'),
          ExpansionTile(
            title: const Text('Receipt history'),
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
                                'Proposed ${r['proposedQty']} · Actual ${r['actualQty'] ?? 'Pending'} · ${r['receiptId']}',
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
              'Pending receipts',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            for (final p in pending)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const StatusChip(
                        'Awaiting receipt',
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
                      if ((role == 'COORDINATOR' ||
                              (role == 'SHELTER_MANAGER' &&
                                  assigned.contains(p['shelterId']))) &&
                          p['planVersion'] == plan)
                        FilledButton(
                          onPressed: !valid
                              ? null
                              : () => action(
                                  'Confirm physical receipt',
                                  'receipts/${Uri.encodeComponent(p['receiptId'].toString())}/confirm',
                                  base: {'planVersion': p['planVersion']},
                                  fields: const [
                                    FieldSpec(
                                      'actualQty',
                                      'Actual quantity received',
                                      number: true,
                                    ),
                                  ],
                                  transform: (b) {
                                    final matches = receipts.where(
                                      (r) => r['receiptId'] == p['receiptId'],
                                    );
                                    if (b['actualQty'] <= 0 ||
                                        (matches.isNotEmpty &&
                                            b['actualQty'] >
                                                matches.first['proposedQty'])) {
                                      throw const FormatException();
                                    }
                                    return b;
                                  },
                                ),
                          child: const Text('Confirm receipt'),
                        ),
                      if (role == 'COORDINATOR')
                        OutlinedButton(
                          onPressed: !valid
                              ? null
                              : () => action(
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
                                ),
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
                child: const Text('Confirm physical pickup'),
              ),
            OutlinedButton(
              onPressed: !valid
                  ? null
                  : () => action(
                      'Cancel reservation',
                      'cancel',
                      base: {'expectedVersion': version},
                    ),
              child: const Text('Cancel reservation'),
            ),
          ],
          if (role == 'VOLUNTEER' && m['status'] == 'IN_TRANSIT') ...[
            if (m['acknowledgedVersion'] != plan)
              FilledButton(
                onPressed: !valid
                    ? null
                    : () => action(
                        'Accept updated plan',
                        'acknowledge',
                        base: {'planVersion': plan},
                      ),
                child: const Text('Accept updated plan'),
              ),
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
