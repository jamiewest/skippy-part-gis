import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/us_geography.g.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/models/region_boundary.dart';
import 'package:riverside_atlas/domain/models/us_place.dart';
import 'package:riverside_atlas/ui/features/map/widgets/county_menu_button.dart';

/// Administrative scale unlocked by the current map zoom level.
enum MapZoomScope {
  country(
    label: 'Country',
    sourcesSummary: 'Federal sources',
    nextZoomHint: 'Zoom in for state & county sources',
  ),
  state(
    label: 'State',
    sourcesSummary: 'Federal & State sources',
    nextZoomHint: 'Zoom in for county & local sources',
  ),
  county(
    label: 'County',
    sourcesSummary: 'Federal, State & County sources',
    nextZoomHint: 'Zoom in for city & parcel data',
  ),
  city(
    label: 'City & Local',
    sourcesSummary: 'Federal, State, County & City sources',
    nextZoomHint: null,
  );

  const MapZoomScope({
    required this.label,
    required this.sourcesSummary,
    required this.nextZoomHint,
  });

  /// Short label for the active hierarchy depth.
  final String label;

  /// Summary of data tiers available at this zoom depth.
  final String sourcesSummary;

  /// Guidance for unlocking deeper sources, or null at full depth.
  final String? nextZoomHint;

  /// Resolves the scope for [zoom], defaulting to [city] before a viewport
  /// has been reported.
  static MapZoomScope forZoom(double? zoom) {
    if (zoom == null) return MapZoomScope.city;
    if (zoom < 5.0) return MapZoomScope.country;
    if (zoom < 8.0) return MapZoomScope.state;
    if (zoom < 10.0) return MapZoomScope.county;
    return MapZoomScope.city;
  }

  /// Whether [tier] is unlocked at this zoom depth.
  bool allowsTier(PortalTier tier) => switch (this) {
    MapZoomScope.country => tier == PortalTier.national,
    MapZoomScope.state =>
      tier == PortalTier.national || tier == PortalTier.statewide,
    MapZoomScope.county => tier != PortalTier.city,
    MapZoomScope.city => true,
  };

  /// Whether automatic source discovery should run at this zoom depth.
  bool get allowsAutoDiscovery => index >= MapZoomScope.state.index;
}

/// One city or town visible in the current local viewport.
@immutable
final class CityFocusOption {
  const CityFocusOption({required this.name, required this.bounds});

  final String name;
  final GeoBounds bounds;

  @override
  bool operator ==(Object other) =>
      other is CityFocusOption &&
      other.name.toLowerCase() == name.toLowerCase();

  @override
  int get hashCode => name.toLowerCase().hashCode;
}

/// One step in the `Country › State › County › City` breadcrumb trail.
@immutable
final class HierarchyCrumb {
  const HierarchyCrumb({
    required this.level,
    required this.label,
    required this.bounds,
    this.county,
    this.city,
  });

  final MapZoomScope level;
  final String label;
  final GeoBounds bounds;
  final CountyOption? county;
  final CityFocusOption? city;

  @override
  bool operator ==(Object other) =>
      other is HierarchyCrumb &&
      other.level == level &&
      other.label == label &&
      other.county?.id == county?.id &&
      other.city == city;

  @override
  int get hashCode => Object.hash(level, label, county?.id, city);
}

/// Resolved geographic hierarchy and switching state for a viewport.
@immutable
final class ViewportHierarchy {
  const ViewportHierarchy({
    required this.scope,
    required this.zoom,
    required this.bounds,
    this.state,
    this.visibleCounties = const [],
    this.activeCounty,
    this.autoSwitchCounty,
    this.switchableCounties = const [],
    this.visibleCities = const [],
    this.activeCity,
    this.switchableCities = const [],
  });

  final MapZoomScope scope;
  final double zoom;
  final GeoBounds bounds;
  final UsState? state;
  final List<CountyOption> visibleCounties;
  final CountyOption? activeCounty;
  final CountyOption? autoSwitchCounty;
  final List<CountyOption> switchableCounties;
  final List<CityFocusOption> visibleCities;
  final CityFocusOption? activeCity;
  final List<CityFocusOption> switchableCities;

