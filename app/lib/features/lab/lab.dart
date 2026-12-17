import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/actions.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../dashboard/dashboard.dart';
import '../missions/offers.dart';

class LabPage extends ConsumerWidget {
  const LabPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const PageHeading(
        eyebrow: 'Coordinator workspace',
        title: 'Operations Lab',
        subtitle:
            'Run an isolated demonstration using real custody transactions.',
      ),
      const SizedBox(height: 20),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const StatusChip('Isolated demo', icon: Icons.science_outlined),
              const Text(
                'Start a fresh run to compare simultaneous claims and follow a revised plan.',
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  final result = await runAction(
                    context,
                    ref,
                    title: 'Create isolated run',
                    path: '/lab/runs',
                  );
                  if (result != null && context.mounted) {
                    context.go(
                      '/coordinator/lab/${Uri.encodeComponent(result['runId'].toString())}',
                    );
                  }
                },
                child: const Text('Create run'),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class LabRunPage extends ConsumerStatefulWidget {
  final String id;
  const LabRunPage({super.key, required this.id});
  @override
  ConsumerState<LabRunPage> createState() => _LabRunPageState();
}

class _LabRunPageState extends ConsumerState<LabRunPage> {
  Json? evidence;
  @override
  Widget build(BuildContext context) {
    final path = '/lab/runs/${Uri.encodeComponent(widget.id)}';
    final state = ref.watch(resourceProvider(path));
    final snap = state.valueOrNull;
    final d = snap?.data;
    final offline = state.hasError || (snap?.stale ?? false);
    final stage = d?['stage'];
    Future<void> act(String action) async {
      final result = await runAction(
        context,
        ref,
        title: label(action).replaceAll('_', ' '),
        path: '$path/actions',
        base: {'action': action},
      );
      if (mounted && result != null) setState(() => evidence = result);
    }

    final next = switch (stage) {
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
          label: const Text('Operations Lab'),
        ),
        const PageHeading(
          eyebrow: 'Isolated demo',
          title: 'Lab run',
          subtitle: 'Actions use the backend transaction services.',
        ),
        Text(
          'Run · ${widget.id}',
          style: TextStyle(color: mutedColor(context)),
        ),
        if (offline)
          StatePanel(
            icon: Icons.cloud_off_outlined,
            title: d != null ? 'Offline — read only' : 'Unable to refresh',
            text: d != null
                ? 'Showing cached lab state. Actions are disabled.'
                : state.error.toString(),
            retry: () => ref.invalidate(resourceProvider(path)),
          ),
        if (d == null && !state.hasError)
          const Center(child: CircularProgressIndicator()),
        if (d != null) ...[
          StatusChip(label(stage)),
          if (stage == 'RECONCILING')
            const Text(
              'Waiting for the reconciliation worker to publish the updated plan.',
            ),
          if (d['batch'] is Json)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Batch custody',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    for (final k in [
                      'donatedQty',
                      'available',
                      'reserved',
                      'inTransit',
                      'delivered',
                    ])
                      Text('${label(k)} · ${d['batch'][k]}'),
                  ],
                ),
              ),
            ),
          Text('Integrity', style: Theme.of(context).textTheme.titleLarge),
          if (d['integrity'] is Json)
            for (final k in [
              'batchConserved',
              'cargoConserved',
              'commitmentsConserved',
            ])
              StatusChip(
                '${label(k)} · ${d['integrity'][k] == true ? 'Pass' : 'Fail'}',
                warning: d['integrity'][k] != true,
                icon: d['integrity'][k] == true
                    ? Icons.check_circle_outline
                    : Icons.warning_amber,
              ),
          if (d['mission'] is Json) ...[
            Text('Mission · ${d['mission']['missionId']}'),
            Text('Plan · ${d['mission']['planVersion']}'),
            for (final s in (d['mission']['stops'] as List? ?? const []))
              Text('${s['shelterId']} · ${s['remainingQty']} remaining'),
          ],
          if (next != null)
            FilledButton(
              onPressed: offline || state.isLoading ? null : () => act(next),
              child: Text(label(next).replaceAll('_', ' ')),
            ),
          if (stage != 'READY')
            OutlinedButton(
              onPressed: offline || state.isLoading
                  ? null
                  : () => act('RETRY_CLAIM'),
              child: const Text('Replay original claim'),
            ),
          if ((d['raceAttempts'] as List? ?? const []).isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Recorded claim race',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    for (final a in (d['raceAttempts'] as List))
                      Text(
                        "${a['actor']} · HTTP ${a['statusCode']} · ${a['code'] ?? 'success'} · ${a['durationMs']} ms",
                      ),
                  ],
                ),
              ),
            ),
          if (d['replayMatched'] != null)
            Text('Recorded replay matched · ${d['replayMatched']}'),
          if (evidence != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Last action response · ${evidence!['action']}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    if (evidence!['replayMatched'] != null)
                      Text('Replay matched · ${evidence!['replayMatched']}'),
                    for (final a
                        in (evidence!['attempts'] as List? ?? const []))
                      Text(
                        '${a['actor']} · HTTP ${a['statusCode']} · ${a['code'] ?? 'success'} · ${a['durationMs']} ms',
                      ),
                  ],
                ),
              ),
            ),
          Text('Events', style: Theme.of(context).textTheme.titleLarge),
          for (final e in (d['events'] as List? ?? const []).whereType<Json>())
            EventTile(event: e),
        ],
      ],
    );
  }
}
