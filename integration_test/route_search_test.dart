import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'package:riverside_atlas/domain/repositories/routing_repository.dart';
import 'package:riverside_atlas/domain/services/route_planner.dart';
import 'package:riverside_atlas/ui/features/map/view_models/route_view_model.dart';
import 'package:riverside_atlas/ui/features/map/views/gis_map_screen.dart';
import '../test/support/fake_map_repositories.dart';
import '../test/support/fake_routing.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'iPhone searched addresses survive native keyboard and build a route',
    (tester) async {
      final routing = RouteViewModel(
        planner: RoutePlanner(
          routing: FakeRouting([
            [testRoute()],
            [testDetour()],
          ]),
          cameras: FakeRouteCameras([
            RouteCameraSnapshot(cameras: [testCamera()], complete: true),
          ]),
        ),
        geocoder: _Addresses(),
      );
      final map = buildFakeMapViewModel(routing: routing);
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
        final button = find.text(
          i == 0 ? 'Choose start' : 'Choose destination',
        );
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        await tester.tap(field);
        await tester.pumpAndSettle();
        await tester.enterText(field, _Addresses.stops[i].label);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Search'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.widgetWithText(ListTile, _Addresses.stops[i].label),
        );
        await tester.tap(
          find.widgetWithText(ListTile, _Addresses.stops[i].label),
        );
        await tester.pumpAndSettle();
        expect(routing.stops[i]?.label, _Addresses.stops[i].label);
        expect(routing.stops[i]?.position, _Addresses.stops[i].position);
      }
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.text('2 of 2 stops selected'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('calculate-route')));
      await tester.tap(find.byKey(const Key('calculate-route')));
      await tester.pumpAndSettle();
      expect(routing.awaitingRouteSelection, isTrue);
      await tester.ensureVisible(find.byKey(const Key('check-route-cameras')));
      await tester.tap(find.byKey(const Key('check-route-cameras')));
      await tester.pumpAndSettle();
      expect(routing.selected, isNotNull);
      expect(routing.selected!.hits, isEmpty);
      expect(routing.selected!.path.seconds, 200);
      expect(find.byKey(const Key('selected-route-layer')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      map.dispose();
    },
  );
}

class _Addresses implements RouteGeocoder {
  static final stops = [
    RouteStop('123 Main Street, Riverside, CA', testStops[0].position),
    RouteStop('456 Oak Street, Riverside, CA', testStops[1].position),
  ];
  @override
  Future<List<RouteStop>> search(String query, {LatLng? near}) async =>
      stops.where((stop) => stop.label == query).toList();
}
