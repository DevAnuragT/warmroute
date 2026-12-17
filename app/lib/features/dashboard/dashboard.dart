import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../missions/mission_detail.dart';
import '../missions/offers.dart';

class DashboardPage extends ConsumerStatefulWidget {
  const DashboardPage({super.key});
  @override
  ConsumerState<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends ConsumerState<DashboardPage> {
  String item = '';
  @override
  Widget build(BuildContext context) {
    final path = '/dashboard${item.isEmpty ? '' : '?itemType=$item'}';
    final state = ref.watch(resourceProvider(path));
    final d = state.valueOrNull;
    List<Json> rows(String key) =>
        (d?[key] as List? ?? const []).whereType<Json>().toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeading(
          eyebrow: 'Coordinator workspace',
          title: 'Operations overview',
          subtitle:
              'Stock, shelter demand and active missions across the workspace.',
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<String>(
              value: item,
              items: const [
                DropdownMenuItem(value: '', child: Text('All items')),
                DropdownMenuItem(value: 'BLANKET', child: Text('Blankets')),
                DropdownMenuItem(value: 'JACKET', child: Text('Jackets')),
              ],
              onChanged: (v) => setState(() => item = v ?? ''),
            ),
            IconButton(
              tooltip: 'Refresh dashboard',
              onPressed: () => ref.invalidate(resourceProvider(path)),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (state.hasError)
          StatePanel(
            icon: Icons.cloud_off_outlined,
            title: 'Unable to refresh',
            text: d == null
                ? state.error.toString()
                : 'Showing last successful snapshot.',
          ),
        if (d == null && !state.hasError)
          const Center(child: CircularProgressIndicator()),
        if (d != null) ...[
          Text(
            state.hasError
                ? 'Stale · ${d['updatedAt']}'
                : 'Snapshot · ${d['updatedAt']}',
            style: const TextStyle(color: muted),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) => Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final stock in rows('stock'))
                  for (final bucket in const {
                    'available': 'Available',
                    'reserved': 'Reserved',
                    'inTransit': 'In transit',
                    'delivered': 'Delivered',
                  }.entries)
                    SizedBox(
                      width: box.maxWidth >= 900
                          ? (box.maxWidth - 36) / 4
                          : box.maxWidth >= 500
                          ? (box.maxWidth - 12) / 2
                          : box.maxWidth,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${label(stock['itemType'])}s · ${bucket.value}',
                                style: const TextStyle(color: muted),
                              ),
                              Text(
                                '${stock[bucket.key]}',
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineLarge,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Active missions · ${d['activeMissionCount']}   |   Exceptions · ${d['exceptionCount']}',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text('Operating shelters · ${d['operatingShelters']}'),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: state.hasError
                  ? null
                  : () => context.go('/coordinator/missions?exceptions=true'),
              child: const Text('Review exceptions'),
            ),
          ),
          const SizedBox(height: 16),
          Text('Shelter demand', style: Theme.of(context).textTheme.titleLarge),
          for (final x in rows('demand'))
            Card(
              child: ListTile(
                title: Text('${x['name']} · ${label(x['itemType'])}s'),
                subtitle: Text(
                  'Outstanding ${x['outstandingNeed']} · Committed ${x['committed']} · Uncovered ${x['uncoveredNeed']} · ${label(x['urgency'])}'
                  '${x['reconcileStatus'] == 'PENDING' ? ' · Reconciliation pending' : ''}',
                ),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            'Collection stock',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          for (final x in rows('stockByPoint'))
            Card(
              child: ListTile(
                title: Text('${x['name']} · ${label(x['itemType'])}s'),
                subtitle: Text(
                  'Available ${x['available']} · Reserved ${x['reserved']} · Transit ${x['inTransit']} · Delivered ${x['delivered']}',
                ),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            'Active missions',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          for (final x in rows('activeMissions'))
            Card(
              child: ListTile(
                title: Text('${x['missionId']} · ${label(x['status'])}'),
                subtitle: Text('${x['remainingCargo']} remaining'),
                onTap: state.hasError
                    ? null
                    : () => context.go(
                        missionRoute('COORDINATOR', x['missionId'].toString()),
                      ),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            'Recent activity',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          for (final x in rows('recentEvents')) EventTile(event: x),
        ],
      ],
    );
  }
}

class EventTile extends StatelessWidget {
  final Json event;
  const EventTile({super.key, required this.event});
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.history, color: forest),
      title: Text(label(event['action']).replaceAll('_', ' ')),
      subtitle: Text(
        '${event['createdAt']} · ${event['actor']}'
        '${event['quantity'] == null ? '' : ' · Qty ${event['quantity']}'}'
        '${event['exception'] is Json ? '\n${event['exception']['notes']}' : ''}',
      ),
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(label(event['action'])),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final e in event.entries)
                  if (e.value != null) SelectableText('${e.key}: ${e.value}'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    ),
  );
}

class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key});
  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  String item = '';
  String mission = '';
  String action = '';
  @override
  Widget build(BuildContext context) {
    final query = Uri(
      queryParameters: {
        if (item.isNotEmpty) 'itemType': item,
        if (mission.isNotEmpty) 'missionId': mission,
        if (action.isNotEmpty) 'action': action,
      },
    ).query;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PageHeading(
          eyebrow: 'Coordinator workspace',
          title: 'Activity',
          subtitle: 'Review recorded inventory and custody events.',
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            DropdownButton<String>(
              value: item,
              items: const [
                DropdownMenuItem(value: '', child: Text('All items')),
                DropdownMenuItem(value: 'BLANKET', child: Text('Blankets')),
                DropdownMenuItem(value: 'JACKET', child: Text('Jackets')),
              ],
              onChanged: (v) => setState(() => item = v ?? ''),
            ),
            SizedBox(
              width: 220,
              child: TextField(
                decoration: const InputDecoration(labelText: 'Mission ID'),
                onSubmitted: (v) => setState(() => mission = v.trim()),
              ),
            ),
            SizedBox(
              width: 180,
              child: TextField(
                decoration: const InputDecoration(labelText: 'Action'),
                onSubmitted: (v) => setState(() => action = v.trim()),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        CatalogView(
          path: '/events${query.isEmpty ? '' : '?$query'}',
          builder: (context, rows) => rows.isEmpty
              ? const StatePanel(
                  icon: Icons.history,
                  title: 'No events',
                  text: 'No matching events were returned.',
                )
              : Column(
                  children: [for (final row in rows) EventTile(event: row)],
                ),
        ),
      ],
    );
  }
}
