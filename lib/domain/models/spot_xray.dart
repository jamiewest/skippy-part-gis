import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';

/// Progress and completeness of a multi-agency point X-ray scan.
enum SpotXrayStatus {
  /// Currently querying spatial layers at the target spot.
  loading,

  /// All scheduled sources at this tier/page were attempted.
  ready,

  /// Some layers or catalogs are still queued; more sources can be checked.
  partial,

  /// Spot inspection could not reach any sources or requires live mode.
  unavailable,
}

/// One spatial layer or sublayer that returned intersecting records at a spot.
@immutable
final class SpotLayerHit {
  /// Creates a matched layer hit at a spot.
  SpotLayerHit({
    required this.service,
    required this.matchCount,
    List<({String field, String value})> previewFields = const [],
    List<String> populatedFieldNames = const [],
    this.geometryType,
    this.relevanceScore = 0,
  }) : previewFields = List.unmodifiable(previewFields),
       populatedFieldNames = List.unmodifiable(populatedFieldNames);

  /// Toggleable service or leaf sublayer descriptor.
  final CatalogService service;

  /// Number of matching features sampled at the spot (capped per layer).
  final int matchCount;

  /// Local-only non-owner preview pairs shown in the UI inspector panel.
  final List<({String field, String value})> previewFields;

  /// Populated non-owner field names safe to surface as schema metadata.
  final List<String> populatedFieldNames;

  /// Publisher geometry type, e.g. `esriGeometryPolygon`.
  final String? geometryType;

  /// Civic relevance score used to order hits in the summary.
  final int relevanceScore;
}

/// Result of a bounded multi-agency "What covers this spot?" spatial query.
@immutable
final class SpotXrayReport {
  /// Creates an X-ray report for [point].
  SpotXrayReport({
    required this.point,
    required this.status,
    List<SpotLayerHit> hits = const [],
    this.sourcesChecked = 0,
    this.failedRequests = 0,
    this.hasMore = false,
    this.countyName,
    this.message,
  }) : hits = List.unmodifiable(hits);

  /// Target WGS84 coordinate inspected on the map.
  final LatLng point;

  /// Whether the scan is running, ready, partial, or unavailable.
  final SpotXrayStatus status;

  /// Intersecting layers ordered by civic relevance.
  final List<SpotLayerHit> hits;

  /// Number of spatial layer queries/identifies attempted so far.
  final int sourcesChecked;

  /// Number of catalog or spatial layer requests that failed.
  final int failedRequests;

  /// Whether additional queued sources remain for continuation.
  final bool hasMore;

  /// Selected county name for context, if any.
  final String? countyName;

  /// Optional human-readable notice or unavailability explanation.
  final String? message;

  /// Creates an updated report keeping unchanged fields intact.
  SpotXrayReport copyWith({
    SpotXrayStatus? status,
    List<SpotLayerHit>? hits,
    int? sourcesChecked,
    int? failedRequests,
    bool? hasMore,
    String? countyName,
    String? message,
  }) {
    return SpotXrayReport(
      point: point,
      status: status ?? this.status,
      hits: hits ?? this.hits,
      sourcesChecked: sourcesChecked ?? this.sourcesChecked,
      failedRequests: failedRequests ?? this.failedRequests,
      hasMore: hasMore ?? this.hasMore,
      countyName: countyName ?? this.countyName,
      message: message ?? this.message,
    );
  }

  /// Strictly allowlisted schema/metadata payload for assistant tools.
  ///
  /// Excludes all feature attribute values (`previewFields`) and owner names.
  Map<String, Object?> toAssistantJson() => {
    'status': status.name,
    'latitude': point.latitude,
    'longitude': point.longitude,
    'county': countyName,
    'sourcesChecked': sourcesChecked,
    'failedRequests': failedRequests,
    'hasMore': hasMore,
    if (message != null) 'message': message,
    'note':
        'Bounded multi-agency spatial check at a point. Attribute values stay '
        'local. An empty hits list means no matching records were found among '
        'the sources checked so far; check hasMore and failedRequests for '
        'remaining or unreachable sources.',
    'hits': [
      for (final hit in hits)
        {
          'sourceUrl': hit.service.uri.toString(),
          'layerId': hit.service.id,
          'title': hit.service.title,
          'publisher': hit.service.portal.publisher,
          'tier': hit.service.portal.tier.name,
          'origin': hit.service.portal.origin.name,
          'themes': hit.service.themes,
          if (hit.geometryType != null) 'geometryType': hit.geometryType,
          'matchCount': hit.matchCount,
          'populatedFieldNames': hit.populatedFieldNames,
        },
    ],
  };
}
