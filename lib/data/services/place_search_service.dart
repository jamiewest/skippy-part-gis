import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/arcgis_json.dart';
import 'package:riverside_atlas/data/services/county_source.dart';
import 'package:riverside_atlas/data/services/gis_portal_registry.g.dart';
import 'package:riverside_atlas/data/services/us_geography.g.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/map_place_suggestion.dart';
import 'package:riverside_atlas/domain/models/us_place.dart';
import 'package:riverside_atlas/domain/repositories/gis_repositories.dart';

final _coordinatePairPattern = RegExp(
  r'^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$',
);

final _streetSuffixPattern = RegExp(
  r'\s+(?:st|street|ave|avenue|rd|road|blvd|boulevard|dr|drive|ln|lane|court|pl|place|way|cir|circle|pkwy|parkway|ter|terrace|hwy|highway|trl|trail)\.?$',
  caseSensitive: false,
);

/// Returns whether [rawQuery] looks like a street address rather than a city,
/// county, state, or WGS84 coordinate pair.
bool looksLikeStreetAddressQuery(String rawQuery) {
  final trimmed = rawQuery.trim();
  if (trimmed.isEmpty) return false;
  if (_coordinatePairPattern.hasMatch(trimmed)) {
    final match = _coordinatePairPattern.firstMatch(trimmed)!;
    final lat = double.tryParse(match[1]!);
    final lon = double.tryParse(match[2]!);
    if (lat != null &&
        lon != null &&
        lat.isFinite &&
        lon.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lon >= -180 &&
        lon <= 180) {
      return false;
    }
  }
  if (RegExp(r'^\d').hasMatch(trimmed)) {
    return true;
  }
  return !trimmed.contains(',') && _streetSuffixPattern.hasMatch(trimmed);
}

/// Searches compiled US states, 3,235 counties, registered city catalogues,
/// and WGS84 lat/lon coordinate pairs without making network calls.
List<MapPlaceSuggestion> searchLocalPlaces(
  String rawQuery, {
  String? activeStateCode,
  int limit = 5,
}) {
  final trimmed = rawQuery.trim();
  if (trimmed.length < 2) {
    return const [];
  }

  // Coordinate pair search: "33.98, -117.37" or "38.627, -90.199".
  final coordMatch = _coordinatePairPattern.firstMatch(trimmed);
  if (coordMatch != null) {
    final lat = double.tryParse(coordMatch[1]!);
    final lon = double.tryParse(coordMatch[2]!);
    if (lat != null &&
        lon != null &&
        lat.isFinite &&
        lon.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lon >= -180 &&
        lon <= 180) {
      final point = LatLng(lat, lon);
      final nearest = CountySources.nearest(point);
      return [
        MapPlaceSuggestion(
          id: 'coords:${lat.toStringAsFixed(5)},${lon.toStringAsFixed(5)}',
          kind: MapPlaceKind.coordinates,
          title: '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}',
          subtitle: nearest != null
              ? 'Coordinates \u00b7 ${nearest.displayName}'
              : 'Coordinates',
          center: point,
          zoom: 16.0,
          countyId: nearest?.id,
        ),
      ];
    }
    return const [];
  }

  // Avoid mixing place matches into house-number address searches like "3641".
  if (RegExp(r'^\d').hasMatch(trimmed)) {
    return const [];
  }

  final (:stem, :state) = splitPlaceStateQualifier(trimmed);
  final query = stem.toLowerCase();
  if (query.length < 2) {
    return const [];
  }

  final activeState = activeStateCode?.trim().toUpperCase();
  final scored = <({int rank, String tie, MapPlaceSuggestion suggestion})>[];
  final seenIds = <String>{};

  // 1. Registered municipalities with local GIS catalogues.
  for (final entry in cityPortals.entries) {
    final county = UsGeography.byId(entry.key);
    final countyState = county?.stateAbbreviation.toUpperCase();
    if (state != null && countyState != state.displayAbbreviation) {
      continue;
    }
    for (final city in entry.value) {
      final lower = city.name.toLowerCase();
      final matchRank = _matchScore(lower, query);
      if (matchRank < 0) continue;
      final id = 'city:${entry.key}:${city.name.toLowerCase()}';
      if (!seenIds.add(id)) continue;
      final center = _centerOf(city.bounds);
      final stateBoost =
          activeState != null && countyState == activeState ? 15 : 0;
      scored.add((
        rank: matchRank + stateBoost + 6,
        tie: city.name,
        suggestion: MapPlaceSuggestion(
          id: id,
          kind: MapPlaceKind.municipality,
          title: county != null
              ? '${city.name}, ${county.stateAbbreviation.toUpperCase()}'
              : city.name,
          subtitle: county != null ? 'City \u00b7 ${county.displayName}' : 'City',
          center: center,
          bounds: city.bounds,
          zoom: 13.0,
          countyId: county?.id,
        ),
      ));
    }
  }

  // 2. All 3,235 US counties / county-equivalents.
  for (final county in UsGeography.counties) {
    final countyState = county.stateAbbreviation.toUpperCase();
    if (state != null && countyState != state.displayAbbreviation) {
      continue;
    }
    final nameRank = _matchScore(county.name.toLowerCase(), query);
    final displayRank = nameRank >= 0
        ? nameRank
        : _matchScore(county.displayName.toLowerCase(), query);
    if (displayRank < 0) continue;
    final id = 'county:${county.id}';
    if (!seenIds.add(id)) continue;
    final stateObj = UsGeography.stateByFips(county.stateFips);
    final stateBoost = activeState != null && countyState == activeState ? 15 : 0;
    scored.add((
      rank: displayRank + stateBoost + 4,
      tie: county.displayName,
      suggestion: MapPlaceSuggestion(
        id: id,
        kind: MapPlaceKind.county,
        title: county.displayName,
        subtitle: stateObj != null ? '${stateObj.name} \u00b7 Switch or view' : 'County',
        center: county.center,
        bounds: county.extent,
        zoom: 10.5,
        countyId: county.id,
      ),
    ));
  }

  // 3. US states (when no trailing qualifier narrowed to a city/county).
  if (state == null) {
    for (final st in UsGeography.states) {
      final abbrMatch =
          query.length == 2 && st.abbreviation.toLowerCase() == query;
      final nameRank = _matchScore(st.name.toLowerCase(), query);
      if (!abbrMatch && nameRank < 0) continue;
      final id = 'state:${st.fips}';
      if (!seenIds.add(id)) continue;
      final rank = abbrMatch ? 95 : nameRank + 2;
      scored.add((
        rank: rank,
        tie: st.name,
        suggestion: MapPlaceSuggestion(
          id: id,
          kind: MapPlaceKind.state,
          title: '${st.name} (${st.displayAbbreviation})',
          subtitle: 'State',
          center: st.center,
          bounds: st.extent,
          zoom: 7.0,
        ),
      ));
    }
  }

  scored.sort((a, b) {
    final byRank = b.rank.compareTo(a.rank);
    if (byRank != 0) return byRank;
    return a.tie.compareTo(b.tie);
  });
  return [for (final item in scored.take(limit)) item.suggestion];
}

