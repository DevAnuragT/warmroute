import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api.dart';
import 'config.dart';

class PendingWrite {
  final String path, method, key, title;
  final Json body;
  const PendingWrite(this.path, this.method, this.key, this.title, this.body);
  String get slot => '$method $path';
  Json toJson() => {
    'path': path,
    'method': method,
    'key': key,
    'title': title,
    'body': body,
  };
  factory PendingWrite.fromJson(Json j) => PendingWrite(
    j['path'] as String,
    j['method'] as String,
    j['key'] as String,
    j['title'] as String,
    j['body'] as Json,
  );
}

class PendingStorageFailure implements Exception {
  const PendingStorageFailure();
  @override
  String toString() =>
      'Secure retry storage is unavailable. No new request can be sent safely.';
}

// One journal per approved identity and environment.
class PendingWrites {
  final String scope, userId;
  final ApiClient api;
  PendingWrites(this.scope, this.userId, this.api);
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
  );
  static Future<void> _queue = Future.value();
  String get _storageKey =>
      'warmroute.pending.v1.${sha256.convert(utf8.encode(jsonEncode([AppConfig.pool, AppConfig.client, AppConfig.api, scope])))}';

  Future<T> _serial<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<Map<String, PendingWrite>> _read() async {
    try {
      final raw = await _storage.read(key: _storageKey);
      if (raw == null) return {};
      final data = jsonDecode(raw) as Json;
      return data.map((k, v) => MapEntry(k, PendingWrite.fromJson(v as Json)));
    } catch (_) {
      throw const PendingStorageFailure();
    }
  }

  Future<void> _save(Map<String, PendingWrite> entries) async {
    try {
      if (entries.isEmpty) {
        await _storage.delete(key: _storageKey);
      } else {
        await _storage.write(
          key: _storageKey,
          value: jsonEncode(entries.map((k, v) => MapEntry(k, v.toJson()))),
        );
        final saved = await _storage.read(key: _storageKey);
        if (saved == null ||
            saved !=
                jsonEncode(entries.map((k, v) => MapEntry(k, v.toJson())))) {
          throw const PendingStorageFailure();
        }
      }
    } catch (_) {
      throw const PendingStorageFailure();
    }
  }

  Future<List<PendingWrite>> list() =>
      _serial(() async => (await _read()).values.toList());
  Future<PendingWrite?> lookup(String method, String path) =>
      _serial(() async => (await _read())['$method $path']);

  Future<Json> send(PendingWrite proposed) async {
    // Persist the exact request before network I/O. A pre-existing request
    // must be explicitly reviewed by the caller before retrying.
    final entry = await _serial(() async {
      final entries = await _read();
      final existing = entries[proposed.slot];
      if (existing != null && existing.key != proposed.key) {
        throw const PendingStorageFailure();
      }
      entries[proposed.slot] = proposed;
      await _save(entries);
      return proposed;
    });
    Future<void> clear() => _serial(() async {
      final entries = await _read();
      if (entries[entry.slot]?.key == entry.key) {
        entries.remove(entry.slot);
        await _save(entries);
      }
    });
    try {
      final result = await api.request(
        entry.path,
        method: entry.method,
        key: entry.key,
        body: entry.body,
        expectedUserId: userId,
        expectedScope: scope.split('\u001f'),
      );
      await clear();
      return result;
    } on ApiFailure catch (e) {
      if (e.status == 400 || e.status == 409 || e.status == 422) await clear();
      rethrow;
    }
  }
}
