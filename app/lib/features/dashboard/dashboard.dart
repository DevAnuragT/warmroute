import '../auth/session.dart';
import '../map/map_page.dart';
import '../../app/night.dart';
import '../../app/visualizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../app/async_view.dart';
import '../../app/theme.dart';
import '../../app/weather_card.dart';
import '../../core/api.dart';
import '../../core/catalog.dart';
import '../../core/l10n.dart';
import '../../core/preferences.dart';
import '../missions/mission_detail.dart';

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
    final error = state.error is ApiFailure ? state.error as ApiFailure : null;
    final snap = error != null && error.status >= 400 && error.status < 500
        ? null
        : state.valueOrNull;
    final data = snap?.data;
    final offline = state.hasError || (snap?.stale ?? false);
    void refresh() => ref.invalidate(resourceProvider(path));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.operationsOverview,
          style: Theme.of(context).textTheme.headlineLarge,
        ),
        const WeatherContextBanner(),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _ItemFilter(
              value: item,
              onChanged: (value) => setState(() => item = value),
            ),
            _Filter(
              icon: Icons.calendar_today_outlined,
              semanticLabel: s.t('Date range', 'तारीख की अवधि'),
              value: window,
              options: {
                '': s.allDates,
                'today': s.todayUtc,
                '7d': s.last7DaysUtc,
              },
              onChanged: (value) => setState(() => window = value),
            ),
            if (!offline)
              IconButton(
                tooltip: s.refresh,
                onPressed: state.isLoading ? null : refresh,
                icon: const Icon(Icons.refresh),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (offline)
          ReadStatus(
            updated: snap?.updated,
            failure: error ?? snap?.failure,
            busy: state.isLoading,
            refresh: refresh,
          ),
        if (data == null && !state.hasError)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (data != null)
          _DashboardContent(
            data: data,
            offline: offline,
            strings: s,
            network: item.isEmpty && window.isEmpty,
          ),
      ],
    );
  }
}

