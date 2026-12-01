# iPhone workspace and validation

The phone layout applies below 744 logical pixels wide or 600 high, including
landscape phones. Layout selection happens outside keyboard resizing. Map
state stays mounted under full-screen chat/search/research routes. Atlas keeps
its existing colors and adopts iOS route transitions and reduced-motion settings.

The bottom toolbar opens AI, layers, route planning, and other map tools. Only
one workspace sheet is visible; its header supports dragging, expand/collapse,
and close. Property sheets lead with the address and APN and expose AI, copy,
and sharing actions. More can reopen a selected property after its sheet closes.
Layer search expands the sheet above the keyboard. Drawing previews can be
adjusted before Done commits the query; Cancel preserves the original selection.

Chat retains its draft and reading position in memory, follows streaming output
only while near the end, and stops dictation on leaving or backgrounding. Provider
settings and route-stop entry use full-screen forms on phones. Sharing uses an
injectable native service; dismissal is normal and failures retain copy/save.

Offline snapshots contain parcel/address data, not basemap tiles or live overlays.
They use the existing resumable importer, not a new iOS background-download task.
Chat history is not persisted across process termination.

## Automated verification

```sh
flutter analyze
flutter test
flutter build ios --simulator --debug
flutter drive --driver=test_driver/phone_workspace.dart \
  --target=integration_test/phone_workspace_test.dart -d <simulator-id>
flutter drive --driver=test_driver/phone_workspace.dart \
  --target=integration_test/phone_workspace_test.dart --profile -d <iphone-id>
```

`phone_keyboard_test.dart` covers portrait/landscape, 100%/200% text, keyboard
insets, streaming while reading earlier messages, draft/scroll restoration, and
sheet placement above the keyboard. Existing workspace tests cover property,
search, layers, sharing errors, drawing, routes, and desktop/tablet behavior.

The integration flow captures light/dark screenshots to `build/ios_ux/` and
records raw build/raster frame timings in `build/integration_response_data.json`.
It uses fixture GIS and AI data without microphone access, keys, or remote tiles;
its performance measurements describe UI/gesture overhead, not real tile/network
throughput. Flutter's screenshot capture excludes the native keyboard, but its
insets affect the captured app layout. Profile tests seed the composer controller
because Flutter's synthetic text-input client is debug-only; they assert that
Send produces both the question and a response. Native keyboard typing still
needs the manual device pass below.

The pinned Foundation Models bridge needed a reproducible local compatibility
patch for absent Vision tool types. See
[patch provenance](../third_party/foundation_models/README.atlas.md).

The implementation was checked with 474 passing Flutter tests, clean analysis,
an iOS simulator build, and light/dark fixture flows on an iPhone 17e simulator
and a physical iPhone 17 Pro Max.
Physical-device screenshots are retained under `build/ios_ux/physical/` locally.
The longer physical profiling rerun could not discover the wireless Dart VM
service, so sustained real-device performance remains unverified.

## Manual device checks

Before shipping, verify native keyboard typing and dismissal, VoiceOver reading
order and map controls, permission
approval/denial and live dictation, speech asset installation, native share
cancellation and Save to Files, background/resume with an active download, and
real GIS tile performance on a cellular connection. Automated fixture runs do
not substitute for those platform/service checks.
