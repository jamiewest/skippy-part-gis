import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/overlay_symbology.dart';

/// Progress of one overlay the user has switched on.
enum OverlayStatus {
  /// Resolving the service's own metadata.
  resolving,

  /// Reading features for the current viewport.
  loading,

  /// Drawing.
  ready,

  /// The service answered, but has nothing here at this zoom.
  empty,

  /// The service could not be read.
  failed,
}

/// One overlay feature the user tapped, and the overlay it came from.
///
/// The attributes are shown as the publisher wrote them — field name and
/// value, in the layer's own order. This app has not read the schema of an
/// arbitrary county layer and must not pretend it knows what a field means.
@immutable
final class OverlayIdentification {
  /// Creates an identification result.
  const OverlayIdentification({
    required this.title,
    required this.color,
    required this.feature,
  });

  /// The overlay's display title.
  final String title;

  /// The colour the overlay draws in, so the card matches the map.
  final Color color;

  /// The feature tapped.
  final OverlayFeature feature;

  /// Field/value pairs worth showing, in the server's own order.
  ///
  /// Null and empty values are dropped: an ArcGIS layer routinely returns
  /// forty fields of which a handful are populated, and showing the empty
  /// ones buries the ones that matter.
  List<({String field, String value})> get fields => [
    for (final entry in feature.attributes.entries)
      if (_describe(entry.value) case final value?)
        (field: entry.key, value: value),
  ];

  static String? _describe(Object? value) {
    if (value == null) {
      return null;
    }
    final text = value.toString().trim();
    if (text.isEmpty || text.toLowerCase() == 'null') {
      return null;
    }
    return text;
  }
}

/// A catalogue service the user has turned on, and what it is doing.
///
/// Mutable because it is view state that changes in place — a viewport move
/// re-reads features for every active overlay, and rebuilding the list each
/// time would lose the user's opacity and ordering choices.
final class ActiveOverlay {
  /// Creates an overlay in its initial resolving state.
  ActiveOverlay({required this.service, required this.color});

  /// The catalogue entry this overlay draws.
  final CatalogService service;

  /// The colour vector features are drawn in.
  ///
  /// Only used for [OverlayRender.featureQuery]. Server-rendered overlays
  /// arrive with the publisher's own cartography, which for a flood zone or a
  /// zoning map is better than anything this app would pick.
  final Color color;

  /// What this overlay is doing.
  OverlayStatus status = OverlayStatus.resolving;

  /// How strongly it draws, 0 to 1.
  double opacity = 0.75;

  /// Query endpoints resolved from the service's sub-layers.
  ///
  /// Empty for server-rendered overlays, which need no per-layer endpoint.
  List<Uri> featureQueries = const [];

  /// Features currently drawn, for a queried overlay.
  List<OverlayFeature> features = const [];

  /// Publisher symbology renderer parsed from `drawingInfo`, if available.
  OverlayRenderer? renderer;

  /// Publisher legend classes from `drawingInfo` or `<service>/legend`.
  List<OverlayLegendItem> legend = const [];

  /// Publisher-advertised bounding box for this overlay in WGS84.
  GeoBounds? extent;

  /// Representative color for UI badges when uniform, falling back to [color].
  Color get swatchColor => renderer?.primaryBadgeColor ?? color;

  /// Whether this overlay uses a multi-class categorical or graduated renderer.
  bool get isCategorical =>
      renderer != null && renderer is! SimpleOverlayRenderer;

  /// Legend items that carry a non-empty label for display in legend UI.
  List<OverlayLegendItem> get namedLegendItems => [
    for (final item in legend)
      if (item.label.trim().isNotEmpty) item,
  ];

  /// Bounding box used by zoom-to-layer actions.
  GeoBounds? get usableExtent => extent ?? _featuresExtent(features);

  /// Why this overlay is not drawing, when it is not.
  String? message;

  /// Image tiles the server failed to draw since this overlay was switched on.
  ///
  /// A server-rendered layer has no features to count, so failed tiles are
  /// the only sign it is not drawing.
  int tileErrors = 0;

  /// Sub-layers of this service that are not being drawn.
  ///
  /// A county map service can carry sixty layers and only the first few are
  /// queried. Saying so beats letting the map look complete when it is not.
  int droppedSubLayers = 0;

  /// What to tell the user about this overlay, if anything.
  String? get notice {
    if (message case final reason?) {
      return reason;
    }
    return droppedSubLayers > 0
        ? 'Drawing the first ${featureQueries.length} of '
              '${featureQueries.length + droppedSubLayers} layers.'
        : null;
  }

  /// Whether this overlay is still fetching what it will draw.
  bool get isBusy =>
      status == OverlayStatus.resolving || status == OverlayStatus.loading;

  /// One line saying what this overlay is doing on the map right now.
  ///
  /// Shown beside the layer wherever it is listed, so switching one on can be
  /// checked without closing the list to look at the map.
  String get statusLabel => switch (status) {
    OverlayStatus.resolving => 'Connecting\u2026',
    OverlayStatus.loading => 'Loading what is in view\u2026',
    OverlayStatus.ready when isImagery => 'On the map, drawn by its server',
    OverlayStatus.ready =>
      message ??
          [
            features.length == 1
                ? '1 feature in view'
                : '${_formatCount(features.length)} features in view',
            if (droppedSubLayers > 0)
              'first ${featureQueries.length} of '
                  '${featureQueries.length + droppedSubLayers} layers',
          ].join(' \u00b7 '),
    OverlayStatus.empty => message ?? 'Nothing in view here.',
    OverlayStatus.failed => message ?? 'This layer could not be read.',
  };

  /// Stable key.
  String get id => service.id;

  /// Whether this overlay draws as server-rendered image tiles.
  bool get isImagery =>
      service.render == OverlayRender.exportImage ||
      service.render == OverlayRender.imageServer;
}

GeoBounds? _featuresExtent(List<OverlayFeature> features) {
  final sequences = <Iterable<LatLng>>[
    for (final feature in features) ...[
      ...feature.rings,
      ...feature.paths,
      if (feature.points.isNotEmpty) feature.points,
    ],
  ];
  if (sequences.isEmpty) {
    return null;
  }
  return GeoBounds.enclosing(sequences);
}

String _formatCount(int value) => '$value'.replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (match) => '${match[1]},',
);