class _DashboardContent extends ConsumerWidget {
  final Json data;
  final bool offline;
  final AppStrings strings;
  final bool network;
  const _DashboardContent({
    required this.data,
    required this.offline,
    required this.strings,
    required this.network,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = strings;
    final analytics = data['analytics'] is Json
        ? data['analytics'] as Json
        : const <String, dynamic>{};
    final stock = _rows(data, 'stock');
    final stockByPoint = _rows(data, 'stockByPoint');
    final demands = _rows(data, 'demand');
    final missions = _rows(data, 'activeMissions');
    final events = _rows(data, 'recentEvents');
    final queue = demands.where((r) => _count(r, 'uncoveredNeed') > 0).toList()
      ..sort(
        (a, b) => ['HIGH', 'MEDIUM', 'LOW']
            .indexOf(a['urgency'])
            .compareTo(['HIGH', 'MEDIUM', 'LOW'].indexOf(b['urgency'])),
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (network) ...[
          _DashboardColumns(
            firstFlex: 6,
            first: const CoordinatorMap(),
            second: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final row in stock) ...[
                  Text(
                    _itemName(s, row['itemType']),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  CustodyBar(batch: row, strings: s),
                  const SizedBox(height: 18),
                ],
                _Section(
                  title: s.t('Needs attention', 'ध्यान दें'),
                  children: [
                    if (queue.isEmpty)
                      Text(s.t('No uncovered demand', 'कोई बकाया मांग नहीं')),
                    for (final r in demands.where(
                      (r) => r['reconcileStatus'] == 'PENDING',
                    ))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.warning_amber),
                        title: Text(
                          "${r['name']} · ${s.t('Reconciliation pending', 'मिलान लंबित')}",
                        ),
                        subtitle: Text(
                          r['updatedAt'] == null
                              ? s.t(
                                  'Review pending demand',
                                  'लंबित मांग की समीक्षा करें',
                                )
                              : _pendingAge(s, r['updatedAt']),
                        ),
                        trailing: TextButton(
                          onPressed: offline
                              ? null
                              : () => context.go('/coordinator/shelters'),
                          child: Text(
                            s.t('Review / retry', 'समीक्षा / पुनः प्रयास'),
                          ),
                        ),
                      ),
                    for (final r in queue.take(3))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const ReliefArt(ReliefIcon.shelter, size: 40),
                        title: Text(r['name']?.toString() ?? ''),
                        subtitle: Text(
                          "${_count(r, 'uncoveredNeed')} ${_itemName(s, r['itemType'])} · ${_status(s, r['urgency'])}",
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: offline
                            ? null
                            : () => context.go('/coordinator/shelters'),
                      ),
                    for (final m
                        in missions
                            .where(
                              (m) =>
                                  m['exception'] != null ||
                                  (m['planChange'] != null &&
                                      m['planVersion'] !=
                                          m['acknowledgedVersion']),
                            )
                            .take(2))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const ReliefArt(ReliefIcon.van, size: 40),
                        title: Text(
                          m['exception'] != null ? s.exceptions : s.planUpdated,
                        ),
                        subtitle: Text(
                          "${m['initialQty']} ${_itemName(s, m['itemType'])}",
                        ),
                        onTap: offline
                            ? null
                            : () => context.go(
                                missionRoute(
                                  'COORDINATOR',
                                  m['missionId'].toString(),
                                ),
                              ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
        _DashboardColumns(
          firstFlex: 4,
          first: _Section(
            title: s.t('Operations', 'संचालन'),
            children: [
              _Panel(
                children: [
                  _Metrics(
                    minimumWidth: 78,
                    values: [
                      _Metric(
                        s.t('Active missions', 'सक्रिय मिशन'),
                        _count(data, 'activeMissionCount'),
                      ),
                      _Metric(
                        s.t('Open shelters', 'खुले आश्रय'),
                        _count(data, 'operatingShelters'),
                      ),
                      _Metric(
                        s.exceptions,
                        _count(data, 'exceptionCount'),
                        attention: _count(data, 'exceptionCount') > 0,
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: offline
                          ? null
                          : () => context.go(
                              '/coordinator/missions?exceptions=true',
                            ),
                      icon: const Icon(Icons.flag_outlined, size: 16),
                      label: Text(
                        s.t('Review exceptions', 'अपवादों की समीक्षा करें'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          second: network && stock.isNotEmpty
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (ref.watch(sessionProvider).profile?['labEnabled'] ==
                        true)
                      _Section(
                        title: s.t('Operations Lab', 'संचालन प्रयोगशाला'),
                        children: [
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const ReliefArt(ReliefIcon.blankets),
                            title: Text(
                              s.t(
                                'Two volunteers, one bundle',
                                'दो स्वयंसेवक, एक बंडल',
                              ),
                            ),
                            subtitle: Text(
                              s.t(
                                'Explore reservations and redistribution',
                                'आरक्षण और पुनर्वितरण देखें',
                              ),
                            ),
                            trailing: const Icon(Icons.arrow_forward),
                            onTap: offline
                                ? null
                                : () => context.go('/coordinator/lab'),
                          ),
                        ],
                      )
                    else
                      _Section(
                        title: s.t('Inventory', 'भंडार'),
                        children: [
                          TextButton.icon(
                            onPressed: offline
                                ? null
                                : () => context.go('/coordinator/inventory'),
                            icon: const Icon(Icons.inventory_2_outlined),
                            label: Text(
                              s.t(
                                'View batches and bundles',
                                'बैच और बंडल देखें',
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                )
              : _Section(
                  title: s.t('Stock levels', 'स्टॉक का स्तर'),
                  children: [
                    if (stock.isEmpty)
                      _Panel(
                        children: [
                          Text(
                            s.t(
                              'No stock for this filter.',
                              'इस फ़िल्टर के लिए कोई स्टॉक नहीं है।',
                            ),
                          ),
                        ],
                      )
                    else
                      _Panel(
                        children: [
                          for (final row in stock)
                            _StockRow(
                              row: row,
                              strings: s,
                              title: _itemName(s, row['itemType']),
                            ),
                        ],
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        _ImpactAnalytics(analytics: analytics, strings: s),
        const SizedBox(height: 16),
        _DashboardColumns(
          first: _Section(
            title: s.t('Shelter demand', 'आश्रय की मांग'),
            children: [
              _Panel(
                children: [
                  if (demands.isEmpty)
                    Text(
                      s.t(
                        'No shelter demand for this filter.',
                        'इस फ़िल्टर के लिए किसी आश्रय की मांग नहीं है।',
                      ),
                    ),
                  for (final row in demands) _DemandRow(row: row, strings: s),
                ],
              ),
            ],
          ),
          second: _Section(
            title: s.t(
              'Stock by collection point',
              'संग्रह केंद्र के अनुसार स्टॉक',
            ),
            children: [
              _Panel(
                children: [
                  if (stockByPoint.isEmpty)
                    Text(
                      s.t(
                        'No collection stock for this filter.',
                        'इस फ़िल्टर के लिए संग्रह केंद्र पर कोई स्टॉक नहीं है।',
                      ),
                    ),
                  for (final row in stockByPoint)
                    _StockRow(
                      row: row,
                      strings: s,
                      title:
                          "${row['name']} · ${_itemName(s, row['itemType'])}",
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _DashboardColumns(
          first: _Section(
            title: s.t('Active missions', 'सक्रिय मिशन'),
            children: [
              if (missions.isEmpty)
                _Panel(
                  children: [
                    Text(
                      s.t(
                        'No active missions for this filter.',
                        'इस फ़िल्टर के लिए कोई सक्रिय मिशन नहीं है।',
                      ),
                    ),
                  ],
                ),
              for (final row in missions)
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    title: Text(row['missionId'].toString()),
                    subtitle: Text(
                      "${_status(s, row['status'])} · ${_count(row, 'remainingCargo')} ${s.t('units remaining', 'इकाइयाँ बाकी')}",
                    ),
                    trailing: offline ? null : const Icon(Icons.chevron_right),
                    onTap: offline
                        ? null
                        : () => context.go(
                            missionRoute(
                              'COORDINATOR',
                              row['missionId'].toString(),
                            ),
                          ),
                  ),
                ),
            ],
          ),
          second: _Section(
            title: s.t('Recent activity', 'हाल की गतिविधि'),
            action: offline
                ? null
                : TextButton(
                    onPressed: () => context.go('/coordinator/activity'),
                    child: Text(s.t('View activity', 'गतिविधि देखें')),
                  ),
            children: [
              if (events.isEmpty)
                _Panel(
                  children: [
                    Text(
                      s.t(
                        'No recent events for this filter.',
                        'इस फ़िल्टर के लिए कोई हाल की गतिविधि नहीं है।',
                      ),
                    ),
                  ],
                ),
              for (final row in events) EventTile(event: row),
            ],
          ),
        ),
      ],
    );
  }
}

List<Json> _rows(Json data, String key) =>
    (data[key] as List? ?? const []).whereType<Json>().toList();

num _count(Json data, String key) => data[key] as num? ?? 0;

String _itemName(AppStrings s, Object? value) => switch (value) {
  'BLANKET' => s.blankets,
  'JACKET' => s.jackets,
  _ => _status(s, value),
};

String _status(AppStrings s, Object? value) =>
    s.enumLabel(value).replaceAll('_', ' ');

class _DashboardColumns extends StatelessWidget {
  const _DashboardColumns({
    required this.first,
    required this.second,
    this.firstFlex = 5,
  });

  final Widget first;
  final Widget second;
  final int firstFlex;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth >= 720
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: firstFlex, child: first),
              const SizedBox(width: 16),
              Expanded(flex: 10 - firstFlex, child: second),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, const SizedBox(height: 20), second],
          ),
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.action});

  final String title;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (action case final button?)
          Row(
            children: [
              Expanded(child: heading),
              button,
            ],
          )
        else
          heading,
        const SizedBox(height: 8),
        for (final (index, child) in children.indexed) ...[
          if (index > 0) const SizedBox(height: 8),
          child,
        ],
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0) const Divider(height: 22),
            child,
          ],
        ],
      ),
    ),
  );
}

class _Metric {
  const _Metric(this.label, this.value, {this.detail, this.attention = false});

  final String label;
  final num value;
  final String? detail;
  final bool attention;
}

class _Metrics extends StatelessWidget {
  const _Metrics({
    required this.values,
    required this.minimumWidth,
    this.dense = false,
  });

  final List<_Metric> values;
  final double minimumWidth;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 8.0;
        final fitting = ((box.maxWidth + gap) / (minimumWidth + gap))
            .floor()
            .clamp(1, values.length);
        final columns = values.length == 4 && fitting == 3 ? 2 : fitting;
        return Wrap(
          spacing: gap,
          runSpacing: 10,
          children: [
            for (final metric in values)
              SizedBox(
                width: (box.maxWidth - (columns - 1) * gap) / columns,
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${metric.value}',
                        style:
                            (dense
                                    ? theme.textTheme.titleMedium
                                    : theme.textTheme.headlineMedium)
                                ?.copyWith(
                                  color: metric.attention
                                      ? theme.colorScheme.error
                                      : inkColor(context),
                                  fontWeight: FontWeight.w700,
                                  height: 1.15,
                                ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        metric.label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mutedColor(context),
                          fontWeight: dense ? FontWeight.w500 : FontWeight.w600,
                        ),
                      ),
                      if (metric.detail case final detail?) ...[
                        const SizedBox(height: 3),
                        Text(
                          detail,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: mutedColor(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _StockRow extends StatelessWidget {
  const _StockRow({
    required this.row,
    required this.strings,
    required this.title,
  });

  final Json row;
  final AppStrings strings;
  final String title;

  @override
  Widget build(BuildContext context) {
    final s = strings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: inkColor(context),
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        _Metrics(
          minimumWidth: 62,
          dense: true,
          values: [
            _Metric(s.t('Available', 'उपलब्ध'), _count(row, 'available')),
            _Metric(s.t('Reserved', 'आरक्षित'), _count(row, 'reserved')),
            _Metric(s.t('In transit', 'मार्ग में'), _count(row, 'inTransit')),
            _Metric(s.t('Delivered', 'वितरित'), _count(row, 'delivered')),
          ],
        ),
      ],
    );
  }
}

class _DemandRow extends StatelessWidget {
  const _DemandRow({required this.row, required this.strings});

  final Json row;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final s = strings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "${row['name']} · ${_itemName(s, row['itemType'])}",
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: inkColor(context),
            fontWeight: FontWeight.w700,
          ),
        ),
        if (row['urgency'] != null)
          Text(
            [
              _count(row, 'uncoveredNeed') == 0
                  ? s.t('Covered', 'मांग पूरी')
                  : "${s.t('Urgency', 'प्राथमिकता')} · ${_status(s, row['urgency'])}",
              if (row['reconcileStatus'] == 'PENDING')
                s.t('Reconciliation pending', 'मिलान लंबित'),
            ].join(' · '),
            style: TextStyle(color: mutedColor(context)),
          ),
        const SizedBox(height: 8),
        _Metrics(
          minimumWidth: 84,
          dense: true,
          values: [
            _Metric(
              s.t('Outstanding', 'बाकी मांग'),
              _count(row, 'outstandingNeed'),
            ),
            _Metric(s.t('Committed', 'निर्धारित'), _count(row, 'committed')),
            _Metric(
              s.t('Uncovered', 'अपूर्ण'),
              _count(row, 'uncoveredNeed'),
              attention:
                  row['urgency'] == 'HIGH' && _count(row, 'uncoveredNeed') > 0,
            ),
          ],
        ),
      ],
    );
  }
}

class _ImpactAnalytics extends StatelessWidget {
  const _ImpactAnalytics({required this.analytics, required this.strings});

  final Json analytics;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final s = strings;
    final days = _rows(analytics, 'byDate').take(7).toList();
    final peak = days.fold<num>(0, (max, day) {
      final delivered = _count(day, 'deliveredQty');
      return delivered > max ? delivered : max;
    });

    return _Section(
      title: s.impactAnalytics,
      children: [
        if (analytics['truncated'] == true)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StatusChip(
                    s.t('Partial analytics', 'आंशिक विश्लेषण'),
                    warning: true,
                    icon: Icons.warning_amber,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    s.t(
                      'The event history limit was reached. Some older activity is excluded from these figures. Select a shorter date range for a more complete view.',
                      'घटना इतिहास की सीमा पूरी हुई। इन आँकड़ों में कुछ पुरानी गतिविधियाँ शामिल नहीं हैं। अधिक संपूर्ण दृश्य के लिए कम तिथि अवधि चुनें।',
                    ),
                  ),
                ],
              ),
            ),
          ),
        _Panel(
          children: [
            _Metrics(
              minimumWidth: 140,
              values: [
                _Metric(
                  s.confirmedDelivered,
                  _count(analytics, 'deliveredQty'),
                  detail:
                      "${_count(analytics, 'deliveredEvents')} ${s.t('confirmed receipts', 'पुष्ट रसीदें')}",
                ),
                _Metric(
                  s.uncoveredNeed,
                  _count(analytics, 'uncoveredNeed'),
                  detail:
                      "${_count(analytics, 'outstandingNeed')} ${s.t('needed', 'की मांग')} · ${_count(analytics, 'committedNeed')} ${s.t('committed', 'निर्धारित')}",
                ),
                _Metric(
                  s.returnedCargo,
                  _count(analytics, 'returnedQty'),
                  detail:
                      "${_count(analytics, 'claimedQty')} ${s.t('claimed', 'आरक्षित')}",
                ),
                _Metric(
                  s.expiredOrCancelled,
                  _count(analytics, 'expiredCount') +
                      _count(analytics, 'cancelledCount'),
                  detail:
                      "${_count(analytics, 'expiredCount')} ${s.t('expired', 'समाप्त')} · ${_count(analytics, 'cancelledCount')} ${s.t('cancelled', 'रद्द')}",
                ),
              ],
            ),
            if (days.isNotEmpty)
              _Section(
                title: s.dailyBreakdown,
                children: [
                  for (final day in days)
                    _DeliveryDay(day: day, peak: peak, strings: s),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _DeliveryDay extends StatelessWidget {
  const _DeliveryDay({
    required this.day,
    required this.peak,
    required this.strings,
  });

  final Json day;
  final num peak;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final s = strings;
    final delivered = _count(day, 'deliveredQty');
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text('${day['date']}', style: theme.textTheme.titleSmall),
            Text(
              "${s.t('Delivered', 'वितरित')} $delivered",
              style: theme.textTheme.labelMedium?.copyWith(
                color: primaryAccent(context),
              ),
            ),
          ],
        ),
        if (peak > 0) ...[
          const SizedBox(height: 4),
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: (delivered / peak).clamp(0.0, 1.0),
              minHeight: 6,
              borderRadius: BorderRadius.circular(4),
              color: primaryAccent(context),
              backgroundColor: primaryAccent(context).withValues(alpha: 0.12),
            ),
          ),
        ],
        const SizedBox(height: 4),
        Text(
          "${s.t('Claimed', 'आरक्षित')} ${_count(day, 'claimedQty')}"
          " · ${s.t('Returned', 'वापस')} ${_count(day, 'returnedQty')}"
          " · ${s.t('Expired', 'समाप्त')} ${_count(day, 'expiredCount')}"
          " · ${s.t('Cancelled', 'रद्द')} ${_count(day, 'cancelledCount')}",
          style: theme.textTheme.bodySmall?.copyWith(
            color: mutedColor(context),
          ),
        ),
      ],
    );
  }
}

class _ItemFilter extends ConsumerWidget {
  const _ItemFilter({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    return _Filter(
      icon: Icons.inventory_2_outlined,
      semanticLabel: s.t('Item type', 'सामग्री का प्रकार'),
      value: value,
      options: {'': s.allItems, 'BLANKET': s.blankets, 'JACKET': s.jackets},
      onChanged: onChanged,
    );
  }
}

class _Filter extends StatelessWidget {
  const _Filter({
    required this.icon,
    required this.semanticLabel,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final IconData icon;
  final String semanticLabel;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    label: semanticLabel,
    child: Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: value,
            items: [
              for (final option in options.entries)
                DropdownMenuItem(value: option.key, child: Text(option.value)),
            ],
            selectedItemBuilder: (context) => [
              for (final label in options.values)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: primaryAccent(context)),
                    const SizedBox(width: 7),
                    Text(label, style: Theme.of(context).textTheme.labelLarge),
                    const SizedBox(width: 4),
                  ],
                ),
            ],
            onChanged: (next) {
              if (next != null) onChanged(next);
            },
          ),
        ),
      ),
    ),
  );
}

class EventTile extends ConsumerWidget {
  final Json event;
  const EventTile({super.key, required this.event});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    final detail = event['exception'] is Json
        ? event['exception'] as Json
        : null;
    final date = DateTime.tryParse(
      event['createdAt']?.toString() ?? '',
    )?.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final timestamp = date == null
        ? event['createdAt']?.toString()
        : '${localizations.formatCompactDate(date)} · ${TimeOfDay.fromDateTime(date).format(context)}';
    final action = switch (event['action']) {
      'SHELTER_MANAGER_REQUEST_DECISION' => s.t(
        'Shelter manager request reviewed',
        'आश्रय प्रबंधक अनुरोध की समीक्षा हुई',
      ),
      'DONATION_CREATED' => s.t('Donation recorded', 'दान दर्ज हुआ'),
      'CLAIM' => s.t('Reservation created', 'आरक्षण बनाया गया'),
      'CANCEL' => s.t('Reservation cancelled', 'आरक्षण रद्द हुआ'),
      'EXCEPTION_RECORDED' => s.t('Exception recorded', 'अपवाद दर्ज हुआ'),
      'POINT_CREATED' => s.t(
        'Collection point created',
        'संग्रह केंद्र बनाया गया',
      ),
      'POINT_UPDATED' => s.t(
        'Collection point updated',
        'संग्रह केंद्र अद्यतन हुआ',
      ),
      'SHELTER_CREATED' => s.t('Shelter created', 'आश्रय बनाया गया'),
      'SHELTER_UPDATED' => s.t('Shelter updated', 'आश्रय अद्यतन हुआ'),
      'DEMAND_UPDATED' => s.t(
        'Shelter demand updated',
        'आश्रय की मांग अद्यतन हुई',
      ),
      'PICKUP' => s.t('Pickup confirmed', 'पिकअप की पुष्टि हुई'),
      'ACKNOWLEDGE_PLAN' => s.t('Plan acknowledged', 'योजना स्वीकार हुई'),
      'RECEIPT_PROPOSED' => s.t('Receipt requested', 'रसीद का अनुरोध हुआ'),
      'HANDOVER_QR_ISSUED' => s.t(
        'Handover QR issued',
        'सुपुर्दगी का QR जारी हुआ',
      ),
      'RECONCILE_CANCEL' => s.t(
        'Reservation cancelled after demand update',
        'मांग बदलने के बाद आरक्षण रद्द हुआ',
      ),
      _ => _status(s, event['action']),
    };
    final item = event['itemType'];
    final quantity = event['quantity'];
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: borderColor(context), width: 2)),
      ),
      child: ListTile(
        leading: CircleAvatar(
          radius: 18,
          backgroundColor: primaryAccent(context).withValues(alpha: 0.11),
          foregroundColor: primaryAccent(context),
          child: Icon(switch (event['action']) {
            'PICKUP' => Icons.local_shipping_outlined,
            'CLAIM' => Icons.bookmark_outline,
            'CANCEL' => Icons.undo,
            'DEMAND_UPDATED' => Icons.home_outlined,
            'DONATION_CREATED' => Icons.inventory_2_outlined,
            _ => Icons.history,
          }, size: 19),
        ),
        title: Text(action, style: Theme.of(context).textTheme.titleSmall),
        subtitle: Text(
          [
            ?timestamp,
            if (quantity != null &&
                (quantity != 0 || (item != null && item != '')))
              "${s.t('Qty', 'मात्रा')} $quantity",
            if (item != null && item != '') _itemName(s, item),
            if (detail?['notes'] case final String notes when notes.isNotEmpty)
              notes,
          ].join(' · '),
        ),
        trailing: const Icon(Icons.chevron_right, size: 22),
        onTap: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(action),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final e in event.entries)
                    if (e.value != null && e.value != '')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _eventField(s, e.key),
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            SelectableText('${e.value}'),
                          ],
                        ),
                      ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(s.close),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _eventField(AppStrings s, String key) => switch (key) {
  'eventId' => s.t('Event ID', 'गतिविधि आईडी'),
  'actor' => s.t('Actor ID', 'कार्रवाई करने वाले की आईडी'),
  'action' => s.t('Action code', 'कार्रवाई कोड'),
  'itemType' => s.t('Item type', 'सामग्री का प्रकार'),
  'quantity' => s.t('Quantity', 'मात्रा'),
  'createdAt' => s.t('Timestamp (UTC)', 'समय (UTC)'),
  'missionId' => s.t('Mission ID', 'मिशन आईडी'),
  'batchId' => s.t('Batch ID', 'बैच आईडी'),
  'pointId' => s.t('Collection point ID', 'संग्रह केंद्र आईडी'),
  'shelterId' => s.t('Shelter ID', 'आश्रय आईडी'),
  'reason' => s.t('Reason', 'कारण'),
  'exception' => s.exceptions,
  'correlationId' => s.t('Correlation ID', 'सहसंबंध आईडी'),
  _ => key,
};