int _matchScore(String candidate, String query) {
  if (candidate == query) return 100;
  if (candidate.startsWith(query)) return 75;
  if (RegExp(r'\b' + RegExp.escape(query)).hasMatch(candidate)) return 55;
  if (candidate.contains(query)) return 35;
  return -1;
}

/// Parses optional trailing state qualifier from queries like `"Austin, TX"`
/// or `"West Hartford CT"`.
({String stem, UsState? state}) splitPlaceStateQualifier(String rawQuery) {
  final trimmed = rawQuery.trim();
  final commaMatch = RegExp(
    r'^(.+?),\s*([A-Za-z][A-Za-z .]{1,30})$',
  ).firstMatch(trimmed);
  if (commaMatch != null) {
    final stem = commaMatch[1]!.trim();
    final st = _lookupStateToken(commaMatch[2]!.trim());
    if (st != null && stem.length >= 2) {
      return (stem: stem, state: st);
    }
  }
  final spaceMatch = RegExp(r'^(.+?)\s+([A-Za-z]{2})$').firstMatch(trimmed);
  if (spaceMatch != null) {
    final stem = spaceMatch[1]!.trim();
    final st = UsGeography.stateByAbbreviation(spaceMatch[2]!);
    if (st != null && stem.length >= 2) {
      return (stem: stem, state: st);
    }
  }
  return (stem: trimmed, state: null);
}

UsState? _lookupStateToken(String token) {
  if (token.length == 2) {
    return UsGeography.stateByAbbreviation(token);
  }
  final lower = token.toLowerCase();
  for (final state in UsGeography.states) {
    if (state.name.toLowerCase() == lower) {
      return state;
    }
  }
  return null;
}

LatLng _centerOf(GeoBounds bounds) => LatLng(
  (bounds.south + bounds.north) / 2,
  (bounds.west + bounds.east) / 2,
);

/// Keyless Census TIGERweb place search covering all US cities, towns, and
/// townships without an external API key or billing quota.
final class TigerwebPlaceSearchService implements PlaceSearchRepository {
  /// Creates a TIGERweb place searcher over [client].
  TigerwebPlaceSearchService(this.client);

  /// Shared HTTP client.
  final http.Client client;
  final Map<String, List<MapPlaceSuggestion>> _cache = {};

  static const _service =
      'https://tigerweb.geo.census.gov/arcgis/rest/services/TIGERweb/'
      'Places_CouSub_ConCity_SubMCD/MapServer';

  static final _safePlacePattern = RegExp(r"^[A-Za-z .'-]+$");

