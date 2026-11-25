# Working on Atlas

Atlas is a native, map-first GIS discovery app built with Flutter. Users can explore public sources, inspect parcels and compare aggregate data with the assistant closed or unconfigured. Start with `HANDOFF.md` for the current branch, checks and open decisions.

## Data and interaction

- Keep discovery and comparisons callable through ordinary map controls. A chat tool can reuse the same query. Put controls and findings in the sidebar or compact Layers sheet. Keep the map available for panning and inspection.
- Treat owner field names as schema. Read an owner value only from an explicitly owner-labelled field in a published GIS source for local inspection. An absent, ambiguous, withheld or failed match ends that lookup. Exclude actual values from snapshots, diagnostics, assistant context, tool responses and committed examples.
- Allowlist the fields sent to AI. Raw feature attributes, whole metadata payloads and unfiltered error responses can contain identifying information. Keep provider consent ahead of the first cloud prompt. User-entered text is part of that prompt.
- Distinguish an empty spatial query from a failed request or incomplete scan. Preserve publisher, geography, survey vintage, measure and uncertainty where available. Tract statistics describe the entire tract.
- County data belongs to a county-scoped view model. Handle panning during asynchronous work, county switches, offline mode and disposal. Prefer the existing ArcGIS, catalog and snapshot APIs.

## Collaborating

Read the working tree status and recent commits before editing. Keep each change independently reviewable. Stage only its files or hunks. Record what was verified and what remains in the handoff so another contributor can reproduce it.

Run from the repository root on a Mac with Flutter, Xcode and CocoaPods.

```sh
flutter pub get
dart analyze lib test tool/check_parcel_detection.dart
flutter test --no-pub
flutter build macos --release --no-pub
```

After a Drift schema change, regenerate the database with `dart run build_runner build --build-filter=lib/data/database/app_database.g.dart` and test upgrades from previously shipped schemas.
