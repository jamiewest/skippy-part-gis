import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';

/// Category of non-address geographic navigation result.
enum MapPlaceKind { coordinates, municipality, county, state }

/// A place, county, state, or coordinate match returned by nationwide search.
@immutable
final class MapPlaceSuggestion {
  /// Creates a map navigation suggestion.
  const MapPlaceSuggestion({
    required this.id,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.center,
    this.bounds,
    this.zoom = 13.0,
    this.countyId,
  });

  /// Stable deduplication identifier for this suggestion.
  final String id;

  /// What kind of geographic target this suggestion represents.
  final MapPlaceKind kind;

  /// Primary display label (such as `Austin, TX` or `Travis County, TX`).
  final String title;

  /// Secondary description (such as `City · Travis County, TX`).
  final String subtitle;

  /// Target center point when [bounds] is omitted.
  final LatLng center;

  /// Optional geographic extent to frame on selection.
  final GeoBounds? bounds;

  /// Fallback zoom level when framing [center].
  final double zoom;

  /// Matching county identifier when this place belongs to a county workspace.
  final String? countyId;
}
