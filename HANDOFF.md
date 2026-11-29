# Atlas GIS discovery handoff

## Resume here

The implementation branch is `gis/map-first-discovery` on `origin`. Start a clean checkout from the branch for the next work item. The original development checkout also contains separate, uncommitted routing, dictation and phone-workspace changes. Those changes belong to their existing workstream.

## What users can do

- Zoom into a US area. **Data in this area** in the desktop sidebar or compact Layers sheet checks live public GIS services. An area drawn on the map takes precedence. Findings are ranked by civic relevance (demoting internal/scratch artifacts while diversifying across municipal, county, state and federal portals) and show explicit tier, theme, geometry and `Parcel outlines` badges. Use the **Topic** filter chips (`Parcels & Zoning`, `Hazards & Water`, `Permits & Civic`, `Transit & Utilities`, `Parks & Habitat`, `Imagery & Terrain`) to filter findings, prioritize matching sources and automatically check an extra page when fewer than 3 matching layers are loaded and more entries remain. Use **View all** to filter longer lists by layer, theme or publisher. Check a layer to draw its specific ArcGIS sublayer and see its drawing status. Click a feature to inspect it. For records with eight or more populated fields, search field names or values locally. Selecting a new feature replaces the previous inspector. A failed request, a partial scan and a layer with zero features have distinct meanings.
- Use the **Jurisdiction stack** pills (`City`, `County & local`, `State`, `Federal`) in **Explore** or **Layers** to jump straight into a government tier inside **Published layers**. City portals appear in a dedicated **City** scope when the viewport covers a municipality. Private hosted ArcGIS Online organisations fall back to item credit or sample service labels without claiming verified municipal/county tier and stay separated by org ID. Search spans layer names, themes, publishers and tiers (with scope filter chips and bounded concurrent loading across unread catalogues on submit or **Search them too**). Expand **Sublayers** on any `MapServer` or `FeatureServer` to toggle individual queryable feature sublayers or server-rendered `MapServer` sublayers (`layers=show:<id>`).
- Enabled vector and server-rendered overlays automatically read publisher `drawingInfo` renderers (`simple`, `uniqueValue`, `classBreaks`), `<service>/legend?f=json` swatches and WGS84 / Web Mercator extents non-fatally. Queried overlays draw with publisher fills, strokes, dashes and point markers (matching tapped badge colors in `OverlayFeatureInspector`). Manage active overlays in top-down draw order from the **Explore** or **Layers** sidebar **Active layers** tray (opacity slider, draw-above/draw-below reordering, **Zoom to layer**, and collapsible class legends) or inspect all enabled classes in the toolbar **Map legend** menu and compact **Layer details** sheet.
- Click **Inspect spot** in the desktop toolbar (or **Map tools → Inspect spot** on compact layouts) and tap any point on the map—or click **What covers this spot?** on a selected parcel or address—to run a multi-agency spatial X-ray across municipal, county, state and federal `MapServer/identify` and `FeatureServer/query` services. The **What covers this spot?** panel groups intersecting layers with tier, publisher, theme and geometry badges, one-tap map overlay toggles, local-only field previews (with owner-like and system fields stripped), and **Check more sources** / **Retry failed sources** continuation. The assistant tool `inspect_spot_layers` reuses the same scan and receives only allowlisted schema and provenance metadata (never feature attribute values). Runtime state agency discovery (`PortalDiscoveryService._discoverState`) supplements compiled state portals across all 50 states and DC when ArcGIS Online results carry verified statewide publisher attribution or official state `.gov` / `.state.<abbr>.us` hosts. Type a city, county, state or `lat, lng` coordinate in **Find an address** to jump anywhere nationwide via local geography matching plus Census TIGERweb incorporated-place search, automatically switching the active county when appropriate.
- Select St. Louis city, enable parcel boundaries and inspect City Hall at 1200 Market St. The city and neighboring county use separate public layers. Street addresses and an explicitly published owner are read from the selected source. Riverside retains parcel and situs inspection. There is no secondary owner search.
- Expand **Household education** for the selected county. Select one of the five highest estimated counts to center its tract. The panel and the assistant tool `rank_householder_education` use the same keyless service. The measure is a household whose **householder** has a bachelor’s degree or higher. The geography is a Census tract. Uncertainty is a 90% margin of error. A separate drawn-area ACS profile still uses a Census API key.

## Code and data boundaries

