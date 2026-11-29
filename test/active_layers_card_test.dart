import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/data/services/layer_themes.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/repositories/gis_repositories.dart';
import 'package:riverside_atlas/ui/features/map/views/gis_map_screen.dart';

import 'support/fake_map_repositories.dart';

const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

const _portal = GisPortal(
  root: 'https://gis.example.gov/arcgis/rest/services',
  publisher: 'Example County',
  tier: PortalTier.countyPortal,
);

CatalogService _floodMapServer() => CatalogService(
  portal: _portal,
  name: 'Hazards/Flood_Map',
  type: 'MapServer',
  themes: themesOf('Hazards/Flood_Map'),
);

CatalogService _zoningFeatureSublayer() => CatalogService(
  portal: _portal,
  name: 'Planning/Zoning',
  type: 'FeatureServer',
  layerId: 0,
  layerTitle: 'Zoning Districts',
  themes: themesOf('Planning/Zoning'),
);

final class _FakeSymbologyCatalog
    implements LayerCatalogRepository, LayerLegendRepository {
  @override
  Future<List<CatalogService>> listServices(GisPortal portal) async => [
    _floodMapServer(),
  ];

  @override
  Future<Map<String, Object?>> describe(CatalogService service) async {
    if (service.id == _floodMapServer().id) {
      return {
        'fullExtent': {
          'xmin': -10050000,
          'ymin': 4655000,
          'xmax': -10030000,
          'ymax': 4675000,
          'spatialReference': {'wkid': 102100, 'latestWkid': 3857},
        },
        'layers': [
          {'id': 0, 'name': 'Flood Zones'},
        ],
      };
    }
    return {
      'drawingInfo': {
        'renderer': {
          'type': 'uniqueValue',
          'field1': 'ZONE',
          'uniqueValueInfos': [
            {
              'value': 'C1',
              'label': 'Commercial Core',
              'symbol': {
                'type': 'esriSFS',
                'style': 'esriSFSSolid',
                'color': [220, 40, 40, 255],
              },
            },
            {
              'value': 'R1',
              'label': 'Residential Low',
              'symbol': {
                'type': 'esriSFS',
                'style': 'esriSFSSolid',
                'color': [40, 140, 60, 255],
              },
            },
          ],
        },
      },
    };
  }

  @override
  Future<Map<String, Object?>> legend(CatalogService service) async => {
    'layers': [
      {
        'layerId': 0,
        'layerName': 'Flood Zones',
        'legend': [
          {'label': '100-Year Floodplain', 'imageData': _png1x1},
        ],
      },
    ],
  };

  @override
  void forget(GisPortal portal) {}
}

void main() {
  testWidgets(
    'active layers tray shows legends, reorders overlays, adjusts opacity, and zooms to Web Mercator extent',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final viewModel = buildFakeMapViewModel(
        layerCatalog: _FakeSymbologyCatalog(),
        portals: const [_portal],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(
            viewModel: viewModel,
            enableBaseMap: false,
            initialCenter: const LatLng(33.95, -117.35),
            initialBounds: const GeoBounds(
              west: -117.4,
              south: 33.9,
              east: -117.3,
              north: 34.0,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      final flood = _floodMapServer();
      final zoning = _zoningFeatureSublayer();
      viewModel.toggleOverlay(flood);
      viewModel.toggleOverlay(zoning);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      // Switch to Layers tab where ActiveLayersCard is featured prominently.
      await tester.tap(find.text('Layers'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('active-layers-card')), findsOneWidget);
      expect(find.text('2 active layers'), findsOneWidget);

      // Expand publisher /legend and drawingInfo legends in the tray.
      await tester.tap(find.byKey(ValueKey('legend-toggle-${flood.id}')));
      await tester.pumpAndSettle();
      expect(find.text('100-Year Floodplain'), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('legend-toggle-${zoning.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Commercial Core'), findsOneWidget);
      expect(find.text('Residential Low'), findsOneWidget);

      // Reorder: move Flood Map (initially underneath) above Zoning Districts.
      expect(
        viewModel.activeOverlays.map((o) => o.id).toList(),
        [flood.id, zoning.id],
      );
      final floodCardFinder = find.byKey(
        ValueKey('active-overlay-card-${flood.id}'),
      );
      final zoningCardFinder = find.byKey(
        ValueKey('active-overlay-card-${zoning.id}'),
      );
      expect(
        tester.getTopLeft(zoningCardFinder).dy,
        lessThan(tester.getTopLeft(floodCardFinder).dy),
      );

      await tester.tap(find.byKey(ValueKey('move-overlay-up-${flood.id}')));
      await tester.pumpAndSettle();

      expect(
        viewModel.activeOverlays.map((o) => o.id).toList(),
        [zoning.id, flood.id],
      );
      expect(
        tester.getTopLeft(floodCardFinder).dy,
        lessThan(tester.getTopLeft(zoningCardFinder).dy),
      );

      // Adjust opacity via slider inside Flood Map card.
      final floodSlider = find.descendant(
        of: floodCardFinder,
        matching: find.byType(Slider),
      );
      await tester.drag(floodSlider, const Offset(-40, 0));
      await tester.pumpAndSettle();
      expect(viewModel.activeOverlays.last.opacity, lessThan(0.75));

      // Open Map legend menu and check publisher classes render inside MenuAnchor.
      await tester.tap(find.byTooltip('Map legend'));
      await tester.pumpAndSettle();
      expect(find.text('Map legend'), findsOneWidget);
      expect(find.text('100-Year Floodplain'), findsWidgets);
      expect(find.text('Commercial Core'), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Zoom to Flood Map's Web Mercator fullExtent (-90.2 lon, 38.6 lat).
      await tester.tap(find.byKey(ValueKey('zoom-overlay-${flood.id}')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      expect(map.mapController!.camera.center.longitude, greaterThan(-95.0));

      await tester.pumpWidget(const SizedBox.shrink());
      viewModel.dispose();
      await tester.pump(const Duration(milliseconds: 300));
    },
  );
}
