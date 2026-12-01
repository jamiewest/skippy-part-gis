import 'package:flutter/material.dart';
import 'package:riverside_atlas/app/atlas_info.dart';
import 'package:riverside_atlas/data/services/assistant_settings_store.dart';
import 'package:riverside_atlas/ui/features/map/widgets/workspace_layout.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [AboutPage] as a centered dialog on wide layouts or a route on phones.
Future<void> showAtlasAboutPage(
  BuildContext context, {
  Future<bool> Function(Uri uri)? onOpenUrl,
}) {
  if (MediaQuery.sizeOf(context).width >= 600) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
          child: AboutPage(embeddedInDialog: true, onOpenUrl: onOpenUrl),
        ),
      ),
    );
  }
  return Navigator.of(context).push<void>(
    WorkspaceLayout.route(context, builder: (_) => AboutPage(onOpenUrl: onOpenUrl)),
  );
}

/// Application identity, privacy summary, public GIS attributions, and licenses.
class AboutPage extends StatelessWidget {
  /// Creates the About Atlas view.
  const AboutPage({
    this.embeddedInDialog = false,
    this.onBack,
    this.onOpenUrl,
    super.key,
  });

  /// Whether this widget is presented inside a desktop modal dialog.
  final bool embeddedInDialog;

  /// Optional back action when navigating from Settings inside a dialog.
  final VoidCallback? onBack;

  /// Optional URL launcher override for tests.
  final Future<bool> Function(Uri uri)? onOpenUrl;