| Entry point | Responsibility |
| --- | --- |
| `lib/data/services/layer_themes.dart` | Theme classification, `DiscoveryTopic` taxonomy and `civicRelevanceScore` ranking |
| `lib/data/services/focused_gis_discovery.dart` | Bounded ArcGIS traversal, field metadata, geometry checks, sampled counts and incomplete coverage |
| `lib/ui/features/map/view_models/gis_map_view_model.dart` | Debounced discovery, stale result handling, live selection and individual sublayer toggles |
| `lib/ui/features/map/widgets/view_discovery_panel.dart` | Desktop and compact controls and tract comparisons |
| `lib/ui/features/map/widgets/populated_layers_card.dart` | Preview, filtering, visibility and drawing status for discovered sublayers |
| `lib/ui/features/map/widgets/layer_catalog_sheet.dart` | `CatalogScope`, `JurisdictionStackStrip`, unified cross-source search and sublayer picker |
| `lib/ui/features/map/widgets/active_layers_card.dart` | Active overlay status line, symbol swatches, collapsible legend lists and draw-order/opacity/zoom tray |
| `lib/domain/models/overlay_symbology.dart` and `lib/data/services/arcgis_symbology.dart` | Publisher `drawingInfo` renderers, `/legend` swatch decoding and WGS84 / Web Mercator extent parsing |
| `lib/domain/models/spot_xray.dart` and `lib/data/services/spot_xray_service.dart` | Multi-agency `MapServer/identify` and `FeatureServer/query` point X-ray, fair portal interleaving, owner-field stripping and allowlisted assistant projection |
| `lib/ui/features/map/widgets/spot_xray_panel.dart` | Tier filters, one-tap overlay toggles, local attribute previews and scan continuation for an inspected point |
| `lib/domain/models/map_place_suggestion.dart` and `lib/data/services/place_search_service.dart` | Coordinate, city, county and state matching plus Census TIGERweb incorporated-place search |
| `lib/data/services/portal_discovery_service.dart` | County, municipal and cached 50-state runtime ArcGIS Online agency discovery with verified publisher/domain provenance |
| `lib/ui/features/map/widgets/overlay_feature_inspector.dart` | Local field and value search for a selected map feature |
| `lib/data/services/household_education.dart` | ArcGIS tract query, release attribution, estimated household counts, margins and centroids |
| `lib/app/atlas_assistant.dart` and `lib/data/services/map_assistant_tools.dart` | Provider context, schema-level evidence and aggregate queries |
| `lib/data/database/app_database.dart` | Drift schema 7 removes both legacy owner-related tables on upgrade |

Owner values stay in the local inspector. Local overlay inspection can display source attributes. Cloud prompts can contain user-written text, selected addresses, parcel IDs and map geography. The map initializes AI only when chat opens. On macOS provider and model preferences use ordinary preferences. User-entered API keys live only in memory. Atlas never reads, writes, migrates or deletes legacy login Keychain entries on macOS. Cloud chat asks permission for the named provider. New tool results need the same field-level review as automatic context.

## Verification

On November 28, 2026 on `gis/map-first-discovery`, `dart analyze lib test tool/check_parcel_detection.dart` exited cleanly (`No issues found!`) and `flutter test --no-pub` passed all 547 tests (covering Phase 1 relevance ranking, badges and topic filters, Phase 2 jurisdiction stack pills, humanized private hosted labels, unified theme/tier search and queryable/non-queryable sublayer toggles, Phase 3 publisher `drawingInfo` symbology, `/legend` swatches, `ActiveLayersCard` controls and `Map legend` rendering, and Phase 4 multi-agency `SpotXrayService` point X-ray, `SpotXrayPanel`, `inspect_spot_layers` allowlisting, 50-state runtime agency discovery and nationwide place/county/coordinate search), with the separate routing, dictation and phone-workspace changes kept unstaged. Previously on November 27, 2026, a clean checkout passed static analysis and all 471 Flutter tests on macOS, launched, opened chat and applied provider settings without a Keychain prompt, and exercised the native release build with the assistant closed. Selecting Riverside tract 406.09 moved the map and found three populated layers among six checked. The design walkthrough drew the Riverside parcel sublayer and displayed its 1,200-feature limit. Clicking a polygon opened a record with ten populated fields, and filtering updated the matching-field count. On a subsequent live scan one publisher request failed, while the parcel layer remained available to draw.

Flutter produced an ad hoc local bundle with a valid App.framework and a stale signature on the containing bundle. Re-signing the preview's outer bundle with its original entitlements passed `codesign --verify --deep --strict`. Distribution signing and TestFlight upload are separate release steps. To reproduce the build, use the commands in `AGENTS.md`.

A live City Hall query returned one polygon with a situs address and a populated owner field. Both St. Louis services advertised polygon geometry and an explicit owner field. A live Riverside County comparison returned tract 406.09 first, with 2,617 estimated households and a margin of 523. The publisher identified its release as 2019–2023. Values and service availability can change.

- [St. Louis city parcel layer](https://maps6.stlouis-mo.gov/arcgis/rest/services/St_Louis_Parcels/MapServer/0)
- [St. Louis County parcel layer](https://maps.stlouisco.com/hosting/rest/services/Maps/AGS_Parcels/MapServer/0)
- [ACS B25013 tract centroids published by Esri](https://services.arcgis.com/P3ePLMYs2RVChkJx/ArcGIS/rest/services/ACS_Housing_Tenure_by_Education_Level_Centroids/FeatureServer/2)

## Before external TestFlight

Review each enabled source’s redistribution terms. Document the local parcel inspector for App Review, including its use of a government-published owner field. Apple’s restriction on compiling personal information includes public databases. The local display and absence of an owner cache reduce exposure. Apple makes the review decision. Review Notes should identify St. Louis City Hall as a reproducible civic example.

Publish an accessible privacy policy, verify the actual providers and data flows in the distribution configuration, and complete the App Store Connect privacy answers against that configuration. Recheck cloud permission, microphone usage and native signing on the intended distribution build.

[Apple App Review Guidelines, sections 5.1 and 5.2](https://developer.apple.com/app-store/review/guidelines/) · [App privacy details](https://developer.apple.com/app-store/app-privacy-details/)

## Known limits

The automatic scan starts at zoom 9 or for a drawn area with a viewport. It samples at most five features per layer and retains up to 60 findings. Larger catalogs offer continuation. For a viewport outside the selected county, county extents supply a candidate jurisdiction and spatial queries establish whether a layer has records there. A tract comparison always names and uses the selected county. Comparisons rank point estimates, so neighboring ranks can have overlapping margins.
