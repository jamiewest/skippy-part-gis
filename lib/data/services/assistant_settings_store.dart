import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:riverside_atlas/domain/models/assistant_settings.dart';

/// Device-local provider settings; secrets never enter the GIS database.
class AssistantSettingsStore {
  const AssistantSettingsStore({this.storage = const FlutterSecureStorage()});

  static bool get sessionKeysOnly =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  static const _preferencesKey = 'atlas.assistant.preferences.v1';
  final FlutterSecureStorage storage;
  static const _prefix = 'atlas.assistant.v1';

  Future<({AssistantProvider? selected, List<AssistantSettings> settings})>
  load() async {
    if (sessionKeysOnly) {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(_preferencesKey);
      final values = raw == null
          ? <String, dynamic>{}
          : jsonDecode(raw) as Map<String, dynamic>;
      return (
        selected: AssistantProvider.values
            .where((p) => p.name == values['selected'])
            .firstOrNull,
        settings: [
          for (final provider in AssistantProvider.values)
            if (values[provider.name] case final Map entry)
              AssistantSettings(
                provider: provider,
                model: entry['model'] as String? ?? '',
                appleCloud: entry['appleCloud'] == true,
              ),
        ],
      );
    }
    final settings = <AssistantSettings>[];
    for (final provider in AssistantProvider.values) {
      final value = await storage.read(key: '$_prefix.${provider.name}');
      if (value == null) continue;
      final json = jsonDecode(value) as Map<String, dynamic>;
      settings.add(
        AssistantSettings(
          provider: provider,
          apiKey: json['apiKey'] as String? ?? '',
          model: json['model'] as String? ?? '',
          appleCloud: json['appleCloud'] as bool? ?? false,
        ),
      );
    }
    final selected = await storage.read(key: '$_prefix.selected');
    return (
      selected: AssistantProvider.values
          .where((provider) => provider.name == selected)
          .firstOrNull,
      settings: settings,
    );
  }

  /// Writes only this provider, preserving other providers even after a read
  /// failure. An empty key explicitly replaces a previously saved credential.
  Future<void> save(AssistantSettings settings) async {
    if (sessionKeysOnly) {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(_preferencesKey);
      final values = raw == null
          ? <String, dynamic>{}
          : jsonDecode(raw) as Map<String, dynamic>;
      values['selected'] = settings.provider.name;
      values[settings.provider.name] = {
        'model': settings.model,
        'appleCloud': settings.appleCloud,
      };
      if (!await preferences.setString(_preferencesKey, jsonEncode(values))) {
        throw StateError('Could not save assistant preferences.');
      }
      return;
    }
    await storage.write(
      key: '$_prefix.${settings.provider.name}',
      value: jsonEncode({
        'apiKey': settings.apiKey,
        'model': settings.model,
        'appleCloud': settings.appleCloud,
      }),
    );
    await storage.write(
      key: '$_prefix.selected',
      value: settings.provider.name,
    );
  }
}
