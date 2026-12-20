import '../../core/preferences.dart';
import '../../core/l10n.dart';
import 'claim_results.dart';
import '../../app/async_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/actions.dart';
import '../../app/theme.dart';
import '../../app/night.dart';
import '../../app/visualizations.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../dashboard/dashboard.dart';

String _actionLabel(String action, AppStrings strings) => switch (action) {
  'RACE' => strings.t('Run claim race', 'आरक्षण जाँच चलाएँ'),
  'PICKUP' => strings.t('Confirm pickup', 'पिकअप की पुष्टि करें'),
  'REDUCE_DEMAND' => strings.t('Reduce demand to 10', 'माँग घटाकर 10 करें'),
  'ACKNOWLEDGE' => strings.t('Accept revised plan', 'संशोधित योजना स्वीकारें'),
  'DELIVER' => strings.t('Confirm delivery', 'वितरण की पुष्टि करें'),
  'RETRY_CLAIM' => strings.t('Replay original claim', 'मूल अनुरोध दोहराएँ'),
  _ => action,
};

class LabPage extends ConsumerWidget {
  const LabPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(preferencesProvider).strings;
    final budget = ref.watch(resourceProvider('/lab/budget')).valueOrNull?.data;
    final remaining = budget?['remaining'] as int?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          eyebrow: strings.t('Coordinator workspace', 'समन्वयक कार्यक्षेत्र'),
          title: strings.t('Operations Lab', 'संचालन प्रयोगशाला'),
          subtitle: strings.t(
            'Run an isolated demonstration using real custody transactions.',
            'अलग डेमो में वास्तविक लेन-देन देखें।',
          ),
        ),
        const SizedBox(height: 20),
        NightScene(
          child: ColoredBox(
            color: midnight.withValues(alpha: .44),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StatusChip(
                    strings.t('Isolated demo', 'अलग डेमो'),
                    icon: Icons.science_outlined,
                  ),
                  const SizedBox(height: 14),
                  const ReliefArt(ReliefIcon.blankets, size: 80),
                  Text(
                    strings.t(
                      'One bundle. Two volunteers.',
                      'एक बंडल। दो स्वयंसेवक।',
                    ),
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                      color: ivory,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    strings.t(
                      'Race for one bundle, reroute cargo and verify both deliveries. Pilot inventory stays unchanged.',
                      'एक बंडल का आरक्षण, मार्ग में बदलाव और दोनों वितरण देखें। पायलट स्टॉक सुरक्षित रहेगा।',
                    ),
                    style: const TextStyle(
                      color: ivory,
                      shadows: [Shadow(color: midnight, blurRadius: 5)],
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: amberGlow,
                      foregroundColor: midnight,
                    ),
                    onPressed: remaining == 0
                        ? null
                        : () async {
                            final result = await runAction(
                              context,
                              ref,
                              title: strings.t(
                                'Create isolated run',
                                'अलग डेमो बनाएँ',
                              ),
                              path: '/lab/runs',
                            );
                            if (result != null && context.mounted) {
                              context.go(
                                '/coordinator/lab/${Uri.encodeComponent(result['runId'].toString())}',
                              );
                            }
                          },
                    child: Text(strings.t('Create run', 'डेमो बनाएँ')),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (remaining != null)
          Text(
            strings.t(
              '$remaining of ${budget?['limit']} runs left · rolling hour',
              'पिछले घंटे के आधार पर ${budget?['limit']} में से $remaining डेमो शेष',
            ),
          ),
        const SizedBox(height: 8),
        _DemoJourney(strings),
      ],
    );
  }
}

class LabRunPage extends ConsumerStatefulWidget {
  final String id;
  const LabRunPage({super.key, required this.id});
  @override
  ConsumerState<LabRunPage> createState() => _LabRunPageState();
}

