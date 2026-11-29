import 'dart:async';
import 'dart:convert';

import 'package:extensions/ai.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/census_service.dart';
import 'package:riverside_atlas/data/services/county_source.dart';
import 'package:riverside_atlas/data/services/household_education.dart';
import 'package:riverside_atlas/data/services/map_assistant_tools.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/address.dart';
import 'package:riverside_atlas/ui/features/map/view_models/active_overlay.dart';
import 'package:riverside_atlas/ui/features/map/widgets/overlay_feature_inspector.dart';
import 'package:riverside_atlas/ui/features/map/map_workspace.dart';
import 'package:riverside_atlas/ui/features/map/widgets/view_discovery_panel.dart';

import 'support/fake_map_repositories.dart';

void main() {
  const first = GeoBounds(west: -118, south: 33, east: -117, north: 34);
  const second = GeoBounds(west: -91, south: 38, east: -90, north: 39);
  testWidgets(
    'a pan during discovery drops old rows and draws the exact populated sublayer',
    (tester) async {
      final slow = Completer<Map<String, Object?>>();
      var pages = 0;
      final model = buildFakeMapViewModel(
        scanSources: ({sourceUrl, fieldOffset = 0, topic}) async {
          if (++pages == 1) return slow.future;
          return {
            'layersInspected': 3,
            'findings': [
              {
                'layer': 'City parks',
                'publisher': 'City GIS',
                'sampleCount': 3,
                'sourceUrl':
                    'https://example.test/rest/services/Parks/MapServer/7',
              },
            ],
          };
        },
      );
      addTearDown(model.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: model,
              builder: (_, _) => ViewDiscoveryPanel(
                model: model,
                zoomHere: () {},
                showPlace: (_) {},
              ),
            ),
          ),
        ),
      );
      model.updateViewport(first, 13);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      model.updateViewport(second, 14);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      slow.complete({
        'findings': [
          {'layer': 'Old city'},
        ],
      });
      await tester.pumpAndSettle();
      expect(find.text('Old city'), findsNothing);
      await tester.tap(find.text('City parks'));
      await tester.pumpAndSettle();
      expect(
        model.activeOverlays.single.featureQueries.single.path,
        '/rest/services/Parks/MapServer/7/query',
      );
    },
  );

  testWidgets(
    'preview prioritizes parcels, filters all findings and switches a layer off again',
    (tester) async {
      final names = ['Zoning', 'Parks', 'Roads', 'Schools', 'Tax_parcels'];
      final model = buildFakeMapViewModel(
        scanSources: ({sourceUrl, fieldOffset = 0, topic}) async => {
          'layersInspected': 8,
          'findings': [
            for (final name in names)
              {
                'layer': name,
                'publisher': name == 'Roads' ? 'Transportation' : 'County GIS',
                'parcelOutlineCandidate': name == 'Tax_parcels',
                'sampleCount': 3,
                'sourceUrl':
                    'https://example.test/rest/services/Test/MapServer/${names.indexOf(name)}',
              },
          ],
        },
      );
      addTearDown(model.dispose);
      var zooms = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: model,
              builder: (_, _) => ListView(
                children: [
                  ViewDiscoveryPanel(
                    model: model,
                    showPlace: (_) {},
                    zoomHere: () => zooms++,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Zoom into this view'));
      expect(zooms, 1);
      model.updateViewport(first, 13);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .map((item) => (item.title! as Text).data),
        ['Tax parcels', 'Zoning', 'Schools'],
      );
      await tester.tap(find.text('View all 5 layers'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Transportation');
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsOneWidget);
      await tester.tap(find.text('Roads'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      expect(
        find.byKey(
          ValueKey('overlay-status-${model.activeOverlays.single.id}'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Roads'));
      await tester.pumpAndSettle();
      expect(model.activeOverlays, isEmpty);
      await tester.tap(find.byTooltip('Clear filter'));
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsNWidgets(5));
    },
  );

  test(
    'selecting a feature replaces a property and selecting an address replaces the feature',
    () {
      final model = buildFakeMapViewModel();
      addTearDown(model.dispose);
      const point = LatLng(38, -90);
      const address = Address(
        objectId: 42,
        sourceId: 42,
        fullAddress: '1200 Market',
        houseNumber: 1200,
        streetName: 'Market',
        streetType: 'St',
        unit: '',
        city: 'St Louis',
        zipCode: '',
        apn: 'P1',
        addressType: '',
        numberOfUnits: 0,
        position: point,
      );
      final service = CatalogService.fromDiscovery({
        'sourceUrl': 'https://example.test/rest/services/Civic/MapServer/0',
        'layer': 'Civic buildings',
      })!;
      model.toggleOverlay(service);
      model.activeOverlays.single.features = const [
        OverlayFeature(
          rings: [],
          paths: [],
          points: [point],
          attributes: {'SITEADDR': '1200 Market'},
        ),
      ];
      model.selectAddress(address);
      expect(model.identifyOverlayAt(point, tolerance: .001), isTrue);
      expect(model.identifiedOverlay, isNotNull);
      expect(model.selectedAddress, isNull);
      model.selectAddress(address);
      expect(model.selectedAddress, address);
      expect(model.identifiedOverlay, isNull);
    },
  );

  testWidgets(
    'feature inspector filters names and values locally and resets for another feature',
    (tester) async {
      Future<void> inspect(String value) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OverlayFeatureInspector(
              identified: OverlayIdentification(
                title: 'Civic buildings',
                color: Colors.green,
                feature: OverlayFeature(
                  rings: const [],
                  paths: const [],
                  points: const [],
                  attributes: {
                    'SITEADDR': value,
                    'EMPTY_FIELD': null,
                    for (var i = 1; i <= 8; i++) 'FIELD_$i': 'Value $i',
                  },
                ),
              ),
              onClose: () {},
            ),
          ),
        ),
      );
      await inspect('1200 Market');
      await tester.enterText(find.byType(TextField), 'market');
      await tester.pump();
      expect(find.text('1 of 9 fields'), findsOneWidget);
      expect(find.text('SITEADDR'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'field_5');
      await tester.pump();
      expect(find.text('Value 5'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'not a match');
      await tester.pump();
      expect(find.text('No matching fields or values.'), findsOneWidget);
      await inspect('City park');
      expect(find.text('9 populated fields'), findsOneWidget);
      expect(find.text('EMPTY_FIELD'), findsNothing);
    },
  );

  testWidgets(
    'the county comparison and AI tool read the same aggregate tract estimate',
    (tester) async {
      final client = MockClient((request) async {
        if (!request.url.path.endsWith('/query')) {
          return http.Response('{"copyrightText":"ACS 2019-2023"}', 200);
        }
        final q = request.url.queryParameters;
        expect(q['where'], contains("GEOID LIKE '06065%'"));
        expect(q['orderByFields'], 'B25013_calc_numGEBAE DESC,GEOID ASC');
        return http.Response(
          jsonEncode({
            'features': [
              {
                'attributes': {
                  'GEOID': '06065040609',
                  'NAME': 'Census Tract 406.09',
                  'B25013_calc_numGEBAE': 2617,
                  'B25013_calc_numGEBAM': 523,
                },
                'geometry': {'x': -117.63, 'y': 33.91},
              },
            ],
          }),
          200,
        );
      });
      final census = HouseholdEducationService(client);
      final model = buildFakeMapViewModel(
        loadEducation: () => census.rank('06065'),
      );
      addTearDown(model.dispose);
      LatLng? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ViewDiscoveryPanel(
              model: model,
              zoomHere: () {},
              showPlace: (point) => selected = point,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Household education'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2,617 households ± 523'), findsOneWidget);
      await tester.tap(find.text('Census Tract 406.09'));
      expect(selected, const LatLng(33.91, -117.63));
      final workspace = MapWorkspace()..attach(model, CountySources.riverside);
      addTearDown(workspace.dispose);
      final tool =
          buildMapTools(
            workspace: workspace,
            census: CensusService(client),
            education: census,
          ).whereType<AIFunction>().firstWhere(
            (t) => t.name == 'rank_householder_education',
          );
      final report = await tool.invoke(AIFunctionArguments()) as Map;
      expect(report['release'], contains('2019-2023'));
      expect(report['tracts'].single['estimatedHouseholds'], 2617);
    },
  );

  testWidgets(
    'ranks civic data above artifacts, renders explicit tier/theme badges, and triggers topic scan',
    (tester) async {
      final topicsRequested = <String?>[];
      var callCount = 0;
      final model = buildFakeMapViewModel(
        scanSources: ({sourceUrl, fieldOffset = 0, topic}) async {
          topicsRequested.add(topic);
          callCount++;
          final findings = [
            {
              'layer': 'Form_11_Test',
              'publisher': 'County GIS',
              'tier': 'countyPortal',
              'sampleCount': 2,
              'sourceUrl':
                  'https://example.test/rest/services/Internal/MapServer/0',
            },
            {
              'layer': 'County_Parcels',
              'publisher': 'County Assessor',
              'tier': 'countyPortal',
              'parcelOutlineCandidate': true,
              'geometryType': 'esriGeometryPolygon',
              'sampleCount': 5,
              'sampleLimited': true,
              'sourceUrl':
                  'https://example.test/rest/services/OpenData/MapServer/1',
            },
            {
              'layer': 'Zoning_Districts',
              'publisher': 'City Planning',
              'tier': 'city',
              'geometryType': 'esriGeometryPolygon',
              'sampleCount': 4,
              'sourceUrl':
                  'https://example.test/rest/services/Planning/MapServer/2',
            },
            {
              'layer': 'Wildfire_Hazard_Zones',
              'publisher': 'CAL FIRE',
              'tier': 'statewide',
              'geometryType': 'esriGeometryPolygon',
              'sampleCount': 3,
              'sourceUrl':
                  'https://example.test/rest/services/Hazards/MapServer/3',
            },
            {
              'layer': 'Custom_Local_Feed',
              'publisher': 'Mystery Publisher',
              'sampleCount': 1,
              'sourceUrl':
                  'https://example.test/rest/services/Custom/MapServer/4',
            },
            if (callCount > 1)
              {
                'layer': 'FEMA_Flood_Hazard',
                'publisher': 'FEMA',
                'tier': 'national',
                'geometryType': 'esriGeometryPolygon',
                'sampleCount': 5,
                'sourceUrl':
                    'https://example.test/rest/services/Flood/MapServer/5',
              },
          ];
          return {
            'county': 'Example County',
            'layersInspected': callCount > 1 ? 10 : 8,
            'hasMore': callCount == 1,
            'findings': findings,
          };
        },
      );
      addTearDown(model.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: model,
              builder: (_, _) => ListView(
                children: [
                  ViewDiscoveryPanel(
                    model: model,
                    zoomHere: () {},
                    showPlace: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      model.updateViewport(first, 13);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // Top 3 preview ranks parcels & civic layers ahead of Form_11_Test.
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .map((item) => (item.title! as Text).data),
        ['County Parcels', 'Zoning Districts', 'Wildfire Hazard Zones'],
      );
      expect(find.text('Form 11 Test'), findsNothing);

      // Explicit tier, theme and parcel outline badges are shown.
      expect(find.text('County'), findsOneWidget);
      expect(find.text('City'), findsOneWidget);
      expect(find.text('State'), findsOneWidget);
      expect(find.text('Parcel outlines'), findsOneWidget);
      expect(find.text('Zoning & land use'), findsOneWidget);
      expect(find.text('Fire & hazard'), findsOneWidget);

      // Selecting Hazards & Water (< 3 matches while hasMore == true) triggers a
      // topic-prioritized scan page and adds Federal badge.
      await tester.tap(find.byKey(const ValueKey('discovery-topic-hazards')));
      await tester.pumpAndSettle();

      expect(topicsRequested, [null, 'hazards']);
      expect(
        tester
            .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
            .map((item) => (item.title! as Text).data),
        ['FEMA Flood Hazard', 'Wildfire Hazard Zones'],
      );
      expect(find.text('Federal'), findsOneWidget);

      // Clearing topic filter and viewing all keeps un-tiered rows without
      // inventing a tier badge for them.
      await tester.tap(find.byKey(const ValueKey('discovery-topic-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View all 6 layers'));
      await tester.pumpAndSettle();
      expect(find.text('Custom Local Feed'), findsOneWidget);
      expect(find.text('Form 11 Test'), findsOneWidget);
      expect(find.text('Regional'), findsNothing);
    },
  );
}
