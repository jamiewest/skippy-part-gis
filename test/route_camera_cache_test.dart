import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/route_camera_service.dart';
import 'support/fake_routing.dart';

void main() {
  Map<String, Object> camera(int id) => {
    'type': 'node',
    'id': id,
    'lat': 34,
    'lon': -117,
    'tags': {'manufacturer': 'Flock Safety'},
  };
  http.Response response(List<Object> elements) =>
      http.Response(jsonEncode({'elements': elements}), 200);
  Set<String> boxes(http.Request request) => RegExp(r'nwr.*?\(([^()]*)\);')
      .allMatches(Uri.splitQueryString(request.body)['data']!)
      .map((m) => m.group(1)!)
      .toSet();

  test(
    'completed wider corridor is reused and only uncovered cells are requested',
    () async {
      final requests = <Set<String>>[];
      final service = OverpassRouteCameraService(
        MockClient((request) async {
          requests.add(boxes(request));
          return response([camera(requests.length)]);
        }),
      );
      final first = await service.along([testRoute()]);
      final repeat = await service.along([testRoute()]);
      expect(first.complete, isTrue);
      expect(repeat.complete, isTrue);
      expect(repeat.fetchedAt, first.fetchedAt);
      expect(requests, hasLength(1));
      final wide = OverpassRouteCameraService.corridorTiles([
        testRoute(),
      ], paddingMeters: OverpassRouteCameraService.searchPaddingMeters);
      expect(requests.single, hasLength(wide.length));

      final expanded = await service.along([
        testRoute(points: [routePoint(-200, 50), routePoint(8000, 50)]),
      ]);
      expect(expanded.complete, isTrue);
      expect(expanded.cameras.map((c) => c.osmId).toSet(), {1, 2});
      expect(requests, hasLength(2));
      expect(requests.first.intersection(requests.last), isEmpty);
    },
  );

  test(
    'an incomplete expansion preserves cached cameras and is retried',
    () async {
      var calls = 0;
      final service = OverpassRouteCameraService(
        MockClient((_) async {
          calls++;
          return calls == 2 || calls == 3
              ? http.Response('unavailable', 503)
              : response([camera(calls)]);
        }),
      );
      await service.along([testRoute()]);
      final detour = testRoute(
        points: [routePoint(-200, 50), routePoint(8000, 50)],
      );
      final incomplete = await service.along([detour]);
      expect(incomplete.complete, isFalse);
      expect(incomplete.cameras.single.osmId, 1);
      final retry = await service.along([detour]);
      expect(retry.complete, isTrue);
      expect(calls, 4);
      expect(retry.cameras.map((c) => c.osmId).toSet(), {1, 4});
    },
  );

  test(
    'transient gateway failure retries the same missing cells once',
    () async {
      final requests = <Set<String>>[];
      final service = OverpassRouteCameraService(
        MockClient((request) async {
          requests.add(boxes(request));
          return requests.length == 1
              ? http.Response('gateway timeout', 504)
              : response([camera(1)]);
        }),
      );
      final result = await service.along([testRoute()]);
      expect(result.complete, isTrue);
      expect(result.cameras.single.osmId, 1);
      expect(requests, hasLength(2));
      expect(requests.first, requests.last);
      await service.along([testRoute()]);
      expect(requests, hasLength(2));
    },
  );

  test('rate limiting is not immediately retried or cached', () async {
    var calls = 0;
    final service = OverpassRouteCameraService(
      MockClient((_) async {
        calls++;
        return http.Response('rate limited', 429);
      }),
    );
    expect((await service.along([testRoute()])).complete, isFalse);
    expect(calls, 1);
    expect((await service.along([testRoute()])).complete, isFalse);
    expect(calls, 2);
  });

  test('partial results never establish cached coverage', () async {
    var calls = 0;
    final service = OverpassRouteCameraService(
      MockClient((_) async {
        calls++;
        return calls == 1
            ? response([
                camera(1),
                {'type': 'node', 'id': 2},
              ])
            : response([]);
      }),
    );
    expect((await service.along([testRoute()])).complete, isFalse);
    expect((await service.along([testRoute()])).complete, isTrue);
    expect(calls, 2);
  });

  test(
    'cache expires instead of claiming an indefinitely fresh camera check',
    () async {
      var time = DateTime.utc(2026, 10, 1);
      var calls = 0;
      final service = OverpassRouteCameraService(
        MockClient((_) async {
          calls++;
          return response([camera(calls)]);
        }),
        now: () => time,
      );
      final first = await service.along([testRoute()]);
      time = time.add(const Duration(minutes: 9));
      final cached = await service.along([testRoute()]);
      expect(cached.fetchedAt, first.fetchedAt);
      expect(calls, 1);
      time = time.add(const Duration(minutes: 2));
      final fresh = await service.along([testRoute()]);
      expect(fresh.fetchedAt, time);
      expect(fresh.cameras.single.osmId, 2);
      expect(calls, 2);
    },
  );

  test(
    'wide prefetch exceeding the tile limit still checks the safety corridor',
    () async {
      var requested = 0;
      final service = OverpassRouteCameraService(
        MockClient((request) async {
          requested = boxes(request).length;
          return response([]);
        }),
      );
      final path = testRoute(
        points: [const LatLng(34.012, -120), const LatLng(34.012, -114.4)],
      );
      expect(
        () => OverpassRouteCameraService.corridorTiles([
          path,
        ], paddingMeters: 2000),
        throwsException,
      );
      final result = await service.along([path]);
      expect(result.complete, isTrue);
      expect(
        requested,
        OverpassRouteCameraService.corridorTiles([path]).length,
      );
      expect(requested, lessThanOrEqualTo(OverpassRouteCameraService.maxTiles));
    },
  );
}
