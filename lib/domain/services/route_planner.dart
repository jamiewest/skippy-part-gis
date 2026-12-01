import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/domain/models/alpr_camera.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'package:riverside_atlas/domain/repositories/routing_repository.dart';
import 'package:riverside_atlas/domain/services/route_exposure.dart';
import 'package:riverside_atlas/domain/services/route_shaping.dart';

/// Propose routes, then let the road engine search with camera exclusions
/// and a soft preference for the selected corridor.
class RoutePlanner {
  RoutePlanner({required this.routing, required this.cameras});
  final RoutingRepository routing;
  final RouteCameraRepository cameras;
  static const exposure = RouteExposure();
  static const maxAvoidancePasses = 40;
  static const maxRetainedRoutes = 3;
  final _observedCameras = <String, AlprCamera>{};

  /// Keep readers already loaded on the map even if a later corridor query
  /// comes from a lagging mirror or the user hides the camera layer.
  bool rememberCameras(Iterable<AlprCamera> cameras) {
    var changed = false;
    for (final camera in cameras) {
      if (validRouteCoordinate(camera.position)) {
        final previous = _observedCameras[camera.sourceId];
        if (previous != null &&
            previous.position == camera.position &&
            previous.direction == camera.direction &&
            previous.isFlock == camera.isFlock) {
          continue;
        }
        _observedCameras[camera.sourceId] = camera;
        changed = true;
      }
    }
    return changed;
  }

  Iterable<AlprCamera> get observedCameras => _observedCameras.values;

  void _validate(
    List<RouteStop> stops,
    RouteOptions options,
    List<RouteShapingPoint> shapingPoints,
  ) {
    if (stops.length < 2 ||
        stops.length > 8 ||
        stops.any((s) => !validRouteCoordinate(s.position)) ||
        !options.maxDetourMinutes.isFinite ||
        options.maxDetourMinutes < 0 ||
        options.maxDetourMinutes > 180) {
      throw const RoutingException(
        'Choose 2–8 stops and a detour limit from 0 to 180 minutes.',
      );
    }
    validateShapingPoints(shapingPoints, stops.length);
  }

  void _checkCancelled(bool Function()? cancelled) {
    if (cancelled?.call() ?? false) {
      throw const RoutingException('Route request cancelled.');
    }
  }

  Future<RoutePlan> propose(
    List<RouteStop> stops,
    RouteOptions options, {
    bool Function()? cancelled,
    List<RouteShapingPoint> shapingPoints = const [],
  }) async {
    _validate(stops, options, shapingPoints);
    _checkCancelled(cancelled);
    final paths =
        (await routing.routes(stops, shapingPoints: shapingPoints))
            .map((p) => constrainRoutePath(p, shapingPoints))
            .whereType<RoutePath>()
            .toList()
          ..sort((a, b) => a.seconds.compareTo(b.seconds));
    _checkCancelled(cancelled);
    if (paths.isEmpty) {
      throw const RoutingException('No road route was returned.');
    }
    return RoutePlan(
      routes: paths
          .take(maxRetainedRoutes)
          .map((p) => AssessedRoute(p, const [])),
      cameras: const [],
      baselineSeconds: paths.first.seconds,
      cameraQueryComplete: false,
      constraintsSatisfied: false,
      cameraCheckedAt: DateTime.now().toUtc(),
      isProposal: true,
      notices: [
        for (final path in paths) ...path.notices,
        'Choose a route to check cameras and search for local detours. Camera coverage has not been checked.',
      ],
    );
  }

  /// Used for an explicitly committed street edit or a programmatic trip.
  /// The interactive builder calls propose, waits for selection, then refine.
  Future<RoutePlan> plan(
    List<RouteStop> stops,
    RouteOptions options, {
    bool Function()? cancelled,
    List<RouteShapingPoint> shapingPoints = const [],
  }) async {
    final proposal = await propose(
      stops,
      options,
      cancelled: cancelled,
      shapingPoints: shapingPoints,
    );
    return refine(
      stops,
      options,
      proposal.routes.first.path,
      cancelled: cancelled,
      shapingPoints: shapingPoints,
    );
  }

