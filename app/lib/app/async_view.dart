import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/catalog.dart';
import '../core/preferences.dart';
import 'theme.dart';

class CatalogView extends ConsumerWidget {
  final String path;
  final Widget? filters;
  final bool showSync;
  final VoidCallback? onRefresh;
  final Widget Function(BuildContext, List<Json>) builder;
  const CatalogView({
    super.key,
    this.onRefresh,
    this.filters,
    this.showSync = true,
    required this.path,
    required this.builder,
  });
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(catalogProvider(path));
    final s = ref.watch(preferencesProvider).strings;
    void refresh() {
      ref.invalidate(catalogProvider(path));
      onRefresh?.call();
    }

    final snap = value.valueOrNull;
    final offline = value.hasError || (snap?.stale ?? false);
    final stamp = snap?.updated;
    final time = stamp == null
        ? null
        : TimeOfDay.fromDateTime(stamp).format(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offline && filters != null) filters!,
        if (offline)
          ReadStatus(updated: stamp, refresh: refresh, busy: value.isLoading)
        else if (showSync)
          Row(
            children: [
              Expanded(
                child:
                    filters ??
                    Text(
                      value.isLoading
                          ? s.refreshing
                          : time == null
                          ? s.loading
                          : "${s.t('Last updated', 'अंतिम अपडेट')} $time",
                      style: TextStyle(
                        color: mutedColor(context),
                        fontSize: 12,
                      ),
                    ),
              ),
              IconButton(
                tooltip: filters != null && time != null
                    ? "${s.refresh} · ${s.t('Last updated', 'अंतिम अपडेट')} $time"
                    : s.refresh,
                onPressed: refresh,
                icon: const Icon(Icons.refresh, size: 20),
              ),
            ],
          ),
        if (snap != null)
          ExcludeFocus(
            excluding: offline,
            child: IgnorePointer(
              ignoring: offline,
              child: builder(context, snap.items),
            ),
          )
        else if (!value.hasError)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(),
            ),
          ),
      ],
    );
  }
}

class ReadStatus extends ConsumerWidget {
  const ReadStatus({
    super.key,
    required this.updated,
    required this.refresh,
    this.busy = false,
  });
  final DateTime? updated;
  final VoidCallback refresh;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(preferencesProvider).strings;
    final stamp = updated?.toLocal();
    final accent = isDarkTheme(context)
        ? const Color(0xffffbc7d)
        : const Color(0xff85410c);
    final time = stamp == null
        ? null
        : DateUtils.isSameDay(stamp, DateTime.now())
        ? TimeOfDay.fromDateTime(stamp).format(context)
        : MaterialLocalizations.of(context).formatCompactDate(stamp);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_off_outlined, size: 18, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  stamp == null ? s.unableToUpdate : s.offlineReadOnly,
                  style: TextStyle(
                    color: accent,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (time != null)
                  Text(
                    time,
                    semanticsLabel: '${s.cachedSnapshotLabel} $time',
                    style: TextStyle(color: mutedColor(context), fontSize: 12),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: s.refresh,
            onPressed: busy ? null : refresh,
            icon: Icon(
              busy ? Icons.sync : Icons.refresh,
              size: 20,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}
