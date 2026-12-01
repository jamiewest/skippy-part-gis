// Explicit online smoke test; not included in the normal offline test suite.
// Run: flutter test --no-pub tool/check_routing_test.dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/arcgis_service.dart';
import 'package:riverside_atlas/data/services/county_source.dart';
import 'package:riverside_atlas/data/services/route_camera_service.dart';
import 'package:riverside_atlas/data/services/route_geocoding_service.dart';
import 'package:riverside_atlas/data/services/valhalla_routing_service.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'package:riverside_atlas/domain/services/route_planner.dart';
import '../test/support/fake_routing.dart';

void main() {
  test(
    'live road graph leaves and rejoins around a controlled camera',
    () async {
      final client = _RecordingClient(http.Client());
      addTearDown(client.close);
      final routing = ValhallaRoutingService(client);
      const stops = [
        RouteStop('Riverside center', LatLng(33.9806, -117.3755)),
        RouteStop('Riverside west', LatLng(33.975, -117.39)),
      ];
      final selected = (await routing.routes(stops)).first;
      final camera = testCamera(
        point: selected.points[selected.points.length ~/ 2],
      );
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([
          RouteCameraSnapshot(cameras: [camera], complete: true),
        ]),
      ).refine(stops, const RouteOptions(), selected);
      expect(
        result.constraintsSatisfied,
        isTrue,
        reason: result.notices.join('\n'),
      );
      expect(result.routes.single.hits, isEmpty);
      expect(result.routes.single.path.points, isNot(equals(selected.points)));
      final searches = client.routes
          .where((r) => r.containsKey('exclude_locations'))
          .toList();
      expect(searches, isNotEmpty);
      expect(searches.first['linear_cost_factors'], isNotEmpty);
      expect(
        searches.every((r) => (r['locations'] as List).length == stops.length),
        isTrue,
      );
      // ignore: avoid_print
      print('Live controlled detour: ${result.notices.last}');
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'live county address keeps the house number and strict planner checks detours',
    () async {
      final client = http.Client();
      addTearDown(client.close);
      final county = ArcGisService(client, county: CountySources.riverside);
      final geocoder = CountyRouteGeocoder(
        searchAddresses: (query) => county.searchAddresses(query),
        places: PhotonRouteGeocoder(client),
        stateCode: 'CA',
        stateName: 'California',
      );
      final stops = await geocoder.search('3900 Main Street, Riverside, CA');
      expect(stops, isNotEmpty);
      expect(stops.every((s) => s.label.startsWith('3900 ')), isTrue);
      final result =
          await RoutePlanner(
            routing: ValhallaRoutingService(client),
            cameras: OverpassRouteCameraService(client),
          ).plan([
            stops.first,
            const RouteStop('Riverside west', LatLng(33.975, -117.39)),
          ], const RouteOptions());
      expect(result.routes, isNotEmpty);
      expect(result.isProposal, isFalse);
      expect(
        result.constraintsSatisfied,
        result.cameraQueryComplete && result.routes.single.hits.isEmpty,
      );
      // ignore: avoid_print
      print(
        'Numbered address: ${stops.first.label}; '
        '${result.routes.single.hits.length} camera areas remain; '
        'avoidance satisfied: ${result.constraintsSatisfied}; '
        '${result.cameras.length} mapped cameras checked.',
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'live Valhalla route, footprint exclusion, Photon and corridor cameras',
    () async {
      final client = http.Client();
      addTearDown(client.close);
      final routing = ValhallaRoutingService(client);
      const stops = [
        RouteStop('Riverside center', LatLng(33.9806, -117.3755)),
        RouteStop('Riverside west', LatLng(33.975, -117.39)),
      ];
      final paths = await routing.routes(stops);
      expect(paths.first.points.length, greaterThan(2));
      expect(paths.first.maneuvers, isNotEmpty);
      expect(paths.first.seconds, greaterThan(0));
      final midpoint = paths.first.points[paths.first.points.length ~/ 2];
      final excluded = await routing.routes(
        stops,
        preferLocalRoads: true,
        excludePolygons: [
          [
            for (final bearing in [0.0, 90.0, 180.0, 270.0])
              const Distance().offset(midpoint, 15, bearing),
          ],
        ],
      );
      expect(excluded.first.points, isNot(equals(paths.first.points)));
      final places = await PhotonRouteGeocoder(
        client,
      ).search('Riverside City Hall', near: stops.first.position);
      expect(places, isNotEmpty);
      final cameras = await OverpassRouteCameraService(
        client,
      ).along([...paths, ...excluded]);
      expect(cameras.complete, isTrue, reason: cameras.notice);
      // Counts are observations of a completed public query, not inventory claims.
      // ignore: avoid_print
      print(
        'Live route: ${paths.first.meters.round()} m, '
        '${paths.first.maneuvers.length} directions; exclusion changed geometry; '
        '${places.length} place candidates; ${cameras.cameras.length} mapped cameras.',
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

class _RecordingClient extends http.BaseClient {
  _RecordingClient(this.inner);
  final http.Client inner;
  final routes = <Map<String, dynamic>>[];
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request is http.Request && request.url.path.endsWith('/route')) {
      routes.add(jsonDecode(request.body) as Map<String, dynamic>);
    }
    return inner.send(request);
  }

  @override
  void close() => inner.close();
}
