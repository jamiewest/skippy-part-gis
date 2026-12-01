import 'package:checks/checks.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/data/services/app_preferences.dart';
import 'package:riverside_atlas/data/services/content_sharing.dart';
import 'package:riverside_atlas/domain/models/assistant_settings.dart';
import 'package:riverside_atlas/ui/features/map/view_models/map_assistant.dart';
import 'package:riverside_atlas/ui/features/map/views/gis_map_screen.dart';
import 'package:riverside_atlas/ui/features/map/widgets/assistant_settings_dialog.dart';
import 'package:riverside_atlas/ui/features/settings/about_page.dart';
import 'package:riverside_atlas/ui/features/settings/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_map_repositories.dart';

void main() {
  test(
    'AppPreferencesController defaults to system and persists theme mode',
    () async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppPreferencesController();
      addTearDown(controller.dispose);

      await controller.load();
      check(controller.themeMode).equals(ThemeMode.system);

      await controller.setThemeMode(ThemeMode.dark);
      check(controller.themeMode).equals(ThemeMode.dark);

      final reloaded = AppPreferencesController();
      addTearDown(reloaded.dispose);
      await reloaded.load();
      check(reloaded.themeMode).equals(ThemeMode.dark);

      await reloaded.setThemeMode(ThemeMode.light);
      final reloadedLight = AppPreferencesController();
      addTearDown(reloadedLight.dispose);
      await reloadedLight.load();
      check(reloadedLight.themeMode).equals(ThemeMode.light);
    },
  );

  testWidgets(
    'desktop Settings updates theme mode without initializing the AI provider',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final preferences = AppPreferencesController();
      final model = buildFakeMapViewModel();
      final assistant = MapAssistant(unavailableReason: 'Test provider');
      addTearDown(preferences.dispose);
      addTearDown(model.dispose);
      addTearDown(assistant.dispose);

      var resolutions = 0;
      await tester.pumpWidget(
        ListenableBuilder(
          listenable: preferences,
          builder: (context, _) => MaterialApp(
            theme: AtlasTheme.light,
            darkTheme: AtlasTheme.dark,
            themeMode: preferences.themeMode,
            home: GisMapScreen(
              viewModel: model,
              preferences: preferences,
              enableBaseMap: false,
              assistantFactory: () {
                resolutions++;
                return assistant;
              },
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('open-settings-button')));
      await tester.pumpAndSettle();

      expect(find.byType(SettingsPage), findsOneWidget);
      expect(resolutions, 0);

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(resolutions, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'navigating from Settings to About shows attributions, privacy summary and licenses',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final preferences = AppPreferencesController();
      final model = buildFakeMapViewModel();
      addTearDown(preferences.dispose);
      addTearDown(model.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(
            viewModel: model,
            preferences: preferences,
            enableBaseMap: false,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('open-settings-button')));
      await tester.pumpAndSettle();

      final settingsScrollable = find.descendant(
        of: find.byType(SettingsPage),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings-open-about')),
        200,
        scrollable: settingsScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings-open-about')));
      await tester.pumpAndSettle();

      expect(find.byType(AboutPage), findsOneWidget);
      expect(find.text('Version 1.0.0 (1)'), findsOneWidget);

      final aboutScrollable = find.descendant(
        of: find.byType(AboutPage),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.text('U.S. Census Bureau'),
        200,
        scrollable: aboutScrollable,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('OpenStreetMap contributors'), findsWidgets);
      expect(find.text('U.S. Census Bureau'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const Key('about-privacy-summary')),
        -200,
        scrollable: aboutScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('about-privacy-summary')));
      await tester.pumpAndSettle();
      expect(find.text('Privacy & data summary'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('about-open-licenses')),
        200,
        scrollable: aboutScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('about-open-licenses')));
      await tester.pumpAndSettle();
      expect(find.byType(LicensePage), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('compact phone Map tools exposes Settings and About cleanly', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final preferences = AppPreferencesController();
    final model = buildFakeMapViewModel();
    addTearDown(preferences.dispose);
    addTearDown(model.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AtlasTheme.light,
        home: GisMapScreen(
          viewModel: model,
          preferences: preferences,
          enableBaseMap: false,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('open-map-tools')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('phone-open-settings')), findsOneWidget);
    expect(find.byKey(const Key('phone-open-about')), findsOneWidget);

    await tester.tap(find.byKey(const Key('phone-open-settings')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('open-map-tools')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('phone-open-about')));
    await tester.pumpAndSettle();
    expect(find.byType(AboutPage), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'macOS app menu openSettings channel opens Settings once without stacking',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      SharedPreferences.setMockInitialValues({});

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final preferences = AppPreferencesController();
      final model = buildFakeMapViewModel();
      addTearDown(preferences.dispose);
      addTearDown(model.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(
            viewModel: model,
            preferences: preferences,
            enableBaseMap: false,
          ),
        ),
      );
      await tester.pump();

      final bytes = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('openSettings'),
      );
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        atlasAppMenuChannel.name,
        bytes,
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);

      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        atlasAppMenuChannel.name,
        bytes,
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'iOS Settings and About show Keychain copy and USGS basemap attribution',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = AppPreferencesController();
      final model = buildFakeMapViewModel();
      addTearDown(preferences.dispose);
      addTearDown(model.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: SettingsPage(preferences: preferences, viewModel: model),
        ),
      );

      expect(find.textContaining('device Keychain'), findsOneWidget);
      expect(find.textContaining('macOS'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(theme: AtlasTheme.light, home: const AboutPage()),
      );

      expect(find.textContaining('device Keychain'), findsOneWidget);
      expect(find.textContaining('macOS'), findsNothing);

      final aboutScrollable = find.descendant(
        of: find.byType(AboutPage),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('about-basemap-attribution')),
        200,
        scrollable: aboutScrollable,
      );
      expect(find.text('USGS The National Map'), findsOneWidget);
      expect(find.textContaining('OpenStreetMap contributors'), findsWidgets);
    },
  );

  testWidgets(
    'macOS Settings and About show in-memory API key copy',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = AppPreferencesController();
      final model = buildFakeMapViewModel();
      addTearDown(preferences.dispose);
      addTearDown(model.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: SettingsPage(preferences: preferences, viewModel: model),
        ),
      );

      expect(find.textContaining('in memory only'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(theme: AtlasTheme.light, home: const AboutPage()),
      );

      expect(find.textContaining('in memory only'), findsOneWidget);
    },
  );

  testWidgets(
    'Apple settings dialog hides Private Cloud Compute when not enabled',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AssistantSettingsDialog(
            settings: AssistantSettings(provider: AssistantProvider.apple),
          ),
        ),
      );

      expect(find.text('Private Cloud Compute'), findsNothing);
    },
  );

  testWidgets('sharingOrigin returns a non-empty fallback Rect safely', (
    tester,
  ) async {
    late Rect computedOrigin;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            computedOrigin = sharingOrigin(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(computedOrigin.isEmpty, isFalse);
  });
}