class _LabRunPageState extends ConsumerState<LabRunPage> {
  @override
  Widget build(BuildContext context) {
    final path = '/lab/runs/${Uri.encodeComponent(widget.id)}';
    final state = ref.watch(resourceProvider(path));
    final snap = state.valueOrNull;
    final d = snap?.data;
    final offline = state.hasError || (snap?.stale ?? false);
    final stage = d?['stage'];
    final strings = ref.watch(preferencesProvider).strings;
    Future<void> act(String action) async {
      await runAction(
        context,
        ref,
        title: _actionLabel(action, strings),
        path: '$path/actions',
        base: {'action': action},
      );
    }

    final verdict = d?['raceVerdict'];
    final blocked = verdict == 'FAILED' || verdict == 'INCOMPLETE';
    final retryRace =
        stage == 'CLAIMED' &&
        verdict == null &&
        (d?['raceAttempts'] as List? ?? const []).isEmpty;
    final deliveries = ((d?['events'] as List?) ?? const [])
        .whereType<Json>()
        .where((e) => e['action'] == 'RECEIPT_CONFIRMED')
        .toList()
        .reversed;
    final next = blocked
        ? null
        : retryRace
        ? 'RACE'
        : switch (stage) {
            'READY' => 'RACE',
            'CLAIMED' => 'PICKUP',
            'IN_TRANSIT' => 'REDUCE_DEMAND',
            'PLAN_UPDATED' => 'ACKNOWLEDGE',
            'ACKNOWLEDGED' => 'DELIVER',
            _ => null,
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextButton.icon(
          onPressed: () => context.go('/coordinator/lab'),
          icon: const Icon(Icons.arrow_back),
          label: Text(strings.t('Operations Lab', 'संचालन प्रयोगशाला')),
        ),
        PageHeading(
          eyebrow: strings.t('Isolated demo', 'अलग डेमो'),
          title: strings.t('Lab run', 'डेमो'),
          subtitle: strings.t(
            'Actions use the backend transaction services.',
            'कार्रवाइयाँ सर्वर पर दर्ज होती हैं।',
          ),
        ),
        const SizedBox(height: 12),
        if (offline)
          ReadStatus(
            updated: snap?.updated,
            busy: state.isLoading,
            refresh: () => ref.invalidate(resourceProvider(path)),
          ),
        if (d == null && !state.hasError)
          const Center(child: CircularProgressIndicator()),
        if (d != null) ...[
          Text(
            blocked
                ? (verdict == 'FAILED'
                      ? strings.t('Integrity check failed', 'मिलान जाँच असफल')
                      : strings.t(
                          'Incomplete race · start a new run',
                          'अधूरी जाँच · नया डेमो बनाएँ',
                        ))
                : retryRace
                ? strings.t(
                    'Resume interrupted claim check',
                    'अधूरी जाँच फिर शुरू करें',
                  )
                : switch (stage) {
                    'READY' => strings.t(
                      'Ready to reserve a bundle',
                      'बंडल आरक्षण के लिए तैयार',
                    ),
                    'CLAIMED' => strings.t(
                      'One reservation confirmed',
                      'एक आरक्षण की पुष्टि हुई',
                    ),
                    'IN_TRANSIT' => strings.t(
                      'Cargo in transit',
                      'सामग्री रास्ते में है',
                    ),
                    'RECONCILING' => strings.t(
                      'Updating the delivery plan…',
                      'वितरण योजना बदल रही है…',
                    ),
                    'PLAN_UPDATED' => strings.t(
                      'New route ready for review',
                      'नया मार्ग समीक्षा के लिए तैयार',
                    ),
                    'ACKNOWLEDGED' => strings.t(
                      'Route accepted',
                      'मार्ग स्वीकार हुआ',
                    ),
                    'COMPLETE' => strings.t(
                      'Both deliveries confirmed',
                      'दोनों वितरण की पुष्टि हुई',
                    ),
                    _ => strings.t('Checking run', 'डेमो की जाँच जारी है'),
                  },
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: stage == 'RECONCILING'
                ? null
                : switch (stage) {
                    'CLAIMED' => 0.2,
                    'IN_TRANSIT' => 0.4,
                    'PLAN_UPDATED' => 0.6,
                    'ACKNOWLEDGED' => 0.8,
                    'COMPLETE' => 1.0,
                    _ => 0.0,
                  },
            borderRadius: BorderRadius.circular(8),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, box) {
              final custody = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (stage == 'READY') _RacePreview(strings),
                  if (verdict == 'PASSED')
                    Text(
                      strings.t(
                        'Verified · one winner, all other claims declined',
                        'सत्यापित · एक आरक्षण, बाकी अस्वीकृत',
                      ),
                    ),
                  if ((d['raceAttempts'] as List? ?? const []).isNotEmpty)
                    ClaimResults(
                      attempts: (d['raceAttempts'] as List)
                          .whereType<Json>()
                          .toList(),
                      runId: widget.id,
                      strings: strings,
                    ),
                  if (d['batch'] is Json)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const ReliefArt(ReliefIcon.blankets, size: 54),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        strings.t(
                                          'Inventory custody',
                                          'भंडार का हिसाब',
                                        ),
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleLarge,
                                      ),
                                      Text(
                                        "${d['batch']['donatedQty']} ${strings.t('donated blankets', 'दान किए गए कंबल')}",
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            CustodyBar(
                              batch: d['batch'] as Json,
                              strings: strings,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
              final plan = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (d['mission'] is Json) ...[
                    const SizedBox(height: 10),
                    if (stage == 'COMPLETE')
                      for (final delivery in deliveries)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.check_circle_outline),
                          title: Text(switch (delivery['shelterId']) {
                            'aiims-demo' => 'AIIMS',
                            'safdarjung-demo' => 'Safdarjung',
                            _ => strings.t('Shelter', 'आश्रय'),
                          }),
                          trailing: Text(
                            strings.t(
                              "${delivery['quantity']} blankets",
                              "${delivery['quantity']} कंबल",
                            ),
                          ),
                        ),
                    Redistribution(
                      mission: d['mission'] as Json,
                      strings: strings,
                      shelterName: (id) => switch (id) {
                        'aiims-demo' => 'AIIMS',
                        'safdarjung-demo' => 'Safdarjung',
                        _ => id.toString(),
                      },
                    ),
                  ],
                ],
              );
              if (box.maxWidth >= 760 && d['mission'] is Json) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: custody),
                    const SizedBox(width: 16),
                    Expanded(child: plan),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [custody, plan],
              );
            },
          ),
          const SizedBox(height: 12),
          if (next != null)
            FilledButton(
              onPressed: offline || state.isLoading ? null : () => act(next),
              child: Text(_actionLabel(next, strings)),
            ),
          if (next != null) const SizedBox(height: 6),
          if (stage != 'READY')
            OutlinedButton(
              onPressed: offline || state.isLoading
                  ? null
                  : () => act('RETRY_CLAIM'),
              child: Text(
                strings.t('Replay original claim', 'मूल अनुरोध दोहराएँ'),
              ),
            ),
          if (d['replayMatched'] != null) const SizedBox(height: 6),
          if (d['replayMatched'] != null)
            StatusChip(
              d['replayMatched'] == true
                  ? 'Replay matched the original claim'
                  : 'Replay mismatch',
              warning: d['replayMatched'] != true,
            ),
          const SizedBox(height: 18),
          Text(
            strings.t('Integrity checks', 'मिलान जाँच'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (d['integrity'] is Json)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final k in {
                  'batchConserved': strings.t('Stock', 'स्टॉक'),
                  'cargoConserved': strings.t('Cargo', 'सामग्री'),
                  'commitmentsConserved': strings.t(
                    'Commitments',
                    'प्रतिबद्धताएँ',
                  ),
                }.entries)
                  StatusChip(
                    "${k.value} · ${d['integrity'][k.key] == true ? strings.t('Pass', 'सही') : strings.t('Fail', 'गलत')}",
                    warning: d['integrity'][k.key] != true,
                    icon: d['integrity'][k.key] == true
                        ? Icons.check_circle_outline
                        : Icons.warning_amber,
                  ),
              ],
            ),
          const SizedBox(height: 14),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: false,
            title: Text(
              strings.t('Transaction event log', 'लेन-देन घटना लॉग'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            children: [
              for (final e
                  in (d['events'] as List? ?? const []).whereType<Json>())
                EventTile(event: e),
            ],
          ),
        ],
      ],
    );
  }
}

