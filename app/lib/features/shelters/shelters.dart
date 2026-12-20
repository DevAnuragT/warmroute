import '../../app/night.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/actions.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../../core/l10n.dart';
import '../../core/preferences.dart';
import '../auth/session.dart';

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
            'Track shelter operations and supply needs.',
            'आश्रयों की स्थिति और सामग्री की ज़रूरतें देखें।',
          ),
        ),
        const SizedBox(height: 16),
        if (!assignedOnly)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: offline ? null : () => _editShelter(context, ref, s),
              icon: const Icon(Icons.add),
              label: Text(s.t('Add shelter', 'आश्रय जोड़ें')),
            ),
          ),
        CatalogView(
          path: '/shelters',
          builder: (context, all) {
            final shelters = assignedOnly
                ? all.where((row) => ids.contains(row['shelterId']))
                : all;
            if (shelters.isEmpty) {
              return StatePanel(
                icon: Icons.home_work_outlined,
                title: s.t('No shelters available', 'कोई आश्रय उपलब्ध नहीं'),
                text: s.t(
                  'No shelters are assigned or visible in this workspace.',
                  'इस कार्यक्षेत्र में कोई आश्रय आवंटित या दिखाई नहीं देता।',
                ),
              );
            }
            return Column(
              children: [
                for (final shelter in shelters)
                  _ShelterCard(
                    shelter: shelter,
                    assignedOnly: assignedOnly,
                    strings: s,
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _ShelterCard extends ConsumerWidget {
  const _ShelterCard({
    required this.shelter,
    required this.assignedOnly,
    required this.strings,
  });

  final Json shelter;
  final bool assignedOnly;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = strings;
    final theme = Theme.of(context);
    final open = shelter['open'] == true;
    final demands = shelter['demands'] as List? ?? const [];
    final occupancy = shelter['occupancy'];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ReliefArt(ReliefIcon.shelter, size: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shelter['name'].toString(),
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 3),
                      Text(shelter['address'].toString()),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusChip(
                  open ? s.t('Open', 'खुला') : s.t('Closed', 'बंद'),
                  icon: open ? Icons.check_circle_outline : Icons.block,
                  warning: !open,
                ),
                if (occupancy != null)
                  Text(
                    '${s.t('Occupancy', 'आश्रितों की संख्या')} · $occupancy',
                  ),
                if (!assignedOnly)
                  TextButton.icon(
                    onPressed: () => _editShelter(context, ref, s, shelter),
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: Text(s.t('Edit shelter', 'आश्रय संपादित करें')),
                  ),
              ],
            ),
            if (demands.isNotEmpty) ...[
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  const gap = 12.0;
                  final width = constraints.maxWidth;
                  final panelWidth = width >= 672 ? (width - gap) / 2 : width;
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final demand in demands)
                        SizedBox(
                          width: panelWidth,
                          child: _DemandPanel(
                            shelter: shelter,
                            demand: demand as Json,
                            assignedOnly: assignedOnly,
                            strings: s,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DemandPanel extends ConsumerWidget {
  const _DemandPanel({
    required this.shelter,
    required this.demand,
    required this.assignedOnly,
    required this.strings,
  });

  final Json shelter, demand;
  final bool assignedOnly;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = strings;
    final theme = Theme.of(context);
    final item = switch (demand['itemType']) {
      'BLANKET' => s.blankets,
      'JACKET' => s.jackets,
      final value => s.enumLabel(value),
    };
    final urgency = s.enumLabel(demand['urgency']);
    final urgencyLabel = s.t('$urgency urgency', '$urgency प्राथमिकता');
    final uncovered = demand['uncoveredNeed'];
    final pending = demand['reconcileStatus'] == 'PENDING';
    final open = shelter['open'] == true;
    final path =
        '/shelters/${Uri.encodeComponent(shelter['shelterId'].toString())}';
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: borderColor(context))),
      ),
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(item, style: theme.textTheme.titleMedium),
                      StatusChip(
                        uncovered == 0
                            ? s.t('Covered', 'मांग पूरी')
                            : urgencyLabel,
                        icon: uncovered == 0
                            ? Icons.check_circle_outline
                            : Icons.flag_outlined,
                        warning:
                            demand['urgency'] == 'HIGH' &&
                            uncovered is num &&
                            uncovered > 0,
                      ),
                    ],
                  ),
                ),
                if (open)
                  TextButton(
                    onPressed: () =>
                        _editDemand(context, ref, s, shelter, demand, path),
                    child: Text(s.t('Edit demand', 'मांग संपादित करें')),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DemandMetric(
                  label: s.t('Outstanding', 'कुल शेष'),
                  value: demand['outstandingNeed'],
                ),
                _DemandMetric(
                  label: s.t('Incoming', 'आवक'),
                  value: demand['committed'],
                ),
                _DemandMetric(
                  label: s.t('Uncovered', 'अपूर्ण मांग'),
                  value: uncovered,
                  emphasis: uncovered is num && uncovered > 0,
                ),
              ],
            ),
            if (pending)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: StatusChip(
                  s.t('Reconciliation pending', 'मिलान लंबित'),
                  warning: true,
                  icon: Icons.warning_amber,
                ),
              ),
            if (open && !assignedOnly && pending) ...[
              Wrap(
                children: [
                  OutlinedButton(
                    onPressed: () => runAction(
                      context,
                      ref,
                      title: s.t('Retry reconciliation', 'मिलान फिर से करें'),
                      path: '$path/reconcile',
                      base: {'itemType': demand['itemType']},
                    ),
                    child: Text(
                      s.t('Retry reconciliation', 'मिलान फिर से करें'),
                    ),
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

class _DemandMetric extends StatelessWidget {
  const _DemandMetric({
    required this.label,
    required this.value,
    this.emphasis = false,
  });
  final String label;
  final Object? value;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = emphasis
        ? (isDarkTheme(context)
              ? const Color(0xfff6c177)
              : const Color(0xff925410))
        : inkColor(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsetsDirectional.only(end: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value?.toString() ?? '—',
              style: theme.textTheme.titleLarge?.copyWith(color: color),
            ),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: mutedColor(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void _editShelter(
  BuildContext context,
  WidgetRef ref,
  AppStrings s, [
  Json? shelter,
]) {
  final editing = shelter != null;
  runAction(
    context,
    ref,
    title: editing
        ? s.t('Edit shelter', 'आश्रय संपादित करें')
        : s.t('Create shelter', 'आश्रय बनाएँ'),
    path: editing
        ? '/shelters/${Uri.encodeComponent(shelter['shelterId'].toString())}'
        : '/shelters',
    method: editing ? 'PATCH' : 'POST',
    base: editing ? {'expectedVersion': shelter['version']} : {'open': true},
    fields: [
      FieldSpec(
        'name',
        s.t('Shelter name', 'आश्रय का नाम'),
        initial: shelter?['name']?.toString() ?? '',
      ),
      FieldSpec(
        'address',
        s.t('Address', 'पता'),
        initial: shelter?['address']?.toString() ?? '',
      ),
      FieldSpec(
        'contact',
        s.t('Contact', 'संपर्क'),
        initial: shelter?['contact']?.toString() ?? '',
        optional: true,
        includeEmpty: editing,
      ),
      FieldSpec(
        'occupancy',
        s.t('Occupancy', 'आश्रितों की संख्या'),
        initial: shelter?['occupancy']?.toString() ?? '',
        number: true,
        optional: true,
      ),
      FieldSpec(
        'lat',
        s.t('Latitude (optional)', 'अक्षांश (वैकल्पिक)'),
        initial: shelter?['lat']?.toString() ?? '',
        decimal: true,
        optional: true,
        includeEmpty: editing,
      ),
      FieldSpec(
        'lng',
        s.t('Longitude (optional)', 'देशांतर (वैकल्पिक)'),
        initial: shelter?['lng']?.toString() ?? '',
        decimal: true,
        optional: true,
        includeEmpty: editing,
      ),
      if (editing)
        FieldSpec(
          'open',
          s.t('Status', 'स्थिति'),
          initial: shelter['open'] == true ? 'Open' : 'Closed',
          choices: const ['Open', 'Closed'],
        ),
    ],
    transform: editing
        ? (body) =>
              validateCoordinatePair({...body, 'open': body['open'] == 'Open'})
        : validateCoordinatePair,
  );
}

void _editDemand(
  BuildContext context,
  WidgetRef ref,
  AppStrings s,
  Json shelter,
  Json demand,
  String path,
) {
  runAction(
    context,
    ref,
    title: s.t('Update demand', 'मांग अपडेट करें'),
    path: '$path/demand',
    method: 'PATCH',
    base: {
      'itemType': demand['itemType'],
      'expectedVersion': demand['version'],
    },
    fields: [
      FieldSpec(
        'outstandingNeed',
        s.t('Still needed, including incoming', 'आवक सहित शेष ज़रूरत'),
        number: true,
        initial: demand['outstandingNeed'].toString(),
      ),
      FieldSpec(
        'urgency',
        s.t('Urgency', 'प्राथमिकता'),
        initial: demand['urgency'].toString(),
        choices: const ['HIGH', 'MEDIUM', 'LOW'],
      ),
      FieldSpec(
        'notes',
        s.t('Notes', 'टिप्पणियाँ'),
        initial: demand['notes']?.toString() ?? '',
        optional: true,
        includeEmpty: true,
        multiline: true,
      ),
      FieldSpec(
        'occupancy',
        s.t(
          'Update occupancy (optional)',
          'आश्रितों की संख्या बदलें (वैकल्पिक)',
        ),
        number: true,
        optional: true,
      ),
    ],
    transform: (body) => {
      ...body,
      if (body.containsKey('occupancy'))
        'expectedShelterVersion': shelter['version'],
    },
  );
}
