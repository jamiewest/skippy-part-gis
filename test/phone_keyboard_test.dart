import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/data/services/assistant/assistant_backend.dart';
import 'package:riverside_atlas/ui/features/map/view_models/map_assistant.dart';
import 'package:riverside_atlas/ui/features/map/widgets/assistant_panel.dart';
import 'package:riverside_atlas/ui/features/map/widgets/assistant_composer.dart';
import 'package:riverside_atlas/ui/features/map/views/gis_map_screen.dart';
import 'support/fake_map_repositories.dart';

class _Backend implements AssistantBackend {
  final chunks = StreamController<String>();
  @override
  String get label => 'Test AI';
  @override
  Future<String?> checkAvailability() async => null;
  @override
  Stream<String> respond(String question) => chunks.stream;
  @override
  Future<void> reset() async {}
  @override
  Future<void> dispose() async {
    await chunks.close();
  }
}

void main() {
  for (final size in [
    const Size(375, 667),
    const Size(667, 375),
    const Size(430, 932),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'phone chat remains usable with keyboard at $size, text $scale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          tester.view.viewInsets = FakeViewPadding(
            bottom: size.height > 600 ? 300 : 170,
          );
          tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 20);
          addTearDown(tester.view.reset);
          final backend = _Backend();
          final assistant = MapAssistant.withBackend(backend);
          addTearDown(assistant.dispose);
          await assistant.initialize();
          await tester.pumpWidget(
            MaterialApp(
              theme: AtlasTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: SafeArea(
                  child: AssistantPanel(
                    assistant: assistant,
                    compact: true,
                    contextLabel: 'Riverside County · Selected property',
                    onClose: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('assistant-input')),
            'First line\nSecond line\nThird line\nFourth line',
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final send = tester.getRect(
            find.byKey(const Key('assistant-send-button')),
          );
          expect(
            send.bottom,
            lessThanOrEqualTo(size.height - tester.view.viewInsets.bottom),
          );
          expect(send.top, greaterThanOrEqualTo(24));
          expect(
            tester
                .getSize(find.byKey(const Key('assistant-transcript-viewport')))
                .height,
            greaterThan(40),
          );
        },
      );
    }
  }

  testWidgets('draft and reading position survive a phone chat round trip', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final backend = _Backend();
    final assistant = MapAssistant.withBackend(backend);
    final composer = AssistantComposer();
    addTearDown(assistant.dispose);
    addTearDown(composer.dispose);
    await assistant.initialize();
    final send = assistant.send('Tell me about this area');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AssistantPanel(
            assistant: assistant,
            composer: composer,
            compact: true,
            onClose: () {},
          ),
        ),
      ),
    );
    backend.chunks.add(
      List.generate(
        100,
        (i) => 'Paragraph $i about the selected property.\n\n',
      ).join(),
    );
    await tester.pumpAndSettle();
    composer.transcript.jumpTo(120);
    await tester.pump();
    backend.chunks.add('More information.');
    await tester.pumpAndSettle();
    expect(composer.transcript.offset, 120);
    expect(find.text('Latest message'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('assistant-input')),
      'An unsent follow-up',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AssistantPanel(
            assistant: assistant,
            composer: composer,
            compact: true,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('An unsent follow-up'), findsOneWidget);
    expect(composer.transcript.offset, closeTo(120, 1));
    await tester.runAsync(() async {
      await backend.chunks.close();
      await send;
    });
  });

  testWidgets('catalog search expands above the keyboard', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final model = buildFakeMapViewModel();
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AtlasTheme.light,
        home: GisMapScreen(viewModel: model, enableBaseMap: false),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open-phone-layers')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Expand sheet'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('open-layer-catalog')),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('compact-workspace-sheet')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byKey(const Key('open-layer-catalog')));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    final sheet = tester.getRect(
      find.byKey(const Key('compact-workspace-sheet')),
    );
    expect(sheet.bottom, lessThanOrEqualTo(544));
    expect(sheet.height, greaterThan(400));
    expect(tester.takeException(), isNull);
  });
}