class ActivityPage extends ConsumerStatefulWidget {
  const ActivityPage({super.key});
  @override
  ConsumerState<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends ConsumerState<ActivityPage> {
  String item = '';
  String mission = '';
  String action = '';
  final missionInput = TextEditingController();
  final actionInput = TextEditingController();

  @override
  void dispose() {
    missionInput.dispose();
    actionInput.dispose();
    super.dispose();
  }

  void applyFilters() => setState(() {
    mission = missionInput.text.trim();
    action = actionInput.text.trim().toUpperCase();
  });

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(preferencesProvider).strings;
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
        PageHeading(
          eyebrow: s.coordinatorWorkspace,
          title: s.activityTitle,
          subtitle: s.t(
            'Review recorded inventory changes and handovers.',
            'इन्वेंटरी में दर्ज बदलाव और सुपुर्दगी देखें।',
          ),
        ),
        const SizedBox(height: 12),

        LayoutBuilder(
          builder: (context, box) {
            final fieldWidth = box.maxWidth < 560
                ? (box.maxWidth - 8) / 2
                : 180.0;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _ItemFilter(
                  value: item,
                  onChanged: (value) => setState(() => item = value),
                ),
                SizedBox(
                  width: fieldWidth,
                  child: TextField(
                    controller: missionInput,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: s.t('Mission ID', 'मिशन आईडी'),
                    ),
                    onSubmitted: (_) => applyFilters(),
                  ),
                ),
                SizedBox(
                  width: fieldWidth,
                  child: TextField(
                    controller: actionInput,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: s.t('Action code', 'कार्रवाई कोड'),
                    ),
                    onSubmitted: (_) => applyFilters(),
                  ),
                ),
                OutlinedButton(
                  onPressed: applyFilters,
                  child: Text(s.t('Apply filters', 'फ़िल्टर लागू करें')),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        CatalogView(
          path: '/events${query.isEmpty ? '' : '?$query'}',
          builder: (context, rows) => rows.isEmpty
              ? StatePanel(
                  icon: Icons.history,
                  title: s.t('No events', 'कोई गतिविधि नहीं'),
                  text: s.t(
                    'No events match your filters.',
                    'आपके फ़िल्टर से मेल खाने वाली कोई गतिविधि नहीं है।',
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, row) in rows.indexed) ...[
                      if (index > 0) const SizedBox(height: 8),
                      EventTile(event: row),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

String _pendingAge(AppStrings s, Object? raw) {
  final timestamp = DateTime.tryParse(raw.toString());
  if (timestamp == null) {
    return s.t('Review pending demand', 'लंबित मांग की समीक्षा करें');
  }
  final minutes = DateTime.now()
      .difference(timestamp)
      .inMinutes
      .clamp(0, 1 << 31);
  return s.t(
    'Last demand update ${minutes}m ago',
    'अंतिम मांग अपडेट $minutes मिनट पहले',
  );
}
