import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'l10n.dart';

final weatherClientProvider = Provider<http.Client>((_) => http.Client());

class WeatherContext {
  final double temperatureC;
  final double apparentC;
  final double windKmh;
  final int weatherCode;
  final String observedAt;
  final String source;
  const WeatherContext({
    required this.temperatureC,
    required this.apparentC,
    required this.windKmh,
    required this.weatherCode,
    required this.observedAt,
    this.source = 'Open-Meteo',
  });

  String conditionLabel(AppStrings s) => switch (weatherCode) {
    0 => s.t('Clear sky', 'साफ़ आकाश'),
    1 || 2 || 3 => s.t('Partly cloudy', 'आंशिक बादल'),
    45 || 48 => s.t('Foggy', 'कोहरा'),
    >= 51 && <= 67 => s.t('Rain / drizzle', 'बूँदाबाँदी / बारिश'),
    >= 71 && <= 77 => s.t('Snow', 'बर्फ़बारी'),
    >= 80 && <= 99 => s.t('Showers / storm', 'तेज़ बौछार / तूफ़ान'),
    _ => s.t('Observed', 'दर्ज मौसम'),
  };
}

// Optional, keyless South Delhi weather context (AIIMS / Green Park coordinates).
// Failures degrade silently to null and never affect stock or shelter demand.
final weatherProvider = FutureProvider.autoDispose<WeatherContext?>((
  ref,
) async {
  final client = ref.watch(weatherClientProvider);
  try {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': '28.5672',
      'longitude': '77.2100',
      'current':
          'temperature_2m,apparent_temperature,wind_speed_10m,weather_code',
      'timezone': 'UTC',
    });
    final res = await client.get(uri).timeout(const Duration(seconds: 5));
    if (res.statusCode != 200 || res.body.isEmpty) return null;
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) return null;
    final current = decoded['current'];
    if (current is! Map<String, dynamic>) return null;
    final temp = current['temperature_2m'];
    final feels = current['apparent_temperature'];
    final wind = current['wind_speed_10m'];
    final code = current['weather_code'];
    final time = (current['time'] ?? '').toString();
    if (temp is! num || feels is! num || wind is! num || code is! num) {
      return null;
    }
    return WeatherContext(
      temperatureC: temp.toDouble(),
      apparentC: feels.toDouble(),
      windKmh: wind.toDouble(),
      weatherCode: code.toInt(),
      observedAt: time.isEmpty ? 'UTC' : '${time}Z',
    );
  } catch (_) {
    return null;
  }
});
