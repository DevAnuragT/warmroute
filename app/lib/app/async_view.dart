import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/api.dart';
import '../core/catalog.dart';
import '../core/preferences.dart';
import 'theme.dart';

class CatalogView extends ConsumerStatefulWidget {
  final String path;
  final Widget? filters;
  final bool showSync;
  final bool allowStaleNavigation;
  final bool paginated;
  final VoidCallback? onRefresh;
  final Widget Function(BuildContext, List<Json>) builder;
  const CatalogView({
    super.key,
    this.onRefresh,
    this.filters,
    this.showSync = true,
    this.allowStaleNavigation = false,
    this.paginated = false,
    required this.path,
    required this.builder,
  });
  @override
  ConsumerState<CatalogView> createState() => _CatalogViewState();
}

class _CatalogViewState extends ConsumerState<CatalogView> {
  final cursors = <String>[];

  @override
  void didUpdateWidget(CatalogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.path != oldWidget.path) cursors.clear();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.path;
    final pagePath = Uri.parse(base)
        .replace(
          queryParameters: {
            ...Uri.parse(base).queryParameters,
            'limit': '20',
            if (cursors.isNotEmpty) 'cursor': cursors.last,
          },
        )
        .toString();
    final page = widget.paginated
        ? ref.watch(resourceProvider(pagePath))
        : null;
    final value = page == null
        ? ref.watch(catalogProvider(base))
        : page.whenData(
            (snap) => Snapshot(
              (snap.data['items'] as List? ?? const [])
                  .whereType<Json>()
                  .toList(),
              updated: snap.updated,
              stale: snap.stale,
              failure: snap.failure,
            ),
          );
    final next = page?.valueOrNull?.data['nextCursor'] as String?;
    final s = ref.watch(preferencesProvider).strings;
    void refresh() {
      if (widget.paginated) {
        ref.invalidate(resourceProvider(pagePath));
      } else {
        ref.invalidate(catalogProvider(base));
      }
      widget.onRefresh?.call();
    }

    final error = value.error is ApiFailure ? value.error as ApiFailure : null;
    final snap = error != null && error.status >= 400 && error.status < 500
        ? null
        : value.valueOrNull;
    final offline = value.hasError || (snap?.stale ?? false);
    final stamp = snap?.updated;
    final time = stamp == null
        ? null
        : TimeOfDay.fromDateTime(stamp).format(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offline && widget.filters != null) widget.filters!,
        if (offline)
          ReadStatus(
            updated: stamp,
            refresh: refresh,
            busy: value.isLoading,
            failure: error ?? snap?.failure,
          )
        else if (widget.showSync)
          Row(
            children: [
              Expanded(
                child:
                    widget.filters ??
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
                tooltip: widget.filters != null && time != null
                    ? "${s.refresh} · ${s.t('Last updated', 'अंतिम अपडेट')} $time"
                    : s.refresh,
                onPressed: refresh,
                icon: const Icon(Icons.refresh, size: 20),
              ),
            ],
          ),
        if (snap != null)
          ExcludeFocus(
            excluding: offline && !widget.allowStaleNavigation,
            child: IgnorePointer(
              ignoring: offline && !widget.allowStaleNavigation,
              child: widget.paginated && snap.items.isEmpty && next != null
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        s.t(
                          'No matches on this page. Continue to the next page.',
                          'इस पृष्ठ पर कोई परिणाम नहीं है। अगले पृष्ठ पर जाएँ।',
                        ),
                      ),
                    )
                  : widget.builder(context, snap.items),
            ),
          )
        else if (!value.hasError)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(),
            ),
          ),
        if (widget.paginated && (cursors.isNotEmpty || next != null))
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                onPressed: cursors.isEmpty
                    ? null
                    : () => setState(cursors.removeLast),
                child: Text(s.t('Previous', 'पिछला')),
              ),
              Text('${cursors.length + 1}'),
              OutlinedButton(
                onPressed:
                    offline ||
                        value.isLoading ||
                        next == null ||
                        cursors.contains(next)
                    ? null
                    : () => setState(() => cursors.add(next)),
                child: Text(s.t('Next', 'अगला')),
              ),
            ],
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
    this.failure,
  });
  final DateTime? updated;
  final VoidCallback refresh;
  final bool busy;
  final ApiFailure? failure;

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
    final message = switch (failure?.status) {
      401 || 403 => s.t(
        'Access denied. Check your session.',
        'प्रवेश अस्वीकृत। अपना सत्र जाँचें।',
      ),
      404 || 410 => s.t(
        'This record is no longer available.',
        'यह रिकॉर्ड अब उपलब्ध नहीं है।',
      ),
      429 => s.t(
        'Request limit reached. Try again later.',
        'अनुरोध सीमा पूरी हुई। बाद में पुनः प्रयास करें।',
      ),
      final int status when status >= 500 =>
        stamp == null
            ? s.t(
                'Service temporarily unavailable',
                'सेवा अस्थायी रूप से अनुपलब्ध है',
              )
            : s.t(
                'Service unavailable · cached read only',
                'सेवा अनुपलब्ध · सुरक्षित प्रति केवल पढ़ने के लिए',
              ),
      null || 0 => stamp == null ? s.unableToUpdate : s.offlineReadOnly,
      _ => s.t('Unable to update this record', 'यह रिकॉर्ड अपडेट नहीं हो सका'),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            failure != null && failure!.status != 0
                ? Icons.info_outline
                : Icons.cloud_off_outlined,
            size: 18,
            color: accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  message,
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
