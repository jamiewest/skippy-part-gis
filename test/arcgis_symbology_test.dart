import 'package:checks/checks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverside_atlas/data/services/arcgis_symbology.dart';
import 'package:riverside_atlas/domain/models/overlay_symbology.dart';

const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

void main() {
  group('parseArcGisSymbol', () {
    test('caps solid fill opacity while keeping outline visible', () {
      final symbol = parseArcGisSymbol({
        'type': 'esriSFS',
        'style': 'esriSFSSolid',
        'color': [255, 0, 0, 255],
        'outline': {
          'type': 'esriSLS',
          'style': 'esriSLSDash',
          'color': [120, 0, 0, 255],
          'width': 2.0,
        },
      });

      check(symbol).isNotNull();
      check(symbol!.kind).equals(OverlaySymbolKind.fill);
      check(symbol.fillColor!.a).isLessOrEqual(0.51);
      check(symbol.strokeColor).isNotNull();
      check(symbol.dashed).isTrue();
      check(symbol.strokeWidth).equals(2.0);
    });

    test('handles hollow fill, hatch fill, and null outline', () {
      final hollow = parseArcGisSymbol({
        'type': 'esriSFS',
        'style': 'esriSFSHollow',
        'color': [0, 0, 0, 0],
        'outline': {
          'type': 'esriSLS',
          'style': 'esriSLSSolid',
          'color': [0, 128, 255, 255],
          'width': 1.5,
        },
      });
      check(hollow).isNotNull();
      check(hollow!.fillColor).isNull();
      check(hollow.strokeColor).isNotNull();

      final hatchNoOutline = parseArcGisSymbol({
        'type': 'esriSFS',
        'style': 'esriSFSDiagonalCross',
        'color': [255, 128, 0, 200],
        'outline': {'type': 'esriSLS', 'style': 'esriSLSNull'},
      });
      check(hatchNoOutline).isNotNull();
      check(hatchNoOutline!.fillColor!.a).isLessOrEqual(0.45);
      check(hatchNoOutline.strokeColor).isNull();
      check(hatchNoOutline.strokeWidth).equals(0.0);
    });

    test('parses esriSLS and clamps stroke width', () {
      final line = parseArcGisSymbol({
        'type': 'esriSLS',
        'style': 'esriSLSDashDot',
        'color': [0, 90, 180, 255],
        'width': 15.0,
      });
      check(line).isNotNull();
      check(line!.kind).equals(OverlaySymbolKind.line);
      check(line.strokeWidth).equals(8.0);
      check(line.dashed).isTrue();

      check(
        parseArcGisSymbol({
          'type': 'esriSLS',
          'style': 'esriSLSNull',
          'color': [0, 0, 0, 255],
          'width': 2.0,
        }),
      ).isNull();
    });

    test('parses esriSMS and decodes or rejects esriPMS bytes', () {
      final marker = parseArcGisSymbol({
        'type': 'esriSMS',
        'style': 'esriSMSCircle',
        'color': [34, 139, 34, 255],
        'size': 12,
        'outline': {
          'type': 'esriSLS',
          'style': 'esriSLSSolid',
          'color': [255, 255, 255, 255],
          'width': 1,
        },
      });
      check(marker).isNotNull();
      check(marker!.kind).equals(OverlaySymbolKind.marker);
      check(marker.pointRadius).equals(6.0);
      check(marker.strokeColor).isNotNull();

      final validPms = parseArcGisSymbol({
        'type': 'esriPMS',
        'imageData': _png1x1,
        'width': 15,
        'height': 15,
      });
      check(validPms).isNotNull();
      check(validPms!.imageBytes).isNotNull();

      final invalidPms = parseArcGisSymbol({
        'type': 'esriPMS',
        'imageData': 'not-valid-base64!!!',
      });
      check(invalidPms).isNull();
    });
  });

  group('parseArcGisRenderer', () {
    test('parses simple renderer with drawingInfo transparency', () {
      final renderer = parseArcGisRenderer({
        'transparency': 50,
        'renderer': {
          'type': 'simple',
          'label': 'Floodway',
          'symbol': {
            'type': 'esriSLS',
            'style': 'esriSLSSolid',
            'color': [0, 0, 255, 255],
            'width': 3,
          },
        },
      });

      check(renderer).isA<SimpleOverlayRenderer>();
      final sym = renderer!.symbolFor(const {});
      check(sym!.strokeColor!.a).isCloseTo(0.5, 0.05);
      check(renderer.legendItems.single.label).equals('Floodway');
      check(renderer.primaryBadgeColor).isNotNull();
    });

    test(
      'parses uniqueValue infos and groups with case-insensitive matching',
      () {
        final renderer = parseArcGisRenderer({
          'renderer': {
            'type': 'uniqueValue',
            'field1': 'ZONE',
            'field2': 'SUB',
            'fieldDelimiter': '|',
            'useDefaultSymbol': false,
            'defaultSymbol': {
              'type': 'esriSFS',
              'style': 'esriSFSSolid',
              'color': [128, 128, 128, 255],
            },
            'uniqueValueInfos': [
              {
                'value': 'R1|A',
                'label': 'Single Family',
                'symbol': {
                  'type': 'esriSFS',
                  'style': 'esriSFSSolid',
                  'color': [255, 230, 100, 255],
                },
              },
              {
                'value': 'R1|B',
                'label': 'Single Family',
                'symbol': {
                  'type': 'esriSFS',
                  'style': 'esriSFSSolid',
                  'color': [255, 230, 100, 255],
                },
              },
            ],
            'uniqueValueGroups': [
              {
                'classes': [
                  {
                    'label': 'Commercial',
                    'values': [
                      ['C1', 'Main'],
                    ],
                    'symbol': {
                      'type': 'esriSFS',
                      'style': 'esriSFSSolid',
                      'color': [220, 40, 40, 255],
                    },
                  },
                ],
              },
            ],
          },
        });

        check(renderer).isA<UniqueValueOverlayRenderer>();
        check(renderer!.primaryBadgeColor).isNull();
        // R1|A and R1|B share identical label and badgeColor -> deduplicated.
        check(renderer.legendItems.map((i) => i.label).toList()).deepEquals([
          'Single Family',
          'Commercial',
        ]);
        final r1 = renderer.symbolFor(const {'zone': 'r1', 'sub': 'a'});
        check(r1!.badgeColor).equals(const Color.fromRGBO(255, 230, 100, 1));
        final comm = renderer.symbolFor(const {'ZONE': 'C1', 'SUB': 'Main'});
        check(comm!.badgeColor).equals(const Color.fromRGBO(220, 40, 40, 1));
        // useDefaultSymbol is false, so unmatched attributes get null.
        check(renderer.symbolFor(const {'ZONE': 'OTHER', 'SUB': ''})).isNull();
      },
    );

    test(
      'parses classBreaks with field normalization and rejects unsupported types',
      () {
        final renderer = parseArcGisRenderer({
          'type': 'classBreaks',
          'field': 'COUNT',
          'normalizationType': 'esriNormalizeByField',
          'normalizationField': 'AREA',
          'minValue': 0,
          'classBreakInfos': [
            {
              'classMinValue': 10,
              'classMaxValue': 100,
              'label': 'High',
              'symbol': {
                'type': 'esriSFS',
                'style': 'esriSFSSolid',
                'color': [180, 0, 0, 255],
              },
            },
            {
              'classMaxValue': 10,
              'label': 'Low',
              'symbol': {
                'type': 'esriSFS',
                'style': 'esriSFSSolid',
                'color': [0, 180, 0, 255],
              },
            },
          ],
        });

        check(renderer).isA<ClassBreaksOverlayRenderer>();
        check(renderer!.legendItems.map((i) => i.label).toList()).deepEquals([
          'Low',
          'High',
        ]);
        final low = renderer.symbolFor(const {'COUNT': 10, 'AREA': 2}); // 5
        check(low!.badgeColor).equals(const Color.fromRGBO(0, 180, 0, 1));
        final high = renderer.symbolFor(const {'COUNT': 50, 'AREA': 2}); // 25
        check(high!.badgeColor).equals(const Color.fromRGBO(180, 0, 0, 1));

        final unsupported = parseArcGisRenderer({
          'type': 'classBreaks',
          'field': 'COUNT',
          'normalizationType': 'esriNormalizeByPercentOfTotal',
          'classBreakInfos': [
            {
              'classMaxValue': 100,
              'symbol': {
                'type': 'esriSFS',
                'style': 'esriSFSSolid',
                'color': [100, 100, 100, 255],
              },
            },
          ],
        });
        check(unsupported).isNull();
      },
    );
  });

  group('parseArcGisLegend', () {
    test('filters by layerId, decodes swatches, and deduplicates', () {
      final json = {
        'layers': [
          {
            'layerId': 0,
            'layerName': 'Flood Zone',
            'legend': [
              {'label': '', 'imageData': _png1x1},
            ],
          },
          {
            'layerId': 1,
            'layerName': 'Streams',
            'legend': [
              {'label': 'Perennial', 'imageData': _png1x1},
              {'label': 'Perennial', 'imageData': _png1x1},
            ],
          },
        ],
      };

      final all = parseArcGisLegend(json);
      check(all.map((i) => i.label).toList()).deepEquals([
        'Flood Zone',
        'Perennial',
      ]);
      check(all.first.symbol.kind).equals(OverlaySymbolKind.image);
      check(all.first.symbol.imageBytes).isNotNull();

      final filtered = parseArcGisLegend(json, layerId: 1);
      check(filtered.map((i) => i.label).toList()).deepEquals(['Perennial']);
    });
  });

  group('parseArcGisExtent', () {
    test('reads WGS84, converts Web Mercator, and rejects unsupported/bogus', () {
      final wgs = parseArcGisExtent({
        'xmin': -117.5,
        'ymin': 33.8,
        'xmax': -117.2,
        'ymax': 34.1,
        'spatialReference': {'wkid': 4326},
      });
      check(wgs).isNotNull();
      check(wgs!.west).equals(-117.5);
      check(wgs.north).equals(34.1);

      final mercator = parseArcGisExtent({
        'xmin': -13070000,
        'ymin': 4010000,
        'xmax': -13050000,
        'ymax': 4030000,
        'spatialReference': {'wkid': 102100, 'latestWkid': 3857},
      });
      check(mercator).isNotNull();
      check(mercator!.west).isCloseTo(-117.41, 0.05);
      check(mercator.south).isCloseTo(33.87, 0.05);

      // State Plane feet (EPSG:2230) is rejected.
      check(
        parseArcGisExtent({
          'xmin': 6200000,
          'ymin': 2200000,
          'xmax': 6300000,
          'ymax': 2300000,
          'spatialReference': {'wkid': 2230},
        }),
      ).isNull();

      // Null Island & full-world placeholders are rejected.
      check(
        parseArcGisExtent({'xmin': 0, 'ymin': 0, 'xmax': 0, 'ymax': 0}),
      ).isNull();
      check(
        parseArcGisExtent({
          'xmin': -180,
          'ymin': -85,
          'xmax': 180,
          'ymax': 85,
          'spatialReference': {'wkid': 4326},
        }),
      ).isNull();
    });
  });
}
