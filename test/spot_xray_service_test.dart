import 'dart:convert';

import 'package:checks/checks.dart';
import 'package:extensions/ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/census_service.dart';
import 'package:riverside_atlas/data/services/county_source.dart';
import 'package:riverside_atlas/data/services/map_assistant_tools.dart';
import 'package:riverside_atlas/data/services/spot_xray_service.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/models/spot_xray.dart';
import 'package:riverside_atlas/ui/features/map/map_workspace.dart';

import 'support/fake_map_repositories.dart';

const _point = LatLng(33.9806, -117.3755);

const _cityPortal = GisPortal(
  root: 'https://city.example.gov/arcgis/rest/services',
  publisher: 'City of Example',
  tier: PortalTier.city,
);

const _countyPortal = GisPortal(
  root: 'https://county.example.gov/arcgis/rest/services',
  publisher: 'Example County',
  tier: PortalTier.countyPortal,
);

const _statePortal = GisPortal(
  root: 'https://state.example.gov/arcgis/rest/services',
  publisher: 'California Agencies',
  tier: PortalTier.statewide,
);

const _fedPortal = GisPortal(
  root: 'https://fed.example.gov/arcgis/rest/services',
  publisher: 'FEMA',
  tier: PortalTier.national,
);

void main() {
  group('SpotXrayService', () {
    test(
      'queries MapServer /identify and FeatureServer /query while filtering owner & system fields',
      () async {
        final client = MockClient((request) async {
          final url = request.url.toString();
          if (url == '${_cityPortal.root}?f=json') {
            return http.Response(
              jsonEncode({
                'services': [
                  {'name': 'Planning/Zoning', 'type': 'MapServer'},
                ],
              }),
              200,
            );
          }
          if (url.startsWith('${_cityPortal.root}/Planning/Zoning/MapServer/identify')) {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'layerId': 2,
                    'layerName': 'Zoning_Districts',
                    'geometryType': 'esriGeometryPolygon',
                    'attributes': {
                      'OBJECTID': 44,
                      'Shape_Area': 1234.5,
                      'OWNER_NAME': 'SECRET HOMEOWNER',
                      'MAIL_NAME': 'SECRET MAILING',
                      'ZONE_CODE': 'R-1-7000',
                      'DESCRIPTION': 'Single Family Residential',
                    },
                  },
                ],
              }),
              200,
            );
          }
          if (url == '${_countyPortal.root}?f=json') {
            return http.Response(
              jsonEncode({
                'services': [
                  {'name': 'Hazards/Flood_Zones', 'type': 'FeatureServer'},
                ],
              }),
              200,
            );
          }
          if (url == '${_countyPortal.root}/Hazards/Flood_Zones/FeatureServer?f=json') {
            return http.Response(
              jsonEncode({
                'layers': [
                  {'id': 0, 'name': 'FEMA_100Yr'},
                ],
              }),
              200,
            );
          }
          if (url.contains('/Hazards/Flood_Zones/FeatureServer/0/query')) {
            return http.Response(
              jsonEncode({
                'geometryType': 'esriGeometryPolygon',
                'features': [
                  {
                    'attributes': {
                      'FID': 9,
                      'ASSESSEE': 'SECRET ASSESSEE',
                      'FLD_ZONE': 'AE',
                      'SFHA_TF': 'T',
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode(const {'results': []}), 200);
        });

        final service = SpotXrayService(client, pageSize: 12);
        final report = await service.inspectSpot(
          point: _point,
          portals: const [_cityPortal, _countyPortal],
          countyName: 'Example County',
        );

        check(report.status).equals(SpotXrayStatus.ready);
        check(report.failedRequests).equals(0);
        check(report.hits.length).equals(2);

        final zoningHit = report.hits.firstWhere(
          (h) => h.service.layerTitle == 'Zoning_Districts',
        );
        check(zoningHit.service.layerId).equals(2);
        check(zoningHit.service.queryable).isFalse();
        check(zoningHit.service.render).equals(OverlayRender.exportImage);
        check(zoningHit.populatedFieldNames).deepEquals([
          'ZONE_CODE',
          'DESCRIPTION',
        ]);
        check(zoningHit.previewFields).deepEquals([
          (field: 'ZONE_CODE', value: 'R-1-7000'),
          (field: 'DESCRIPTION', value: 'Single Family Residential'),
        ]);

        final floodHit = report.hits.firstWhere(
          (h) => h.service.layerTitle == 'FEMA_100Yr',
        );
        check(floodHit.populatedFieldNames).deepEquals(['FLD_ZONE', 'SFHA_TF']);

        // Assistant JSON never exposes preview values or owner field names.
        final assistantText = jsonEncode(report.toAssistantJson());
        check(assistantText).not((it) => it.contains('SECRET HOMEOWNER'));
        check(assistantText).not((it) => it.contains('SECRET MAILING'));
        check(assistantText).not((it) => it.contains('SECRET ASSESSEE'));
        check(assistantText).not((it) => it.contains('R-1-7000'));
        check(assistantText).contains('ZONE_CODE');
      },
    );

    test(
      'fairly samples multiple tiers on page 1 and supports continuePrevious',
      () async {
        final client = MockClient((request) async {
          final url = request.url.toString();
          for (final portal in [
            _cityPortal,
            _countyPortal,
            _statePortal,
            _fedPortal,
          ]) {
            if (url == '${portal.root}?f=json') {
              return http.Response(
                jsonEncode({
                  'services': [
                    {'name': 'Layer_A', 'type': 'MapServer'},
                    {'name': 'Layer_B', 'type': 'MapServer'},
                  ],
                }),
                200,
              );
            }
          }
          if (url.contains('/identify')) {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'layerId': 0,
                    'layerName': Uri.parse(url).pathSegments[3],
                    'geometryType': 'esriGeometryPolygon',
                    'attributes': {'STATUS': 'ACTIVE'},
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        final service = SpotXrayService(client, pageSize: 4);
        final page1 = await service.inspectSpot(
          point: _point,
          portals: const [_cityPortal, _countyPortal, _statePortal, _fedPortal],
        );

        check(page1.status).equals(SpotXrayStatus.partial);
        check(page1.hasMore).isTrue();
        // Page 1 checked one layer per tier across all 4 portals!
        check(page1.hits.map((h) => h.service.portal.tier).toSet()).unorderedEquals([
          PortalTier.city,
          PortalTier.countyPortal,
          PortalTier.statewide,
          PortalTier.national,
        ]);

        final page2 = await service.inspectSpot(
          point: _point,
          portals: const [_cityPortal, _countyPortal, _statePortal, _fedPortal],
          continuePrevious: true,
        );
        check(page2.status).equals(SpotXrayStatus.ready);
        check(page2.hasMore).isFalse();
        check(page2.hits.length).equals(8);
      },
    );

    test('distinguishes failed requests from empty results', () async {
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url == '${_cityPortal.root}?f=json') {
          return http.Response(
            jsonEncode({
              'services': [
                {'name': 'EmptyLayer', 'type': 'MapServer'},
                {'name': 'BrokenLayer', 'type': 'MapServer'},
              ],
            }),
            200,
          );
        }
        if (url.contains('EmptyLayer/MapServer/identify')) {
          return http.Response(jsonEncode({'results': <Object>[]}), 200);
        }
        if (url.contains('BrokenLayer/MapServer/identify')) {
          return http.Response('Internal Server Error', 500);
        }
        return http.Response('{}', 404);
      });

      final service = SpotXrayService(client, pageSize: 8);
      final report = await service.inspectSpot(
        point: _point,
        portals: const [_cityPortal],
      );

      check(report.hits).isEmpty();
      check(report.sourcesChecked).equals(1);
      check(report.failedRequests).equals(1);
      check(report.status).equals(SpotXrayStatus.ready);
    });

    test('marks single HTTP 503 layer as unavailable with 0 checked', () async {
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url == '${_cityPortal.root}?f=json') {
          return http.Response(
            jsonEncode({
              'services': [
                {'name': 'Zoning', 'type': 'MapServer'},
              ],
            }),
            200,
          );
        }
        if (url.contains('Zoning/MapServer/identify')) {
          return http.Response('Service Unavailable', 503);
        }
        return http.Response('{}', 404);
      });

      final service = SpotXrayService(client, pageSize: 8);
      final report = await service.inspectSpot(
        point: _point,
        portals: const [_cityPortal],
      );

      check(report.hits).isEmpty();
      check(report.sourcesChecked).equals(0);
      check(report.failedRequests).equals(1);
      check(report.status).equals(SpotXrayStatus.unavailable);
      check(report.toAssistantJson()['sourcesChecked']).equals(0);
    });
  });

  group('inspect_spot_layers assistant tool', () {
    test('returns allowlisted schema without feature or owner values', () async {
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url == '${_countyPortal.root}?f=json') {
          return http.Response(
            jsonEncode({
              'services': [
                {'name': 'Parcels', 'type': 'MapServer'},
              ],
            }),
            200,
          );
        }
        if (url.contains('/identify')) {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'layerId': 0,
                  'layerName': 'Tax_Parcels',
                  'geometryType': 'esriGeometryPolygon',
                  'attributes': {
                    'APN': '123-456-789',
                    'OWNERNAME': 'PRIVATE-CITIZEN-DO-NOT-LEAK',
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode(const {'results': []}), 200);
      });

      final model = buildFakeMapViewModel(
        portals: const [_countyPortal],
        portalDiscovery: () async => const [],
        spotXray: SpotXrayService(client, pageSize: 8),
      );
      final workspace = MapWorkspace()..attach(model, CountySources.riverside);
      addTearDown(model.dispose);
      addTearDown(workspace.dispose);

      final tools = buildMapTools(
        workspace: workspace,
        census: CensusService(MockClient((_) async => http.Response('{}', 200))),
      );
      final tool = tools
          .whereType<AIFunction>()
          .firstWhere((t) => t.name == 'inspect_spot_layers');

      final bad = await tool.invoke(
        AIFunctionArguments()..addAll({'latitude': 999.0, 'longitude': -117.0}),
      ) as Map;
      check(bad['status']).equals('invalid');

      final raw = await tool.invoke(
        AIFunctionArguments()
          ..addAll({'latitude': 33.98, 'longitude': -117.37}),
      ) as Map;
      check(raw['status']).equals('ready');
      final encoded = jsonEncode(raw);
      check(encoded).contains('Tax Parcels');
      check(encoded).contains('APN');
      check(encoded).not((it) => it.contains('123-456-789'));
      check(encoded).not((it) => it.contains('PRIVATE-CITIZEN-DO-NOT-LEAK'));
    });
  });
}
