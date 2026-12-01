import 'dart:async';

import 'package:extensions/ai.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:riverside_atlas/app/atlas_info.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/data/services/assistant/assistant_backend.dart';
import 'package:riverside_atlas/data/services/census_service.dart';
import 'package:riverside_atlas/data/services/map_assistant_tools.dart';
import 'package:riverside_atlas/ui/features/map/map_workspace.dart';
import 'package:riverside_atlas/ui/features/map/view_models/map_assistant.dart';
import 'package:riverside_atlas/ui/features/map/views/gis_map_screen.dart';
import 'package:riverside_atlas/ui/features/map/widgets/assistant_panel.dart';

import 'support/fake_map_repositories.dart';

class _RecordingBackend implements AssistantBackend {
  final List<String> questions = [];

  @override
  String get label => 'Test AI';

  @override
  Future<String?> checkAvailability() async => null;

  @override
  Stream<String> respond(String question) async* {
    questions.add(question);
    yield 'Answer for: $question';
  }

  @override
  Future<void> reset() async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  test('routing is gated off by default and excluded from assistant tools', () {
    expect(atlasEnableRouting, isFalse);

    final workspace = MapWorkspace();
    addTearDown(workspace.dispose);
    final tools = buildMapTools(
      workspace: workspace,
      census: CensusService(
        MockClient((_) async => http.Response('[]', 200)),
      ),
      includeRouting: false,
    );
    final names = tools.whereType<AIFunction>().map((t) => t.name).toSet();

    expect(names, isNot(contains('plan_route')));
    expect(names, isNot(contains('search_route_places')));
    expect(names, contains('describe_map'));
  });

  testWidgets(
    'phone bottom toolbar hides Route button when routing is gated off',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final model = buildFakeMapViewModel();
      addTearDown(model.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(viewModel: model, enableBaseMap: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('open-route-builder')), findsNothing);
      expect(find.byKey(const Key('open-phone-layers')), findsOneWidget);
      expect(find.byKey(const Key('open-map-tools')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'phone Ask AI opens inline sheet over the map and History opens full-screen page',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final model = buildFakeMapViewModel();
      final backend = _RecordingBackend();
      final assistant = MapAssistant.withBackend(backend);
      await assistant.initialize();
      addTearDown(model.dispose);
      addTearDown(assistant.dispose);

      var resolutions = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AtlasTheme.light,
          home: GisMapScreen(
            viewModel: model,
            enableBaseMap: false,
            assistantFactory: () {
              resolutions++;
              return assistant;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Assistant stays lazy until explicitly opened.
      expect(resolutions, 0);

      await tester.tap(find.byKey(const Key('open-assistant-button')));
      await tester.pumpAndSettle();

      expect(resolutions, 1);
      // Both the live map and the inline AI sheet are on screen together.
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(find.byKey(const Key('compact-workspace-sheet')), findsOneWidget);
      expect(find.byKey(const Key('assistant-panel')), findsOneWidget);
      expect(find.byKey(const Key('assistant-history-button')), findsOneWidget);

      // Starter prompt chip sends directly inside the inline sheet.
      await tester.tap(find.text('What public layers are here?'));
      await tester.pumpAndSettle();

      expect(backend.questions, ['What public layers are here?']);
      expect(find.textContaining('Answer for:'), findsOneWidget);

      // Tapping History pushes the full-screen Conversation history page.
      await tester.tap(find.byKey(const Key('assistant-history-button')));
      await tester.pumpAndSettle();

      expect(find.text('Conversation history'), findsOneWidget);
      expect(find.textContaining('Answer for:'), findsOneWidget);

      // Closing Conversation history pops back to the map workspace.
      await tester.tap(find.byKey(const Key('assistant-map-button')).last);
      await tester.pumpAndSettle();

      expect(find.text('Conversation history'), findsNothing);
      expect(find.byType(FlutterMap), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets('AssistantPanel starter prompts appear in empty state and send', (
    tester,
  ) async {
    final backend = _RecordingBackend();
    final assistant = MapAssistant.withBackend(backend);
    await assistant.initialize();
    addTearDown(assistant.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AtlasTheme.light,
        home: Scaffold(
          body: AssistantPanel(assistant: assistant, onClose: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ask about this map'), findsOneWidget);
    expect(find.text('What are the demographics here?'), findsOneWidget);

    await tester.tap(find.text('What are the demographics here?'));
    await tester.pumpAndSettle();

    expect(backend.questions, ['What are the demographics here?']);
    expect(find.text('Answer for: What are the demographics here?'), findsOne);
  });
}
