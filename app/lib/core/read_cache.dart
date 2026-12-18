import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../features/auth/session.dart';
import 'api.dart';
import 'config.dart';
import 'pending_writes.dart';

final readCacheStoreProvider = Provider<PendingStore>(
  (_) => const SecurePendingStore(),
);

final readCacheProvider = Provider<ReadCache?>((ref) {
  final session = ref.watch(sessionProvider);
  if (session.phase != SessionPhase.approved) return null;
  final identity = ReadCache.identityFromProfile(session.profile);
  if (identity == null) return null;
  return ReadCache(
    identity.scopeKey,
    identity.userId,
    store: ref.watch(readCacheStoreProvider),
  );
});

class CachedRead<T> {
  final T data;
  final DateTime cachedAt;
  const CachedRead(this.data, this.cachedAt);
}

class CacheIdentity {
  final String scopeKey;
  final String userId;
  const CacheIdentity(this.scopeKey, this.userId);
}

// Scoped read-only cache keyed per environment, org/workspace, role, and user.
// Cleared on sign-out so cached records never leak across users.
class ReadCache {
  static const int maxEntries = 32;
  final String scopeKey, userId;
  final PendingStore _store;
  Future<void> _queue = Future.value();

  ReadCache(this.scopeKey, this.userId, {PendingStore? store})
    : _store = store ?? const SecurePendingStore();

  static CacheIdentity? identityFromProfile(Json? p) {
    if (p == null) return null;
    final userId = (p['userId'] ?? '').toString();
    if (userId.isEmpty) return null;
    final org = (p['orgId'] ?? p['scope'] ?? '').toString();
    final workspace = (p['workspaceId'] ?? '').toString();
    final role = (p['role'] ?? '').toString();
    final scopeKey = [org, workspace, role].join('\u001f');
    return CacheIdentity(scopeKey, userId);
  }

  static bool cacheablePath(String path) =>
      !path.startsWith('/lab') && !path.startsWith('/access-requests');

  static String _hash(List<String> parts) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            AppConfig.pool,
            AppConfig.client,
            AppConfig.api,
            ...parts,
          ]),
        ),
      )
      .toString();

  String get _indexKey => 'warmroute.cache.v1.idx.${_hash([scopeKey, userId])}';

  String _entryKey(String path) =>
      'warmroute.cache.v1.${_hash([scopeKey, userId, path])}';

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> saveList(String path, List<Json> items) async {
    if (!cacheablePath(path)) return;
    await _saveRaw(path, items);
  }

  Future<CachedRead<List<Json>>?> loadList(String path) async {
    if (!cacheablePath(path)) return null;
    final raw = await _loadRaw(path);
    if (raw == null || raw.data is! List) return null;
    final items = (raw.data as List)
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    return CachedRead(items, raw.cachedAt);
  }

  Future<void> saveResource(String path, Json data) async {
    if (!cacheablePath(path)) return;
    await _saveRaw(path, data);
  }

  Future<CachedRead<Json>?> loadResource(String path) async {
    if (!cacheablePath(path)) return null;
    final raw = await _loadRaw(path);
    if (raw == null || raw.data is! Map) return null;
    return CachedRead(Map<String, dynamic>.from(raw.data as Map), raw.cachedAt);
  }

  Future<void> _saveRaw(String path, Object payload) => _serial(() async {
    try {
      final entryKey = _entryKey(path);
      final encoded = jsonEncode({
        'cachedAt': DateTime.now().toUtc().toIso8601String(),
        'payload': payload,
      });
      await _store.write(entryKey, encoded);
      final index = await _readIndex();
      index.remove(entryKey);
      index.add(entryKey);
      while (index.length > maxEntries) {
        final evicted = index.removeAt(0);
        try {
          await _store.delete(evicted);
        } catch (_) {}
      }
      await _store.write(_indexKey, jsonEncode(index));
    } catch (_) {
      // Cache persistence failure never breaks live reads.
    }
  });

  Future<CachedRead<Object?>?> _loadRaw(String path) => _serial(() async {
    try {
      final raw = await _store.read(_entryKey(path));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final stamp = DateTime.tryParse(
        (decoded['cachedAt'] ?? '').toString(),
      )?.toLocal();
      if (stamp == null) return null;
      return CachedRead(decoded['payload'], stamp);
    } catch (_) {
      return null;
    }
  });

  Future<List<String>> _readIndex() async {
    try {
      final raw = await _store.read(_indexKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded.map((e) => e.toString()).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> clear() => _serial(() async {
    final index = await _readIndex();
    for (final key in index) {
      try {
        await _store.delete(key);
      } catch (_) {}
    }
    try {
      await _store.delete(_indexKey);
    } catch (_) {}
  });

  static Future<void> clearForProfile(
    Json? profile, {
    PendingStore? store,
  }) async {
    final identity = identityFromProfile(profile);
    if (identity == null) return;
    await ReadCache(identity.scopeKey, identity.userId, store: store).clear();
  }
}
