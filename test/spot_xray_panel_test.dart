import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/app/theme.dart';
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
}
