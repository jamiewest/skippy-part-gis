import 'package:flutter/material.dart';
import 'package:riverside_atlas/data/services/layer_themes.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/models/spot_xray.dart';
import 'package:riverside_atlas/ui/features/map/view_models/gis_map_view_model.dart';
import 'package:riverside_atlas/ui/features/map/widgets/active_layers_card.dart';

/// Displays all public GIS layers intersecting a chosen point across agencies.
class SpotXrayPanel extends StatefulWidget {
  /// Creates a Spot X-Ray panel displaying [report].
  const SpotXrayPanel({
    required this.viewModel,
    required this.report,
    required this.onClose,
    this.compact = false,
    super.key,
  });

  /// Map view model owning active overlay toggles and continuation calls.
  final GisMapViewModel viewModel;

  /// Current point inspection report.
  final SpotXrayReport report;

  /// Closes the Spot X-Ray panel.
  final VoidCallback onClose;

  /// Whether embedded inside a phone bottom sheet that supplies its own header.
  final bool compact;

  @override
  State<SpotXrayPanel> createState() => _SpotXrayPanelState();
}

enum _SpotScope {
  city('City'),
  local('County & local'),
  state('State'),
  federal('Federal');

  const _SpotScope(this.label);

  final String label;

  static _SpotScope ofTier(PortalTier tier) => switch (tier) {
    PortalTier.city => _SpotScope.city,
    PortalTier.countyPortal || PortalTier.partner => _SpotScope.local,
    PortalTier.statewide => _SpotScope.state,
    PortalTier.national => _SpotScope.federal,
  };
}

class _SpotXrayPanelState extends State<SpotXrayPanel> {
  _SpotScope? _selectedScope;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final report = widget.report;
    final viewModel = widget.viewModel;
    final hits = report.hits;
    final availableScopes = [
      for (final scope in _SpotScope.values)
        if (hits.any((h) => _SpotScope.ofTier(h.service.portal.tier) == scope))
          scope,
    ];
    final activeScope =
        _selectedScope != null && availableScopes.contains(_selectedScope)
        ? _selectedScope
        : null;
    final visibleHits = activeScope == null
        ? hits
        : [
            for (final hit in hits)
              if (_SpotScope.ofTier(hit.service.portal.tier) == activeScope)
                hit,
          ];
    final coordText =
        '${report.point.latitude.toStringAsFixed(5)}, '
        '${report.point.longitude.toStringAsFixed(5)}';
    final isLoading = report.status == SpotXrayStatus.loading;

