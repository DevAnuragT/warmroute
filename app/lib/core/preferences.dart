import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'l10n.dart';
import 'pending_writes.dart';

enum AppLanguage { en, hi }

final preferencesProvider = ChangeNotifierProvider<AppPreferences>(
  (ref) => AppPreferences(),
);

class AppPreferences extends ChangeNotifier {
  static const _key = 'warmroute.preferences.v1';
  final PendingStore _store;

  AppLanguage _language = AppLanguage.en;
  ThemeMode _themeMode = ThemeMode.light;

  AppPreferences({PendingStore? store})
    : _store = store ?? const SecurePendingStore();

  AppLanguage get language => _language;
  ThemeMode get themeMode => _themeMode;
  AppStrings get strings => AppStrings(_language);

  Future<void> load() async {
    try {
      final raw = await _store.read(_key);
      if (raw == null || raw.isEmpty) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      _language = data['language'] == 'hi' ? AppLanguage.hi : AppLanguage.en;
      _themeMode = data['theme'] == 'dark' ? ThemeMode.dark : ThemeMode.light;
      notifyListeners();
    } catch (_) {
      // Keep default light/English preferences if storage is unavailable.
    }
  }

  Future<void> setLanguage(AppLanguage value) async {
    if (_language == value) return;
    _language = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setThemeMode(ThemeMode value) async {
    if (_themeMode == value) return;
    _themeMode = value;
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() async {
    try {
      await _store.write(
        _key,
        jsonEncode({
          'language': _language.name,
          'theme': _themeMode == ThemeMode.dark ? 'dark' : 'light',
        }),
      );
    } catch (_) {
      // Preference persistence is best-effort.
    }
  }
}
