import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'package:riverside_atlas/domain/repositories/routing_repository.dart';
import 'package:riverside_atlas/domain/services/route_shaping.dart';

/// The endpoint is the full /route URL, including any provider query options.
class ValhallaRoutingService
    implements RoutingRepository, RouteRoadSnapRepository {
  ValhallaRoutingService(this.client, {Uri? endpoint, this.snapEndpoint})
    : endpoint =
          endpoint ?? Uri.parse('https://valhalla1.openstreetmap.de/route');
  final http.Client client;
  final Uri endpoint;
  final Uri? snapEndpoint;
  Uri get locateEndpoint =>
      snapEndpoint ??
      endpoint.replace(
        path: endpoint.path.replaceFirst(RegExp(r'/[^/]*$'), '/locate'),
      );

  @override
  Future<List<RoutePath>> routes(
    List<RouteStop> stops, {
    List<List<LatLng>> excludePolygons = const [],
    List<LatLng> excludeLocations = const [],
    bool preferLocalRoads = false,
    List<RouteShapingPoint> shapingPoints = const [],
    List<LatLng> preferredShape = const [],
  }) async {
    if (stops.length < 2 ||
        stops.length > 8 ||
        stops.any((s) => !validRouteCoordinate(s.position))) {
      throw const RoutingException('Choose 2–8 valid route stops.');
    }
    validateShapingPoints(shapingPoints, stops.length);
    if (excludeLocations.any((p) => !validRouteCoordinate(p))) {
      throw const RoutingException('Invalid road exclusion location.');
    }
    if (preferredShape.isNotEmpty &&
        (preferredShape.length < 2 ||
            preferredShape.any((p) => !validRouteCoordinate(p)))) {
      throw const RoutingException('Invalid preferred route geometry.');
    }
    final roadExclusions = _groupExclusions(excludeLocations)
      ..sort((a, b) => b.radius.compareTo(a.radius));
    // Use the polygon allowance for any small, isolated crossings that cannot
    // share a location radius. Triangles enclose the entire exclusion circle;
    // larger groups stay in exclude_locations to minimize polygon perimeter.
    final polygons = [
      ...excludePolygons,
      for (final exclusion in roadExclusions.skip(50))
        [
          for (final bearing in [0.0, 120.0, 240.0])
            const Distance().offset(
              exclusion.point,
              exclusion.radius * 2,
              bearing,
            ),
        ],
    ];
    final response = await client
        .post(
          endpoint,
          headers: {
            'Content-Type': 'application/json',
            if (!kIsWeb) 'User-Agent': 'Atlas/1.0 (com.skippy.riversideAtlas)',
          },
          body: jsonEncode({
            'locations': [
              for (var i = 0; i < stops.length; i++) ...[
                {
                  'lat': stops[i].position.latitude,
                  'lon': stops[i].position.longitude,
                  'type': 'break',
                },
                for (final anchor in shapingPoints.where(
                  (p) => p.legIndex == i,
                ))
                  {
                    'lat': anchor.snap.position.latitude,
                    'lon': anchor.snap.position.longitude,
                    'type': 'through',
                    'radius': 4,
                    'search_cutoff': 10,
                    'node_snap_tolerance': 0,
                  },
              ],
            ],
            'costing': 'auto',
            if (preferLocalRoads ||
                excludePolygons.isNotEmpty ||
                excludeLocations.isNotEmpty ||
                preferredShape.isNotEmpty)
              'costing_options': {
                'auto': {
                  if (preferLocalRoads) ...{
                    'use_highways': 0,
                    'use_living_streets': 1,
                    'use_distance': 0.5,
                  },
                  'disable_hierarchy_pruning': true,
                },
              },
            if (preferredShape.isNotEmpty)
              'linear_cost_factors': [
                {
                  'type': 'Feature',
                  'geometry': {
                    'type': 'LineString',
                    'coordinates': [
                      for (final p in preferredShape) [p.longitude, p.latitude],
                    ],
                  },
                  'properties': {'factor': 0.8},
                },
              ],
            'units': 'kilometers',
            'language': 'en-US',
            'alternates': stops.length == 2 && shapingPoints.isEmpty ? 2 : 0,
            if (excludeLocations.isNotEmpty)
              'exclude_locations': [
                for (final exclusion in roadExclusions.take(50))
                  {
                    'lat': exclusion.point.latitude,
                    'lon': exclusion.point.longitude,
                    'radius': exclusion.radius,
                    'search_cutoff': math.max(10, exclusion.radius + 5),
                    'node_snap_tolerance': 0,
                  },
              ],
            if (polygons.isNotEmpty)
              'exclude_polygons': [
                for (final polygon in polygons)
                  [
                    for (final point in [...polygon, polygon.first])
                      [point.longitude, point.latitude],
                  ],
              ],
          }),
        )
        .timeout(const Duration(seconds: 35));
    if (response.statusCode != 200) {
      String? detail;
      try {
        final body = jsonDecode(response.body);
        if (body is Map && body['error'] is String) detail = body['error'];
      } catch (_) {
        /* The provider may return a non-JSON error page. */
      }
      throw RoutingException(
        'Routing service returned HTTP ${response.statusCode}. '
        '${detail ?? 'A road route may be unavailable with these stops or exclusions.'}',
      );
    }
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final trips = <Map<String, dynamic>>[
        data['trip'] as Map<String, dynamic>,
        for (final alternate in data['alternates'] as List? ?? const [])
          (alternate as Map)['trip'] as Map<String, dynamic>,
      ];
      final notices = <String>[
        for (final warning in data['warnings'] as List? ?? const [])
          if (warning is Map && warning['description'] is String)
            'Routing provider: ${warning['description']}',
      ];
      final paths = trips
          .map((trip) => _parseTrip(trip, notices))
          .map((p) => constrainRoutePath(p, shapingPoints))
          .whereType<RoutePath>()
          .toList();
      if (paths.isEmpty) {
        throw const RoutingException(
          'No drivable route follows the chosen street. Try another point on the street.',
        );
      }
      return paths;
    } on RoutingException {
      rethrow;
    } catch (_) {
      throw const RoutingException(
        'The routing service returned an invalid route.',
      );
    }
  }

  RoutePath _parseTrip(Map<String, dynamic> trip, List<String> notices) {
    if (trip['status'] != 0) {
      throw const RoutingException(
        'The routing service could not find a road route.',
      );
    }
    final points = <LatLng>[];
    final maneuvers = <RouteManeuver>[];
    final legEnds = <int>[];
    final units = trip['units'];
    if (units != 'kilometers' && units != 'miles') {
      throw const FormatException('Unknown route units');
    }
    final scale = units == 'miles' ? 1609.344 : 1000.0;
    for (final leg in trip['legs'] as List) {
      final shape = decodePolyline6(leg['shape'] as String);
      if (shape.length < 2) throw const FormatException('Empty route leg');
      points.addAll(
        points.isNotEmpty && points.last == shape.first ? shape.skip(1) : shape,
      );
      legEnds.add(points.length - 1);
      for (final maneuver in leg['maneuvers'] as List) {
        final index = maneuver['begin_shape_index'] as int;
        maneuvers.add(
          RouteManeuver(
            instruction: maneuver['instruction'] as String,
            point: shape[index],
            meters: _nonnegative(maneuver['length']) * scale,
            seconds: _nonnegative(maneuver['time']),
          ),
        );
      }
    }
    if (points.length < 2 || maneuvers.isEmpty) {
      throw const FormatException('Missing route geometry or directions');
    }
    return RoutePath(
      points: points,
      notices: notices,
      maneuvers: maneuvers,
      legEndIndices: legEnds,
      meters: _nonnegative(trip['summary']['length']) * scale,
      seconds: _nonnegative(trip['summary']['time']),
    );
  }

  @override
  Future<RouteRoadSnap> snap(LatLng point, {required double maxMeters}) async {
    if (!validRouteCoordinate(point) || !maxMeters.isFinite || maxMeters <= 0) {
      throw const RoutingException('Invalid street snap location.');
    }
    final limit = math.min(75.0, maxMeters);
    try {
      final response = await client
          .post(
            locateEndpoint,
            headers: {
              'Content-Type': 'application/json',
              if (!kIsWeb)
                'User-Agent': 'Atlas/1.0 (com.skippy.riversideAtlas)',
            },
            body: jsonEncode({
              'locations': [
                {
                  'lat': point.latitude,
                  'lon': point.longitude,
                  'radius': limit,
                  'search_cutoff': limit,
                  'node_snap_tolerance': 0,
                },
              ],
              'costing': 'auto',
              'verbose': true,
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw RoutingException(
          'Street snapping returned HTTP ${response.statusCode}. Try again.',
        );
      }
      final data = jsonDecode(response.body) as List;
      final candidates = <RouteRoadSnap>[];
      for (final raw in (data.single as Map)['edges'] as List? ?? const []) {
        final edge = raw as Map;
        final info = edge['edge_info'] as Map;
        final detail = edge['edge'] as Map;
        if ((detail['access'] as Map?)?['car'] != true ||
            detail['unreachable'] == true) {
          continue;
        }
        final position = LatLng(
          (edge['correlated_lat'] as num).toDouble(),
          (edge['correlated_lon'] as num).toDouble(),
        );
        if (!validRouteCoordinate(position) ||
            const Distance().as(LengthUnit.Meter, point, position) > limit) {
          continue;
        }
        final road = decodePolyline6(info['shape'] as String);
        if (road.length < 2) continue;
        final names = (info['names'] as List? ?? const [])
            .whereType<String>()
            .toList();
        candidates.add(
          RouteRoadSnap(
            position: position,
            label: names.isEmpty ? 'Chosen street' : names.join(' / '),
            road: road,
            wayId: info['way_id']?.toString(),
          ),
        );
      }
      candidates.sort(
        (a, b) => const Distance()(
          point,
          a.position,
        ).compareTo(const Distance()(point, b.position)),
      );
      if (candidates.isEmpty) {
        throw const RoutingException(
          'No drivable street close enough. Drag closer to a street.',
        );
      }
      return candidates.first;
    } on RoutingException {
      rethrow;
    } catch (_) {
      throw const RoutingException(
        'Street snapping is unavailable. Try again.',
      );
    }
  }

  double _nonnegative(Object? value) {
    if (value is! num || !value.isFinite || value < 0) {
      throw const FormatException('Invalid distance/time');
    }
    return value.toDouble();
  }
}

/// Keep every exposed crossing covered while fitting the public provider's
/// 50-location limit. Only nearby groups can merge: 200 m is its maximum search
/// radius. The planner still validates the full returned geometry afterwards.
List<_RoadExclusion> _groupExclusions(List<LatLng> points) {
  final groups = [for (final point in points) _RoadExclusion(point, 1)];
  while (groups.length > 50) {
    _RoadExclusion? best;
    var first = -1, second = -1;
    for (var i = 0; i < groups.length; i++) {
      for (var j = i + 1; j < groups.length; j++) {
        final a = groups[i], b = groups[j];
        final distance = const Distance().as(
          LengthUnit.Meter,
          a.point,
          b.point,
        );
        final radius = math.max(
          math.max(a.radius, b.radius),
          (distance + a.radius + b.radius) / 2,
        );
        if (radius > 199 || (best != null && radius >= best.radius)) continue;
        final fraction = distance == 0
            ? 0.0
            : ((radius - a.radius) / distance).clamp(0.0, 1.0);
        final center = LatLng(
          a.point.latitude + (b.point.latitude - a.point.latitude) * fraction,
          a.point.longitude +
              (b.point.longitude - a.point.longitude) * fraction,
        );
        best = _RoadExclusion(center, radius + 0.1);
        first = i;
        second = j;
      }
    }
    if (best == null) break; // Never truncate distant exclusions to fit a cap.
    groups[first] = best;
    groups.removeAt(second);
  }
  return groups;
}

class _RoadExclusion {
  const _RoadExclusion(this.point, this.radius);
  final LatLng point;
  final double radius;
}

List<LatLng> decodePolyline6(String encoded) {
  var cursor = 0, latitude = 0, longitude = 0;
  int next() {
    var result = 0, shift = 0;
    while (true) {
      if (cursor >= encoded.length || shift > 30) {
        throw const FormatException('Truncated or oversized polyline');
      }
      final byte = encoded.codeUnitAt(cursor++) - 63;
      if (byte < 0 || byte > 63) {
        throw const FormatException('Invalid polyline');
      }
      result |= (byte & 31) << shift;
      if (byte < 32) return (result & 1) != 0 ? ~(result >> 1) : result >> 1;
      shift += 5;
    }
  }

  final points = <LatLng>[];
  while (cursor < encoded.length) {
    latitude += next();
    longitude += next();
    final point = LatLng(latitude / 1e6, longitude / 1e6);
    if (!validRouteCoordinate(point)) {
      throw const FormatException('Invalid coordinates');
    }
    points.add(point);
    if (points.length > 200000) throw const FormatException('Oversized route');
  }
  return points;
}
