import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../app/weather_card.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../../core/preferences.dart';
import '../missions/mission_detail.dart';
import '../missions/offers.dart';

class DashboardPage extends ConsumerStatefulWidget {
  const DashboardPage({super.key});
  @override
  ConsumerState<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends ConsumerState<DashboardPage> {
  String item = '';
  String window = '';

  String _dashboardPath() {
    final now = DateTime.now().toUtc();
    String? startDate;
    String? endDate;
    if (window == 'today') {
      startDate = _utcDate(now);
      endDate = startDate;
    } else if (window == '7d') {
      startDate = _utcDate(now.subtract(const Duration(days: 6)));
      endDate = _utcDate(now);
    }
    final params = <String, String>{
      if (item.isNotEmpty) 'itemType': item,
      'startDate': ?startDate,
      'endDate': ?endDate,
    };
    return Uri(
      path: '/dashboard',
      queryParameters: params.isEmpty ? null : params,
    ).toString();
  }

  static String _utcDate(DateTime value) {
    final mm = value.month.toString().padLeft(2, '0');
    final dd = value.day.toString().padLeft(2, '0');
    return '${value.year}-$mm-$dd';
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(preferencesProvider).strings;
    final path = _dashboardPath();
    final state = ref.watch(resourceProvider(path));
    final snap = state.valueOrNull;
    final d = snap?.data;
    final offline = state.hasError || (snap?.stale ?? false);
    List<Json> rows(String key) =>
        (d?[key] as List? ?? const []).whereType<Json>().toList();
    final analytics = d?['analytics'] is Json
        ? d!['analytics'] as Json
        : const <String, dynamic>{};
    final analyticsDays = (analytics['byDate'] as List? ?? const [])
        .whereType<Json>()
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeading(
          eyebrow: s.coordinatorWorkspace,
          title: s.operationsOverview,
          subtitle: s.t(
            'Stock, shelter demand and active missions across the workspace.',
            'कार्यक्षेत्र में स्टॉक, आश्रय मांग और सक्रिय मिशन।',
          ),
        ),
        const SizedBox(height: 16),
        const WeatherContextBanner(),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<String>(
              value: item,
              items: [
                DropdownMenuItem(value: '', child: Text(s.allItems)),
                DropdownMenuItem(value: 'BLANKET', child: Text(s.blankets)),
                DropdownMenuItem(value: 'JACKET', child: Text(s.jackets)),
              ],
              onChanged: (v) => setState(() => item = v ?? ''),
            ),
            DropdownButton<String>(
              value: window,
              items: [
                DropdownMenuItem(value: '', child: Text(s.allDates)),
                DropdownMenuItem(value: 'today', child: Text(s.todayUtc)),
                DropdownMenuItem(value: '7d', child: Text(s.last7DaysUtc)),
              ],
              onChanged: (v) => setState(() => window = v ?? ''),
            ),
            IconButton(
              tooltip: s.refresh,
              onPressed: () => ref.invalidate(resourceProvider(path)),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (offline)
          StatePanel(
            icon: Icons.cloud_off_outlined,
            title: d != null ? s.offlineReadOnly : s.unableToRefresh,
            text: d == null
                ? state.error.toString()
                : '${s.cachedSnapshotLabel} · ${d['updatedAt']}',
            retry: () => ref.invalidate(resourceProvider(path)),
          ),
        if (d == null && !state.hasError)
          const Center(child: CircularProgressIndicator()),
        if (d != null) ...[
          Text(
            offline
                ? '${s.offlineReadOnly} · ${d['updatedAt']}'
                : 'Snapshot · ${d['updatedAt']}',
            style: TextStyle(color: mutedColor(context)),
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
                                style: TextStyle(color: mutedColor(context)),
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
              onPressed: offline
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
                onTap: offline
                    ? null
                    : () => context.go(
                        missionRoute('COORDINATOR', x['missionId'].toString()),
                      ),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            s.impactAnalytics,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _AnalyticsStatCard(
                label: s.confirmedDelivered,
                value: '${analytics['deliveredQty'] ?? 0}',
                detail:
                    '${analytics['deliveredEvents'] ?? 0} ${s.t('confirmed receipts', 'पुष्ट रसीदें')}',
              ),
              _AnalyticsStatCard(
                label: s.uncoveredNeed,
                value: '${analytics['uncoveredNeed'] ?? 0}',
                detail:
                    '${analytics['outstandingNeed'] ?? 0} ${s.t('need', 'मांग')} · ${analytics['committedNeed'] ?? 0} ${s.t('committed', 'निर्धारित')}',
              ),
              _AnalyticsStatCard(
                label: s.returnedCargo,
                value: '${analytics['returnedQty'] ?? 0}',
                detail:
                    '${analytics['claimedQty'] ?? 0} ${s.t('claimed', 'आरक्षित')}',
              ),
              _AnalyticsStatCard(
                label: s.expiredOrCancelled,
                value:
                    '${(analytics['expiredCount'] as num? ?? 0).toInt() + (analytics['cancelledCount'] as num? ?? 0).toInt()}',
                detail:
                    '${analytics['expiredCount'] ?? 0} ${s.t('expired', 'समाप्त')} · ${analytics['cancelledCount'] ?? 0} ${s.t('cancelled', 'रद्द')}',
              ),
            ],
          ),
          if (analyticsDays.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              s.dailyBreakdown,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final day in analyticsDays.take(7))
              Card(
                child: ListTile(
                  title: Text('${day['date']}'),
                  subtitle: Text(
                    '${s.t('Delivered', 'वितरित')} ${day['deliveredQty'] ?? 0}'
                    ' · ${s.t('Claimed', 'आरक्षित')} ${day['claimedQty'] ?? 0}'
                    ' · ${s.t('Returned', 'वापस')} ${day['returnedQty'] ?? 0}'
                    ' · ${s.t('Expired', 'समाप्त')} ${day['expiredCount'] ?? 0}',
                  ),
                ),
              ),
          ],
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

class _AnalyticsStatCard extends StatelessWidget {
  final String label;
  final String value;
  final String detail;
  const _AnalyticsStatCard({
    required this.label,
    required this.value,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 210,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: mutedColor(context))),
            const SizedBox(height: 4),
            Text(value, style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 2),
            Text(
              detail,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: mutedColor(context)),
            ),
          ],
        ),
      ),
    ),
  );
}

class EventTile extends StatelessWidget {
  final Json event;
  const EventTile({super.key, required this.event});
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(Icons.history, color: primaryAccent(context)),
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
        const WeatherContextBanner(),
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