    return Card(
      key: const Key('spot-xray-panel'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surface,
      shape: const RoundedRectangleBorder(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.compact)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: scheme.primaryContainer,
                child: Icon(Icons.radar, color: scheme.onPrimaryContainer),
              ),
              title: Text(
                'What covers this spot',
                style: theme.textTheme.titleMedium,
              ),
              subtitle: Text(coordText),
              trailing: IconButton(
                tooltip: 'Close',
                onPressed: widget.onClose,
                icon: const Icon(Icons.close),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(
                coordText,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          if (isLoading) const LinearProgressIndicator(minHeight: 2),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isLoading)
                  Text(
                    hits.isEmpty
                        ? 'Checking public layers at this point\u2026'
                        : 'Checking more public sources\u2026 '
                              '(${hits.length} matching so far)',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else if (report.sourcesChecked == 0 && report.failedRequests > 0)
                  Text(
                    report.failedRequests == 1
                        ? 'Couldn\u2019t check 1 layer'
                        : 'Couldn\u2019t check ${report.failedRequests} layers',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  )
                else ...[
                  Text(
                    'Checked ${report.sourcesChecked} '
                    '${report.sourcesChecked == 1 ? 'layer' : 'layers'}'
                    ' \u00b7 ${hits.length} '
                    '${hits.length == 1 ? 'match' : 'matches'}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (report.failedRequests > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '${report.failedRequests} '
                        '${report.failedRequests == 1 ? 'request' : 'requests'} failed',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.error,
                        ),
                      ),
                    ),
                ],
                if (report.message case final message?)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (availableScopes.length > 1 || activeScope != null)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      key: const ValueKey('spot-scope-all'),
                      selected: activeScope == null,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      label: Text('All (${hits.length})'),
                      onSelected: (_) => setState(() => _selectedScope = null),
                    ),
                  ),
                  for (final scope in availableScopes)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        key: ValueKey('spot-scope-${scope.name}'),
                        selected: activeScope == scope,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '${scope.label} ('
                          '${hits.where((h) => _SpotScope.ofTier(h.service.portal.tier) == scope).length})',
                        ),
                        onSelected: (selected) => setState(
                          () => _selectedScope = selected ? scope : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: visibleHits.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        isLoading
                            ? 'Inspecting public services\u2026'
                            : report.sourcesChecked == 0 &&
                                  report.failedRequests > 0
                            ? (report.failedRequests == 1
                                  ? 'Couldn\u2019t check this layer.'
                                  : 'Couldn\u2019t check these layers.')
                            : report.sourcesChecked == 0
                            ? (report.message ??
                                  'No public layers were available to check here.')
                            : 'No checked layers have records at this spot.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                    itemCount: visibleHits.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) => _SpotHitCard(
                      viewModel: viewModel,
                      hit: visibleHits[index],
                    ),
                  ),
          ),
          if (report.hasMore || report.failedRequests > 0) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: report.hasMore
                  ? FilledButton.tonalIcon(
                      key: const Key('spot-xray-more-button'),
                      onPressed: isLoading
                          ? null
                          : () => viewModel.inspectSpot(
                              report.point,
                              continuePrevious: true,
                            ),
                      icon: const Icon(Icons.manage_search, size: 18),
                      label: const Text('Check more sources'),
                    )
                  : OutlinedButton.icon(
                      key: const Key('spot-xray-retry-button'),
                      onPressed: isLoading
                          ? null
                          : () => viewModel.inspectSpot(
                              report.point,
                              continuePrevious: true,
                            ),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Retry failed sources'),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SpotHitCard extends StatelessWidget {
  const _SpotHitCard({required this.viewModel, required this.hit});

  final GisMapViewModel viewModel;
  final SpotLayerHit hit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final service = hit.service;
    final activeOverlay = viewModel.activeOverlays
        .where((o) => o.id == service.id)
        .firstOrNull;
    final primaryTheme = service.themes.isNotEmpty
        ? displayThemeLabel(service.themes.first)
        : null;

    return Card(
      key: ValueKey('spot-hit-${service.id}'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _Badge(
                  label: _tierLabel(service.portal.tier),
                  background: scheme.secondaryContainer,
                  foreground: scheme.onSecondaryContainer,
                ),
                if (primaryTheme != null)
                  _Badge(
                    label: primaryTheme,
                    background: scheme.surfaceContainerHighest,
                    foreground: scheme.onSurfaceVariant,
                  ),
                Text(
                  service.portal.publisher,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(service.title, style: theme.textTheme.titleSmall),
                      Text(
                        hit.matchCount == 1
                            ? '1 matching record here'
                            : '${hit.matchCount} matching records here',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  key: ValueKey('spot-toggle-${service.id}'),
                  value: activeOverlay != null,
                  onChanged: viewModel.overlaysAvailable
                      ? (_) => viewModel.toggleOverlay(service)
                      : null,
                ),
              ],
            ),
            if (activeOverlay != null) OverlayStatusLine(overlay: activeOverlay),
            if (hit.previewFields.isNotEmpty) ...[
              const Divider(height: 12),
              for (final pair in hit.previewFields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 100,
                        child: Text(
                          pair.field,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SelectableText(
                          pair.value,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  static String _tierLabel(PortalTier tier) => switch (tier) {
    PortalTier.city => 'City',
    PortalTier.countyPortal => 'County',
    PortalTier.partner => 'Partner',
    PortalTier.statewide => 'State',
    PortalTier.national => 'Federal',
  };
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
