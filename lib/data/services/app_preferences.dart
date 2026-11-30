import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persisted UI preferences using standard platform preferences only.
///
/// Never accesses the macOS login Keychain and never initializes AI providers.
class AppPreferencesController extends ChangeNotifier {
  /// Creates a preferences controller starting on [initialThemeMode].
  AppPreferencesController({ThemeMode initialThemeMode = ThemeMode.system})
    : _themeMode = initialThemeMode;

  /// `SharedPreferences` key for the selected [ThemeMode].
  static const themeModeKey = 'atlas.app.theme_mode.v1';

  ThemeMode _themeMode;
  bool _disposed = false;

  /// Active application theme mode (`system`, `light`, or `dark`).
  ThemeMode get themeMode => _themeMode;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Loads persisted preferences non-fatally.
  Future<void> load() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      if (_disposed) return;
      final saved = preferences.getString(themeModeKey);
      final next = switch (saved) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      if (next != _themeMode) {
        _themeMode = next;
        notifyListeners();
      }
    } on Object {
      // Non-fatal when platform preferences are unavailable in tests.
    }
  }

  /// Updates [themeMode] immediately and persists it to platform preferences.
  Future<void> setThemeMode(ThemeMode mode) async {
    if (mode == _themeMode) return;
    _themeMode = mode;
    if (!_disposed) notifyListeners();
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(themeModeKey, mode.name);
    } on Object {
      // Non-fatal when platform preferences are unavailable in tests.
    }
  }
}
