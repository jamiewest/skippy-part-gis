import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:riverside_atlas/app/atlas_info.dart';
import 'package:riverside_atlas/data/services/app_preferences.dart';
import 'package:riverside_atlas/data/services/assistant_settings_store.dart';
import 'package:riverside_atlas/ui/features/map/view_models/gis_map_view_model.dart';
import 'package:riverside_atlas/ui/features/map/widgets/workspace_layout.dart';
import 'package:riverside_atlas/ui/features/settings/about_page.dart';

/// Method channel triggered by the macOS `Atlas → Settings…` (`⌘,`) menu item.
const MethodChannel atlasAppMenuChannel = MethodChannel(
  'com.skippy.riversideAtlas/app_menu',
);

/// Opens [SettingsPage] as a centered dialog on wide screens or a pushed route
/// on compact layouts.
Future<void> showAtlasSettingsPage(
  BuildContext context, {
  required AppPreferencesController preferences,
  required GisMapViewModel viewModel,
  VoidCallback? onOpenAssistantSettings,
  Future<bool> Function(Uri uri)? onOpenUrl,
}) {
  if (MediaQuery.sizeOf(context).width >= 600) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) {
        var showingAbout = false;
        return StatefulBuilder(
          builder: (context, setState) => Dialog(
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
              child: showingAbout
                  ? AboutPage(
                      embeddedInDialog: true,
                      onBack: () => setState(() => showingAbout = false),
                      onOpenUrl: onOpenUrl,
                    )
                  : SettingsPage(
                      embeddedInDialog: true,
                      preferences: preferences,
                      viewModel: viewModel,
                      onOpenAssistantSettings: onOpenAssistantSettings == null
                          ? null
                          : () {
                              Navigator.of(dialogContext).pop();
                              onOpenAssistantSettings();
                            },
                      onOpenAbout: () => setState(() => showingAbout = true),
                    ),
            ),
          ),
        );
      },
    );
  }
  return Navigator.of(context).push<void>(
    WorkspaceLayout.route(
      context,
      builder: (routeContext) => SettingsPage(
        preferences: preferences,
        viewModel: viewModel,
        onOpenAssistantSettings: onOpenAssistantSettings == null
            ? null
            : () {
                Navigator.of(routeContext).pop();
                onOpenAssistantSettings();
              },
        onOpenUrl: onOpenUrl,
      ),
    ),
  );
}

/// Application preferences, data-mode overview, AI privacy notes, and About.
class SettingsPage extends StatelessWidget {
  /// Creates the Settings view.
  const SettingsPage({
    required this.preferences,
    required this.viewModel,
    this.onOpenAssistantSettings,
    this.onOpenAbout,
    this.embeddedInDialog = false,
    this.onOpenUrl,
    super.key,
  });

  /// Persisted application appearance preferences.
  final AppPreferencesController preferences;

  /// Active county workspace view model.
  final GisMapViewModel viewModel;

  /// Optional callback to open AI assistant settings without pre-initializing
  /// AI providers when Settings is opened.
  final VoidCallback? onOpenAssistantSettings;

  /// Optional override for opening About inside a parent dialog shell.
  final VoidCallback? onOpenAbout;

  /// Whether this widget is rendered inside a desktop modal dialog.
  final bool embeddedInDialog;

  /// Optional URL launcher override passed to [AboutPage].
  final Future<bool> Function(Uri uri)? onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Appearance', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Choose how Atlas matches your system appearance.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                ListenableBuilder(
                  listenable: preferences,
                  builder: (context, _) => SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ThemeMode>(
                      key: const Key('settings-theme-mode'),
                      segments: const [
                        ButtonSegment(
                          value: ThemeMode.system,
                          icon: Icon(Icons.brightness_auto_outlined),
                          label: Text('System'),
                        ),
                        ButtonSegment(
                          value: ThemeMode.light,
                          icon: Icon(Icons.light_mode_outlined),
                          label: Text('Light'),
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          icon: Icon(Icons.dark_mode_outlined),
                          label: Text('Dark'),
                        ),
                      ],
                      selected: {preferences.themeMode},
                      onSelectionChanged: (values) =>
                          preferences.setThemeMode(values.first),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ListenableBuilder(
              listenable: viewModel,
              builder: (context, _) {
                final status = viewModel.snapshotStatus;
                final snapshotSummary = status.isAvailable
                    ? '${status.addressCount} addresses • '
                          '${status.parcelCount} parcels cached locally'
                    : 'No offline snapshot downloaded for ${viewModel.countyName}.';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Data & offline storage',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Active county: ${viewModel.countyName}',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      snapshotSummary,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<DataMode>(
                        key: const Key('settings-data-mode'),
                        segments: [
                          ButtonSegment(
                            value: DataMode.live,
                            icon: const Icon(Icons.public_outlined),
                            label: const Text('Live'),
                            enabled: !status.isImporting,
                          ),
                          ButtonSegment(
                            value: DataMode.offline,
                            icon: const Icon(Icons.offline_pin_outlined),
                            label: const Text('Offline'),
                            enabled: !status.isImporting && status.isAvailable,
                          ),
                        ],
                        selected: {viewModel.mode},
                        onSelectionChanged: (values) =>
                            viewModel.setMode(values.first),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Published parcel owner fields are never cached in '
                      'offline snapshots.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                child: Text(
                  'AI assistant & privacy',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  AssistantSettingsStore.sessionKeysOnly
                      ? 'The assistant stays closed until opened. Cloud providers '
                            'ask permission before sending a prompt, exclude '
                            'parcel owner values from automatic context, and '
                            'keep API keys in memory only (never reading the '
                            'login Keychain).'
                      : 'The assistant stays closed until opened. Cloud providers '
                            'ask permission before sending a prompt, exclude '
                            'parcel owner values from automatic context, and '
                            'store any entered API key locally in the device '
                            'Keychain until cleared.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (onOpenAssistantSettings != null)
                ListTile(
                  key: const Key('settings-open-assistant'),
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: const Text('AI assistant & provider settings'),
                  subtitle: const Text(
                    'Choose on-device Apple Intelligence or configure a '
                    'cloud provider',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: onOpenAssistantSettings,
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                key: const Key('settings-open-about'),
                leading: const Icon(Icons.info_outline),
                title: const Text('About Atlas'),
                subtitle: const Text(
                  'Version $atlasVersion • Data attributions & privacy',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  if (onOpenAbout != null) {
                    onOpenAbout!();
                  } else {
                    showAtlasAboutPage(context, onOpenUrl: onOpenUrl);
                  }
                },
              ),
              const Divider(height: 1),
              ListTile(
                key: const Key('settings-open-licenses'),
                leading: const Icon(Icons.description_outlined),
                title: const Text('Open source licenses'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: atlasAppName,
                  applicationVersion: atlasVersion,
                  applicationLegalese: atlasCopyright,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    if (embeddedInDialog) {
      return Material(
        color: theme.colorScheme.surface,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Settings', style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    key: const Key('settings-close-button'),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: SafeArea(child: body),
    );
  }
}
