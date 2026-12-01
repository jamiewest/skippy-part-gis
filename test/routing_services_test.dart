import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/route_camera_service.dart';
import 'package:riverside_atlas/data/services/route_geocoding_service.dart';
import 'package:riverside_atlas/data/services/valhalla_routing_service.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'support/fake_routing.dart';

void main() {
  Map<String, Object?> trip({String units = 'kilometers', int legs = 1}) => {
    'status': 0,
    'units': units,
    'summary': {'length': 2.5, 'time': 120},
    'legs': [
      for (var i = 0; i < legs; i++)
        {
          'shape': _encode([
            LatLng(34 + i * 0.001, -117),
            LatLng(34 + (i + 1) * 0.001, -117),
          ]),
          'maneuvers': [
            {
              'instruction': 'Head north',
              'begin_shape_index': 0,
              'length': 2.5,
              'time': 120,
            },
          ],
        },
    ],
  };
  test(
    'Valhalla sends exclusions in lon/lat and parses multi-leg alternatives',
    () async {
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map;
        expect(body['costing'], 'auto');
        expect(body['locations'], hasLength(3));
        expect(body['alternates'], 0);
        final polygon = (body['exclude_polygons'] as List).single as List;
        expect(polygon.first, [-117, 34]);
        expect(polygon.last, polygon.first);
        return http.Response(
          jsonEncode({
            'trip': trip(legs: 2),
            'alternates': [
              {'trip': trip(units: 'miles')},
            ],
          }),
          200,
        );
      });
      final result = await ValhallaRoutingService(client).routes(
        [...testStops, RouteStop('Third', routePoint(400, 500))],
        excludePolygons: [
          [
            const LatLng(34, -117),
            const LatLng(34.001, -117),
            const LatLng(34, -117.001),
          ],
        ],
      );
      expect(result, hasLength(2));
      expect(result.first.points, hasLength(3));
      expect(result.first.maneuvers.last.point, const LatLng(34.001, -117));
      expect(result.first.meters, 2500);
      expect(result.last.meters, closeTo(4023.36, 0.01));
    },
  );
  test(
    'road exclusions snap tightly and do not add mandatory stops or polygons',
    () async {
      final crossings = [routePoint(0, 50), routePoint(0, 100)];
      final service = ValhallaRoutingService(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          expect(body['locations'], hasLength(2));
          expect(body.containsKey('exclude_polygons'), isFalse);
          expect(
            body['costing_options']['auto']['disable_hierarchy_pruning'],
            isTrue,
          );
          final exclusions = body['exclude_locations'] as List;
          expect(exclusions, hasLength(2));
          for (var i = 0; i < crossings.length; i++) {
            expect(exclusions[i], {
              'lat': crossings[i].latitude,
              'lon': crossings[i].longitude,
              'radius': 1,
              'search_cutoff': 10,
              'node_snap_tolerance': 0,
            });
          }
          return http.Response(jsonEncode({'trip': trip()}), 200);
        }),
      );
      await service.routes(testStops, excludeLocations: crossings);
    },
  );
  test(
    'nearby road exclusions fit the public cap without dropping any crossing',
    () async {
      final points = [
        for (var i = 0; i < 30; i++) ...[
          routePoint(i * 500, 0),
          routePoint(i * 500 + 40, 0),
        ],
      ];
      final service = ValhallaRoutingService(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          final groups = body['exclude_locations'] as List;
          expect(groups, hasLength(50));
          for (final point in points) {
            expect(
              groups.any(
                (group) =>
                    const Distance().as(
                      LengthUnit.Meter,
                      point,
                      LatLng(
                        (group['lat'] as num).toDouble(),
                        (group['lon'] as num).toDouble(),
                      ),
                    ) <=
                    (group['radius'] as num),
              ),
              isTrue,
              reason: '$point was lost',
            );
          }
          expect(groups.every((g) => g['radius'] <= 200), isTrue);
          return http.Response(jsonEncode({'trip': trip()}), 200);
        }),
      );
      await service.routes(testStops, excludeLocations: points);
    },
  );
  test(
    'isolated overflow crossings use compact polygons without being dropped',
    () async {
      final points = [for (var i = 0; i < 51; i++) routePoint(i * 1000, 0)];
      final service = ValhallaRoutingService(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          expect(body['exclude_locations'], hasLength(50));
          final ring = (body['exclude_polygons'] as List).single as List;
          expect(ring, hasLength(4));
          expect(ring.first, ring.last);
          // The polygon is centered on the remaining road point, not a remote
          // camera coordinate, and encloses its 1 m search radius.
          final centerLat =
              ring
                  .take(3)
                  .map((p) => (p[1] as num).toDouble())
                  .reduce((a, b) => a + b) /
              3;
          final centerLon =
              ring
                  .take(3)
                  .map((p) => (p[0] as num).toDouble())
                  .reduce((a, b) => a + b) /
              3;
          final sent = (body['exclude_locations'] as List)
              .map(
                (p) => LatLng(
                  (p['lat'] as num).toDouble(),
                  (p['lon'] as num).toDouble(),
                ),
              )
              .toList();
          sent.add(LatLng(centerLat, centerLon));
          expect(
            points.every(
              (point) => sent.any((p) => const Distance()(p, point) < 1),
            ),
            isTrue,
          );
          return http.Response(jsonEncode({'trip': trip()}), 200);
        }),
      );
      await service.routes(testStops, excludeLocations: points);
    },
  );
  test(
    'soft corridor costs do not add stops and preserve ordered manual streets',
    () async {
      final manual = RouteShapingPoint(
        id: 1,
        legIndex: 0,
        snap: RouteRoadSnap(
          position: const LatLng(34.0005, -117),
          label: 'Chosen road',
          road: [const LatLng(34, -117), const LatLng(34.001, -117)],
        ),
      );
      final preferred = [const LatLng(34, -117), const LatLng(34.002, -117)];
      final service = ValhallaRoutingService(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          final locations = body['locations'] as List;
          expect(locations.map((p) => p['type']), [
            'break',
            'through',
            'break',
            'break',
          ]);
          expect(locations.map((p) => p['lat']), [34, 34.0005, 34.001, 34.002]);
          final factor = (body['linear_cost_factors'] as List).single as Map;
          expect(factor['geometry']['coordinates'], [
            [-117, 34],
            [-117, 34.002],
          ]);
          expect(factor['properties']['factor'], 0.8);
          expect(body['costing_options']['auto'], {
            'disable_hierarchy_pruning': true,
          });
          expect(body['alternates'], 0);
          return http.Response(
            jsonEncode({
              'trip': trip(legs: 2),
              'warnings': [
                {'description': 'Example provider warning', 'code': 999},
              ],
            }),
            200,
          );
        }),
      );
      final paths = await service.routes(
        const [
          RouteStop('Start', LatLng(34, -117)),
          RouteStop('Middle', LatLng(34.001, -117)),
          RouteStop('End', LatLng(34.002, -117)),
        ],
        shapingPoints: [manual],
        preferredShape: preferred,
      );
      expect(paths.single.legEndIndices, [1, 2]);
      expect(paths.single.shapingPositions.keys, [1]);
      expect(paths.single.notices.single, contains('Example provider warning'));
    },
  );
  test(
    'ordinary costing omits soft preference and retains exclusions',
    () async {
      final service = ValhallaRoutingService(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          expect(body.containsKey('linear_cost_factors'), isFalse);
          expect(body['exclude_polygons'], hasLength(1));
          expect(body['locations'], hasLength(2));
          expect(body['alternates'], 2);
          expect(
            body['costing_options']['auto']['disable_hierarchy_pruning'],
            isTrue,
          );
          return http.Response(jsonEncode({'trip': trip()}), 200);
        }),
      );
      await service.routes(
        testStops,
        excludePolygons: [
          [
            const LatLng(34, -117),
            const LatLng(34.001, -117),
            const LatLng(34, -117.001),
          ],
        ],
      );
    },
  );

  test(
    'polyline6 rejects truncated data rather than drawing a straight fallback',
    () {
      expect(() => decodePolyline6('_'), throwsFormatException);
      expect(() => decodePolyline6('!'), throwsFormatException);
      final points = decodePolyline6('_p~iF~ps|U_ulLnnqC_mqNvxq`@');
      expect(points.first.latitude, closeTo(3.85, 1e-6));
      expect(points.last.longitude, closeTo(-12.6453, 1e-6));
    },
  );
  test(
    'neighborhood search uses local-road costing with driving restrictions',
    () async {
      for (final local in [false, true]) {
        final service = ValhallaRoutingService(
          MockClient((request) async {
            final body = jsonDecode(request.body) as Map;
            expect(body['costing'], 'auto');
            if (local) {
              expect(body['costing_options'], {
                'auto': {
                  'use_highways': 0,
                  'use_living_streets': 1,
                  'use_distance': 0.5,
                  'disable_hierarchy_pruning': true,
                },
              });
            } else {
              expect(body.containsKey('costing_options'), isFalse);
            }
            return http.Response(jsonEncode({'trip': trip()}), 200);
          }),
        );
        await service.routes(testStops, preferLocalRoads: local);
      }
    },
  );
  test('invalid and failed provider responses are visible errors', () async {
    for (final response in [
      http.Response('{}', 200),
      http.Response('no route', 400),
      http.Response(
        jsonEncode({
          'trip': {...trip(), 'status': 1},
        }),
        200,
      ),
    ]) {
      await expectLater(
        ValhallaRoutingService(
          MockClient((_) async => response),
        ).routes(testStops),
        throwsA(isA<RoutingException>()),
      );
    }
  });
  test(
    'provider error details explain an unavailable camera exclusion route',
    () async {
      final service = ValhallaRoutingService(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'error': 'No path could be found for input',
              'error_code': 442,
            }),
            400,
          ),
        ),
      );
      await expectLater(
        service.routes(testStops),
        throwsA(
          isA<RoutingException>().having(
            (error) => error.message,
            'message',
            contains('No path could be found for input'),
          ),
        ),
      );
    },
  );
  test('coordinate search works without sending a geocoding request', () async {
    var calls = 0;
    final geocoder = PhotonRouteGeocoder(
      MockClient((_) async {
        calls++;
        return http.Response('{}', 500);
      }),
    );
    expect(
      (await geocoder.search('34, -117')).single.position,
      const LatLng(34, -117),
    );
    await expectLater(
      geocoder.search('100, -117'),
      throwsA(isA<RoutingException>()),
    );
    expect(calls, 0);
  });
  test(
    'geocoding returns all candidates with coordinate order corrected',
    () async {
      final geocoder = PhotonRouteGeocoder(
        MockClient((request) async {
          expect(request.url.queryParameters['q'], 'City Hall');
          expect(request.headers['user-agent'], contains('Atlas/1.0'));
          expect(request.url.queryParameters['lat'], '34.0');
          return http.Response(
            jsonEncode({
              'features': [
                for (final city in ['Riverside', 'Redlands'])
                  {
                    'geometry': {
                      'coordinates': [-117.1, 34.1],
                    },
                    'properties': {
                      'name': 'City Hall',
                      'city': city,
                      'state': 'California',
                    },
                  },
              ],
            }),
            200,
          );
        }),
      );
      final places = await geocoder.search(
        'City Hall',
        near: const LatLng(34, -117),
      );
      expect(places, hasLength(2));
      expect(places.first.position, const LatLng(34.1, -117.1));
      expect(places.last.label, contains('Redlands'));
    },
  );
  test(
    'corridor tiles include segments between sparse vertices and padding',
    () {
      final tiles = OverpassRouteCameraService.corridorTiles([
        testRoute(points: [const LatLng(34, -117.2), const LatLng(34, -117)]),
      ]);
      expect(tiles.any((b) => b.contains(const LatLng(34, -117.1))), isTrue);
      expect(
        tiles.any((b) => b.contains(const LatLng(34.001, -117.1))),
        isTrue,
      );
    },
  );
  test(
    'oversized corridors explicitly report incomplete, without a partial query',
    () async {
      var calls = 0;
      final service = OverpassRouteCameraService(
        MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      final result = await service.along([
        testRoute(points: [const LatLng(34, -117), const LatLng(40, -74)]),
      ]);
      expect(result.complete, isFalse);
      expect(result.notice, contains('area limit'));
      expect(calls, 0);
    },
  );
  test(
    'Overpass runtime errors are never treated as an empty camera inventory',
    () async {
      final result = await OverpassRouteCameraService(
        MockClient((request) async {
          expect(request.body, contains('data='));
          return http.Response(
            jsonEncode({'elements': [], 'remark': 'runtime error: timeout'}),
            200,
          );
        }),
      ).along([testRoute()]);
      expect(result.complete, isFalse);
      expect(result.notice, contains('did not complete'));
    },
  );
  test(
    'camera cap and invalid records cannot produce verified empty coverage',
    () async {
      final elements = [
        for (var i = 0; i <= OverpassRouteCameraService.limit; i++)
          {
            'type': 'node',
            'id': i,
            'lat': 34,
            'lon': -117,
            'tags': {'direction': 'N'},
          },
      ];
      final capped = await OverpassRouteCameraService(
        MockClient(
          (_) async => http.Response(jsonEncode({'elements': elements}), 200),
        ),
      ).along([testRoute()]);
      expect(capped.complete, isFalse);
      final invalid = await OverpassRouteCameraService(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'elements': [
                {'type': 'node', 'id': 1},
              ],
            }),
            200,
          ),
        ),
      ).along([testRoute()]);
      expect(invalid.complete, isFalse);
    },
  );
}

String _encode(List<LatLng> points) {
  final text = StringBuffer();
  var lat = 0, lon = 0;
  void add(int delta) {
    var value = delta < 0 ? ~(delta << 1) : delta << 1;
    while (value >= 32) {
      text.writeCharCode((32 | (value & 31)) + 63);
      value >>= 5;
    }
    text.writeCharCode(value + 63);
  }

  for (final point in points) {
    final nextLat = (point.latitude * 1e6).round(),
        nextLon = (point.longitude * 1e6).round();
    add(nextLat - lat);
    add(nextLon - lon);
    lat = nextLat;
    lon = nextLon;
  }
  return text.toString();
}
