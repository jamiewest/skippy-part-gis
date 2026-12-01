import 'package:flutter/material.dart';
import 'package:riverside_atlas/data/services/layer_themes.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/ui/features/map/view_models/gis_map_view_model.dart';
import 'package:riverside_atlas/ui/features/map/widgets/layer_catalog_sheet.dart';

/// Shows a small, actionable preview as soon as the viewport produces evidence.
class PopulatedLayersCard extends StatefulWidget {
  const PopulatedLayersCard({
    super.key,
    required this.model,
    required this.zoomHere,
    this.zoomLabel = 'Zoom into this view',
  });
  final GisMapViewModel model;
  final VoidCallback zoomHere;
  final String zoomLabel;

  @override
  State<PopulatedLayersCard> createState() => _PopulatedLayersCardState();
}

class _PopulatedLayersCardState extends State<PopulatedLayersCard> {
  static const previewCount = 3;
  static const _topicPreviewCount = 6;
  bool _collapsed = false;
  bool _showAll = false;
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  void _toggleAll() => setState(() {
    _showAll = !_showAll;
    _filter.clear();
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final model = widget.model;
    final page = model.discoveryPage;
    final entries =
        [
          for (final row
              in (page?['findings'] as List? ?? []).whereType<Map>())
            _buildEntry(row),
        ]..sort((a, b) {
          final byScore = b.score.compareTo(a.score);
          if (byScore != 0) return byScore;
          final byName = a.title.toLowerCase().compareTo(
            b.title.toLowerCase(),
          );
          return byName == 0
              ? '${a.row['sourceUrl']}'.compareTo('${b.row['sourceUrl']}')
              : byName;
        });

    final activeTopic = DiscoveryTopic.byId(model.discoveryTopic);
    final topicCounts = <String, int>{
      for (final topic in discoveryTopics) topic.id: 0,
    };
    for (final entry in entries) {
      for (final topic in discoveryTopics) {
        if (topic.matchesThemes(entry.themes)) {
          topicCounts[topic.id] = topicCounts[topic.id]! + 1;
        }
      }
    }
    final failures = page?['failedRequests'] as int? ?? 0;
    final more = page?['hasMore'] == true;
    final visibleTopics = <DiscoveryTopic>[
      for (final topic in discoveryTopics)
        if ((topicCounts[topic.id] ?? 0) > 0) topic,
      for (final topic in discoveryTopics)
        if ((topicCounts[topic.id] ?? 0) == 0 &&
            (more || topic.id == activeTopic?.id))
          topic,
    ];

    final topicFiltered = activeTopic == null
        ? entries
        : entries
              .where((entry) => activeTopic.matchesThemes(entry.themes))
              .toList();
    final cap = activeTopic == null ? previewCount : _topicPreviewCount;
    final many = topicFiltered.length > cap;
    final searching = entries.length > previewCount && _showAll;
    final query = searching
        ? _filter.text.trim().toLowerCase().replaceAll('_', ' ')
        : '';
    final filtered = topicFiltered.where(
      (entry) =>
          query.isEmpty ||
          [
            entry.row['layer'],
            entry.title,
            entry.row['publisher'],
            if (entry.tier != null) _tierLabel(entry.tier!),
            ...entry.themes,
            ...(entry.row['ownerFields'] as List? ?? const []),
          ].any(
            (v) =>
                v.toString().toLowerCase().replaceAll('_', ' ').contains(query),
          ),
    );
    final visible = searching ? filtered : filtered.take(cap);
    final omitted = page?['findingsOmitted'] as int? ?? 0;
    final total = entries.length + omitted;
    final checked = page?['layersInspected'] ?? 0;
    final scope = model.areaSelection == null ? 'Map view' : 'Drawn area';
    final zoomScope = model.zoomScope;
    final status = model.scanningSources
        ? 'Checking published layers…'
        : page == null
        ? 'Zoom in or draw an area to find layers.'
        : page['status'] == 'unavailable'
        ? 'Publishers could not be reached.'
        : '$total ${total == 1 ? 'layer' : 'layers'} with data · $checked checked';
    final canCollapse = page != null && entries.isNotEmpty;
    final expanded = !_collapsed || !canCollapse;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: Icon(
              Icons.travel_explore,
              color: theme.colorScheme.primary,
            ),
            title: Text(
              'Data in this area',
              style: theme.textTheme.titleMedium,
            ),
            subtitle: Text(status),
            trailing: canCollapse
                ? Icon(expanded ? Icons.expand_less : Icons.expand_more)
                : null,
            onTap: canCollapse
                ? () => setState(() => _collapsed = !_collapsed)
                : null,
          ),
          if (model.scanningSources)
            const LinearProgressIndicator(minHeight: 2),
          if (expanded) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                '${zoomScope.label} view · ${zoomScope.sourcesSummary}'
                '${zoomScope.nextZoomHint == null ? '' : ' · ${zoomScope.nextZoomHint}'}',
                key: const Key('discovery-zoom-scope-summary'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (page == null && !model.scanningSources)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                  child: FilledButton.tonalIcon(
                    onPressed: widget.zoomHere,
                    icon: const Icon(Icons.zoom_in),
                    label: Text(widget.zoomLabel),
                  ),
                ),
              ),
            if (entries.isNotEmpty || activeTopic != null) ...[
              if (entries.isNotEmpty) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                  child: Text(
                    [
                      scope,
                      if (page?['county'] case final String county) county,
                    ].join(' · '),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              if (visibleTopics.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                  child: Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          key: const ValueKey('discovery-topic-all'),
                          selected: activeTopic == null,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          label: Text('All (${entries.length})'),
                          onSelected: (_) => model.setDiscoveryTopic(null),
                        ),
                      ),
                      for (final topic in visibleTopics)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: FilterChip(
                            key: ValueKey('discovery-topic-${topic.id}'),
                            selected: activeTopic?.id == topic.id,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              (topicCounts[topic.id] ?? 0) > 0
                                  ? '${topic.label} (${topicCounts[topic.id]})'
                                  : topic.label,
                            ),
                            onSelected: (selected) => model.setDiscoveryTopic(
                              selected ? topic.id : null,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
            if (entries.isNotEmpty) ...[
              if (searching)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: TextField(
                    controller: _filter,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.search),
                      hintText: 'Filter by layer, theme or publisher',
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear filter',
                              icon: const Icon(Icons.clear),
                              onPressed: () => setState(_filter.clear),
                            ),
                    ),
                  ),
                ),
              if (topicFiltered.isEmpty && activeTopic != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: model.scanningSources
                      ? Text(
                          'Checking published layers for ${activeTopic.label}…',
                          style: theme.textTheme.bodySmall,
                        )
                      : more
                      ? Text(
                          'No ${activeTopic.label} layers found in the $checked checked so far.',
                          style: theme.textTheme.bodySmall,
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'No ${activeTopic.label} layers had features here.',
                              style: theme.textTheme.bodySmall,
                            ),
                            TextButton(
                              onPressed: () => model.setDiscoveryTopic(null),
                              child: const Text('Show all layers'),
                            ),
                          ],
                        ),
                )
              else ...[
                for (final entry in visible) _finding(entry),
                if (model.activeOverlays.any(
                  (o) => !o.isImagery && o.features.isNotEmpty,
                ))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text(
                      'Select a feature on the map to inspect its fields.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                if (visible.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No matching layers.'),
                  ),
                if (many || (searching && entries.length > previewCount))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _toggleAll,
                      child: Text(
                        _showAll
                            ? 'Show fewer layers'
                            : 'View all ${topicFiltered.length} layers',
                      ),
                    ),
                  ),
              ],
              if (omitted > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    '$omitted additional populated layers exceed the result limit. Zoom in to narrow the search.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ] else if (page != null &&
                page['status'] != 'unavailable' &&
                !model.scanningSources)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  checked == 0
                      ? (more
                            ? 'More catalog entries are available to check.'
                            : 'No queryable layers were checked in this area.')
                      : more
                      ? 'No features found in the layers checked so far.'
                      : 'No features found in the layers checked here.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (failures > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  '$failures publisher ${failures == 1 ? 'request failed' : 'requests failed'}. Coverage is incomplete.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (more || failures > 0 || page?['status'] == 'unavailable')
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: model.scanningSources
                      ? null
                      : () => model.refreshDiscovery(nextPage: true),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(
                    more
                        ? (activeTopic != null
                              ? 'Check more ${activeTopic.label} layers'
                              : 'Check more layers')
                        : 'Try again',
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  _DiscoveryEntry _buildEntry(Map row) {
    final layer = CatalogService.fromDiscovery(row);
    final tier = _explicitTierOf(row);
    final themes = _themesOfRow(row, layer);
    final rawPrimary = row['primaryTheme']?.toString();
    final primaryTheme = (rawPrimary != null && rawPrimary.isNotEmpty)
        ? rawPrimary
        : (themes.isEmpty ? 'other' : themes.first);
    final title = layer?.title ?? row['layer']?.toString() ?? 'Published layer';
    final score = switch (row['relevanceScore']) {
      final int value => value,
      final num value => value.toInt(),
      _ => civicRelevanceScore(
        '${layer?.name ?? ''} ${row['layer'] ?? ''}'.trim(),
        tier: tier,
        parcelOutlineCandidate: row['parcelOutlineCandidate'] == true,
        hasOwnerFields: (row['ownerFields'] as List? ?? const []).isNotEmpty,
      ),
    };
    return _DiscoveryEntry(
      row: row,
      layer: layer,
      tier: tier,
      themes: themes,
      primaryTheme: primaryTheme,
      title: title,
      score: score,
    );
  }

  Widget _finding(_DiscoveryEntry entry) {
    final theme = Theme.of(context);
    final row = entry.row;
    final layer = entry.layer;
    final overlay = widget.model.activeOverlays
        .where((o) => o.id == layer?.id)
        .firstOrNull;
    final owners = (row['ownerFields'] as List? ?? []).join(', ');
    final name = entry.title;
    final count = row['sampleCount'] as int?;
    final geometryLabel = _geometryLabel(row['geometryType']);
    final details = [
      if (row['publisher'] case final String publisher) publisher,
      ?geometryLabel,
      if (count != null)
        '$count${row['sampleLimited'] == true ? '+' : ''} sampled',
    ].join(' · ');
    final badges = <Widget>[
      if (entry.tier case final tier?)
        _DiscoveryBadge(
          icon: _tierIcon(tier),
          label: _tierLabel(tier),
          background: theme.colorScheme.surfaceContainerHighest,
          foreground: theme.colorScheme.onSurfaceVariant,
        ),
      if (entry.primaryTheme != 'other')
        _DiscoveryBadge(
          label: displayThemeLabel(entry.primaryTheme),
          background: theme.colorScheme.secondaryContainer.withValues(
            alpha: 0.65,
          ),
          foreground: theme.colorScheme.onSecondaryContainer,
        ),
      if (row['parcelOutlineCandidate'] == true)
        _DiscoveryBadge(
          label: 'Parcel outlines',
          background: theme.colorScheme.primaryContainer,
          foreground: theme.colorScheme.onPrimaryContainer,
        ),
    ];
    return CheckboxListTile(
      key: ValueKey(row['sourceUrl']),
      value: overlay != null,
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      selectedTileColor: theme.colorScheme.primaryContainer.withValues(
        alpha: .28,
      ),
      selected: overlay != null,
      title: Text(name, style: theme.textTheme.titleSmall),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (details.isNotEmpty) Text(details, style: theme.textTheme.bodySmall),
          if (badges.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3, bottom: 1),
              child: Wrap(spacing: 6, runSpacing: 4, children: badges),
            ),
          if (owners.isNotEmpty)
            Text('Owner field: $owners', style: theme.textTheme.bodySmall),
          if (overlay != null) OverlayStatusLine(overlay: overlay),
          if (layer == null) const Text('Map display unavailable'),
        ],
      ),
      checkboxSemanticLabel: overlay == null
          ? 'Show $name on map'
          : 'Hide $name from map',
      onChanged: layer == null
          ? null
          : (_) => widget.model.toggleOverlay(layer),
    );
  }
}

