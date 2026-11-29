import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/layer_themes.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/repositories/gis_repositories.dart';
import 'package:riverside_atlas/ui/features/map/view_models/active_overlay.dart';
import 'package:riverside_atlas/ui/features/map/view_models/gis_map_view_model.dart';
import 'package:riverside_atlas/ui/features/map/widgets/layer_catalog_sheet.dart';

import 'support/fake_map_repositories.dart';

const _countyPortal = GisPortal(
  root: 'https://gis.example.gov/arcgis/rest/services',
  publisher: 'Example County',
  tier: PortalTier.countyPortal,
);

const _statewidePortal = GisPortal(
  root: 'https://services.gis.ca.gov/arcgis/rest/services',
  publisher: 'California State Geoportal',
  tier: PortalTier.statewide,
);

final class _FakeCatalog implements LayerCatalogRepository {
  _FakeCatalog({this.fails = false});

  final bool fails;
  final List<String> opened = [];

  @override
  Future<List<CatalogService>> listServices(GisPortal portal) async {
    opened.add(portal.root);
    if (fails) {
      throw Exception('unreachable');
    }
    return [
      CatalogService(
        portal: portal,
        name: 'OpenData/Assessor_Parcels',
        type: 'MapServer',
        themes: const ['parcels & assessor'],
      ),
      CatalogService(
        portal: portal,
        name: 'TLMA/FLOOD_ZONES',
        type: 'MapServer',
        themes: const ['flood & water'],
      ),
    ];
  }

  @override
  Future<Map<String, Object?>> describe(CatalogService service) async => {
    'layers': [
      {'id': 0, 'name': 'Layer'},
    ],
  };

  @override
  void forget(GisPortal portal) {}
}

/// A catalogue listing exactly the services given for each root.
final class _ListedCatalog implements LayerCatalogRepository {
  _ListedCatalog(this.listing);

  final Map<String, List<(String, String)>> listing;
  final List<String> opened = [];

  @override
  Future<List<CatalogService>> listServices(GisPortal portal) async {
    opened.add(portal.root);
    return [
      for (final (name, type)
          in listing[portal.root] ?? const <(String, String)>[])
        CatalogService(
          portal: portal,
          name: name,
          type: type,
          themes: const [],
        ),
    ];
  }

  @override
  Future<Map<String, Object?>> describe(CatalogService service) async => {
    'layers': [
      {'id': 0, 'name': 'Layer'},
    ],
  };

  @override
  void forget(GisPortal portal) {}
}

/// Overlay features held back until the test lets them through.
final class _GatedFeatures implements OverlayFeatureRepository {
  final Completer<void> gate = Completer<void>();

  @override
  Future<List<OverlayFeature>> queryViewport(
    Uri layerQuery,
    GeoBounds bounds, {
    int limit = 1200,
  }) async {
    await gate.future;
    return const [
      OverlayFeature(
        rings: [],
        paths: [],
        points: [LatLng(33.85, -117.5)],
        attributes: {},
      ),
      OverlayFeature(
        rings: [],
        paths: [],
        points: [LatLng(33.86, -117.5)],
        attributes: {},
      ),
    ];
  }
}

const _hosted = GisPortal(
  root: 'https://services1.arcgis.com/pWmBUdSlVpXStHU6/arcgis/rest/services',
  publisher: 'Riverside County',
  tier: PortalTier.countyPortal,
  serviceCount: 1370,
);

const _mapping = GisPortal(
  root: 'https://gis.countyofriverside.us/arcgis_mapping/rest/services',
  publisher: 'Riverside County',
  tier: PortalTier.countyPortal,
  serviceCount: 66,
);

const _mirrorA = GisPortal(
  root: 'https://gis1.countyofriverside.us/arcgis/rest/services',
  publisher: 'Riverside County',
  tier: PortalTier.countyPortal,
  serviceCount: 48,
);

const _mirrorB = GisPortal(
  root: 'https://gis.countyofriverside.us/arcgis/rest/services',
  publisher: 'Riverside County',
  tier: PortalTier.countyPortal,
  serviceCount: 41,
);

