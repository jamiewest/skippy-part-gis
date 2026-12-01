import 'package:flutter/material.dart';
import 'dart:ui' show FrameTiming;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/data/services/assistant/assistant_backend.dart';
import 'package:riverside_atlas/ui/features/map/view_models/map_assistant.dart';
import 'package:riverside_atlas/ui/features/map/views/gis_map_screen.dart';
import 'package:riverside_atlas/domain/models/address.dart';
import 'package:latlong2/latlong.dart';
import '../test/support/fake_map_repositories.dart';

class _ReadyBackend implements AssistantBackend {
  @override
  String get label => 'Test AI';
  @override
  Future<String?> checkAvailability() async => null;
  @override
  Stream<String> respond(String question) async* {
    yield 'The selected property is in Example County.\n\n'
        'You can inspect its parcel details, view published layers, or draw an area to research nearby addresses.';
  }

  @override
  Future<void> reset() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final dark in [false, true]) {
    testWidgets('phone research flow in ${dark ? 'dark' : 'light'} mode', (
      tester,
    ) async {
      final model = buildFakeMapViewModel();
      final assistant = MapAssistant.withBackend(_ReadyBackend());
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? AtlasTheme.dark : AtlasTheme.light,
          home: GisMapScreen(
            viewModel: model,
            assistant: assistant,
            enableBaseMap: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      model.selectAddress(
        const Address(
          objectId: 1,
          sourceId: 1,
          houseNumber: 123,
          streetName: 'Market',
          streetType: 'Street',
          fullAddress: '123 Market Street',
          city: 'Riverside',
          zipCode: '92501',
          apn: '123-456-789',
          unit: '',
          addressType: '',
          numberOfUnits: 1,
          position: LatLng(33.98, -117.37),
        ),
      );
      await tester.pumpAndSettle();
      await binding.takeScreenshot('phone-${dark ? 'dark' : 'light'}-property');
      await tester.tap(find.byKey(const Key('open-assistant-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('assistant-input')));
      await tester.pumpAndSettle();
      // TestTextInput's synthetic client -1 is accepted only in debug builds.
      // Set the real controller so profile runs synchronize with the native IME.
      final input = tester.widget<TextField>(
        find.byKey(const Key('assistant-input')),
      );
      const question = 'What can I learn about this property?';
      input.controller!.value = const TextEditingValue(
        text: question,
        selection: TextSelection.collapsed(offset: question.length),
      );
      await tester.pumpAndSettle();
      expect(input.controller!.text, question);
      await binding.takeScreenshot('phone-${dark ? 'dark' : 'light'}-keyboard');
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('assistant-send-button')));
      await tester.pumpAndSettle();
      expect(assistant.messages, hasLength(2));
      expect(assistant.messages.first.text, question);
      expect(assistant.messages.last.role, AssistantRole.assistant);
      expect(assistant.messages.last.text, contains('Example County'));
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await binding.takeScreenshot('phone-${dark ? 'dark' : 'light'}-chat');
      await tester.tap(find.byKey(const Key('assistant-map-button')));
      await tester.pumpAndSettle();
      expect(model.selectedAddress, isNotNull);
      await tester.tap(find.byKey(const Key('open-phone-layers')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Expand sheet'));
      await tester.pumpAndSettle();
      await binding.takeScreenshot('phone-${dark ? 'dark' : 'light'}-layers');
      final frames = <FrameTiming>[];
      void record(List<FrameTiming> values) => frames.addAll(values);
      final previousPolicy = binding.framePolicy;
      binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
      binding.addTimingsCallback(record);
      try {
        await tester.timedDrag(
          find.text('Layers & imagery'),
          const Offset(0, 220),
          const Duration(seconds: 1),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Close sheet'));
        await tester.pumpAndSettle();
        await tester.timedDrag(
          find.byKey(const Key('riverside-map')),
          const Offset(70, 40),
          const Duration(seconds: 1),
        );
        await tester.pumpAndSettle();
        await Future<void>.delayed(const Duration(seconds: 2));
      } finally {
        binding.removeTimingsCallback(record);
        binding.framePolicy = previousPolicy;
      }
      expect(frames.length, greaterThan(30));
      binding.reportData ??= {};
      binding.reportData!['phone_${dark ? 'dark' : 'light'}_gestures'] = {
        'frames': frames.length,
        'build_ms': frames
            .map((f) => f.buildDuration.inMicroseconds / 1000)
            .toList(),
        'raster_ms': frames
            .map((f) => f.rasterDuration.inMicroseconds / 1000)
            .toList(),
      };
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      model.dispose();
      assistant.dispose();
    });
  }
}
