import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/catalog.dart';
import '../core/preferences.dart';
import 'theme.dart';

class CatalogView extends ConsumerWidget {
  final String path;
  final Widget Function(BuildContext, List<Json>) builder;
  const CatalogView({super.key, required this.path, required this.builder});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(catalogProvider(path));
    final s = ref.watch(preferencesProvider).strings;
    void refresh() => ref.invalidate(catalogProvider(path));
    final snap = value.valueOrNull;
    final offline = value.hasError || (snap?.stale ?? false);
    final stamp = snap?.updated;
    final time = stamp == null
        ? null
        : TimeOfDay.fromDateTime(stamp).format(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              value.isRefreshing
                  ? Icons.sync
                  : offline
                  ? Icons.cloud_off_outlined
                  : Icons.schedule,
              size: 17,
              color: mutedColor(context),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                offline
                    ? '${s.offlineReadOnly}${time == null ? '' : ' · ${s.cachedSnapshotLabel} $time'}'
                    : value.isLoading
                    ? s.refreshing
                    : time == null
                    ? s.loading
                    : '${s.t('Last updated', 'अंतिम अपडेट')} $time',
                style: TextStyle(color: mutedColor(context), fontSize: 13),
              ),
            ),
            IconButton(
              tooltip: s.refresh,
              onPressed: refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (offline) ...[
          StatePanel(
            icon: Icons.cloud_off_outlined,
            title: snap != null ? s.offlineReadOnly : s.unableToUpdate,
            text: snap != null
                ? s.t(
                    'Showing cached data. Actions are disabled until refreshed.',
                    'कैश किया गया डेटा दिखाया जा रहा है। रीफ़्रेश होने तक क्रियाएँ बंद हैं।',
                  )
                : value.error is ApiFailure
                ? (value.error as ApiFailure).message
                : s.t('Please try again.', 'कृपया पुनः प्रयास करें।'),
            retry: refresh,
          ),
        ],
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
