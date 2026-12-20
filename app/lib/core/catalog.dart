import 'dart:async';
import 'dart:math';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/auth/session.dart';
import 'api.dart';
import 'read_cache.dart';

class Snapshot {
  final List<Json> items;
  final DateTime updated;
  final bool stale;
  final ApiFailure? failure;
  Snapshot(this.items, {DateTime? updated, this.stale = false, this.failure})
    : updated = updated ?? DateTime.now();
}

class ResourceSnapshot {
  final Json data;
  final DateTime updated;
  final bool stale;
  final ApiFailure? failure;
  ResourceSnapshot(
    this.data, {
    DateTime? updated,
    this.stale = false,
    this.failure,
  }) : updated = updated ?? DateTime.now();
}

// Stagger foreground clients. Historical lists change less often than custody.
final _jitter = Random();
Duration _pollDelay(String path, bool failed) {
  final slow = path.startsWith('/events') || path.startsWith('/analytics');
  final seconds = failed
      ? 30
      : slow
      ? 45
      : 10;
  return Duration(
    milliseconds: seconds * 1000 + _jitter.nextInt(seconds * 200),
  );
}

// Poll only while a screen watches the provider and the app is foregrounded.
final catalogProvider = FutureProvider.autoDispose.family<Snapshot, String>((
  ref,
  path,
) async {
  final api = ref.watch(apiProvider);
  final cache = ref.watch(readCacheProvider);
  var disposed = false;
  var failed = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  Future<void> schedule() async {
    if (disposed) return;
    timer = Timer(_pollDelay(path, failed), () {
      if (disposed) return;
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) {
        ref.invalidateSelf();
      } else {
        schedule();
      }
    });
  }

  try {
    final items = await api.pages(path);
    if (cache != null) unawaited(cache.saveList(path, items));
    return Snapshot(items);
  } on ApiFailure catch (error) {
    failed = true;
    // Never substitute cached workspace data after access denial.
    if (error.status != 0 && error.status < 500) rethrow;
    final cached = await cache?.loadList(path);
    if (cached != null) {
      return Snapshot(
        cached.data,
        updated: cached.cachedAt,
        stale: true,
        failure: error,
      );
    }
    rethrow;
  } finally {
    if (!disposed) schedule();
  }
});

final resourceProvider = FutureProvider.autoDispose
    .family<ResourceSnapshot, String>((ref, path) async {
      final api = ref.watch(apiProvider);
      final cache = ref.watch(readCacheProvider);
      var disposed = false;
      var failed = false;
      Timer? timer;
      ref.onDispose(() {
        disposed = true;
        timer?.cancel();
      });
      void schedule() {
        if (disposed) return;
        timer = Timer(_pollDelay(path, failed), () {
          if (disposed) return;
          final state = WidgetsBinding.instance.lifecycleState;
          if (state == null || state == AppLifecycleState.resumed) {
            ref.invalidateSelf();
          } else {
            schedule();
          }
        });
      }

      try {
        final data = await api.request(path);
        if (cache != null) unawaited(cache.saveResource(path, data));
        return ResourceSnapshot(data);
      } on ApiFailure catch (error) {
        failed = true;
        // Never substitute cached workspace data after access denial.
        if (error.status != 0 && error.status < 500) rethrow;
        final cached = await cache?.loadResource(path);
        if (cached != null) {
          return ResourceSnapshot(
            cached.data,
            updated: cached.cachedAt,
            stale: true,
            failure: error,
          );
        }
        rethrow;
      } finally {
        if (!disposed) schedule();
      }
    });
