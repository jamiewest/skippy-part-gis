import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/models/us_place.dart';
import 'package:riverside_atlas/domain/models/viewport_hierarchy.dart';
import 'package:riverside_atlas/ui/features/map/views/gis_map_screen.dart';
import 'package:riverside_atlas/ui/features/map/widgets/county_menu_button.dart';

import 'support/fake_map_repositories.dart';

const _riversideOption = CountyOption(
  id: 'ca_riverside',
  label: 'Riverside County',
  stateName: 'California',
  extent: GeoBounds(west: -117.7, south: 33.4, east: -114.4, north: 34.1),
);

const _sanBernardinoOption = CountyOption(
  id: 'ca_san_bernardino',
  label: 'San Bernardino County',
  stateName: 'California',
  extent: GeoBounds(west: -117.8, south: 34.0, east: -114.1, north: 35.8),
);

const _stLouisCountyOption = CountyOption(
  id: 'mo_st_louis',
  label: 'St. Louis County',
  stateName: 'Missouri',
  extent: GeoBounds(west: -90.74, south: 38.40, east: -90.11, north: 38.89),
);

const _stLouisCityOption = CountyOption(
  id: 'mo_st_louis_city',
  label: 'St. Louis city',
  stateName: 'Missouri',
  extent: GeoBounds(west: -90.32, south: 38.53, east: -90.17, north: 38.77),
);

const _countyOptions = [
  _riversideOption,
  _sanBernardinoOption,
  _stLouisCountyOption,
  _stLouisCityOption,
];

const _nationalPortal = GisPortal(
  root: 'https://tigerweb.geo.census.gov/arcgis/rest/services',
  publisher: 'U.S. Census Bureau',
  tier: PortalTier.national,
);

const _statePortal = GisPortal(
  root: 'https://gis.data.ca.gov/arcgis/rest/services',
  publisher: 'California State Geoportal',
  tier: PortalTier.statewide,
);

const _countyPortal = GisPortal(
  root: 'https://gis.countyofriverside.us/arcgis/rest/services',
  publisher: 'Riverside County',
  tier: PortalTier.countyPortal,
);

const _cityABounds = GeoBounds(
  west: -117.45,
  south: 33.90,
  east: -117.30,
  north: 34.00,
);

const _cityBBounds = GeoBounds(
  west: -117.32,
  south: 33.90,
  east: -117.15,
  north: 34.00,
);

const _cityAPortal = GisPortal(
  root: 'https://gis.riversideca.gov/arcgis/rest/services',
  publisher: 'City of Riverside',
  tier: PortalTier.city,
);

const _cityBPortal = GisPortal(
  root: 'https://gis.corona.gov/arcgis/rest/services',
  publisher: 'City of Corona',
  tier: PortalTier.city,
);

