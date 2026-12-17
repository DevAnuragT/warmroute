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
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.thermostat_outlined, color: primaryAccent(context)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${s.southDelhiWeather} · ${weather.temperatureC.toStringAsFixed(1)}°C '
                      '(${s.t('feels', 'महसूस')} ${weather.apparentC.toStringAsFixed(1)}°C) · '
                      '${weather.conditionLabel(s)} · '
                      '${s.t('Wind', 'हवा')} ${weather.windKmh.toStringAsFixed(1)} km/h',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${s.t('Source', 'स्रोत')}: ${weather.source} · ${weather.observedAt} · ${s.weatherAdvisoryNote}',
                      style: TextStyle(
                        fontSize: 12,
                        color: mutedColor(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