class _DemoJourney extends StatelessWidget {
  final AppStrings strings;
  const _DemoJourney(this.strings);
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        strings.t('Follow the cargo', 'सामग्री का सफ़र'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 10),
      for (final (icon, title, description) in [
        (
          ReliefIcon.blankets,
          strings.t('Competing reservations', 'एक साथ आरक्षण'),
          strings.t(
            'Two volunteers request the same bundle.',
            'दो स्वयंसेवक एक ही बंडल माँगते हैं।',
          ),
        ),
        (
          ReliefIcon.van,
          strings.t('Cargo in transit', 'सामग्री रास्ते में है'),
          strings.t(
            'Pickup moves reserved stock into custody.',
            'पिकअप के बाद सामग्री स्वयंसेवक के पास जाती है।',
          ),
        ),
        (
          ReliefIcon.shelter,
          strings.t('Dynamic redistribution', 'पुनर्वितरण'),
          strings.t(
            'Shelter needs change and the saved route splits.',
            'आश्रय की ज़रूरत बदलने पर मार्ग बँटता है।',
          ),
        ),
      ]) ...[
        Row(
          children: [
            ReliefArt(icon, size: 58),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  Text(description),
                ],
              ),
            ),
          ],
        ),
        const Divider(),
      ],
    ],
  );
}

class _RacePreview extends StatelessWidget {
  final AppStrings strings;
  const _RacePreview(this.strings);
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(
            strings.t('Concurrent reservation test', 'एक साथ आरक्षण की जाँच'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Flexible(
                child: Column(
                  children: [
                    Icon(Icons.person_outline, size: 30),
                    Text(
                      strings.t('Volunteer A', 'स्वयंसेवक क'),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
              Flexible(
                child: Column(
                  children: [
                    Icon(Icons.person_outline, size: 30),
                    Text(
                      strings.t('Volunteer B', 'स्वयंसेवक ख'),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Icon(Icons.arrow_downward, color: amberGlow),
              Icon(Icons.arrow_downward, color: amberGlow),
            ],
          ),
          const ReliefArt(ReliefIcon.blankets, size: 64),
          Text(
            strings.t(
              'Same bundle · awaiting race',
              'एक बंडल · आरक्षण का इंतज़ार',
            ),
          ),
        ],
      ),
    ),
  );
}
