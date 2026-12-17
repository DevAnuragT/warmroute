import 'dart:convert';

abstract final class AppConfig {
  static const pool = String.fromEnvironment('COGNITO_USER_POOL_ID');
  static const client = String.fromEnvironment('COGNITO_CLIENT_ID');
  static const api = String.fromEnvironment('API_BASE_URL');
  static bool get configured =>
      pool.contains('_') && client.isNotEmpty && validApi;
  static bool get validApi {
    final uri = Uri.tryParse(api);
    return uri != null &&
        uri.hasAuthority &&
        (uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                ['localhost', '127.0.0.1', '10.0.2.2'].contains(uri.host))) &&
        uri.path.replaceFirst(RegExp(r'/$'), '').endsWith('/v1');
  }

  static String get amplifyConfig => jsonEncode({
    'UserAgent': 'warmroute',
    'Version': '1.0',
    'auth': {
      'plugins': {
        'awsCognitoAuthPlugin': {
          'CognitoUserPool': {
            'Default': {
              'PoolId': pool,
              'AppClientId': client,
              'Region': pool.split('_').first,
            },
          },
          'Auth': {
            'Default': {'authenticationFlowType': 'USER_SRP_AUTH'},
          },
        },
      },
    },
  });
}