  Future<void> _openExternal(BuildContext context, Uri uri) async {
    final launcher =
        onOpenUrl ??
        (target) => launchUrl(target, mode: LaunchMode.externalApplication);
    final opened = await launcher(uri);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open ${uri.toString()}')),
      );
    }
  }

  void _showPrivacySummary(BuildContext context) {
    final keyStorageNote = AssistantSettingsStore.sessionKeysOnly
        ? 'keeps API keys in memory only.'
        : 'stores entered API keys locally in the device Keychain until cleared.';
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Privacy & data summary'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '• No user accounts, analytics, advertising, or tracking SDKs.\n\n'
                '• Parcel owner fields are read locally only from explicitly '
                'labelled public GIS sources, never cached in offline '
                'snapshots, and excluded from AI context.\n\n'
                '• Live map, ${atlasEnableRouting ? 'routing, ' : ''}Census, and ArcGIS queries connect '
                'directly from your device to public agencies and '
                'open geospatial services.\n\n'
                '• Optional AI chat remains closed until opened, requests '
                'explicit permission before sending prompts to a named cloud '
                'provider, and $keyStorageNote',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final policyUri = atlasPrivacyPolicyUri;
    final supportUri = atlasSupportUri;
    final basemapUri = atlasBasemapAttributionUri;
    final keyStorageNote = AssistantSettingsStore.sessionKeysOnly
        ? 'keeps API keys in memory only.'
        : 'stores entered API keys locally in the device Keychain until cleared.';
    final body = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: ShapeDecoration(
                    color: theme.colorScheme.primaryContainer,
                    shape: const RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.all(Radius.circular(16)),
                    ),
                  ),
                  child: Icon(
                    Icons.map_outlined,
                    size: 28,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(atlasAppName, style: theme.textTheme.titleLarge),
                      const SizedBox(height: 2),
                      Text(
                        'Version $atlasVersion ($atlasBuildNumber)',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Map-first public GIS explorer for U.S. municipal, '
                        'county, state and federal data.',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        atlasCopyright,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                  'Privacy & data handling',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '• No user accounts, advertising, analytics, or '
                      'third-party tracking SDKs.',
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '• Parcel owner fields are read locally only from '
                      'explicitly labelled public GIS sources, never cached in '
                      'offline snapshots, and excluded from AI context.',
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      '• Live map and GIS requests connect directly from your '
                      'device to public agencies and open geospatial services.',
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '• Optional AI chat stays closed until opened, asks '
                      'permission before sending prompts to a cloud provider, '
                      'and $keyStorageNote',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (policyUri != null)
                ListTile(
                  key: const Key('about-privacy-policy-link'),
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: const Text('Privacy Policy'),
                  subtitle: Text(policyUri.toString()),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => _openExternal(context, policyUri),
                ),
              if (supportUri != null)
                ListTile(
                  key: const Key('about-support-link'),
                  leading: const Icon(Icons.help_outline),
                  title: const Text('Support'),
                  subtitle: Text(supportUri.toString()),
                  trailing: const Icon(Icons.open_in_new, size: 18),
                  onTap: () => _openExternal(context, supportUri),
                ),
              ListTile(
                key: const Key('about-privacy-summary'),
                leading: const Icon(Icons.shield_outlined),
                title: const Text('Privacy summary'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _showPrivacySummary(context),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  'Map & public data attributions',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              ListTile(
                key: const Key('about-basemap-attribution'),
                leading: const Icon(Icons.map_outlined),
                title: Text(atlasBasemapAttribution),
                subtitle: Text(
                  atlasUsesCustomBasemap
                      ? 'Configured basemap tile source'
                      : 'Default topographic basemap tiles • U.S. Federal Public Domain',
                ),
                trailing: basemapUri != null
                    ? const Icon(Icons.open_in_new, size: 18)
                    : null,
                onTap: basemapUri != null
                    ? () => _openExternal(context, basemapUri)
                    : null,
              ),
              ListTile(
                key: const Key('about-osm-attribution'),
                leading: const Icon(Icons.public_outlined),
                title: const Text('OpenStreetMap'),
                subtitle: Text(
                  atlasEnableRouting
                      ? 'Optional ALPR overlay, geocoding & routing • '
                            '© OpenStreetMap contributors (ODbL)'
                      : 'Optional ALPR overlay • '
                            '© OpenStreetMap contributors (ODbL)',
                ),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => _openExternal(
                  context,
                  Uri.parse('https://www.openstreetmap.org/copyright'),
                ),
              ),
              const ListTile(
                leading: Icon(Icons.account_balance_outlined),
                title: Text('U.S. Census Bureau'),
                subtitle: Text(
                  'County boundaries, incorporated places (TIGERweb), and '
                  'American Community Survey (ACS) tract statistics • '
                  'Public Domain',
                ),
              ),
              const ListTile(
                leading: Icon(Icons.layers_outlined),
                title: Text('Esri Living Atlas & ArcGIS Online'),
                subtitle: Text(
                  'Keyless ACS B25013 tract centroids and public government '
                  'ArcGIS REST catalogue discovery',
                ),
              ),
              const ListTile(
                leading: Icon(Icons.location_city_outlined),
                title: Text('Municipal, county, state & federal agencies'),
                subtitle: Text(
                  'Live ArcGIS services published directly by local, state, '
                  'and federal governments (including Riverside County, '
                  'San Bernardino County, City of St. Louis, St. Louis County, '
                  'NOAA, and USDA)',
                ),
              ),
              if (atlasEnableRouting)
                const ListTile(
                  leading: Icon(Icons.route_outlined),
                  title: Text('Photon & Valhalla'),
                  subtitle: Text(
                    'Optional place geocoding and route calculation • '
                    '© OpenStreetMap contributors (ODbL)',
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            key: const Key('about-open-licenses'),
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
        ),
      ],
    );

    if (embeddedInDialog) {
      return Material(
        color: theme.colorScheme.surface,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(
                children: [
                  if (onBack != null)
                    IconButton(
                      key: const Key('about-back-button'),
                      tooltip: 'Back to Settings',
                      onPressed: onBack,
                      icon: const Icon(Icons.arrow_back),
                    )
                  else
                    const SizedBox(width: 8),
                  Expanded(
                    child: Text('About Atlas', style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    key: const Key('about-close-button'),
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
      appBar: AppBar(title: const Text('About Atlas')),
      body: SafeArea(child: body),
    );
  }
}
