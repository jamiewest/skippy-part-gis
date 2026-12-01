import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'package:riverside_atlas/domain/repositories/routing_repository.dart';
import 'package:riverside_atlas/domain/services/route_planner.dart';
import 'package:riverside_atlas/ui/features/map/view_models/route_view_model.dart';
import 'support/fake_routing.dart';

void main() {
  RouteCameraSnapshot snapshot({bool complete = true}) =>
      RouteCameraSnapshot(cameras: [testCamera()], complete: complete);

  test(
    'initial proposals do not query cameras or detours until selected',
    () async {
      final routing = FakeRouting([
        [testRoute(), testDetour()],
      ]);
      final cameras = FakeRouteCameras([snapshot()]);
      final model = RouteViewModel(
        planner: RoutePlanner(routing: routing, cameras: cameras),
        geocoder: FakeRouteGeocoder(),
      );
      addTearDown(model.dispose);
      await model.calculate(stops: testStops);
      expect(model.awaitingRouteSelection, isTrue);
      expect(model.plan!.routes, hasLength(2));
      expect(cameras.requests, isEmpty);
      expect(routing.calls, 1);
      await model.select(1);
      expect(model.awaitingRouteSelection, isFalse);
      expect(model.selected!.path.seconds, 200);
      expect(model.plan!.baselineSeconds, 200);
      expect(cameras.requests.single.single.points, testDetour().points);
      expect(routing.calls, 1);
      expect(model.selectedConstraintsSatisfied, isTrue);
    },
  );

  test(
    'a repeated route triggers ordinary costing without dropping road exclusions',
    () async {
      final initial = neighborhoodPath(0);
      final clear = neighborhoodPath(2);
      final routing = FakeRouting([
        [initial],
        [clear],
      ]);
      final cameras = FakeRouteCameras([neighborhoodCameras(2)]);
      final planner = RoutePlanner(routing: routing, cameras: cameras);
      final messages = <String>[];
      final result = await planner.refine(
        longStops,
        const RouteOptions(),
        initial,
        onProgress: (_, message) => messages.add(message),
      );
      // refine uses the selected route directly, without proposing again.
      expect(result.constraintsSatisfied, isTrue);
      expect(
        routing.roadExclusions.every((polygons) => polygons.length == 2),
        isTrue,
      );
      expect(routing.preferredShapes.first, initial.points);
      expect(routing.preferredShapes.last, isEmpty);
      expect(
        result.notices.join(' '),
        contains('repeated an already checked route'),
      );
    },
  );

  test(
    'one road search bypasses multiple cameras and retains the original corridor preference',
    () async {
      final initial = neighborhoodPath(0);
      final clear = neighborhoodPath(2);
      final routing = FakeRouting([
        [initial],
        [clear],
      ]);
      final cameras = FakeRouteCameras([neighborhoodCameras(2)]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: cameras,
      ).plan(longStops, const RouteOptions());
      expect(result.constraintsSatisfied, isTrue);
      expect(result.routes.single.hits, isEmpty);
      expect(routing.calls, 2);
      expect(cameras.requests, hasLength(2));
      expect(routing.roadExclusions[1], hasLength(2));
      expect(routing.preferredShapes[1], initial.points);
      expect(routing.shapingRequests[1], isEmpty);
      expect(routing.localRoadRequests[1], isFalse);
      expect(result.baselineSeconds, initial.seconds);
    },
  );

  test(
    'newly discovered cameras can trigger more than ten complete road searches',
    () async {
      final routing = FakeRouting([
        for (var i = 0; i <= 12; i++) [neighborhoodPath(i, count: 12)],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([
          for (var i = 1; i <= 12; i++) neighborhoodCameras(i),
        ]),
      ).plan(longStopsFor(12), const RouteOptions(maxDetourMinutes: 30));
      expect(result.routes.single.hits, isEmpty);
      expect(result.constraintsSatisfied, isTrue);
      expect(routing.calls, 13);
    },
  );

  test(
    'failed preferred request retries ordinary costing with the same exclusions',
    () async {
      final routing = _FailFirstBypass([
        [neighborhoodPath(0, count: 1)],
        [neighborhoodPath(1, count: 1)],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([neighborhoodCameras(1)]),
      ).plan(longStopsFor(1), const RouteOptions());
      expect(result.routes.single.hits, isEmpty);
      expect(routing.calls, 3);
      expect(routing.preferredShapes[1], isNotEmpty);
      expect(routing.preferredShapes[2], isEmpty);
      expect(routing.roadExclusions[1], routing.roadExclusions[2]);
    },
  );

  test('retry keeps the originally selected travel-time budget', () async {
    final cameras = FakeRouteCameras([
      RouteCameraSnapshot(cameras: [], complete: true),
      neighborhoodCameras(1),
    ]);
    final selected = neighborhoodPath(0, count: 1);
    final bypass = neighborhoodPath(1, count: 1);
    final model = RouteViewModel(
      planner: RoutePlanner(
        routing: FakeRouting([
          [selected],
          [bypass],
        ]),
        cameras: cameras,
      ),
      geocoder: FakeRouteGeocoder(),
    );
    addTearDown(model.dispose);
    await model.calculate(stops: longStopsFor(1));
    await model.select(0);
    await model.checkSelectedRoute();
    expect(model.selected!.path.seconds, bypass.seconds);
    expect(model.plan!.baselineSeconds, selected.seconds);
    await model.checkSelectedRoute();
    expect(model.plan!.baselineSeconds, selected.seconds);
    expect(model.selectedConstraintsSatisfied, isTrue);
  });

  test(
    'long searches stop after 40 new-camera discoveries and keep the best checked path',
    () async {
      final routing = FakeRouting([
        for (var i = 0; i <= 45; i++) [neighborhoodPath(i, count: 45)],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([
          for (var i = 1; i <= 45; i++) neighborhoodCameras(i),
        ]),
      ).plan(longStopsFor(45), const RouteOptions(maxDetourMinutes: 60));
      expect(routing.calls, RoutePlanner.maxAvoidancePasses + 1);
      expect(result.routes.single.hits, hasLength(1));
      expect(result.constraintsSatisfied, isFalse);
    },
  );

  test(
    'new camera on bypass triggers another departure and rejoin search',
    () async {
      final initial = neighborhoodPath(0, count: 1);
      final first = neighborhoodPath(1, count: 1);
      final second = neighborhoodPath(1, count: 1, height: 600);
      final routing = FakeRouting([
        [initial],
        [first],
        [second],
      ]);
      final cameras = FakeRouteCameras([
        neighborhoodCameras(1),
        RouteCameraSnapshot(
          cameras: [
            testCamera(point: routePoint(0, 0)),
            testCamera(id: 2, point: routePoint(0, 300)),
          ],
          complete: true,
        ),
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: cameras,
      ).plan(longStopsFor(1), const RouteOptions());
      expect(result.routes.single.hits, isEmpty);
      expect(result.cameras, hasLength(2));
      expect(routing.roadExclusions.last, hasLength(2));
    },
  );

  test(
    'a valid bypass may leave much earlier and rejoin beyond the old windows',
    () async {
      final initial = neighborhoodPath(0);
      final bypass = testRoute(
        seconds: 150,
        points: [
          routePoint(-3000, 0),
          routePoint(-3000, -2000),
          routePoint(6000, -2000),
          routePoint(6000, 0),
        ],
      );
      final routing = FakeRouting([
        [initial],
        [bypass],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([neighborhoodCameras(2)]),
      ).plan(longStops, const RouteOptions());
      expect(result.constraintsSatisfied, isTrue);
      expect(result.routes.single.path.points, bypass.points);
      expect(routing.calls, 2);
      expect(routing.preferredShapes.last, initial.points);
      expect(routing.shapingRequests.last, isEmpty);
    },
  );

  test('soft preference cannot drop a mandatory chosen street', () async {
    final initial = neighborhoodPath(0, count: 1);
    final guide = RouteShapingPoint(
      id: 1,
      legIndex: 0,
      snap: RouteRoadSnap(
        position: routePoint(-2000, 0),
        label: 'Chosen street',
        road: [routePoint(-2200, 0), routePoint(-1800, 0)],
      ),
    );
    final bypass = testRoute(
      seconds: 150,
      points: [
        routePoint(-3000, 0),
        routePoint(-3000, -2000),
        routePoint(3000, -2000),
        routePoint(3000, 0),
      ],
    );
    final routing = FakeRouting([
      [initial],
      [bypass],
    ]);
    final result = await RoutePlanner(
      routing: routing,
      cameras: FakeRouteCameras([neighborhoodCameras(1)]),
    ).plan(longStopsFor(1), const RouteOptions(), shapingPoints: [guide]);
    expect(result.constraintsSatisfied, isFalse);
    expect(result.notices.join(' '), contains('did not follow chosen streets'));
    expect(
      routing.shapingRequests.every((points) => points.single == guide),
      isTrue,
    );
  });

  test(
    'failed or ignored exclusions retain marked route without false success',
    () async {
      final routing = FakeRouting([
        [testRoute()],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([snapshot()]),
      ).plan(testStops, const RouteOptions());
      expect(result.routes.single.hits, hasLength(1));
      expect(result.constraintsSatisfied, isFalse);
      expect(
        result.notices.join(' '),
        contains('best checked route remains visible'),
      );
      expect(
        routing.calls,
        lessThanOrEqualTo(RoutePlanner.maxAvoidancePasses + 1),
      );
    },
  );

  test(
    'camera outage retains selected route and labels it unverified',
    () async {
      final routing = FakeRouting([
        [testRoute()],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([snapshot(complete: false)]),
      ).plan(testStops, const RouteOptions());
      expect(result.routes, hasLength(1));
      expect(result.cameraQueryComplete, isFalse);
      expect(result.constraintsSatisfied, isFalse);
      expect(routing.calls, 3);
    },
  );

  test('detour time cannot be silently relaxed', () async {
    final result = await RoutePlanner(
      routing: FakeRouting([
        [testRoute()],
        [testDetour(seconds: 1000)],
      ]),
      cameras: FakeRouteCameras([snapshot()]),
    ).plan(testStops, const RouteOptions(maxDetourMinutes: 1));
    expect(result.constraintsSatisfied, isFalse);
    expect(result.routes.single.path.seconds, 100);
  });

  test(
    'a slow preferred detour retries without preference inside the original time limit',
    () async {
      final routing = FakeRouting([
        [testRoute()],
        [testDetour(seconds: 1000)],
        [testDetour(seconds: 200)],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([snapshot()]),
      ).plan(testStops, const RouteOptions(maxDetourMinutes: 3));
      expect(result.constraintsSatisfied, isTrue);
      expect(result.routes.single.path.seconds, 200);
      expect(result.baselineSeconds, 100);
      expect(routing.preferredShapes[1], isNotEmpty);
      expect(routing.preferredShapes[2], isEmpty);
      expect(routing.roadExclusions[2], routing.roadExclusions[1]);
      expect(
        result.notices.join(' '),
        contains('exceeded the detour time limit'),
      );
    },
  );

  test(
    'prefetched cameras are checked without spending perimeter on unused roads',
    () async {
      final routing = FakeRouting([
        [neighborhoodPath(0, count: 1)],
        [neighborhoodPath(1, count: 1, height: 600)],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([
          RouteCameraSnapshot(
            cameras: [
              testCamera(point: routePoint(0, 0)),
              testCamera(id: 2, point: routePoint(0, 300)),
            ],
            complete: true,
          ),
        ]),
      ).plan(longStopsFor(1), const RouteOptions());
      expect(result.constraintsSatisfied, isTrue);
      expect(routing.calls, 2);
      expect(routing.roadExclusions[1], hasLength(1));
      expect(result.cameras, hasLength(2));
    },
  );

  test(
    'dense camera route stays within the provider perimeter limit',
    () async {
      const count = 24;
      final initial = neighborhoodPath(0, count: count);
      final clear = neighborhoodPath(count, count: count);
      final routing = _LimitedRouting([
        [clear],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([neighborhoodCameras(count)]),
      ).refine(longStopsFor(count), const RouteOptions(), initial);
      expect(
        result.constraintsSatisfied,
        isTrue,
        reason: result.notices.join('\n'),
      );
      expect(result.routes.single.hits, isEmpty);
      expect(result.cameras, hasLength(count));
      expect(routing.calls, 1);
      expect(routing.roadExclusions.single, hasLength(count));
    },
  );

  test(
    'another road inside the same camera area adds a new road block',
    () async {
      final nearby = testRoute(
        points: [
          routePoint(-200, 50),
          routePoint(-200, 100),
          routePoint(200, 100),
          routePoint(200, 50),
        ],
      );
      final routing = FakeRouting([
        [nearby],
        [testDetour()],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([snapshot()]),
      ).refine(testStops, const RouteOptions(), testRoute());
      expect(result.constraintsSatisfied, isTrue);
      expect(result.routes.single.path.points, testDetour().points);
      expect(routing.roadExclusions.map((p) => p.length), [1, 2]);
      expect(
        routing.roadExclusions.last.first,
        routing.roadExclusions.first.first,
      );
      expect(
        routing.roadExclusions.last.last,
        isNot(routing.roadExclusions.last.first),
      );
    },
  );

  test(
    'a partial detour query invalidates earlier cached camera assessments',
    () async {
      final initial = neighborhoodPath(0, count: 1);
      final routing = FakeRouting([
        [initial],
        [neighborhoodPath(1, count: 1)],
      ]);
      final result = await RoutePlanner(
        routing: routing,
        cameras: FakeRouteCameras([
          neighborhoodCameras(1),
          RouteCameraSnapshot(
            cameras: [testCamera(id: 2, point: routePoint(1000, 0))],
            complete: false,
          ),
        ]),
      ).plan(longStopsFor(1), const RouteOptions());
      // The complete original remains preferred to an incompletely checked
      // bypass, but the newly discovered camera still marks that original.
      expect(result.routes.single.path.points, initial.points);
      expect(result.routes.single.hits, hasLength(2));
      expect(result.cameraQueryComplete, isTrue);
      expect(result.constraintsSatisfied, isFalse);
    },
  );

  test(
    'fastest selection checks cameras but does not search detours',
    () async {
      final routing = FakeRouting([
        [testRoute()],
      ]);
      final result =
          await RoutePlanner(
            routing: routing,
            cameras: FakeRouteCameras([snapshot()]),
          ).plan(
            testStops,
            const RouteOptions(preference: RoutePreference.fastest),
          );
      expect(result.routes.single.hits, hasLength(1));
      expect(routing.calls, 1);
    },
  );

  test(
    'map camera omitted by corridor provider still causes a detour',
    () async {
      final planner = RoutePlanner(
        routing: FakeRouting([
          [testRoute()],
          [testDetour()],
        ]),
        cameras: FakeRouteCameras([
          RouteCameraSnapshot(cameras: [], complete: true),
        ]),
      );
      planner.rememberCameras([testCamera()]);
      final result = await planner.plan(testStops, const RouteOptions());
      expect(result.routes.single.hits, isEmpty);
      expect(result.routes.single.path.seconds, 200);
    },
  );

  test(
    'late map camera marks a visible route and permits another search',
    () async {
      final model = RouteViewModel(
        planner: RoutePlanner(
          routing: FakeRouting([
            [testRoute()],
          ]),
          cameras: FakeRouteCameras([
            RouteCameraSnapshot(cameras: [], complete: true),
          ]),
        ),
        geocoder: FakeRouteGeocoder(),
      );
      addTearDown(model.dispose);
      await model.calculate(stops: testStops);
      await model.select(0);
      model.observeCameras([testCamera()]);
      expect(model.selected!.hits, hasLength(1));
      expect(model.selectedConstraintsSatisfied, isFalse);
      expect(model.statusMessage, contains('camera areas remain'));
    },
  );

  test('editing cancels late proposal updates', () async {
    final routing = _DelayedRouting();
    final cameras = FakeRouteCameras([snapshot()]);
    final model = RouteViewModel(
      planner: RoutePlanner(routing: routing, cameras: cameras),
      geocoder: FakeRouteGeocoder(),
    );
    addTearDown(model.dispose);
    final pending = model.calculate(stops: testStops);
    model.setStop(0, testStops.last);
    routing.pending.complete([testRoute()]);
    expect(await pending, isNull);
    expect(model.plan, isNull);
    expect(cameras.requests, isEmpty);
  });

  test(
    'canceling a camera search retains the displayed path and ignores late checks',
    () async {
      final cameras = _DelayedCameras();
      final model = RouteViewModel(
        planner: RoutePlanner(
          routing: FakeRouting([
            [testRoute()],
          ]),
          cameras: cameras,
        ),
        geocoder: FakeRouteGeocoder(),
      );
      addTearDown(model.dispose);
      await model.calculate(stops: testStops);
      final checking = model.select(0);
      model.cancel();
      final visible = model.plan;
      cameras.pending.complete(snapshot());
      await checking;
      expect(model.plan, same(visible));
      expect(model.selected, isNotNull);
      expect(model.busy, isFalse);
      expect(model.plan!.cameraQueryComplete, isFalse);
    },
  );

  test('invalid settings fail without a network request', () async {
    final routing = FakeRouting([]);
    final planner = RoutePlanner(
      routing: routing,
      cameras: FakeRouteCameras([]),
    );
    await expectLater(
      planner.propose(testStops, const RouteOptions(maxDetourMinutes: -1)),
      throwsA(isA<RoutingException>()),
    );
    expect(routing.calls, 0);
  });

  test('stale search callbacks cannot change rearranged or disposed stops', () {
    final model = RouteViewModel(
      planner: RoutePlanner(
        routing: FakeRouting([]),
        cameras: FakeRouteCameras([]),
      ),
      geocoder: FakeRouteGeocoder(),
    );
    final selection = model.stopSelection(0);
    model.reverseStops();
    selection(testStops.first);
    expect(model.stops, [null, null]);
    final disposedSelection = model.stopSelection(0);
    model.dispose();
    expect(() => disposedSelection(testStops.first), returnsNormally);
  });
}

List<RouteStop> get longStops => longStopsFor(2);
List<RouteStop> longStopsFor(int count) => [
  RouteStop('Start', routePoint(-3000, 0)),
  RouteStop('End', routePoint((count - 1) * 3000 + 3000, 0)),
];
RoutePath neighborhoodPath(
  int bypasses, {
  int count = 2,
  double height = 300,
}) => testRoute(
  seconds: 100 + bypasses * 30,
  points: [
    longStopsFor(count).first.position,
    for (var i = 0; i < bypasses; i++) ...[
      routePoint(i * 3000 - 200, 0),
      routePoint(i * 3000 - 200, height),
      routePoint(i * 3000 + 200, height),
      routePoint(i * 3000 + 200, 0),
    ],
    longStopsFor(count).last.position,
  ],
);
RouteCameraSnapshot neighborhoodCameras(int count) => RouteCameraSnapshot(
  cameras: [
    for (var i = 0; i < count; i++)
      testCamera(id: i + 1, point: routePoint(i * 3000, 0)),
  ],
  complete: true,
);

// Model the public provider's actual limits, rather than returning a detour
// for requests which the live service rejects before path finding begins.
class _LimitedRouting extends FakeRouting {
  _LimitedRouting(super.responses);
  @override
  Future<List<RoutePath>> routes(
    List<RouteStop> stops, {
    List<List<LatLng>> excludePolygons = const [],
    List<LatLng> excludeLocations = const [],
    bool preferLocalRoads = false,
    List<RouteShapingPoint> shapingPoints = const [],
    List<LatLng> preferredShape = const [],
  }) async {
    final result = await super.routes(
      stops,
      excludePolygons: excludePolygons,
      excludeLocations: excludeLocations,
      preferLocalRoads: preferLocalRoads,
      shapingPoints: shapingPoints,
      preferredShape: preferredShape,
    );
    var perimeter = 0.0;
    var vertices = 0;
    for (final polygon in excludePolygons) {
      vertices += polygon.length;
      for (var i = 0; i < polygon.length; i++) {
        perimeter += const Distance()(
          polygon[i],
          polygon[(i + 1) % polygon.length],
        );
      }
    }
    if (perimeter > 10000 || vertices > 100 || excludeLocations.length > 50) {
      throw const RoutingException(
        'Exceeded public provider exclusion limits.',
      );
    }
    return result;
  }
}

class _FailFirstBypass extends FakeRouting {
  _FailFirstBypass(super.responses);
  @override
  Future<List<RoutePath>> routes(
    List<RouteStop> stops, {
    List<List<LatLng>> excludePolygons = const [],
    List<LatLng> excludeLocations = const [],
    bool preferLocalRoads = false,
    List<RouteShapingPoint> shapingPoints = const [],
    List<LatLng> preferredShape = const [],
  }) async {
    final result = await super.routes(
      stops,
      excludePolygons: excludePolygons,
      excludeLocations: excludeLocations,
      preferLocalRoads: preferLocalRoads,
      shapingPoints: shapingPoints,
      preferredShape: preferredShape,
    );
    if (calls == 2) throw const RoutingException('No nearby exit.');
    return result;
  }
}

class _DelayedRouting implements RoutingRepository {
  final pending = Completer<List<RoutePath>>();
  @override
  Future<List<RoutePath>> routes(
    List<RouteStop> stops, {
    List<List<LatLng>> excludePolygons = const [],
    List<LatLng> excludeLocations = const [],
    bool preferLocalRoads = false,
    List<RouteShapingPoint> shapingPoints = const [],
    List<LatLng> preferredShape = const [],
  }) => pending.future;
}

class _DelayedCameras implements RouteCameraRepository {
  final pending = Completer<RouteCameraSnapshot>();
  @override
  Future<RouteCameraSnapshot> along(List<RoutePath> paths) => pending.future;
}
