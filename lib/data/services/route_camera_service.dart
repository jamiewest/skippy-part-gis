import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:riverside_atlas/data/services/overpass_alpr_service.dart';
import 'package:riverside_atlas/domain/models/alpr_camera.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'package:riverside_atlas/domain/repositories/routing_repository.dart';

/// Queries the entire candidate route corridor, regardless of map zoom/layers.
class OverpassRouteCameraService implements RouteCameraRepository {
  OverpassRouteCameraService(
    this.client, {
    Uri? endpoint,
    DateTime Function()? now,
  }) : endpoint = endpoint ?? OverpassAlprService.defaultEndpoint,
       _now = now ?? DateTime.now;
  final http.Client client;
  final Uri endpoint;
  static const limit = 10000;
  static const maxTiles = 120;
  static const tileDegrees = 0.05;
  static const cacheLifetime = Duration(minutes: 10);
  static const searchPaddingMeters = 2000.0;
  final DateTime Function() _now;
  final _cache = <_CameraBatch>[];
  static String _key(GeoBounds tile) => '${tile.west}:${tile.south}';

  @override
  Future<RouteCameraSnapshot> along(List<RoutePath> paths) async {
    final known = <String, AlprCamera>{};
    final now = _now().toUtc();
    var fetchedAt = now;
    try {
      List<GeoBounds> tiles;
      try {
        tiles = corridorTiles(paths, paddingMeters: searchPaddingMeters);
      } on RoutingException {
        // Wide prefetch is optional. The actual route still needs its entire
        // safety corridor checked, even when the wider area exceeds limits.
        tiles = corridorTiles(paths);
      }
      final missing = {for (final tile in tiles) _key(tile): tile};
      _cache.removeWhere(
        (batch) => now.difference(batch.fetchedAt) >= cacheLifetime,
      );
      // Newer snapshots win; never cache partial or failed requests.
      for (final batch in _cache.reversed) {
        if (!batch.keys.any(missing.containsKey)) continue;
        for (final camera in batch.cameras) {
          known.putIfAbsent(camera.sourceId, () => camera);
        }
        for (final key in batch.keys) {
          missing.remove(key);
        }
        if (batch.fetchedAt.isBefore(fetchedAt)) fetchedAt = batch.fetchedAt;
      }
      if (missing.isEmpty) {
        return RouteCameraSnapshot(
          cameras: known.values,
          complete: known.length <= limit,
          fetchedAt: fetchedAt,
          notice: known.length > limit
              ? 'Cached camera results exceed the record limit.'
              : null,
        );
      }
      tiles = missing.values.toList();
      const filter = '["man_made"="surveillance"]["surveillance:type"="ALPR"]';
      final query =
          '[out:json][timeout:25];('
          '${tiles.map((b) => 'nwr$filter(${b.south},${b.west},${b.north},${b.east});').join()}'
          ');out tags center ${limit + 1};';
      http.Response response;
      for (var attempt = 0; ; attempt++) {
        response = await client
            .post(
              endpoint,
              headers: {
                'Accept': 'application/json',
                if (!kIsWeb)
                  'User-Agent': 'Atlas/1.0 (com.skippy.riversideAtlas)',
              },
              body: {'data': query},
            )
            .timeout(const Duration(seconds: 30));
        // The shared service sometimes returns a transient gateway failure.
        // Retry once; never cache the failed response or retry rate limiting.
        if (attempt == 1 ||
            !const [502, 503, 504].contains(response.statusCode)) {
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      if (response.statusCode != 200) {
        throw RoutingException(
          'Camera query returned HTTP ${response.statusCode}.',
        );
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['remark'] != null) {
        throw const RoutingException('Camera query did not complete.');
      }
      final elements = data['elements'] as List;
      var complete = elements.length <= limit;
      final cameras = <String, AlprCamera>{};
      for (final element in elements.take(limit)) {
        try {
          final camera = AlprCamera.fromOverpassJson(
            element as Map<String, dynamic>,
          );
          if (!validRouteCoordinate(camera.position) ||
              (camera.direction != null && !camera.direction!.isFinite)) {
            complete = false;
            continue;
          }
          cameras[camera.sourceId] = camera;
        } catch (_) {
          complete = false;
        }
      }
      if (complete) {
        _cache.add(
          _CameraBatch(missing.keys.toSet(), cameras.values.toList(), now),
        );
        while (_cache.length > 8) {
          _cache.removeAt(0);
        }
      }
      known.addAll(cameras);
      complete = complete && known.length <= limit;
      return RouteCameraSnapshot(
        cameras: known.values,
        fetchedAt: fetchedAt,
        complete: complete,
        notice: complete
            ? null
            : 'Camera results were capped or contained invalid records.',
      );
    } catch (error) {
      return RouteCameraSnapshot(
        cameras: known.values,
        fetchedAt: fetchedAt,
        complete: false,
        notice: error is RoutingException
            ? error.message
            : 'Camera coverage could not be checked.',
      );
    }
  }

  /// Small grid cells covering every segment plus at least 200m on each side.
  /// Reject oversized/antimeridian requests explicitly rather than sampling.
  static List<GeoBounds> corridorTiles(
    List<RoutePath> paths, {
    double paddingMeters = 200,
  }) {
    final padLat = paddingMeters / 110000;
    final keys = <(int, int)>{};
    for (final path in paths) {
      for (var i = 0; i < path.points.length - 1; i++) {
        final a = path.points[i], b = path.points[i + 1];
        if ((a.longitude - b.longitude).abs() > 180) {
          throw const RoutingException(
            'Camera analysis across the antimeridian is unavailable.',
          );
        }
        final padLon =
            padLat /
            math.cos(
              math.max(a.latitude.abs(), b.latitude.abs()) * math.pi / 180,
            );
        final west =
            ((math.min(a.longitude, b.longitude) - padLon) / tileDegrees)
                .floor();
        final east =
            ((math.max(a.longitude, b.longitude) + padLon) / tileDegrees)
                .floor();
        final south =
            ((math.min(a.latitude, b.latitude) - padLat) / tileDegrees).floor();
        final north =
            ((math.max(a.latitude, b.latitude) + padLat) / tileDegrees).floor();
        for (var x = west; x <= east; x++) {
          for (var y = south; y <= north; y++) {
            keys.add((x, y));
            if (keys.length > maxTiles) {
              throw const RoutingException(
                'This route exceeds the camera-query area limit. Try a shorter trip.',
              );
            }
          }
        }
      }
    }
    if (keys.isEmpty) {
      throw const RoutingException('No route corridor to check.');
    }
    return [
      for (final (x, y) in keys)
        GeoBounds(
          west: (x * tileDegrees).clamp(-180, 180),
          south: (y * tileDegrees).clamp(-90, 90),
          east: ((x + 1) * tileDegrees).clamp(-180, 180),
          north: ((y + 1) * tileDegrees).clamp(-90, 90),
        ),
    ];
  }
}

class _CameraBatch {
  _CameraBatch(this.keys, this.cameras, this.fetchedAt);
  final Set<String> keys;
  final List<AlprCamera> cameras;
  final DateTime fetchedAt;
}