  Future<RoutePlan> refine(
    List<RouteStop> stops,
    RouteOptions options,
    RoutePath selected, {
    double? baselineSeconds,
    bool Function()? cancelled,
    List<RouteShapingPoint> shapingPoints = const [],
    void Function(RoutePlan plan, String message)? onProgress,
  }) async {
    _validate(stops, options, shapingPoints);
    final constrained = constrainRoutePath(selected, shapingPoints);
    if (constrained == null) {
      throw const RoutingException(
        'The selected route no longer follows your chosen streets.',
      );
    }
    final baseline = baselineSeconds ?? selected.seconds;
    if (!baseline.isFinite || baseline < 0) {
      throw const RoutingException('Invalid selected-route travel time.');
    }
    final ceiling = baseline + options.maxDetourMinutes * 60;
    final known = <String, AlprCamera>{};
    final notices = <String>{exposureNote, ...constrained.notices};
    final candidates = <_DetourCandidate>[_DetourCandidate(constrained)];
    final seen = <String>{routeGeometryKey(constrained)};
    var checkedAt = DateTime.now().toUtc();
    var attempts = 0;
    var cameraRevision = 0;
    final blockedCrossings = <LatLng>[];

    void mergeCamera(AlprCamera camera) {
      final previous = known[camera.sourceId];
      if ((options.cameraFilter == RouteCameraFilter.all || camera.isFlock) &&
          (previous == null ||
              previous.position != camera.position ||
              previous.direction != camera.direction ||
              previous.isFlock != camera.isFlock)) {
        known[camera.sourceId] = camera;
        cameraRevision++;
      }
    }

    void mergeObserved() {
      for (final camera in observedCameras) {
        mergeCamera(camera);
      }
    }

    // Ranking repeatedly compares the same paths. Recompute geometry only
    // when the known camera inventory changes, including partial queries.
    AssessedRoute assess(_DetourCandidate candidate) {
      if (candidate.cameraRevision != cameraRevision) {
        candidate.assessment = exposure.assess(candidate.path, known.values);
        candidate.cameraRevision = cameraRevision;
      }
      return candidate.assessment!;
    }

    void excludeHits(_DetourCandidate candidate) {
      for (final point in exposure.blockingPoints(assess(candidate))) {
        if (!blockedCrossings.any((p) => const Distance()(p, point) < 3)) {
          blockedCrossings.add(point);
        }
      }
    }

    _DetourCandidate best() {
      mergeObserved();
      final ranked = [...candidates]
        ..sort((a, b) {
          if (a.complete != b.complete) return a.complete ? -1 : 1;
          final hits = assess(a).hits.length.compareTo(assess(b).hits.length);
          if (hits != 0) return hits;
          return a.path.seconds.compareTo(b.path.seconds);
        });
      return ranked.first;
    }

    RoutePlan result(_DetourCandidate candidate) {
      mergeObserved();
      final route = assess(candidate);
      return RoutePlan(
        routes: [route],
        cameras: known.values,
        baselineSeconds: baseline,
        cameraQueryComplete: candidate.complete,
        constraintsSatisfied:
            options.preference == RoutePreference.fastest ||
            (candidate.complete &&
                (options.preference == RoutePreference.lowerExposure ||
                    route.hits.isEmpty)),
        cameraCheckedAt: candidate.checkedAt ?? checkedAt,
        notices: notices,
      );
    }

    Future<void> check(_DetourCandidate candidate) async {
      _checkCancelled(cancelled);
      onProgress?.call(
        result(best()),
        'Checking cameras on ${attempts == 0 ? 'the selected route' : 'detour $attempts'}…',
      );
      final snapshot = await cameras.along([candidate.path]);
      _checkCancelled(cancelled);
      checkedAt = snapshot.fetchedAt;
      candidate.complete = snapshot.complete;
      candidate.checkedAt = snapshot.fetchedAt;
      if (snapshot.notice != null) notices.add(snapshot.notice!);
      for (final camera in snapshot.cameras) {
        mergeCamera(camera);
      }
      mergeObserved();
      excludeHits(candidate);
    }

    await check(candidates.first);
    final tried = <(int, bool)>{};
    final rejected = <String, int>{};
    void reject(String reason) =>
        rejected.update(reason, (n) => n + 1, ifAbsent: () => 1);
    if (options.preference != RoutePreference.fastest) {
      while (attempts < maxAvoidancePasses) {
        _checkCancelled(cancelled);
        final currentBest = best();
        if (currentBest.complete && assess(currentBest).hits.isEmpty) break;
        excludeHits(currentBest);
        if (blockedCrossings.isEmpty) break;
        // The public provider caps polygon perimeter and vertex count. Send
        // road exclusion locations on exposed crossings, retaining each one.
        // Still assess each candidate against ALL full camera footprints;
        // another road through the same footprint adds another road block.
        // Try the preferred corridor, then ordinary costing if it is too slow,
        // unavailable, or the server cannot apply the soft preference.
        bool prefer;
        if (tried.add((blockedCrossings.length, true))) {
          prefer = true;
        } else if (tried.add((blockedCrossings.length, false))) {
          prefer = false;
          notices.add(
            'Retried without the selected-road preference; exposed-road exclusions and chosen streets remain mandatory.',
          );
        } else {
          break; // Do not repeat identical requests up to the budget.
        }
        final exclusions = List<LatLng>.of(blockedCrossings);
        attempts++;
        onProgress?.call(
          result(currentBest),
          'Route search $attempts/$maxAvoidancePasses · avoiding ${exclusions.length} exposed road crossings · checking ${known.length} known cameras · ${prefer ? 'favoring the selected roads' : 'checking other road options'}…',
        );
        try {
          final paths = await routing.routes(
            stops,
            shapingPoints: shapingPoints,
            preferredShape: prefer ? selected.points : const [],
            excludeLocations: exclusions,
          );
          _checkCancelled(cancelled);
          if (paths.isEmpty) reject('no road alternatives returned');
          for (final raw in paths) {
            notices.addAll(raw.notices);
            final path = constrainRoutePath(raw, shapingPoints);
            if (path == null) {
              reject('did not follow chosen streets');
              continue;
            }
            if (path.seconds > ceiling + 0.01) {
              reject('exceeded the detour time limit');
              continue;
            }
            if (!seen.add(routeGeometryKey(path))) {
              reject('repeated an already checked route');
              continue;
            }
            final candidate = _DetourCandidate(path);
            candidates.add(candidate);
            await check(candidate);
            if (!candidate.complete) reject('camera check incomplete');
            final checked = best();
            onProgress?.call(
              result(checked),
              '${assess(checked).hits.length} camera areas remain after $attempts road searches',
            );
            if (checked.complete && assess(checked).hits.isEmpty) break;
          }
        } on RoutingException catch (error) {
          _checkCancelled(cancelled);
          notices.add('Road search unavailable: ${error.message}');
        } catch (_) {
          _checkCancelled(cancelled);
          notices.add(
            'A road search request failed. Retry when the service is available.',
          );
        }
      }
    }
    if (rejected.isNotEmpty) {
      notices.add(
        'Search results: ${rejected.entries.map((e) => '${e.value} ${e.key}').join('; ')}.',
      );
    }
    _checkCancelled(cancelled);
    final winner = best();
    if (!winner.complete) {
      notices.add(
        'Camera coverage could not be verified. The selected route remains visible; retry the check.',
      );
    } else if (assess(winner).hits.isNotEmpty &&
        options.preference != RoutePreference.fastest) {
      notices.add(
        'No checked route avoided every camera within the detour limit. '
        'The best checked route remains visible with remaining camera areas marked. Increase the detour limit or choose another initial route.',
      );
    }
    notices.add(
      'Tried $attempts road searches (up to $maxAvoidancePasses per search). '
      'The selected roads are a soft preference; the road engine chooses departures and rejoining. '
      'Every request retains exposed-road exclusions, stops, and chosen streets. '
      'Each candidate is checked against all known cameras and its new corridor. This is not an exhaustive search. Times are estimates, not live traffic.',
    );
    return result(winner);
  }

  static const exposureNote = RouteExposure.note;
}

class _DetourCandidate {
  _DetourCandidate(this.path);
  final RoutePath path;
  DateTime? checkedAt;
  bool complete = false;
  int cameraRevision = -1;
  AssessedRoute? assessment;
}

String routeGeometryKey(RoutePath path) => path.points
    .map(
      (p) =>
          '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}',
    )
    .join(';');
