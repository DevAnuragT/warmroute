import 'dart:math' as math;
import 'package:url_launcher/url_launcher.dart';

double? toDouble(Object? value) => value is num ? value.toDouble() : null;

double haversineKm(double lat1, double lng1, double lat2, double lng2) {
  const earthRadiusKm = 6371.0;
  const rad = math.pi / 180.0;
  final dLat = (lat2 - lat1) * rad;
  final dLng = (lng2 - lng1) * rad;
  final sinLat = math.sin(dLat / 2);
  final sinLng = math.sin(dLng / 2);
  final a =
      sinLat * sinLat +
      math.cos(lat1 * rad) * math.cos(lat2 * rad) * sinLng * sinLng;
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(math.max(0.0, 1 - a)));
  return earthRadiusKm * c;
}

Uri externalMapsUri({
  double? originLat,
  double? originLng,
  double? destLat,
  double? destLng,
  required String query,
}) {
  if (originLat != null &&
      originLng != null &&
      destLat != null &&
      destLng != null) {
    return Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'origin': '$originLat,$originLng',
      'destination': '$destLat,$destLng',
    });
  }
  if (destLat != null && destLng != null) {
    return Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': '$destLat,$destLng',
    });
  }
  return Uri.https('www.google.com', '/maps/search/', {
    'api': '1',
    'query': query,
  });
}

Future<bool> openExternalMaps({
  double? originLat,
  double? originLng,
  double? destLat,
  double? destLng,
  required String query,
}) async {
  final uri = externalMapsUri(
    originLat: originLat,
    originLng: originLng,
    destLat: destLat,
    destLng: destLng,
    query: query,
  );
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}