void main() {
  test('MapZoomScope maps zoom thresholds and unlocks tiers progressively', () {
    expect(MapZoomScope.forZoom(null), MapZoomScope.city);
    expect(MapZoomScope.forZoom(3.5), MapZoomScope.country);
    expect(MapZoomScope.forZoom(6.0), MapZoomScope.state);
    expect(MapZoomScope.forZoom(8.5), MapZoomScope.county);
    expect(MapZoomScope.forZoom(12.0), MapZoomScope.city);

    expect(MapZoomScope.country.allowsTier(PortalTier.national), isTrue);
    expect(MapZoomScope.country.allowsTier(PortalTier.statewide), isFalse);
    expect(MapZoomScope.country.allowsTier(PortalTier.countyPortal), isFalse);
    expect(MapZoomScope.country.allowsTier(PortalTier.city), isFalse);

    expect(MapZoomScope.state.allowsTier(PortalTier.national), isTrue);
    expect(MapZoomScope.state.allowsTier(PortalTier.statewide), isTrue);
    expect(MapZoomScope.state.allowsTier(PortalTier.countyPortal), isFalse);
    expect(MapZoomScope.state.allowsTier(PortalTier.city), isFalse);

    expect(MapZoomScope.county.allowsTier(PortalTier.national), isTrue);
    expect(MapZoomScope.county.allowsTier(PortalTier.statewide), isTrue);
    expect(MapZoomScope.county.allowsTier(PortalTier.countyPortal), isTrue);
    expect(MapZoomScope.county.allowsTier(PortalTier.city), isFalse);

    expect(MapZoomScope.city.allowsTier(PortalTier.city), isTrue);
  });

  test(
    'resolveViewportHierarchy builds Country > State > County > City crumbs',
    () {
      const selection = CountySelection(
        options: _countyOptions,
        activeId: 'mo_st_louis',
        onSelected: _noopCounty,
      );
      const clayton = CityFocusOption(
        name: 'Clayton',
        bounds: GeoBounds(
          west: -90.36,
          south: 38.63,
          east: -90.31,
          north: 38.66,
        ),
      );

      final country = resolveViewportHierarchy(
        bounds: const GeoBounds(west: -120, south: 25, east: -70, north: 48),
        zoom: 4.0,
        center: const LatLng(38.64, -90.33),
        countySelection: selection,
      );
      expect(country.crumbs.map((c) => c.label), ['United States']);

      final state = resolveViewportHierarchy(
        bounds: const GeoBounds(west: -95, south: 36, east: -89, north: 40.5),
        zoom: 6.5,
        center: const LatLng(38.64, -90.33),
        countySelection: selection,
      );
      expect(state.crumbs.map((c) => c.label), ['United States', 'Missouri']);

      final county = resolveViewportHierarchy(
        bounds: const GeoBounds(
          west: -90.65,
          south: 38.50,
          east: -90.35,
          north: 38.80,
        ),
        zoom: 9.0,
        center: const LatLng(38.64, -90.48),
        countySelection: selection,
        visibleCities: const [clayton],
      );
      expect(county.crumbs.map((c) => c.label), [
        'United States',
        'Missouri',
        'St. Louis County',
      ]);

      final city = resolveViewportHierarchy(
        bounds: const GeoBounds(
          west: -90.35,
          south: 38.635,
          east: -90.32,
          north: 38.655,
        ),
        zoom: 13.0,
        center: const LatLng(38.645, -90.335),
        countySelection: selection,
        visibleCities: const [clayton],
      );
      expect(city.crumbs.map((c) => c.label), [
        'United States',
        'Missouri',
        'St. Louis County',
        'Clayton',
      ]);
      expect(city.switchableCities, isEmpty);
    },
  );

  test(
    'single visible county triggers autoSwitchCounty without switch chips',
    () {
      const selection = CountySelection(
        options: _countyOptions,
        activeId: 'ca_riverside',
        onSelected: _noopCounty,
      );

      final resolved = resolveViewportHierarchy(
        bounds: const GeoBounds(
          west: -117.4,
          south: 34.4,
          east: -117.0,
          north: 34.7,
        ),
        zoom: 11.0,
        center: const LatLng(34.55, -117.2),
        countySelection: selection,
      );

      expect(resolved.autoSwitchCounty?.id, 'ca_san_bernardino');
      expect(resolved.switchableCounties, isEmpty);
    },
  );

  test('straddling two counties offers switch chip and suppresses auto-switch', () {
    const selection = CountySelection(
      options: _countyOptions,
      activeId: 'ca_riverside',
      onSelected: _noopCounty,
    );

    final resolved = resolveViewportHierarchy(
      bounds: const GeoBounds(
        west: -117.5,
        south: 33.85,
        east: -117.1,
        north: 34.25,
      ),
      zoom: 10.5,
      center: const LatLng(34.05, -117.3),
      countySelection: selection,
    );

    expect(resolved.autoSwitchCounty, isNull);
    expect(
      resolved.switchableCounties.map((c) => c.id),
      contains('ca_san_bernardino'),
    );
  });

  test(
    'enclave independent city inside outer county bbox resolves cleanly alone',
    () {
      const selection = CountySelection(
        options: _countyOptions,
        activeId: 'mo_st_louis',
        onSelected: _noopCounty,
      );

      final resolved = resolveViewportHierarchy(
        bounds: const GeoBounds(
          west: -90.25,
          south: 38.60,
          east: -90.19,
          north: 38.65,
        ),
        zoom: 13.0,
        center: const LatLng(38.627, -90.215),
        countySelection: selection,
      );

      expect(resolved.activeCounty?.id, 'mo_st_louis_city');
      expect(resolved.autoSwitchCounty?.id, 'mo_st_louis_city');
      expect(resolved.switchableCounties, isEmpty);
    },
  );

  test('2+ visible cities populate switchableCities while active stays first', () {
    const cityA = CityFocusOption(name: 'Riverside', bounds: _cityABounds);
    const cityB = CityFocusOption(name: 'Corona', bounds: _cityBBounds);

    final resolved = resolveViewportHierarchy(
      bounds: const GeoBounds(
        west: -117.44,
        south: 33.91,
        east: -117.16,
        north: 33.99,
      ),
      zoom: 11.5,
      center: const LatLng(33.95, -117.36),
      visibleCities: const [cityA, cityB],
    );

    expect(resolved.activeCity, cityA);
    expect(resolved.switchableCities, [cityB]);
  });

  testWidgets(
    'GisMapViewModel unlocks portals progressively by zoom and filters focused city',
    (tester) async {
      final viewModel = buildFakeMapViewModel(
        portals: const [_nationalPortal, _statePortal, _countyPortal],
        cities: const [
          CityPortals(
            name: 'Riverside',
            bounds: _cityABounds,
            portals: [_cityAPortal],
          ),
          CityPortals(
            name: 'Corona',
            bounds: _cityBBounds,
            portals: [_cityBPortal],
          ),
        ],
        viewportPlacesLookup: (bounds) => [
          for (final place in const [
            UsPlace(
              geoid: '0662000',
              name: 'Riverside',
              stateFips: '06',
              bounds: _cityABounds,
            ),
            UsPlace(
              geoid: '0616350',
              name: 'Corona',
              stateFips: '06',
              bounds: _cityBBounds,
            ),
          ])
            if (place.bounds.intersects(bounds)) place,
        ],
      );
      addTearDown(viewModel.dispose);

      const bothCitiesBounds = GeoBounds(
        west: -117.44,
        south: 33.91,
        east: -117.16,
        north: 33.99,
      );

      viewModel.updateViewport(bothCitiesBounds, 4.0);
      await tester.pump(const Duration(milliseconds: 300));
      expect(viewModel.portals, [_nationalPortal]);

      viewModel.updateViewport(bothCitiesBounds, 6.5);
      await tester.pump(const Duration(milliseconds: 300));
      expect(viewModel.portals, [_statePortal, _nationalPortal]);

      viewModel.updateViewport(bothCitiesBounds, 9.0);
      await tester.pump(const Duration(milliseconds: 300));
      expect(viewModel.portals, [_countyPortal, _statePortal, _nationalPortal]);

      viewModel.updateViewport(bothCitiesBounds, 12.0);
      await tester.pump(const Duration(milliseconds: 300));
      expect(viewModel.portals, [
        _countyPortal,
        _cityAPortal,
        _cityBPortal,
        _statePortal,
        _nationalPortal,
      ]);

      viewModel.setFocusedCity('Corona');
      expect(viewModel.portals, [
        _countyPortal,
        _cityBPortal,
        _statePortal,
        _nationalPortal,
      ]);

      // Panning away from Corona clears the focused city filter.
      viewModel.updateViewport(
        const GeoBounds(west: -116.5, south: 33.5, east: -116.2, north: 33.7),
        12.0,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(viewModel.focusedCityName, isNull);
    },
  );

  testWidgets(
    'GisMapScreen auto-switches single county in-place and shows chip for multi-county',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var activeCountyId = 'ca_riverside';
      var activeViewModel = buildFakeMapViewModel(
        countyName: 'Riverside County, CA',
      );
      final autoSelected = <String>[];
      late StateSetter hostSetState;

      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: StatefulBuilder(
            builder: (context, setState) {
              hostSetState = setState;
              return GisMapScreen(
                key: const ValueKey('atlas-workspace'),
                viewModel: activeViewModel,
                enableBaseMap: false,
                initialCenter: const LatLng(33.7, -116.5),
                countySelection: CountySelection(
                  options: _countyOptions,
                  activeId: activeCountyId,
                  onSelected: (_) {},
                  onAutoSelect: (option) {
                    autoSelected.add(option.id);
                    final previous = activeViewModel;
                    hostSetState(() {
                      activeCountyId = option.id;
                      activeViewModel = buildFakeMapViewModel(
                        countyName: '${option.label}, CA',
                      );
                    });
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => previous.dispose(),
                    );
                  },
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('geography-breadcrumb-bar')),
        findsOneWidget,
      );

      final controller = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;

      // Pan well inside San Bernardino County (no overlap with Riverside):
      // should NOT show Switch chip and SHOULD auto-switch in-place.
      controller.move(const LatLng(34.6, -117.2), 11.0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();

      expect(autoSelected, ['ca_san_bernardino']);
      expect(activeCountyId, 'ca_san_bernardino');
      expect(find.textContaining('Switch to'), findsNothing);
      expect(find.text('San Bernardino County'), findsWidgets);

      // Pan onto the Riverside / San Bernardino border so both overlap:
      // should offer a CountySwitchChip instead of auto-switching.
      controller.move(const LatLng(34.05, -117.3), 10.0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      expect(
        find.byKey(const Key('county-switch-chip-ca_riverside')),
        findsOneWidget,
      );
      expect(autoSelected, ['ca_san_bernardino']);

      await tester.pumpWidget(const SizedBox.shrink());
      activeViewModel.dispose();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );
}

void _noopCounty(CountyOption _) {}
