import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/household_education.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/ui/features/map/view_models/gis_map_view_model.dart';

/// Discovery lives in the layers workspace so zooming never opens a popup.
class ViewDiscoveryPanel extends StatefulWidget {
  const ViewDiscoveryPanel({
    super.key,
    required this.model,
    required this.showPlace,
  });
  final GisMapViewModel model;
  final ValueChanged<LatLng> showPlace;

  @override
  State<ViewDiscoveryPanel> createState() => _ViewDiscoveryPanelState();
}

class _ViewDiscoveryPanelState extends State<ViewDiscoveryPanel> {
  Future<HouseholdEducation>? _education;

  void _compare() {
    final result = widget.model.loadEducation!();
    setState(() {
      _education = result;
    });
  }

  @override
  Widget build(BuildContext context) =>
      Material(type: MaterialType.transparency, child: _contents());

  Widget _contents() {
    final model = widget.model;
    if (!model.overlaysAvailable) {
      return const ListTile(
        leading: Icon(Icons.offline_pin_outlined),
        title: Text('Discovery is offline'),
        subtitle: Text('Switch to Live to check publishers.'),
      );
    }
    final page = model.discoveryPage;
    final rows = (page?['findings'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final checking = model.scanningSources;
    final failures = page?['failedRequests'] as int? ?? 0;
    final more = page?['hasMore'] == true;
    final subtitle = checking
        ? 'Checking published layers…'
        : page == null
        ? 'Zoom in to discover layers here'
        : page['status'] == 'unavailable'
        ? 'Publishers could not be reached'
        : '${rows.length} populated ${rows.length == 1 ? 'layer' : 'layers'} · ${page['layersInspected'] ?? 0} checked';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (model.scanSources != null)
          ExpansionTile(
            key: const PageStorageKey('view-discovery'),
            leading: const Icon(Icons.travel_explore),
            title: const Text('Data in this area'),
            subtitle: Text(subtitle),
            children: [
              if (page?['county'] case final String region)
                ListTile(
                  dense: true,
                  title: Text(region),
                  subtitle: Text(
                    model.areaSelection == null
                        ? 'Current map view'
                        : 'Drawn area',
                  ),
                ),
              for (final row in rows) _finding(model, row),
              if (failures > 0)
                ListTile(
                  dense: true,
                  subtitle: Text(
                    '$failures publisher requests failed. Coverage is incomplete.',
                  ),
                ),
              if (more || failures > 0 || page?['status'] == 'unavailable')
                TextButton(
                  onPressed: checking
                      ? null
                      : () => model.refreshDiscovery(nextPage: true),
                  child: Text(more ? 'Check more layers' : 'Check again'),
                ),
            ],
          ),
        if (model.loadEducation != null)
          ExpansionTile(
            key: const PageStorageKey('household-education'),
            leading: const Icon(Icons.school_outlined),
            title: const Text('Household education'),
            subtitle: Text(model.countyName),
            onExpansionChanged: (open) {
              if (open && _education == null) _compare();
            },
            children: [
              if (_education != null)
                FutureBuilder<HouseholdEducation>(
                  future: _education,
                  builder: (context, state) {
                    if (state.hasError) {
                      return ListTile(
                        title: const Text('Tract estimates unavailable'),
                        trailing: TextButton(
                          onPressed: _compare,
                          child: const Text('Retry'),
                        ),
                      );
                    }
                    final report = state.data;
                    if (report == null) return const LinearProgressIndicator();
                    return Column(
                      children: [
                        ListTile(
                          dense: true,
                          title: const Text(
                            "Highest counts of households whose householder has a bachelor’s degree or higher",
                          ),
                          subtitle: Text(
                            '${report.release}\nEstimates ± 90% margin of error',
                          ),
                        ),
                        if (report.tracts.isEmpty)
                          const ListTile(
                            title: Text(
                              'No published estimates for this county',
                            ),
                          ),
                        for (final tract in report.tracts)
                          ListTile(
                            dense: true,
                            title: Text(tract.name),
                            subtitle: Text(
                              '${tract.households} households${tract.margin == null ? '' : ' ± ${tract.margin}'}',
                            ),
                            trailing: tract.center == null
                                ? null
                                : const Icon(Icons.my_location, size: 18),
                            onTap: tract.center == null
                                ? null
                                : () => widget.showPlace(tract.center!),
                          ),
                      ],
                    );
                  },
                ),
            ],
          ),
      ],
    );
  }

  Widget _finding(GisMapViewModel model, Map row) {
    final layer = CatalogService.fromDiscovery(row);
    final active = layer != null && model.isOverlayActive(layer);
    final fields = (row['ownerFields'] as List? ?? const []).join(', ');
    final count = row['sampleCount'];
    return ListTile(
      dense: true,
      title: Text(row['layer']?.toString() ?? 'Published layer'),
      subtitle: Text(
        "${row['publisher']} · $count${row['sampleLimited'] == true ? '+' : ''} sampled${fields.isEmpty ? '' : '\nOwner field: $fields'}",
      ),
      trailing: layer == null
          ? null
          : Icon(
              active ? Icons.layers : Icons.add_to_photos_outlined,
              semanticLabel: active ? 'Remove from map' : 'Show on map',
            ),
      onTap: layer == null ? null : () => model.toggleOverlay(layer),
    );
  }
}
