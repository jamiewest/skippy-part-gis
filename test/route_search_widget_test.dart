import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/route_assistant_tools.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'package:riverside_atlas/domain/repositories/routing_repository.dart';
import 'package:riverside_atlas/domain/services/route_planner.dart';
import 'package:riverside_atlas/ui/features/map/view_models/route_view_model.dart';
import 'package:riverside_atlas/ui/features/map/widgets/route_builder_panel.dart';
import 'package:riverside_atlas/ui/features/map/views/gis_map_screen.dart';
import 'support/fake_map_repositories.dart';
import 'support/fake_routing.dart';

void main() {
  testWidgets(
    'search ignores stale responses and preserves the selected full address',
    (tester) async {
      final geocoder = _DelayedGeocoder();
      final model = RouteViewModel(
        planner: RoutePlanner(
          routing: FakeRouting([
            [testRoute()],
          ]),
          cameras: FakeRouteCameras([]),
        ),
        geocoder: geocoder,
      );
      addTearDown(model.dispose);
      await tester.pumpWidget(_panel(model));
      await tester.tap(find.text('Choose start'));
      await tester.pumpAndSettle();
      final field = find.widgetWithText(
        TextField,
        'Address, place, or lat, lon',
      );
      final search = find.widgetWithText(FilledButton, 'Search');
      await tester.enterText(field, '123 Main Street');
      await tester.tap(search);
      await tester.pump();
      await tester.enterText(field, '456 Oak Street');
      await tester.pump();
      await tester.tap(search);
      await tester.pump();
      geocoder.requests[0].complete([
        RouteStop('123 Main Street', routePoint(0, 0)),
      ]);
      await tester.pump();
      expect(find.widgetWithText(ListTile, '123 Main Street'), findsNothing);
      expect(tester.widget<FilledButton>(search).onPressed, isNull);
      const label = '456 Oak Street, Riverside, CA 92501';
      geocoder.requests[1].complete([RouteStop(label, routePoint(100, 0))]);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, label));
      await tester.pumpAndSettle();
      expect(model.stops.first!.label, label);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, label);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'iPhone keyboard rebuild saves both searched stops and builds a route',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(tester.view.resetViewInsets);
      final geocoder = _DelayedGeocoder();
      final backend = FakeRouting([
        [testDetour()],
      ]);
      final cameras = FakeRouteCameras([
        RouteCameraSnapshot(cameras: [], complete: true),
      ]);
      final routing = RouteViewModel(
        planner: RoutePlanner(routing: backend, cameras: cameras),
        geocoder: geocoder,
      );
      final map = buildFakeMapViewModel(routing: routing);
      addTearDown(map.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(viewModel: map, enableBaseMap: false),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-route-builder')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        final label = i == 0
            ? '123 Main Street, Riverside, CA'
            : '456 Oak Street, Riverside, CA';
        await tester.ensureVisible(
          find.text(i == 0 ? 'Choose start' : 'Choose destination'),
        );
        await tester.tap(
          find.text(i == 0 ? 'Choose start' : 'Choose destination'),
        );
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), label);
        await tester.tap(find.widgetWithText(FilledButton, 'Search'));
        await tester.pump();
        geocoder.requests[i].complete([
          RouteStop(label, testStops[i].position),
        ]);
        await tester.pumpAndSettle();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, label));
        await tester.pumpAndSettle();
        expect(routing.stops[i]?.label, label);
        expect(routing.stops[i]?.position, testStops[i].position);
      }
      expect(routing.ready, isTrue);
      await tester.ensureVisible(find.byKey(const Key('calculate-route')));
      await tester.tap(find.byKey(const Key('calculate-route')));
      await tester.pumpAndSettle();
      expect(backend.calls, greaterThan(0));
      expect(routing.selected, isNotNull);
      expect(routing.awaitingRouteSelection, isTrue);
      expect(cameras.requests, isEmpty);
      await tester.ensureVisible(find.byKey(const Key('check-route-cameras')));
      await tester.tap(find.byKey(const Key('check-route-cameras')));
      await tester.pumpAndSettle();
      expect(routing.awaitingRouteSelection, isFalse);
      expect(routing.selectedConstraintsSatisfied, isTrue);
      expect(cameras.requests, hasLength(1));
      expect(find.byKey(const Key('selected-route-layer')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unmet strict avoidance keeps the marked route and retry action visible',
    (tester) async {
      final model = RouteViewModel(
        planner: RoutePlanner(
          routing: FakeRouting([
            [testRoute()],
          ]),
          cameras: FakeRouteCameras([
            RouteCameraSnapshot(cameras: [testCamera()], complete: true),
          ]),
        ),
        geocoder: FakeRouteGeocoder(),
      );
      addTearDown(model.dispose);
      await model.calculate(stops: testStops);
      await model.select(0);
      await tester.pumpWidget(_panel(model));
      expect(find.textContaining('camera areas remain'), findsOneWidget);
      expect(find.text('Head east on Test Street'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Copy directions'),
            )
            .onPressed,
        isNotNull,
      );
      final state = routeState(model);
      expect(state['status'], 'constraints_not_met');
      expect(state['routes'], isNotEmpty);
      expect(state['directions'], isNotEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}

Widget _panel(RouteViewModel model) => MaterialApp(
  home: Scaffold(
    body: ListenableBuilder(
      listenable: model,
      builder: (context, _) =>
          RouteBuilderPanel(model: model, near: () => routePoint(0, 0)),
    ),
  ),
);

class _DelayedGeocoder implements RouteGeocoder {
  final requests = <Completer<List<RouteStop>>>[];
  @override
  Future<List<RouteStop>> search(String query, {LatLng? near}) {
    final request = Completer<List<RouteStop>>();
    requests.add(request);
    return request.future;
  }
}
