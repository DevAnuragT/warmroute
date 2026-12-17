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
    final stamp = value.valueOrNull?.updated;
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
                  : value.hasError
                  ? Icons.cloud_off_outlined
                  : Icons.schedule,
              size: 17,
              color: mutedColor(context),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                value.hasError
                    ? '${s.unableToUpdate}${time == null ? '' : ' · ${s.t('Last updated', 'अंतिम अपडेट')} $time'}'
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
        if (value.hasError) ...[
          StatePanel(
            icon: Icons.cloud_off_outlined,
            title: s.unableToUpdate,
            text: value.error is ApiFailure
                ? (value.error as ApiFailure).message
                : s.t('Please try again.', 'कृपया पुनः प्रयास करें।'),
            retry: refresh,
          ),
          if (stamp != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                s.t(
                  'Showing the last successful update. Actions are unavailable until refreshed.',
                  'अंतिम सफल अपडेट दिखाया जा रहा है। रीफ़्रेश होने तक क्रियाएँ उपलब्ध नहीं हैं।',
                ),
              ),
            ),
        ],
        if (value.hasValue)
          ExcludeFocus(
            excluding: value.hasError,
            child: IgnorePointer(
              ignoring: value.hasError,
              child: builder(context, value.value!.items),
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
