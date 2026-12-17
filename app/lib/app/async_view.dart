import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/catalog.dart';
import 'theme.dart';

class CatalogView extends ConsumerWidget {
  final String path;
  final Widget Function(BuildContext, List<Json>) builder;
  const CatalogView({super.key, required this.path, required this.builder});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(catalogProvider(path));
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
              color: muted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                value.hasError
                    ? 'Update failed${time == null ? '' : ' · Last updated $time'}'
                    : value.isLoading
                    ? 'Refreshing'
                    : time == null
                    ? 'Loading'
                    : 'Last updated $time',
                style: const TextStyle(color: muted, fontSize: 13),
              ),
            ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (value.hasError) ...[
          StatePanel(
            icon: Icons.cloud_off_outlined,
            title: 'Unable to update',
            text: value.error is ApiFailure
                ? (value.error as ApiFailure).message
                : 'Please try again.',
            retry: refresh,
          ),
          if (stamp != null)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Showing the last successful update. Actions are unavailable until refreshed.',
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