  @override
  Future<List<MapPlaceSuggestion>> searchPlaces(
    String query, {
    String? preferredStateCode,
    int limit = 6,
  }) async {
    final trimmed = query.trim();
    if (trimmed.length < 3 || RegExp(r'^\d').hasMatch(trimmed)) {
      return const [];
    }
    final (:stem, :state) = splitPlaceStateQualifier(trimmed);
    if (stem.length < 3 || !_safePlacePattern.hasMatch(stem)) {
      return const [];
    }
    final pref = preferredStateCode?.trim().toUpperCase();
    final cacheKey = '${stem.toLowerCase()}|${state?.fips ?? ''}|${pref ?? ''}|$limit';
    if (_cache[cacheKey] case final cached?) {
      return cached;
    }

    final escaped = stem.replaceAll("'", "''").toUpperCase();
    final whereBuffer = StringBuffer(
      "FUNCSTAT IN ('A','B','C') AND UPPER(BASENAME) LIKE '$escaped%'",
    );
    if (state != null) {
      whereBuffer.write(" AND STATE='${state.fips}'");
    }
    final where = whereBuffer.toString();

    final rawLists = await Future.wait([
      _queryLayer(4, where, isIncorporated: true),
      _queryLayer(1, where, isIncorporated: false),
    ]);

    final seen = <String>{};
    final candidates =
        <({int score, int length, MapPlaceSuggestion suggestion})>[];

    for (final list in rawLists) {
      for (final item in list) {
        final dedupKey = '${item.title.toLowerCase()}|${item.stateFips}';
        if (!seen.add(dedupKey)) continue;
        final stateObj = UsGeography.stateByFips(item.stateFips);
        final nearest = CountySources.nearest(item.center);
        final matchedCounty =
            nearest != null && nearest.stateFips == item.stateFips
            ? nearest
            : null;
        final stateAbbr = stateObj?.displayAbbreviation ?? '';
        final title = stateAbbr.isEmpty ? item.title : '${item.title}, $stateAbbr';
        final subtitle = matchedCounty != null
            ? 'City \u00b7 ${matchedCounty.displayName}'
            : stateObj != null
            ? 'City \u00b7 ${stateObj.name}'
            : 'Municipality';

        var score = 0;
        if (pref != null && stateAbbr == pref) score += 20;
        if (item.title.toLowerCase() == stem.toLowerCase()) score += 40;
        if (item.isIncorporated) score += 10;

        candidates.add((
          score: score,
          length: item.title.length,
          suggestion: MapPlaceSuggestion(
            id: 'tiger:${item.geoid}',
            kind: MapPlaceKind.municipality,
            title: title,
            subtitle: subtitle,
            center: item.center,
            bounds: item.bounds,
            zoom: 13.0,
            countyId: matchedCounty?.id,
          ),
        ));
      }
    }

    candidates.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final byLen = a.length.compareTo(b.length);
      if (byLen != 0) return byLen;
      return a.suggestion.title.compareTo(b.suggestion.title);
    });

    final result = List<MapPlaceSuggestion>.unmodifiable([
      for (final item in candidates.take(limit)) item.suggestion,
    ]);
    _cache[cacheKey] = result;
    return result;
  }

  Future<
    List<({String geoid, String title, String stateFips, GeoBounds bounds, LatLng center, bool isIncorporated})>
  >
  _queryLayer(
    int layerId,
    String where, {
    required bool isIncorporated,
  }) async {
    try {
      final uri = Uri.parse('$_service/$layerId/query').replace(
        queryParameters: {
          'where': where,
          'outFields': 'GEOID,BASENAME,STATE',
          'outSR': '4326',
          'maxAllowableOffset': '0.02',
          'resultRecordCount': '8',
          'f': 'json',
        },
      );
      final response = await client
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return const [];
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, Object?>) return const [];
      final features = arcGisFeatures(decoded);
      final parsed =
          <({String geoid, String title, String stateFips, GeoBounds bounds, LatLng center, bool isIncorporated})>[];
      for (final feature in features) {
        final attrs = arcGisObject(feature['attributes']);
        final geoid = arcGisString(attrs['GEOID']);
        final name = arcGisString(attrs['BASENAME']);
        final stateFips = arcGisString(attrs['STATE']);
        if (geoid.isEmpty || name.isEmpty || stateFips.isEmpty) continue;
        final geom = arcGisObject(feature['geometry']);
        final rings = arcGisRings(geom['rings']);
        if (rings.isEmpty) continue;
        final bounds = GeoBounds.enclosing(rings);
        if (!bounds.west.isFinite || !bounds.south.isFinite) continue;
        parsed.add((
          geoid: geoid,
          title: name,
          stateFips: stateFips,
          bounds: bounds,
          center: _centerOf(bounds),
          isIncorporated: isIncorporated,
        ));
      }
      return parsed;
    } on Object {
      return const [];
    }
  }
}