  /// Breadcrumb trail from Country down to the current [scope].
  List<HierarchyCrumb> get crumbs {
    final result = <HierarchyCrumb>[
      const HierarchyCrumb(
        level: MapZoomScope.country,
        label: 'United States',
        bounds: UsGeography.statesExtent,
      ),
    ];
    if (scope.index >= MapZoomScope.state.index && state != null) {
      result.add(
        HierarchyCrumb(
          level: MapZoomScope.state,
          label: state!.name,
          bounds: state!.extent,
        ),
      );
    }
    if (scope.index >= MapZoomScope.county.index && activeCounty != null) {
      result.add(
        HierarchyCrumb(
          level: MapZoomScope.county,
          label: activeCounty!.label,
          bounds: activeCounty!.extent,
          county: activeCounty,
        ),
      );
    }
    if (scope == MapZoomScope.city &&
        activeCity != null &&
        _normalizeJurisdictionName(activeCity!.name) !=
            _normalizeJurisdictionName(activeCounty?.label ?? '')) {
      result.add(
        HierarchyCrumb(
          level: MapZoomScope.city,
          label: activeCity!.name,
          bounds: activeCity!.bounds,
          city: activeCity,
        ),
      );
    }
    return List.unmodifiable(result);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ViewportHierarchy) return false;
    return scope == other.scope &&
        state?.fips == other.state?.fips &&
        activeCounty?.id == other.activeCounty?.id &&
        autoSwitchCounty?.id == other.autoSwitchCounty?.id &&
        listEquals(
          switchableCounties.map((c) => c.id).toList(growable: false),
          other.switchableCounties.map((c) => c.id).toList(growable: false),
        ) &&
        activeCity == other.activeCity &&
        listEquals(switchableCities, other.switchableCities);
  }

  @override
  int get hashCode => Object.hash(
    scope,
    state?.fips,
    activeCounty?.id,
    autoSwitchCounty?.id,
    Object.hashAll(switchableCounties.map((c) => c.id)),
    activeCity,
    Object.hashAll(switchableCities),
  );
}

/// Resolves the active `Country › State › County › City` hierarchy for
/// [bounds], [zoom], and [center].
ViewportHierarchy resolveViewportHierarchy({
  required GeoBounds bounds,
  required double zoom,
  required LatLng center,
  CountySelection? countySelection,
  RegionBoundary? activeBoundary,
  GeoBounds? activeCountyExtent,
  List<CityFocusOption> visibleCities = const [],
  String? focusedCityName,
}) {
  final scope = MapZoomScope.forZoom(zoom);
  final viewportArea = math.max(_boundsArea(bounds), 1e-12);

  var resolvedCounties = const <CountyOption>[];
  CountyOption? activeCounty;
  CountyOption? autoSwitchCounty;
  var switchableCounties = const <CountyOption>[];

  if (countySelection != null && scope.index >= MapZoomScope.county.index) {
    final activeInsideBoundary =
        activeBoundary != null &&
        zoom >= 9.5 &&
        activeBoundary.contains(center) &&
        _cornersInsideBoundary(bounds, activeBoundary);

    if (activeInsideBoundary) {
      resolvedCounties = [countySelection.active];
    } else {
      final candidates = <CountyOption>[
        for (final option in countySelection.options)
          if (option.extent.intersects(bounds) &&
              (option.extent.contains(center) ||
                  _overlapArea(bounds, option.extent) / viewportArea >= 0.15))
            option,
      ];
      if (candidates.isEmpty) {
        if (countySelection.countyAt(center) case final fallback?) {
          candidates.add(fallback);
        }
      }
      // Drop an enclosing outer county when a smaller nested jurisdiction
      // (such as an independent city) fully encloses the viewport.
      final enclosing = [
        for (final candidate in candidates)
          if (candidate.extent.encloses(bounds)) candidate,
      ];
      candidates.removeWhere((outer) {
        final outerArea = _boundsArea(outer.extent);
        return enclosing.any(
          (inner) =>
              inner.id != outer.id &&
              _boundsArea(inner.extent) < outerArea &&
              outer.extent.encloses(inner.extent),
        );
      });

      candidates.sort((a, b) {
        final aContains = a.extent.contains(center) ? 1 : 0;
        final bContains = b.extent.contains(center) ? 1 : 0;
        if (aContains != bContains) return bContains.compareTo(aContains);
        if (aContains == 1 && bContains == 1) {
          final byArea = _boundsArea(a.extent).compareTo(_boundsArea(b.extent));
          if (byArea != 0) return byArea;
        }
        return _overlapArea(
          bounds,
          b.extent,
        ).compareTo(_overlapArea(bounds, a.extent));
      });
      resolvedCounties = List.unmodifiable(candidates);
    }

    if (resolvedCounties.length == 1) {
      final only = resolvedCounties.single;
      activeCounty = only;
      autoSwitchCounty = only.id != countySelection.activeId ? only : null;
      switchableCounties = const [];
    } else if (resolvedCounties.length >= 2) {
      autoSwitchCounty = null;
      switchableCounties = List.unmodifiable(
        resolvedCounties
            .where((c) => c.id != countySelection.activeId)
            .take(3),
      );
      activeCounty = resolvedCounties.any((c) => c.id == countySelection.activeId)
          ? countySelection.active
          : resolvedCounties.first;
    } else {
      activeCounty = countySelection.active;
    }
  } else if (countySelection != null) {
    activeCounty = countySelection.active;
  }

  UsState? state;
  if (scope.index >= MapZoomScope.county.index && activeCounty != null) {
    state = _stateForCounty(activeCounty);
  }
  state ??= _stateForViewport(bounds, center);

  var resolvedCities = const <CityFocusOption>[];
  CityFocusOption? activeCity;
  var switchableCities = const <CityFocusOption>[];
  if (scope == MapZoomScope.city && visibleCities.isNotEmpty) {
    final deduped = <String, CityFocusOption>{};
    for (final city in visibleCities) {
      if (!city.bounds.intersects(bounds)) continue;
      deduped.putIfAbsent(city.name.toLowerCase(), () => city);
    }
    final ordered = deduped.values.toList()
      ..sort((a, b) {
        final aContains = a.bounds.contains(center) ? 1 : 0;
        final bContains = b.bounds.contains(center) ? 1 : 0;
        if (aContains != bContains) return bContains.compareTo(aContains);
        return _overlapArea(
          bounds,
          b.bounds,
        ).compareTo(_overlapArea(bounds, a.bounds));
      });
    resolvedCities = List.unmodifiable(ordered);
    if (resolvedCities.length == 1) {
      activeCity = resolvedCities.single;
      switchableCities = const [];
    } else if (resolvedCities.length >= 2) {
      final focused = focusedCityName?.toLowerCase();
      activeCity =
          resolvedCities
              .where((c) => c.name.toLowerCase() == focused)
              .firstOrNull ??
          resolvedCities.first;
      switchableCities = List.unmodifiable(
        resolvedCities
            .where(
              (c) => c.name.toLowerCase() != activeCity!.name.toLowerCase(),
            )
            .take(3),
      );
    }
  }

  return ViewportHierarchy(
    scope: scope,
    zoom: zoom,
    bounds: bounds,
    state: state,
    visibleCounties: resolvedCounties,
    activeCounty: activeCounty,
    autoSwitchCounty: autoSwitchCounty,
    switchableCounties: switchableCounties,
    visibleCities: resolvedCities,
    activeCity: activeCity,
    switchableCities: switchableCities,
  );
}