const _vectorTiles = GisPortal(
  root:
      'https://vectortileservices1.arcgis.com/pWmBUdSlVpXStHU6/arcgis/rest/services',
  publisher: 'Riverside County',
  tier: PortalTier.countyPortal,
);

GisMapViewModel _viewModel({
  required LayerCatalogRepository catalog,
  List<GisPortal> portals = const [_countyPortal, _statewidePortal],
  bool snapshotAvailable = false,
}) {
  return buildFakeMapViewModel(
    layerCatalog: catalog,
    portals: portals,
    snapshotAvailable: snapshotAvailable,
  );
}

Future<void> _pump(WidgetTester tester, GisMapViewModel viewModel) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: LayerCatalogSheet(viewModel: viewModel)),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('manual rejection is readable above the catalogue', (
    tester,
  ) async {
    final viewModel = buildFakeMapViewModel(
      layerCatalog: _FakeCatalog(),
      portals: const [_countyPortal],
      selectParcelSource: (_) async =>
          throw StateError('Subdivision has no parcel-number field'),
    );
    addTearDown(viewModel.dispose);
    await _pump(tester, viewModel);
    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use as parcel source'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Subdivision has no parcel-number field'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Published layers'), findsOneWidget);
  });

  testWidgets('lists the first portal grouped by theme', (tester) async {
    final catalog = _FakeCatalog();
    final viewModel = _viewModel(catalog: catalog);
    addTearDown(viewModel.dispose);

    await _pump(tester, viewModel);

    expect(find.text('parcels & assessor'), findsOneWidget);
    expect(find.text('flood & water'), findsOneWidget);
    expect(catalog.opened, [_countyPortal.root]);
  });

  testWidgets('does not read a catalogue until it is opened', (tester) async {
    final catalog = _FakeCatalog();
    final viewModel = _viewModel(catalog: catalog);
    addTearDown(viewModel.dispose);

    await _pump(tester, viewModel);

    expect(catalog.opened, isNot(contains(_statewidePortal.root)));

    // State sources sit behind their own scope; choosing it opens the first.
    await tester.tap(find.text('State (1)'));
    await tester.pump();
    await tester.pump();

    expect(find.text('California State Geoportal'), findsOneWidget);
    expect(catalog.opened, contains(_statewidePortal.root));
  });

  testWidgets('switching a layer on makes it an active overlay', (
    tester,
  ) async {
    final viewModel = _viewModel(catalog: _FakeCatalog());
    addTearDown(viewModel.dispose);
    await _pump(tester, viewModel);

    await tester.tap(find.text('Assessor Parcels'));
    await tester.pump();

    expect(viewModel.activeOverlays, hasLength(1));
    expect(viewModel.activeOverlays.single.service.title, 'Assessor Parcels');
    expect(find.text('1 layer on'), findsOneWidget);
  });

  testWidgets('opening the sheet does not rebuild listeners mid-build', (
    tester,
  ) async {
    // The map screen listens to the same view model and is already built when
    // the sheet is pushed. Reading the first catalogue from initState would
    // mark that listener dirty during the sheet's own mount, which the
    // framework rejects — this is the crash behind "Browse published layers".
    final viewModel = _viewModel(catalog: _FakeCatalog());
    addTearDown(viewModel.dispose);
    var showSheet = false;
    late StateSetter setOuterState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: viewModel,
            builder: (context, _) => StatefulBuilder(
              builder: (context, setState) {
                setOuterState = setState;
                return showSheet
                    ? LayerCatalogSheet(viewModel: viewModel)
                    : const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );

    setOuterState(() => showSheet = true);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('parcels & assessor'), findsOneWidget);
  });

  testWidgets('a city chip appears when the map moves over the city', (
    tester,
  ) async {
    const city = CityPortals(
      name: 'Example City',
      bounds: GeoBounds(west: -117.6, south: 33.8, east: -117.4, north: 33.9),
      portals: [
        GisPortal(
          root: 'https://services.arcgis.com/example/arcgis/rest/services',
          publisher: 'City of Example',
          tier: PortalTier.city,
        ),
      ],
    );
    final viewModel = buildFakeMapViewModel(
      layerCatalog: _FakeCatalog(),
      portals: const [_countyPortal, _statewidePortal],
      cities: const [city],
    );
    addTearDown(viewModel.dispose);
    await _pump(tester, viewModel);

    expect(find.text('City of Example'), findsNothing);

    viewModel.updateViewport(
      const GeoBounds(west: -117.55, south: 33.83, east: -117.45, north: 33.87),
      13,
    );
    // City availability is recomputed on the debounced viewport path, so the
    // chip appears only once that timer has fired.
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('City of Example'), findsOneWidget);
  });

  testWidgets('search narrows across every theme', (tester) async {
    final viewModel = _viewModel(catalog: _FakeCatalog());
    addTearDown(viewModel.dispose);
    await _pump(tester, viewModel);

    await tester.enterText(find.byType(TextField), 'flood');
    await tester.pumpAndSettle();

    expect(find.text('FLOOD ZONES'), findsOneWidget);
    expect(find.text('Assessor Parcels'), findsNothing);
  });

  testWidgets('names the catalogue that failed rather than showing nothing', (
    tester,
  ) async {
    final viewModel = _viewModel(catalog: _FakeCatalog(fails: true));
    addTearDown(viewModel.dispose);

    await _pump(tester, viewModel);
    await tester.pump();

    expect(
      find.textContaining('gis.example.gov catalogue could not be read'),
      findsOneWidget,
    );
  });

  testWidgets('says so when a county has no catalogue at all', (tester) async {
    final viewModel = _viewModel(catalog: _FakeCatalog(), portals: const []);
    addTearDown(viewModel.dispose);

    await _pump(tester, viewModel);

    expect(find.textContaining('No public map catalogue'), findsOneWidget);
  });

  test(
    'an overlay resolves its sub-layer query endpoints when switched on',
    () async {
      final viewModel = _viewModel(catalog: _FakeCatalog());
      addTearDown(viewModel.dispose);
      await viewModel.openPortal(_countyPortal);

      final feature = viewModel
          .servicesIn(_countyPortal)
          .map(
            (service) => CatalogService(
              portal: service.portal,
              name: service.name,
              type: 'FeatureServer',
              themes: service.themes,
            ),
          )
          .first;
      viewModel.toggleOverlay(feature);
      await Future<void>.delayed(Duration.zero);

      expect(
        viewModel.activeOverlays.single.featureQueries.single.toString(),
        endsWith('/FeatureServer/0/query'),
      );
    },
  );

  test('geo bounds still frame the county after overlays load', () {
    final viewModel = _viewModel(catalog: _FakeCatalog());
    addTearDown(viewModel.dispose);

    expect(viewModel.countyExtent, isA<GeoBounds>());
  });

  testWidgets('offline mode offers no layer to switch on', (tester) async {
    final viewModel = _viewModel(
      catalog: _FakeCatalog(),
      snapshotAvailable: true,
    );
    addTearDown(viewModel.dispose);
    await viewModel.initialize();
    await viewModel.setMode(DataMode.offline);

    await _pump(tester, viewModel);
    await tester.pump();

    expect(viewModel.overlaysAvailable, isFalse);
    expect(find.textContaining('Unavailable offline'), findsOneWidget);
    final tile = tester.widget<CheckboxListTile>(
      find.widgetWithText(CheckboxListTile, 'Assessor Parcels'),
    );
    expect(tile.onChanged, isNull);
  });

  group('one publisher on several servers', () {
    final catalog = _ListedCatalog({
      _hosted.root: [('Alpha', 'FeatureServer')],
      _mapping.root: [('Folder/Beta', 'MapServer')],
      _mirrorA.root: [('Gamma', 'MapServer')],
      _mirrorB.root: [('Gamma', 'MapServer'), ('Delta', 'MapServer')],
    });

    test('is one group, without the root the inventory counted empty', () {
      final viewModel = buildFakeMapViewModel(
        layerCatalog: catalog,
        portals: const [_hosted, _mapping, _mirrorA, _mirrorB, _vectorTiles],
      );
      addTearDown(viewModel.dispose);

      final groups = viewModel.portalGroups;

      expect(groups, hasLength(1));
      expect(groups.single.publisher, 'Riverside County');
      expect(groups.single.portals, const [
        _hosted,
        _mapping,
        _mirrorA,
        _mirrorB,
      ]);
    });

    test('a partner sharing the name stays a separate source', () {
      const partner = GisPortal(
        root: 'https://services9.arcgis.com/other/arcgis/rest/services',
        publisher: 'Riverside County',
        tier: PortalTier.partner,
        origin: PortalOrigin.discovered,
      );
      final viewModel = buildFakeMapViewModel(
        layerCatalog: catalog,
        portals: const [_hosted, partner],
      );
      addTearDown(viewModel.dispose);

      expect(viewModel.portalGroups, hasLength(2));
    });

    testWidgets('two sources sharing a name are labelled by tier', (
      tester,
    ) async {
      const partner = GisPortal(
        root: 'https://services9.arcgis.com/other/arcgis/rest/services',
        publisher: 'Riverside County',
        tier: PortalTier.partner,
        origin: PortalOrigin.discovered,
      );
      final viewModel = buildFakeMapViewModel(
        layerCatalog: catalog,
        portals: const [_hosted, partner],
      );
      addTearDown(viewModel.dispose);
      await _pump(tester, viewModel);
      await tester.pumpAndSettle();

      expect(
        find.text('Riverside County \u00b7 county government'),
        findsOneWidget,
      );
      expect(
        find.text('Riverside County \u00b7 regional partner'),
        findsOneWidget,
      );
    });

    testWidgets('shows one chip listing every server, each row labelled', (
      tester,
    ) async {
      final viewModel = buildFakeMapViewModel(
        layerCatalog: catalog,
        portals: const [_hosted, _mapping, _mirrorA, _mirrorB],
      );
      addTearDown(viewModel.dispose);
      await _pump(tester, viewModel);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(FilterChip, 'Riverside County'), findsOne);
      expect(
        find.textContaining(
          '4 servers: ArcGIS Online, '
          'gis.countyofriverside.us/arcgis_mapping, '
          'gis1.countyofriverside.us, gis.countyofriverside.us',
        ),
        findsOneWidget,
      );
      // None of these names matches a theme, so they share one, which is
      // expanded because it is alone.
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Delta'), findsOneWidget);
      expect(find.textContaining('Features \u00b7 ArcGIS Online'), findsOne);
      // `gis.` and `gis1.` are one server under two names; Gamma is listed
      // once, from the root that listed it first.
      expect(find.text('Gamma'), findsOneWidget);
      expect(
        viewModel
            .servicesInGroup(viewModel.portalGroups.single)
            .where((service) => service.name == 'Gamma')
            .single
            .portal,
        _mirrorA,
      );
    });
  });

  testWidgets('search finds layers in every source read so far', (
    tester,
  ) async {
    final catalog = _ListedCatalog({
      _countyPortal.root: [('Flood_Zones', 'MapServer')],
      _statewidePortal.root: [('Flood_Hazard', 'MapServer')],
    });
    final viewModel = _viewModel(catalog: catalog);
    addTearDown(viewModel.dispose);
    await _pump(tester, viewModel);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'flood');
    await tester.pumpAndSettle();

    expect(find.text('Flood Zones'), findsOneWidget);
    expect(find.text('Flood Hazard'), findsNothing);
    expect(find.text('1 source not searched yet.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('catalog-search-all')));
    await tester.pumpAndSettle();

    expect(find.text('Flood Hazard'), findsOneWidget);
    expect(
      find.textContaining('California State Geoportal \u00b7'),
      findsOneWidget,
    );
  });

  testWidgets('a switched-on row says what the layer is doing', (tester) async {
    final features = _GatedFeatures();
    final viewModel = buildFakeMapViewModel(
      layerCatalog: _ListedCatalog({
        _countyPortal.root: [('Zoning', 'FeatureServer')],
      }),
      portals: const [_countyPortal],
      overlayFeatures: features,
    );
    addTearDown(viewModel.dispose);
    viewModel.updateViewport(
      const GeoBounds(west: -117.55, south: 33.83, east: -117.45, north: 33.87),
      13,
    );
    await _pump(tester, viewModel);
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Zoning'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Loading what is in view\u2026'), findsWidgets);

    features.gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('2 features in view'), findsWidgets);
  });

  testWidgets('a server-rendered layer whose tiles fail says so', (
    tester,
  ) async {
    final viewModel = buildFakeMapViewModel(
      layerCatalog: _ListedCatalog({
        _countyPortal.root: [('Parcels', 'MapServer')],
      }),
      portals: const [_countyPortal],
    );
    addTearDown(viewModel.dispose);
    await _pump(tester, viewModel);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Parcels'));
    await tester.pumpAndSettle();
    expect(find.text('On the map, drawn by its server'), findsWidgets);

    final overlay = viewModel.activeOverlays.single;
    // One dropped tile is a busy server, not a broken layer.
    viewModel.reportOverlayTileError(overlay);
    await tester.pumpAndSettle();
    expect(overlay.status, OverlayStatus.ready);

    for (var i = 0; i < 3; i++) {
      viewModel.reportOverlayTileError(overlay);
    }
    await tester.pumpAndSettle();

    expect(
      find.text('Its server is not drawing this layer here.'),
      findsWidgets,
    );

    // A new view is judged afresh.
    viewModel.updateViewport(
      const GeoBounds(west: -117.55, south: 33.83, east: -117.45, north: 33.87),
      13,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(overlay.status, OverlayStatus.ready);
    expect(overlay.tileErrors, 0);
  });

  testWidgets('the sources stay in view in a pane-sized panel', (tester) async {
    // Found in the running app: the title, description and search field
    // scrolled together with the source chips, and a pane 700pt tall showed
    // none of the chips at all.
    await tester.binding.setSurfaceSize(const Size(400, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final viewModel = _viewModel(catalog: _FakeCatalog());
    addTearDown(viewModel.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LayerCatalogSheet(viewModel: viewModel, onClose: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final label in ['Local (1)', 'State (1)', 'Example County']) {
      final finder = find.text(label);
      expect(finder, findsOneWidget);
      expect(finder.hitTestable(), findsOneWidget, reason: label);
    }
  });

  testWidgets(
    'jurisdiction stack separates city tier and jumps straight to state scope',
    (tester) async {
      const cityPortal = GisPortal(
        root: 'https://city.example.gov/arcgis/rest/services',
        publisher: 'City of Example',
        tier: PortalTier.city,
      );
      const federalPortal = GisPortal(
        root: 'https://hazards.fema.gov/arcgis/rest/services',
        publisher: 'FEMA',
        tier: PortalTier.national,
      );
      final catalog = _ListedCatalog({
        cityPortal.root: [('City_Zoning', 'MapServer')],
        _countyPortal.root: [('County_Parcels', 'MapServer')],
        _statewidePortal.root: [('State_Wildfire', 'MapServer')],
        federalPortal.root: [('National_Flood', 'MapServer')],
      });
      final viewModel = _viewModel(
        catalog: catalog,
        portals: [cityPortal, _countyPortal, _statewidePortal, federalPortal],
      );
      addTearDown(viewModel.dispose);

      CatalogScope? openedScope;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => openedScope == null
                  ? JurisdictionStackStrip(
                      viewModel: viewModel,
                      onSelectScope: (scope) =>
                          setState(() => openedScope = scope),
                    )
                  : LayerCatalogSheet(
                      viewModel: viewModel,
                      initialScope: openedScope,
                    ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('City · City of Example'), findsOneWidget);
      expect(find.text('County & local · 1'), findsOneWidget);
      expect(find.text('State · 1'), findsOneWidget);
      expect(find.text('Federal · 1'), findsOneWidget);

      await tester.tap(find.text('State · 1'));
      await tester.pumpAndSettle();

      expect(find.text('California State Geoportal'), findsOneWidget);
      expect(find.text('State Wildfire'), findsOneWidget);
    },
  );

  testWidgets(
    'expands and toggles queryable and non-queryable MapServer sublayers',
    (tester) async {
      final catalog = _DetailedCatalog({
        _countyPortal.root: [
          CatalogService(
            portal: _countyPortal,
            name: 'Planning/Zoning',
            type: 'FeatureServer',
            themes: themesOf('Planning/Zoning'),
          ),
          CatalogService(
            portal: _countyPortal,
            name: 'Hazards/Flood_Map',
            type: 'MapServer',
            themes: themesOf('Hazards/Flood_Map'),
          ),
        ],
      }, {
        '${_countyPortal.root}|Planning/Zoning|FeatureServer': {
          'capabilities': 'Query',
          'layers': [
            {'id': 0, 'name': 'Group Folder', 'type': 'Group Layer', 'subLayerIds': [1]},
            {'id': 1, 'name': 'Zoning_Districts', 'type': 'Feature Layer'},
          ],
        },
        '${_countyPortal.root}|Hazards/Flood_Map|MapServer': {
          'capabilities': 'Map',
          'layers': [
            {'id': 3, 'name': 'FEMA_100Yr_Flood', 'type': 'Feature Layer'},
          ],
        },
      });
      final viewModel = _viewModel(
        catalog: catalog,
        portals: const [_countyPortal],
      );
      addTearDown(viewModel.dispose);
      viewModel.updateViewport(
        const GeoBounds(west: -117.55, south: 33.83, east: -117.45, north: 33.87),
        13,
      );
      await _pump(tester, viewModel);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // Both themes start expanded (order.length <= 2); expand sublayers of
      // Planning/Zoning directly.
      final zoningId = '${_countyPortal.root}|Planning/Zoning|FeatureServer';
      await tester.tap(find.byKey(ValueKey('sublayers-button-$zoningId')));
      await tester.pumpAndSettle();

      expect(find.text('Group Folder'), findsNothing);
      expect(find.text('Zoning Districts'), findsOneWidget);
      await tester.tap(find.text('Zoning Districts'));
      await tester.pumpAndSettle();

      final vectorSub = viewModel.activeOverlays.single.service;
      expect(vectorSub.layerId, 1);
      expect(vectorSub.render, OverlayRender.featureQuery);
      expect(vectorSub.uri.path, endsWith('/Planning/Zoning/FeatureServer/1'));

      // Expand non-queryable MapServer sublayers.
      final floodId = '${_countyPortal.root}|Hazards/Flood_Map|MapServer';
      final floodSublayersButton = find.byKey(
        ValueKey('sublayers-button-$floodId'),
      );
      await tester.ensureVisible(floodSublayersButton);
      await tester.pumpAndSettle();
      await tester.tap(floodSublayersButton);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('FEMA 100Yr Flood'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('FEMA 100Yr Flood'));
      await tester.pumpAndSettle();

      final imageSub = viewModel.activeOverlays.last.service;
      expect(imageSub.layerId, 3);
      expect(imageSub.queryable, isFalse);
      expect(imageSub.render, OverlayRender.exportImage);
      expect(imageSub.serviceUri.path, endsWith('/Hazards/Flood_Map/MapServer'));
    },
  );

  testWidgets(
    'unified search matches themes, loads unread portals on submit, and shows tiers',
    (tester) async {
      final catalog = _DetailedCatalog({
        _countyPortal.root: [
          CatalogService(
            portal: _countyPortal,
            name: 'Parcels',
            type: 'MapServer',
            themes: themesOf('Parcels'),
          ),
        ],
        _statewidePortal.root: [
          CatalogService(
            portal: _statewidePortal,
            name: 'CAL_FIRE_Zones',
            type: 'MapServer',
            themes: themesOf('CAL_FIRE_Zones'),
          ),
        ],
      }, const {});
      final viewModel = _viewModel(catalog: catalog);
      addTearDown(viewModel.dispose);
      await _pump(tester, viewModel);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'hazard');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(find.text('CAL FIRE Zones'), findsOneWidget);
      expect(
        find.textContaining('Map image · State · California State Geoportal'),
        findsOneWidget,
      );
    },
  );
}

final class _DetailedCatalog implements LayerCatalogRepository {
  _DetailedCatalog(this.services, this.metadata);

  final Map<String, List<CatalogService>> services;
  final Map<String, Map<String, Object?>> metadata;

  @override
  Future<List<CatalogService>> listServices(GisPortal portal) async =>
      services[portal.root] ?? const [];

  @override
  Future<Map<String, Object?>> describe(CatalogService service) async =>
      metadata[service.id] ?? const {};

  @override
  void forget(GisPortal portal) {}
}
