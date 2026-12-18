import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/preferences.dart';
import '../core/weather.dart';
import 'theme.dart';

class WeatherContextBanner extends ConsumerWidget {
  const WeatherContextBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final weather = ref.watch(weatherProvider).valueOrNull;
    if (weather == null) return const SizedBox.shrink();
    final s = ref.watch(preferencesProvider).strings;
    return Padding(
      padding: const EdgeInsets.only(bottom: 0),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 10),
        dense: true,
        visualDensity: VisualDensity.compact,
        minTileHeight: 40,
        shape: const Border(),
        collapsedShape: const Border(),
        leading: Icon(
          Icons.thermostat_outlined,
          color: primaryAccent(context),
          size: 20,
        ),
        title: Text(
          '${s.southDelhiWeather} · ${weather.temperatureC.toStringAsFixed(1)}°C · ${weather.conditionLabel(s)}',
          style: TextStyle(
            color: mutedColor(context),
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              "${s.t('Feels like', 'महसूस')} ${weather.apparentC.toStringAsFixed(1)}°C · ${s.t('Wind', 'हवा')} ${weather.windKmh.toStringAsFixed(1)} km/h\n"
              "${s.t('Source', 'स्रोत')}: ${weather.source} · ${weather.observedAt} · ${s.weatherAdvisoryNote}",
              style: TextStyle(fontSize: 12, color: mutedColor(context)),
            ),
          ),
        ],
      ),
    );
  }
}
