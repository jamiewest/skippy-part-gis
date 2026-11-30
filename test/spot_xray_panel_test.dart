import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/domain/models/address.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/models/map_place_suggestion.dart';
import 'package:riverside_atlas/domain/models/spot_xray.dart';
import 'package:riverside_atlas/domain/repositories/gis_repositories.dart';
import 'package:riverside_atlas/ui/features/map/views/gis_map_screen.dart';
import 'package:riverside_atlas/ui/features/map/widgets/county_menu_button.dart';

import 'support/fake_map_repositories.dart';

const _cityPortal = GisPortal(
  root: 'https://city.example.gov/arcgis/rest/services',
  publisher: 'City of Example',
  tier: PortalTier.city,
);

const _fedPortal = GisPortal(
  root: 'https://fed.example.gov/arcgis/rest/services',
  publisher: 'FEMA',
  tier: PortalTier.national,
);

final class _FakeSpotXray implements SpotXrayRepository {
  @override
  Future<SpotXrayReport> inspectSpot({
    required LatLng point,
    required List<GisPortal> portals,
    List<CatalogService> seedServices = const [],
    String? countyName,
    bool continuePrevious = false,
  }) async {
    return SpotXrayReport(
      point: point,
      status: SpotXrayStatus.partial,
      sourcesChecked: 4,
      failedRequests: 0,
      hasMore: true,
      countyName: countyName,
      hits: [
        SpotLayerHit(
          service: const CatalogService(
            portal: _cityPortal,
            name: 'Planning/Zoning',
            type: 'MapServer',
            layerId: 0,
            layerTitle: 'City Zoning',
            queryable: false,
            themes: ['zoning & land use'],
          ),
          matchCount: 1,
          previewFields: const [(field: 'ZONE_CODE', value: 'MU-2')],
          populatedFieldNames: const ['ZONE_CODE'],
          relevanceScore: 150,
        ),
        SpotLayerHit(
          service: const CatalogService(
            portal: _fedPortal,
            name: 'Flood/NFHL',
            type: 'MapServer',
            layerId: 1,
            layerTitle: 'Flood Hazard Zone',
            queryable: false,
            themes: ['flood & water'],
          ),
          matchCount: 1,
          previewFields: const [(field: 'FLD_ZONE', value: 'X')],
          populatedFieldNames: const ['FLD_ZONE'],
          relevanceScore: 130,
        ),
      ],
    );
  }
}

final class _FakePlaceSearch implements PlaceSearchRepository {
  @override
  Future<List<MapPlaceSuggestion>> searchPlaces(
    String query, {
    String? preferredStateCode,
    int limit = 6,
  }) async => const [];
}

final class _ConfigurableSpotXray implements SpotXrayRepository {
  _ConfigurableSpotXray(this.onInspect);

  final Future<SpotXrayReport> Function(LatLng point) onInspect;

  @override
  Future<SpotXrayReport> inspectSpot({
    required LatLng point,
    required List<GisPortal> portals,
    List<CatalogService> seedServices = const [],
    String? countyName,
    bool continuePrevious = false,
  }) => onInspect(point);
}

final class _TexasAddressRepository implements AddressRepository {
  static const texasStreet = Address(
    objectId: 101,
    sourceId: 101,
    houseNumber: 120,
    streetName: 'Texas',
    streetType: 'Street',
    fullAddress: '120 TEXAS ST',
    city: 'Riverside',
    zipCode: '92501',
    apn: '101-101-101',
    unit: '',
    addressType: '',
    numberOfUnits: 1,
    position: LatLng(33.98, -117.37),
  );

  @override
  Future<List<Address>> search(String query, {int limit = 20}) async =>
      query.toLowerCase().contains('texas') ? const [texasStreet] : const [];

  @override
  Future<List<Address>> queryViewport(
    GeoBounds bounds, {
    int limit = 2000,
  }) async => const [];
}

