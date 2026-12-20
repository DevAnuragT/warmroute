import 'dart:async';
import 'dart:convert';
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:amplify_auth_cognito/amplify_auth_cognito.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'config.dart';

typedef Json = Map<String, dynamic>;

class ApiFailure implements Exception {
  final int status;
  final String code;
  final String message;
  final String? correlationId;
  const ApiFailure(this.status, this.code, this.message, [this.correlationId]);
  @override
  String toString() => message;
}

class ApiClient {
  final http.Client _client;
  final Future<String> Function({bool refresh})? _tokenProvider;
  final String _baseUrl;
  ApiClient([http.Client? client, this._tokenProvider, String? baseUrl])
    : _client = client ?? http.Client(),
      _baseUrl = (baseUrl ?? AppConfig.api).replaceFirst(RegExp(r'/$'), '');
  static String requestKey() => const Uuid().v4();

  Future<String> _token({bool refresh = false, bool useIdToken = false}) async {
    if (_tokenProvider != null) {
      return _tokenProvider(refresh: refresh);
    }
    final session =
        await Amplify.Auth.fetchAuthSession(
              options: FetchAuthSessionOptions(forceRefresh: refresh),
            )
            as CognitoAuthSession;
    final tokens = session.userPoolTokensResult.valueOrNull;
    if (!session.isSignedIn || tokens == null) {
      throw const ApiFailure(
        401,
        'SESSION_EXPIRED',
        'Your session has expired. Sign in again.',
      );
    }
    return useIdToken ? tokens.idToken.raw : tokens.accessToken.raw;
  }

  Future<Json> request(
    String path, {
    String method = 'GET',
    Json? body,
    String? key,
    bool useIdToken = false,
    String? expectedUserId,
    List<String>? expectedScope,
  }) async {
    if (useIdToken &&
        (!const {
              '/access-requests',
              '/access-requests/shelter-manager',
            }.contains(path) ||
            method != 'POST' ||
            expectedScope != null)) {
      throw ArgumentError('ID tokens are only for verified registration.');
    }
    final abort = Completer<void>();
    Future<http.Response> send(bool refresh) async {
      final token = await _token(refresh: refresh, useIdToken: useIdToken);
      if (expectedUserId != null) {
        try {
          final part = token.split('.')[1];
          final claims =
              jsonDecode(
                    utf8.decode(base64Url.decode(base64Url.normalize(part))),
                  )
                  as Json;
          if (claims['sub'] != expectedUserId) throw const FormatException();
        } catch (_) {
          throw const ApiFailure(
            401,
            'IDENTITY_CHANGED',
            'Sign in with the original account to retry.',
          );
        }
      }
      if (expectedScope != null) {
        final profileRequest = http.AbortableRequest(
          'GET',
          Uri.parse('$_baseUrl/me'),
          abortTrigger: abort.future,
        )..headers['Authorization'] = 'Bearer $token';
        final profileResponse = await http.Response.fromStream(
          await _client.send(profileRequest),
        );
        if (profileResponse.statusCode != 200) {
          throw const ApiFailure(
            403,
            'SCOPE_CHANGED',
            'Verify your approved workspace before retrying.',
          );
        }
        final profile = jsonDecode(profileResponse.body) as Json;
        if (profile['orgId'] != expectedScope[0] ||
            profile['workspaceId'] != expectedScope[1] ||
            profile['userId'] != expectedScope[2]) {
          throw const ApiFailure(
            403,
            'SCOPE_CHANGED',
            'Sign in to the original workspace to retry.',
          );
        }
      }
      if (abort.isCompleted) throw TimeoutException('Request expired');
      final uri = Uri.parse(_baseUrl + path);
      final headers = {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        'Idempotency-Key': ?key,
      };
      final request = http.AbortableRequest(
        method,
        uri,
        abortTrigger: abort.future,
      )..headers.addAll(headers);
      if (body != null) request.body = jsonEncode(body);
      return http.Response.fromStream(await _client.send(request));
    }

    try {
      Future<http.Response> perform() async {
        var response = await send(false);
        if (response.statusCode == 401) response = await send(true);
        return response;
      }

      final response = await perform().timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          abort.complete();
          throw TimeoutException('Request expired');
        },
      );
      Json data = {};
      if (response.body.isNotEmpty) {
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Json) data = decoded;
        } on FormatException {
          if (response.statusCode >= 200 && response.statusCode < 300) {
            throw const ApiFailure(
              502,
              'INVALID_RESPONSE',
              'The service returned an invalid response.',
            );
          }
        }
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiFailure(
          response.statusCode,
          data['code']?.toString() ?? 'HTTP_ERROR',
          data['message']?.toString() ?? 'Request failed. Please try again.',
          data['correlationId']?.toString(),
        );
      }
      return data;
    } on ApiFailure {
      rethrow;
    } on AuthException {
      throw const ApiFailure(
        401,
        'SESSION_EXPIRED',
        'Your session has expired. Sign in again.',
      );
    } catch (_) {
      throw const ApiFailure(
        0,
        'UNAVAILABLE',
        'Unable to reach the service. Check your connection and try again.',
      );
    }
  }

  Future<List<Json>> pages(String path) async {
    final items = <Json>[];
    String? cursor;
    final seen = <String>{};
    do {
      final separator = path.contains('?') ? '&' : '?';
      final page = await request(
        '$path${cursor == null ? '' : '${separator}cursor=${Uri.encodeQueryComponent(cursor)}'}',
      );
      final rows = page['items'] as List? ?? const [];
      items.addAll(rows.whereType<Json>());
      cursor = page['nextCursor'] as String?;
    } while (cursor != null && cursor.isNotEmpty && seen.add(cursor));
    return items;
  }
}
