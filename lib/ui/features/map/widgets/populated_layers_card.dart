import 'package:flutter/material.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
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
    final findings =
        (page?['findings'] as List? ?? []).whereType<Map>().toList()
          ..sort((a, b) {
            if ((a['parcelOutlineCandidate'] == true) !=
                (b['parcelOutlineCandidate'] == true)) {
              return a['parcelOutlineCandidate'] == true ? -1 : 1;
            }
            final byName = '${a['layer']}'.toLowerCase().compareTo(
              '${b['layer']}'.toLowerCase(),
            );
            return byName == 0
                ? '${a['sourceUrl']}'.compareTo('${b['sourceUrl']}')
                : byName;
          });
    final many = findings.length > previewCount;
    final searching = many && _showAll;
    final query = searching
        ? _filter.text.trim().toLowerCase().replaceAll('_', ' ')
        : '';
    final filtered = findings.where(
      (row) =>
          query.isEmpty ||
          [
            row['layer'],
            row['publisher'],
            ...(row['ownerFields'] as List? ?? []),
          ].any(
            (v) =>
                v.toString().toLowerCase().replaceAll('_', ' ').contains(query),
          ),
    );
    final visible = searching ? filtered : filtered.take(previewCount);
    final failures = page?['failedRequests'] as int? ?? 0;
    final more = page?['hasMore'] == true;
    final omitted = page?['findingsOmitted'] as int? ?? 0;
    final total = findings.length + omitted;
    final checked = page?['layersInspected'] ?? 0;
    final scope = model.areaSelection == null ? 'Map view' : 'Drawn area';
    final status = model.scanningSources
        ? 'Checking published layers…'
        : page == null
        ? 'Zoom in or draw an area to find layers.'
        : page['status'] == 'unavailable'
        ? 'Publishers could not be reached.'
        : '$total ${total == 1 ? 'layer' : 'layers'} with data · $checked checked';
    final canCollapse = page != null && findings.isNotEmpty;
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
            if (findings.isNotEmpty) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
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
                      hintText: 'Filter by layer or publisher',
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
              for (final row in visible) _finding(row),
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
              if (many)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _toggleAll,
                    child: Text(
                      _showAll
                          ? 'Show fewer layers'
                          : 'View all ${findings.length} layers',
                    ),
                  ),
                ),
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
                  label: Text(more ? 'Check more layers' : 'Try again'),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _finding(Map row) {
    final theme = Theme.of(context);
    final layer = CatalogService.fromDiscovery(row);
    final overlay = widget.model.activeOverlays
        .where((o) => o.id == layer?.id)
        .firstOrNull;
    final owners = (row['ownerFields'] as List? ?? []).join(', ');
    final name = layer?.title ?? row['layer']?.toString() ?? 'Published layer';
    final count = row['sampleCount'] as int?;
    final details = [
      if (row['publisher'] case final String publisher) publisher,
      if (count != null)
        '$count${row['sampleLimited'] == true ? '+' : ''} sampled',
    ].join(' · ');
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
          Text(details, style: theme.textTheme.bodySmall),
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