void main() {
  testWidgets(
    'arming Inspect spot, clicking the map opens SpotXrayPanel, filters tiers, and toggles layer',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final viewModel = buildFakeMapViewModel(
        portalDiscovery: () async => const [],
        portals: const [_cityPortal, _fedPortal],
        spotXray: _FakeSpotXray(),
        placeSearch: _FakePlaceSearch(),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(
            viewModel: viewModel,
            enableBaseMap: false,
            initialCenter: const LatLng(33.98, -117.37),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('spot-xray-tool-button')));
      await tester.pumpAndSettle();

      expect(viewModel.spotXrayMode, isTrue);
      expect(find.byKey(const Key('spot-xray-mode-pill')), findsOneWidget);

      await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(viewModel.spotXrayMode, isFalse);
      expect(find.byKey(const Key('spot-xray-panel')), findsOneWidget);
      expect(find.byKey(const Key('spot-xray-marker')), findsOneWidget);
      expect(find.text('What covers this spot'), findsOneWidget);
      expect(find.text('City Zoning'), findsOneWidget);
      expect(find.text('Flood Hazard Zone'), findsOneWidget);
      expect(find.text('MU-2'), findsOneWidget);
      expect(find.text('Check more sources'), findsOneWidget);

      // Filter by City tier.
      await tester.tap(find.byKey(const ValueKey('spot-scope-city')));
      await tester.pumpAndSettle();
      expect(find.text('City Zoning'), findsOneWidget);
      expect(find.text('Flood Hazard Zone'), findsNothing);

      // Toggle City Zoning onto the map directly from SpotXrayPanel.
      const zoningId =
          'https://city.example.gov/arcgis/rest/services|Planning/Zoning|MapServer|0';
      await tester.tap(find.byKey(const ValueKey('spot-toggle-$zoningId')));
      await tester.pumpAndSettle();
      expect(viewModel.activeOverlays.single.service.layerTitle, 'City Zoning');

      await tester.pumpWidget(const SizedBox.shrink());
      viewModel.dispose();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'coordinate and county search navigate camera or switch county via search bar',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final selectedCounties = <String>[];
      final viewModel = buildFakeMapViewModel(placeSearch: _FakePlaceSearch());
      final countySelection = CountySelection(
        activeId: 'ca_riverside',
        onSelected: (option) => selectedCounties.add(option.id),
        options: const [
          CountyOption(
            id: 'ca_riverside',
            label: 'Riverside County',
            stateName: 'California',
            extent: GeoBounds(
              west: -117.7,
              south: 33.4,
              east: -114.4,
              north: 34.1,
            ),
          ),
          CountyOption(
            id: 'tx_travis',
            label: 'Travis County',
            stateName: 'Texas',
            extent: GeoBounds(
              west: -98.2,
              south: 30.0,
              east: -97.3,
              north: 30.6,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(
            viewModel: viewModel,
            countySelection: countySelection,
            enableBaseMap: false,
            initialCenter: const LatLng(33.98, -117.37),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final searchField = find.byKey(const Key('address-search-field'));

      // Navigate to St. Louis coordinates.
      await tester.enterText(searchField, '38.6270, -90.1994');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('PLACES & COUNTIES'), findsOneWidget);
      await tester.tap(find.text('38.62700, -90.19940'));
      await tester.pumpAndSettle();

      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      expect(map.mapController!.camera.center.latitude, closeTo(38.627, 0.01));
      expect(
        map.mapController!.camera.center.longitude,
        closeTo(-90.1994, 0.01),
      );

      // Search & switch to Travis County, TX.
      await tester.enterText(searchField, 'Travis County, TX');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('place-result-county:tx_travis')));
      await tester.pumpAndSettle();
      expect(selectedCounties, ['tx_travis']);

      await tester.pumpWidget(const SizedBox.shrink());
      viewModel.dispose();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'single failed spot inspection reports failed layer instead of zero matches',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final viewModel = buildFakeMapViewModel(
        portalDiscovery: () async => const [],
        portals: const [_cityPortal],
        spotXray: _ConfigurableSpotXray(
          (point) async => SpotXrayReport(
            point: point,
            status: SpotXrayStatus.unavailable,
            sourcesChecked: 0,
            failedRequests: 1,
            hasMore: false,
            countyName: 'Example County',
          ),
        ),
        placeSearch: _FakePlaceSearch(),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(
            viewModel: viewModel,
            enableBaseMap: false,
            initialCenter: const LatLng(33.98, -117.37),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await viewModel.inspectSpot(const LatLng(33.98, -117.37));
      await tester.pumpAndSettle();

      expect(find.text('Couldn\u2019t check 1 layer'), findsOneWidget);
      expect(find.text('Couldn\u2019t check this layer.'), findsOneWidget);
      expect(find.text('1 request failed'), findsNothing);
      expect(
        find.text('No checked layers have records at this spot.'),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      viewModel.dispose();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'slow spot inspection does not hijack dismissed phone sheet or Layers sheet',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var pending = Completer<SpotXrayReport>();
      final viewModel = buildFakeMapViewModel(
        portalDiscovery: () async => const [],
        portals: const [_cityPortal],
        spotXray: _ConfigurableSpotXray((_) => pending.future),
        placeSearch: _FakePlaceSearch(),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(
            viewModel: viewModel,
            enableBaseMap: false,
            initialCenter: const LatLng(33.98, -117.37),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-map-tools')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('start-spot-xray')));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump();

      expect(find.text('What covers this spot'), findsOneWidget);

      // Switch to Layers while inspection is still in flight.
      await tester.tap(find.byKey(const Key('open-phone-layers')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Layers & imagery'), findsOneWidget);

      // Completing the slow request must not steal focus back to spot X-ray.
      pending.complete(
        SpotXrayReport(
          point: const LatLng(33.98, -117.37),
          status: SpotXrayStatus.ready,
          sourcesChecked: 1,
          failedRequests: 0,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Layers & imagery'), findsOneWidget);
      expect(find.text('What covers this spot'), findsNothing);

      // Explicitly dismissing the spot sheet keeps a late completion closed.
      pending = Completer<SpotXrayReport>();
      await tester.tap(find.byKey(const Key('open-map-tools')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('start-spot-xray')));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      await tester.pump();
      expect(find.text('What covers this spot'), findsOneWidget);

      await tester.tap(find.byTooltip('Close sheet'));
      await tester.pump();
      await tester.pump();
      pending.complete(
        SpotXrayReport(
          point: const LatLng(33.98, -117.37),
          status: SpotXrayStatus.ready,
          sourcesChecked: 1,
          failedRequests: 0,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('What covers this spot'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      viewModel.dispose();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  for (final layout in [
    (name: 'desktop', size: const Size(1400, 900), phone: false),
    (name: 'phone', size: const Size(390, 844), phone: true),
  ]) {
    testWidgets(
      'keyboard search submission selects the visually first place result on ${layout.name}',
      (tester) async {
        await tester.binding.setSurfaceSize(layout.size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final viewModel = buildFakeMapViewModel(
          addresses: _TexasAddressRepository(),
          placeSearch: _FakePlaceSearch(),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AtlasTheme.light,
            home: GisMapScreen(
              viewModel: viewModel,
              enableBaseMap: false,
              initialCenter: const LatLng(33.98, -117.37),
            ),
          ),
        );
        await tester.pumpAndSettle();

        if (layout.phone) {
          await tester.tap(find.byKey(const Key('open-phone-search')));
          await tester.pumpAndSettle();
        }

        final searchField = find.byKey(const Key('address-search-field'));
        await tester.enterText(searchField, 'Texas');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        final texasStateFinder = find.text('Texas (TX)');
        final streetFinder = find.text('120 TEXAS ST');
        expect(texasStateFinder, findsOneWidget);
        expect(streetFinder, findsOneWidget);
        expect(
          tester.getRect(texasStateFinder).top,
          lessThan(tester.getRect(streetFinder).top),
        );

        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();

        expect(viewModel.selectedAddress, isNull);
        final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
        expect(
          map.mapController!.camera.center.longitude,
          greaterThan(-110),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        viewModel.dispose();
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  }

  testWidgets(
    'phone Layers sheet keeps quick toggles and active layers above Data in this area',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const service = CatalogService(
        portal: _cityPortal,
        name: 'Planning/Zoning',
        type: 'FeatureServer',
        layerId: 0,
        layerTitle: 'City Zoning',
        themes: ['zoning & land use'],
      );
      final viewModel = buildFakeMapViewModel(
        portals: const [_cityPortal],
        scanSources: ({sourceUrl, fieldOffset = 0, topic}) async => {
          'status': 'ready',
          'layersInspected': 2,
          'findings': [
            {
              'sourceUrl':
                  'https://city.example.gov/arcgis/rest/services/Zoning/MapServer/0',
              'layer': 'Zoning',
              'title': 'Zoning',
              'publisher': 'City of Example',
              'tier': 'city',
              'themes': ['zoning & land use'],
            },
            {
              'sourceUrl':
                  'https://county.example.gov/arcgis/rest/services/Parcels/MapServer/0',
              'layer': 'Parcels',
              'title': 'Parcels',
              'publisher': 'Example County',
              'tier': 'county',
              'themes': ['parcels & assessor'],
            },
          ],
        },
      );
      viewModel.toggleOverlay(service);

      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(
            viewModel: viewModel,
            enableBaseMap: false,
            initialCenter: const LatLng(33.98, -117.37),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-phone-layers')));
      await tester.pumpAndSettle();

      final quickParcel = find.byKey(const Key('quick-parcel-chip'));
      final activeTile = find.byKey(ValueKey('active-layer-${service.id}'));
      final discoveryHeading = find.text('Data in this area');

      expect(quickParcel, findsOneWidget);
      expect(activeTile, findsOneWidget);
      expect(discoveryHeading, findsOneWidget);
      expect(
        tester.getRect(quickParcel).top,
        lessThan(tester.getRect(discoveryHeading).top),
      );
      expect(
        tester.getRect(activeTile).top,
        lessThan(tester.getRect(discoveryHeading).top),
      );
      expect(tester.getRect(activeTile).bottom, lessThanOrEqualTo(844));

      await tester.tap(find.byKey(ValueKey('hide-active-layer-${service.id}')));
      await tester.pumpAndSettle();
      expect(viewModel.isOverlayActive(service), isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      viewModel.dispose();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );
}
