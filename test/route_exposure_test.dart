import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/domain/services/route_exposure.dart';
import 'support/fake_routing.dart';

void main() {
  const exposure = RouteExposure();
  test('intersects clearance even when both route vertices lie outside it', () {
    final result = exposure.assess(testRoute(), [testCamera()]);
    expect(result.directionalCount, 1);
    expect(result.hits.single.segments, {0});
  });
  test('road exclusion is projected onto the road, not the camera pole', () {
    final assessed = exposure.assess(testRoute(), [testCamera()]);
    final point = exposure.blockingPoints(assessed).single;
    expect(const Distance()(point, routePoint(0, 50)), lessThan(0.01));
    expect(const Distance()(point, testCamera().position), greaterThan(45));
  });
  test('exclusion stays inside an exposed segment at a road junction', () {
    final corner = routePoint(0, 50);
    final route = testRoute(
      points: [routePoint(-200, 50), corner, routePoint(0, 250)],
    );
    final point = exposure
        .blockingPoints(exposure.assess(route, [testCamera()]))
        .single;
    expect(const Distance()(point, corner), closeTo(5, 0.1));
    expect(point.longitude, lessThan(corner.longitude));
    expect(point.latitude, corner.latitude);
  });
  test(
    'separate visits to one footprint block both exposed road crossings',
    () {
      final route = testRoute(
        points: [
          routePoint(-300, 50),
          routePoint(300, 50),
          routePoint(300, 300),
          routePoint(-300, 300),
          routePoint(-300, -50),
          routePoint(300, -50),
        ],
      );
      final points = exposure
          .blockingPoints(exposure.assess(route, [testCamera()]))
          .toList();
      expect(points, hasLength(2));
      expect(const Distance()(points[0], routePoint(0, 50)), lessThan(0.01));
      expect(const Distance()(points[1], routePoint(0, -50)), lessThan(0.01));
    },
  );
  test('road beyond clearance remains available', () {
    expect(exposure.assess(testDetour(), [testCamera()]).hits, isEmpty);
  });
  test('reversing travel does not remove front or rear plate exposure', () {
    final route = testRoute();
    expect(
      exposure.assess(testRoute(points: route.points.reversed.toList()), [
        testCamera(),
      ]).directionalCount,
      1,
    );
  });
  for (final approaching in [true, false]) {
    test(
      '${approaching ? 'front' : 'rear'} plates count when '
      '${approaching ? 'approaching' : 'departing'} within the viewing area',
      () {
        final points = [routePoint(0, 200), routePoint(0, 20)];
        final route = testRoute(
          points: approaching ? points : points.reversed.toList(),
        );
        final result = exposure.assess(route, [testCamera()]);
        expect(result.directionalCount, 1);
        expect(result.hits.single.segments, {0});
        // Mapped direction does not relax the clearance margin.
        expect(
          exposure.assess(route, [testCamera(direction: 180)]).hits,
          hasLength(1),
        );
        expect(
          exposure.assess(route, [testCamera(direction: null)]).unknownCount,
          1,
        );
      },
    );
  }
  test('clearance catches nearby roads regardless of mapped bearing', () {
    expect(
      exposure.assess(testRoute(), [testCamera(direction: 180)]).hits,
      hasLength(1),
    );
    expect(
      exposure.assess(testRoute(), [testCamera(direction: 359)]).hits,
      hasLength(1),
    );
  });
  test('unknown bearing uses a conservative footprint on both sides', () {
    final unknown = testCamera(direction: null);
    expect(exposure.assess(testRoute(), [unknown]).unknownCount, 1);
    final behind = testRoute(
      points: [routePoint(-200, -50), routePoint(200, -50)],
    );
    expect(exposure.assess(behind, [unknown]).unknownCount, 1);
    expect(exposure.assess(testDetour(), [unknown]).hits, isEmpty);
  });
  test('duplicate vertices and a route through the camera are handled', () {
    final p = routePoint(0, 0);
    expect(
      exposure.assess(testRoute(points: [p, p, routePoint(0, 200)]), [
        testCamera(),
      ]).hits,
      hasLength(1),
    );
  });
}
