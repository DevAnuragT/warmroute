import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/auth/session.dart';
import 'api.dart';

class Snapshot {
  final List<Json> items;
  final DateTime updated;
  Snapshot(this.items) : updated = DateTime.now();
}

// Poll only while a screen watches the provider and the app is foregrounded.
final catalogProvider = FutureProvider.autoDispose.family<Snapshot, String>((
  ref,
  path,
) async {
  final api = ref.watch(apiProvider);
  var disposed = false;
  var failed = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  Future<void> schedule() async {
    if (disposed) return;
    timer = Timer(Duration(seconds: failed ? 30 : 10), () {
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
    return Snapshot(await api.pages(path));
  } catch (_) {
    failed = true;
    rethrow;
  } finally {
    if (!disposed) schedule();
  }
});

final resourceProvider = FutureProvider.autoDispose.family<Json, String>((
  ref,
  path,
) async {
  final api = ref.watch(apiProvider);
  var disposed = false;
  var failed = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  void schedule() {
    if (disposed) return;
    timer = Timer(Duration(seconds: failed ? 30 : 10), () {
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
    return await api.request(path);
  } catch (_) {
    failed = true;
    rethrow;
  } finally {
    if (!disposed) schedule();
  }
});