final class _DiscoveryEntry {
  const _DiscoveryEntry({
    required this.row,
    required this.layer,
    required this.tier,
    required this.themes,
    required this.primaryTheme,
    required this.title,
    required this.score,
  });

  final Map row;
  final CatalogService? layer;
  final PortalTier? tier;
  final List<String> themes;
  final String primaryTheme;
  final String title;
  final int score;
}

class _DiscoveryBadge extends StatelessWidget {
  const _DiscoveryBadge({
    required this.label,
    required this.background,
    required this.foreground,
    this.icon,
  });

  final IconData? icon;
  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 12, color: foreground),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(color: foreground),
            ),
          ],
        ),
      ),
    );
  }
}

PortalTier? _explicitTierOf(Map row) {
  final name = row['tier']?.toString();
  if (name == null || name.isEmpty) return null;
  return PortalTier.values.where((value) => value.name == name).firstOrNull;
}

List<String> _themesOfRow(Map row, CatalogService? layer) {
  final raw = row['themes'];
  if (raw is List && raw.isNotEmpty) {
    return [for (final t in raw) '$t'];
  }
  if (layer != null && layer.themes.isNotEmpty) {
    return layer.themes;
  }
  return themesForLayer(
    serviceName: layer?.name ?? '',
    layerName: row['layer']?.toString(),
  );
}

String? _geometryLabel(Object? raw) => switch (raw?.toString()) {
  'esriGeometryPolygon' => 'Polygons',
  'esriGeometryPolyline' => 'Lines',
  'esriGeometryPoint' || 'esriGeometryMultipoint' => 'Points',
  _ => null,
};

String _tierLabel(PortalTier tier) => switch (tier) {
  PortalTier.city => 'City',
  PortalTier.countyPortal => 'County',
  PortalTier.partner => 'Regional',
  PortalTier.statewide => 'State',
  PortalTier.national => 'Federal',
};

IconData _tierIcon(PortalTier tier) => switch (tier) {
  PortalTier.city => Icons.location_city,
  PortalTier.countyPortal => Icons.account_balance,
  PortalTier.partner => Icons.groups_outlined,
  PortalTier.statewide => Icons.map_outlined,
  PortalTier.national => Icons.public,
};
