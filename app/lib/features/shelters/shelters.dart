import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/async_view.dart';
import '../../app/actions.dart';
import '../../app/theme.dart';
import '../../core/catalog.dart';
import '../../core/preferences.dart';
import '../auth/session.dart';
import '../missions/offers.dart';

class SheltersPage extends ConsumerWidget {
  final bool assignedOnly;
  const SheltersPage({super.key, this.assignedOnly = false});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    final sheltersState = ref.watch(catalogProvider('/shelters'));
    final offline =
        sheltersState.hasError || (sheltersState.valueOrNull?.stale ?? false);
    final ids =
        (ref.watch(sessionProvider).profile?['assignedShelterIds'] as List? ??
                const [])
            .cast<String>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          eyebrow: assignedOnly ? s.shelterWorkspace : s.coordinatorWorkspace,
          title: assignedOnly ? s.shelterOverview : s.sheltersTitle,
          subtitle: s.t(
            'Review operational status and current supply requirements.',
            'संचालन स्थिति और वर्तमान आपूर्ति आवश्यकताएँ देखें।',
          ),
        ),
        const SizedBox(height: 20),
        if (!assignedOnly)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: offline
                  ? null
                  : () => runAction(
                      context,
                      ref,
                      title: 'Create shelter',
                      path: '/shelters',
                      base: {'open': true},
                      fields: const [
                        FieldSpec('name', 'Shelter name'),
                        FieldSpec('address', 'Address'),
                        FieldSpec('contact', 'Contact', optional: true),
                        FieldSpec(
                          'occupancy',
                          'Occupancy',
                          number: true,
                          optional: true,
                        ),
                        FieldSpec(
                          'lat',
                          'Latitude (optional)',
                          decimal: true,
                          optional: true,
                        ),
                        FieldSpec(
                          'lng',
                          'Longitude (optional)',
                          decimal: true,
                          optional: true,
                        ),
                      ],
                      transform: validateCoordinatePair,
                    ),
              icon: const Icon(Icons.add),
              label: const Text('Add shelter'),
            ),
          ),
        CatalogView(
          path: '/shelters',
          builder: (context, all) {
            final shelters = assignedOnly
                ? all.where((s) => ids.contains(s['shelterId'])).toList()
                : all;
            if (shelters.isEmpty) {
              return const StatePanel(
                icon: Icons.home_work_outlined,
                title: 'No shelters available',
                text: 'No shelters are assigned or visible in this workspace.',
              );
            }
            return Column(
              children: [
                for (final s in shelters)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            s['name'].toString(),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Text(s['address'].toString()),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: StatusChip(
                              s['open'] == true ? 'Open' : 'Closed',
                              icon: s['open'] == true
                                  ? Icons.check_circle_outline
                                  : Icons.block,
                              warning: s['open'] != true,
                            ),
                          ),
                          if (s['occupancy'] != null)
                            Text('Occupancy · ${s['occupancy']}'),
                          if (!assignedOnly)
                            OutlinedButton(
                              onPressed: () => runAction(
                                context,
                                ref,
                                title: 'Edit shelter',
                                path:
                                    '/shelters/${Uri.encodeComponent(s['shelterId'].toString())}',
                                method: 'PATCH',
                                base: {'expectedVersion': s['version']},
                                fields: [
                                  FieldSpec(
                                    'name',
                                    'Shelter name',
                                    initial: s['name'].toString(),
                                  ),
                                  FieldSpec(
                                    'address',
                                    'Address',
                                    initial: s['address'].toString(),
                                  ),
                                  FieldSpec(
                                    'contact',
                                    'Contact',
                                    initial: s['contact']?.toString() ?? '',
                                    optional: true,
                                    includeEmpty: true,
                                  ),
                                  FieldSpec(
                                    'occupancy',
                                    'Occupancy',
                                    initial: s['occupancy']?.toString() ?? '',
                                    number: true,
                                    optional: true,
                                  ),
                                  FieldSpec(
                                    'lat',
                                    'Latitude (optional)',
                                    initial: s['lat']?.toString() ?? '',
                                    decimal: true,
                                    optional: true,
                                    includeEmpty: true,
                                  ),
                                  FieldSpec(
                                    'lng',
                                    'Longitude (optional)',
                                    initial: s['lng']?.toString() ?? '',
                                    decimal: true,
                                    optional: true,
                                    includeEmpty: true,
                                  ),
                                  FieldSpec(
                                    'open',
                                    'Status',
                                    initial: s['open'] == true
                                        ? 'Open'
                                        : 'Closed',
                                    choices: const ['Open', 'Closed'],
                                  ),
                                ],
                                transform: (b) => validateCoordinatePair({
                                  ...b,
                                  'open': b['open'] == 'Open',
                                }),
                              ),
                              child: const Text('Edit shelter'),
                            ),
                          for (final demand
                              in (s['demands'] as List? ?? const []))
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${label(demand['itemType'])}s · ${label(demand['urgency'])} urgency',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    'Outstanding ${demand['outstandingNeed']} · Incoming ${demand['committed']} · Uncovered ${demand['uncoveredNeed']}',
                                  ),
                                  if (demand['reconcileStatus'] == 'PENDING')
                                    const StatusChip(
                                      'Reconciliation pending',
                                      warning: true,
                                      icon: Icons.warning_amber,
                                    ),
                                  if (s['open'] == true)
                                    Wrap(
                                      spacing: 8,
                                      children: [
                                        OutlinedButton(
                                          onPressed: () => runAction(
                                            context,
                                            ref,
                                            title: 'Update demand',
                                            path:
                                                '/shelters/${Uri.encodeComponent(s['shelterId'].toString())}/demand',
                                            method: 'PATCH',
                                            base: {
                                              'itemType': demand['itemType'],
                                              'expectedVersion':
                                                  demand['version'],
                                            },
                                            fields: [
                                              FieldSpec(
                                                'outstandingNeed',
                                                'Still needed, including incoming',
                                                number: true,
                                                initial:
                                                    demand['outstandingNeed']
                                                        .toString(),
                                              ),
                                              FieldSpec(
                                                'urgency',
                                                'Urgency',
                                                initial: demand['urgency']
                                                    .toString(),
                                                choices: const [
                                                  'HIGH',
                                                  'MEDIUM',
                                                  'LOW',
                                                ],
                                              ),
                                              FieldSpec(
                                                'notes',
                                                'Notes',
                                                initial:
                                                    demand['notes']
                                                        ?.toString() ??
                                                    '',
                                                optional: true,
                                                includeEmpty: true,
                                                multiline: true,
                                              ),
                                              const FieldSpec(
                                                'occupancy',
                                                'Update occupancy (optional)',
                                                number: true,
                                                optional: true,
                                              ),
                                            ],
                                            transform: (body) => {
                                              ...body,
                                              if (body.containsKey('occupancy'))
                                                'expectedShelterVersion':
                                                    s['version'],
                                            },
                                          ),
                                          child: const Text('Edit demand'),
                                        ),
                                        if (!assignedOnly &&
                                            demand['reconcileStatus'] ==
                                                'PENDING')
                                          OutlinedButton(
                                            onPressed: () => runAction(
                                              context,
                                              ref,
                                              title: 'Retry reconciliation',
                                              path:
                                                  '/shelters/${Uri.encodeComponent(s['shelterId'].toString())}/reconcile',
                                              base: {
                                                'itemType': demand['itemType'],
                                              },
                                            ),
                                            child: const Text(
                                              'Retry reconciliation',
                                            ),
                                          ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
