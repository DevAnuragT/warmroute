import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/auth/session.dart';
import 'pending_writes.dart';

final pendingWritesProvider = Provider<PendingWrites>((ref) {
  final session = ref.watch(sessionProvider);
  final p = session.profile;
  if (p == null) throw const PendingStorageFailure();
  final scope = [p['orgId'], p['workspaceId'], p['userId']];
  if (scope.any((v) => v == null || v.toString().isEmpty)) {
    throw const PendingStorageFailure();
  }
  return PendingWrites(
    scope.join('\u001f'),
    p['userId'].toString(),
    ref.read(apiProvider),
  );
});

final pendingListProvider = FutureProvider.autoDispose<List<PendingWrite>>(
  (ref) => ref.watch(pendingWritesProvider).list(),
);
