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
        scanSources: ({sourceUrl, fieldOffset = 0}) async {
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
              builder: (_, _) =>
                  ViewDiscoveryPanel(model: model, showPlace: (_) {}),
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
      await tester.tap(find.text('Data in this area'));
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
              showPlace: (point) => selected = point,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Household education'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2617 households ± 523'), findsOneWidget);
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
}