bool _cornersInsideBoundary(GeoBounds bounds, RegionBoundary boundary) =>
    boundary.contains(LatLng(bounds.south, bounds.west)) &&
    boundary.contains(LatLng(bounds.south, bounds.east)) &&
    boundary.contains(LatLng(bounds.north, bounds.west)) &&
    boundary.contains(LatLng(bounds.north, bounds.east));

UsState? _stateForCounty(CountyOption county) {
  final usCounty = UsGeography.byId(county.id);
  if (usCounty != null) {
    final byFips = UsGeography.stateByFips(usCounty.stateFips);
    if (byFips != null) return byFips;
  }
  final target = county.stateName.trim().toLowerCase();
  if (target.isEmpty) return null;
  return UsGeography.states
      .where((s) => s.name.toLowerCase() == target)
      .firstOrNull;
}

UsState? _stateForViewport(GeoBounds bounds, LatLng center) {
  final intersecting = [
    for (final state in UsGeography.states)
      if (state.extent.intersects(bounds)) state,
  ];
  if (intersecting.isEmpty) return null;
  intersecting.sort((a, b) {
    final aContains = a.extent.contains(center) ? 1 : 0;
    final bContains = b.extent.contains(center) ? 1 : 0;
    if (aContains != bContains) return bContains.compareTo(aContains);
    return _overlapArea(
      bounds,
      b.extent,
    ).compareTo(_overlapArea(bounds, a.extent));
  });
  return intersecting.first;
}

double _boundsArea(GeoBounds bounds) =>
    math.max(0.0, bounds.east - bounds.west) *
    math.max(0.0, bounds.north - bounds.south);

double _overlapArea(GeoBounds a, GeoBounds b) {
  final width = math.min(a.east, b.east) - math.max(a.west, b.west);
  final height = math.min(a.north, b.north) - math.max(a.south, b.south);
  if (width <= 0 || height <= 0) return 0;
  return width * height;
}

String _normalizeJurisdictionName(String raw) => raw
    .toLowerCase()
    .replaceAll(RegExp(r'\b(city|town|village|county|parish|borough)\b'), '')
    .replaceAll(RegExp(r'[^a-z0-9]'), '');
