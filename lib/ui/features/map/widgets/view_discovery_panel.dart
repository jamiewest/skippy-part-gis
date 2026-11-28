import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/household_education.dart';
import 'package:riverside_atlas/ui/features/map/widgets/populated_layers_card.dart';
import 'package:riverside_atlas/ui/features/map/view_models/gis_map_view_model.dart';

/// Discovery lives in the layers workspace so zooming never opens a popup.
class ViewDiscoveryPanel extends StatefulWidget {
  const ViewDiscoveryPanel({
    super.key,
    required this.model,
    required this.showPlace,
    required this.zoomHere,
    this.zoomLabel = 'Zoom into this view',
  });
  final GisMapViewModel model;
  final ValueChanged<LatLng> showPlace;
  final VoidCallback zoomHere;
  final String zoomLabel;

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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (model.scanSources != null)
          PopulatedLayersCard(
            model: model,
            zoomHere: widget.zoomHere,
            zoomLabel: widget.zoomLabel,
          ),
        if (model.loadEducation != null)
          ExpansionTile(
            key: const PageStorageKey('household-education'),
            leading: const Icon(Icons.school_outlined),
            title: const Text('Household education'),
            subtitle: Text(model.countyName),
            children: [
              Builder(
                builder: (_) => FutureBuilder<HouseholdEducation>(
                  future: _education ??= model.loadEducation!(),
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
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${MaterialLocalizations.of(context).formatDecimal(tract.households)} households${tract.margin == null ? '' : ' ± ${MaterialLocalizations.of(context).formatDecimal(tract.margin!)}'}',
                                ),
                                if (report.tracts.first.households > 0)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: ExcludeSemantics(
                                      child: LinearProgressIndicator(
                                        value:
                                            (tract.households /
                                                    report
                                                        .tracts
                                                        .first
                                                        .households)
                                                .clamp(0, 1),
                                        minHeight: 3,
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                  ),
                              ],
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
              ),
            ],
          ),
      ],
    );
  }
}
