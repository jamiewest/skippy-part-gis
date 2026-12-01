# Atlas

Atlas opens with a map of the contiguous United States. Select a county to zoom in.

Atlas is a GIS discovery tool for exploring public map layers, parcel boundaries
and street addresses. Select a feature to inspect the attributes its publisher
provides. Parcel and address coverage varies by county.

## What works

- Live county-wide address search and viewport-based map queries.
- Address-point and parcel-boundary overlays in every California county.
- A parcel's street address of record, resolved statewide, even where the
  county's own assessor layer publishes no situs.
- Live parcel inspection with situs addresses and explicitly published owner fields.
- Viewport discovery of populated GIS layers with publisher attribution and map controls.
- Countywide comparison of ACS household education estimates by census tract.
- One-click copy of a selection's APN, location, and owner name, or of the whole
  detail block as `LABEL: value` lines.
- Riverside and San Bernardino aerial-imagery history, ordered newest first.
- An optional OpenStreetMap layer of automated license-plate readers, Flock
  Safety hardware included, in the style of the DeFlock project.
- A resumable, in-app SQLite snapshot of the visible map area or of a whole
  county, downloaded by subdividing the region and paging each tile.
- FTS5 address search and RTree spatial indexes.
- Adaptive Material 3 desktop and compact-window layouts.

## Run locally

```shell
flutter pub get
dart run build_runner build
flutter run -d macos
```

Validation:

```shell
flutter analyze
flutter test
flutter build macos
flutter build web
```

## Run on the web

```shell
flutter run -d chrome
```

Every county service the app reads answers cross-origin requests, so live
search, parcels, boundaries, imagery, and the Overpass camera layer all work
from a browser unchanged. Three things differ from the desktop build.

**SQLite is WebAssembly.** `web/sqlite3.wasm` and `web/drift_worker.js` are
checked in because drift fetches them from the site root at run time; a deploy
that omits them cannot open the database at all. Both are upstream release
artifacts and are replaced by re-downloading them, not by building:

```shell
curl -L -o web/sqlite3.wasm \
  https://github.com/simolus3/sqlite3.dart/releases/latest/download/sqlite3.wasm
curl -L -o web/drift_worker.js \
  https://github.com/simolus3/drift/releases/latest/download/drift_worker.js
```

Serve the app with `Cross-Origin-Opener-Policy: same-origin` and
`Cross-Origin-Embedder-Policy: credentialless` to get OPFS, which is the
backend the offline snapshot wants. Without those headers drift falls back to
IndexedDB: slower, still persistent, still able to create the FTS5 and RTree
tables. `credentialless` is deliberate — the stricter `require-corp` would
block the basemap and county tiles. The backend that was chosen is logged
under `riverside_atlas.database` on startup, though that log does not reach
the browser console in a release or profile build; `DriftWebOptions.onResult`
in `app_database.dart` is the hook to read it from, and is where a check for
a non-persistent backend would go.

GitHub Pages serves no custom response headers, so the deployed build always
takes the IndexedDB path. Reaching OPFS needs a host that can set those two
headers.

## Deploying

`.github/workflows/deploy-web.yml` builds the web bundle on every push to
`main` and publishes it to GitHub Pages at
<https://jamiewest.github.io/skippy-part-gis/>. The base href in that workflow
is the repository name; renaming the repository means changing it too, or every
asset request resolves against the domain root and 404s.

**Owner lookup depends on the source.** In Missouri, St. Louis city and
St. Louis County each publish parcel boundaries and owner names through their
own ArcGIS service. Turn on **Parcels** and tap a property to see its published
owner. These lookups work on web and native builds. Riverside's configured GIS layer supplies parcel and address details without an owner name.
[City parcel layer](https://maps6.stlouis-mo.gov/arcgis/rest/services/St_Louis_Parcels/MapServer/0)
· [County parcel layer](https://maps.stlouisco.com/hosting/rest/services/Maps/AGS_Parcels/MapServer/0)

**Google search opens a new tab.** `webview_flutter` has no web
implementation, and an iframe is refused because `www.google.com` sends
`X-Frame-Options: SAMEORIGIN`, so the panel offers a link instead of an
embedded browser. `google_search_view.dart` picks the implementation per
platform.

The OpenStreetMap basemap needs a different tile provider before any real web
deployment. Repeated reloads during development were enough to have
`tile.openstreetmap.org` answer the browser with `503` while the same tiles
still served fine to other clients, so expect the basemap to drop out under
ordinary iteration. Separately, browsers forbid setting `User-Agent`, so the
`userAgentPackageName` that identifies this app to OSM has no effect on the
web. The OSM tile usage policy does not cover deployed applications at volume
on any platform.

## Counties

The workspace reads one county at a time. Pick one from the searchable picker
under the app name on desktop, or from the COUNTY section of the tools sheet on
compact windows; type any part of a name to filter the list of 58. Switching
rebuilds every county-scoped repository and frames the new county's extent, so
it is blocked while a snapshot download is running — pause or finish the
download first.

Panning is bounded by the state rather than by the selected county, because
parcels come from a statewide layer and a map that stopped at the county line
would refuse to draw data it can load. When the map is panned over a different
county, a **Switch to …** chip appears over the map; taking it moves the
workspace, and ignoring it leaves the map where it is.

`lib/data/services/california_counties.dart` holds each county's identifier,
FIPS code, centre, and extent. `lib/data/services/county_source.dart` turns
those into the endpoints, `outFields`, and attribute mapping the app reads, and
`AppDependencies.createMapViewModel` builds a workspace from one. Local
snapshots and the saved boundary are scoped by county id, so a Riverside
download is never served as San Bernardino data.

County identifiers scope downloaded snapshots and saved boundaries. Schema 6
migrated California identifiers to state-prefixed IDs such as `ca_riverside`.

### What each county gets

| | Riverside | San Bernardino | The other 56 |
| --- | --- | --- | --- |
| Parcels | county assessor | county parcel service | statewide fabric |
| Address points | county address layer | county site addresses | parcel centroids |
| Boundary | state layer | state layer | state layer |
| Street address for a parcel | county situs | statewide fabric | statewide fabric |
| Land use and acreage | yes | acreage only | no |
| Aerial history | yes | yes | no |
| Owner names | unpublished | redacted | unpublished |

Land use, acreage, and the county address-type code are left empty for a
statewide-sourced parcel rather than guessed; the statewide layer publishes
none of them, and `Shape__Area` is a projected geometry measurement, not an
assessed figure.

## Matching an APN to a street address

The point of the statewide layer is that each row carries an assessor parcel
number *and* the components of a mailable address, so a parcel can be reported
as `1364 W RIALTO AVE, RIALTO, CA 92376`.

Where a county's own assessor layer publishes no situs — San Bernardino
publishes none at all — selecting a parcel resolves its address from the
statewide layer and shows it with a `STREET SOURCE` row naming where it came
from. The lookup is **spatial, not by parcel number**: assessor numbers are
formatted per county, so San Bernardino's own layer writes `0128-061-48` where
the statewide fabric writes `012806148`, and a string match would fail exactly
where it is most needed. A point inside the parcel has no such ambiguity.

A parcel with no address on record reports that rather than inventing one. The
statewide layer writes the literal `, ,  ` into its own `FullStreetAddress`
column for those rows, so that column is deliberately never read.

## Offline snapshots

A snapshot covers either the visible map area or a whole county. Both are
downloaded the same way: the region is quartered until each tile holds few
enough features to page shallowly, then each tile is paged. Inserts ignore
conflicts, so a paused download resumes by re-covering ground rather than by
tracking which tiles finished.

That shape is forced by two real limits. A feature service caps how many object
IDs one query returns, so the app's previous list-then-fetch import could not
express "download this whole county" for Los Angeles. And deep pagination is
expensive: reading page 100 of a single large query measured over thirty
seconds against the statewide layer, while the same rows read as small tiles
come back in well under a second each.

A region holding more than 400,000 features is refused with its count. Small
and medium counties fit whole; Los Angeles, San Diego, and Orange have to be
taken an area at a time.

A download that ends up short of the count the county reported does not
activate. Paging stops on a short page, which is indistinguishable from a page
the service truncated, so a download can end early without failing — and the
whole point of an offline snapshot is that what is missing from it is known.
The shortfall is reported with both numbers and the downloaded rows are kept to
resume from. The comparison allows a small tolerance, because the count is taken
before the first page and the county keeps editing in between.

## Performance notes

Two settings account for most of the map's responsiveness against a
13-million-row layer, and both are counter-intuitive enough to be worth stating.

**Never ask a spatially filtered query for a few rows.** A hosted feature layer
answers a small `resultRecordCount` off a slow path. Measured repeatedly against
the statewide layer, the same envelope query took 12 seconds at a limit of 100
and 0.4 seconds at 200; a point lookup took 42 seconds at a limit of 1 and 0.3
seconds at 250, returning the identical feature. `ArcGisService` therefore asks
for at least 250 rows on any spatial query and discards the surplus.

**Generalize viewport geometry server-side.** Parcel outlines are surveyed to a
precision no screen can show, so viewport queries pass `maxAllowableOffset` set
to roughly one pixel of the current view. Offline snapshots deliberately do not,
because stored geometry is redrawn at every later zoom.

Attribute queries are not affected by either; a county-scoped address prefix
search over 13 million rows answers in under a second, which is why the search
field never wraps its column in `UPPER()` — doing so would stop the server using
its index.

## Data sources

Statewide:

- `CA_Statewide_Parcels_Public_view` on CAL FIRE's ArcGIS Online organization —
  13.1 million parcels across all 58 county FIPS codes, each with an assessor
  parcel number and situs address components. Query-only, anonymous. The
  hosted-view hostname is organization-specific; ArcGIS Online item
  `2061fbc963464c5198ec064100802624` is the durable handle to it.
- The California State Geoportal's `Boundaries/CA_Counties` layer for all 58
  county polygons, filtered per county by FIPS.

Riverside County:

- `OpenData/ADDRESS` FeatureServer layer 8.
- `OpenData/Assessor` MapServer layer 50.
- ArcGIS aerial `ImageServer` catalog.

San Bernardino County:

- `AddressDataManagement/SBC_Site_Addresses` FeatureServer layer 0 on
  `maps.sbcounty.gov`.
- `Parcels_for_San_Bernardino_County` FeatureServer layer 0 on the county's
  Esri-hosted `services.arcgis.com` organization.
- One aerial `ImageServer` per capture year at `maps.sbcounty.gov/img`.

Shared:

- OpenStreetMap raster tiles for the online basemap.
- OpenStreetMap `man_made=surveillance` + `surveillance:type=ALPR` features
  through the public Overpass API.

License-plate readers are crowdsourced OpenStreetMap data under the ODbL, not
county data. The layer is live-only, is not written into offline snapshots, and
loads at zoom 12 and closer so that panning stays inside the shared Overpass
instance's rate limits. Coverage is only as complete as volunteer mapping, so
an empty area means nobody has surveyed it rather than that no cameras exist.

The statewide parcel layer is licensed third-party content republished by the
state — `PARCEL_DMP_ID` is Digital Map Products lineage — and is exposed with a
query capability and no extract endpoint. Confirm redistribution terms before
publishing anything downloaded through it; the offline snapshot is scoped to a
region or a single county for that reason, and there is deliberately no
"download all of California".

The application is read-only. County GIS data is approximate and intended for
reference use; parcel geometry is not a legal survey boundary.

Owner details come from a published owner attribute on the active GIS layer.
The inspector reads the value directly for the current live selection. Offline
snapshots omit ownership. Schema 7 drops both legacy personal-data caches
during upgrade, including previously saved names.

## Structure

- `lib/domain`: immutable models and repository contracts.
- `lib/data`: ArcGIS access, Drift/SQLite persistence, and repositories.
- `lib/ui`: Material 3 views and `ChangeNotifier` view models.
- `lib/app`: dependency wiring and centralized themes.
- `lib/core`: utilities shared across layers.

Counties are configured, not special-cased. `lib/data/services/county_source.dart`
is the registry, and `docs/adding-a-county.md` is the checklist for giving a
county its own services instead of the statewide default.

## Map assistant providers and dictation

Run the app normally, open the map assistant, and use the **AI provider**
dropdown to choose **Anthropic**, **OpenAI**, **Google Gemini**, or **Apple**. No build arguments
are required. Click the settings button beside the dropdown to enter an API
key and optional model for Anthropic, OpenAI, or Google Gemini. Apple uses the on-device
model without a key and reports whether it is ready.

On macOS, Atlas stores provider and model preferences in macOS preferences.
Keys entered in the panel stay in memory until quit. Opening the map, opening
chat, applying settings and switching providers do not access the login
Keychain. On iOS, credentials use Keychain. Web builds use encrypted browser
storage on HTTPS or localhost. Applying
settings or switching providers starts a fresh conversation; switching is
disabled while an answer or dictation is in progress. OpenAI uses the Responses
API with the same GIS tools and instructions as the other providers. Its
default model is `gpt-4.1`; Anthropic defaults to `claude-sonnet-5`.
Google Gemini uses the generateContent API with the same GIS tools and defaults
to `gemini-3.8-flash`. Get a Gemini API key from [Google AI Studio](https://aistudio.google.com/apikey).

The assistant uses the `foundation_models` and `apple_speech` packages from
[jamiewest/core_ai](https://github.com/jamiewest/core_ai). Speech is pinned in
`pubspec.yaml`; Foundation Models is vendored at the same revision with a small
[Xcode compatibility patch](third_party/foundation_models/README.atlas.md). The on-device provider uses Apple's installed system model;
there is no separate model file to choose or bundle. The lower-level `core_ai`
package loads custom `.aimodel` assets and is not needed for this conversation
workflow. These plugin versions require Xcode 27 to build; local inference
requires iOS/macOS 26+, eligible hardware, and Apple Intelligence enabled.

```shell
flutter run -d macos
```

Environment variables and build arguments remain optional startup defaults.
`ATLAS_ASSISTANT_PROVIDER` accepts:

| Value | Behavior |
| --- | --- |
| `auto` (default) | Uses the first configured key in this order: Anthropic, OpenAI, Google Gemini; otherwise selects local Apple inference on native iOS/macOS. |
| `apple` | On-device Apple Foundation Models. No inference API key. |
| `apple-cloud` | Apple Private Cloud Compute, explicitly selected. Requires iOS/macOS 27 and Apple's approved `com.apple.developer.private-cloud-compute` entitlement and provisioning. |
| `anthropic` | Existing agent runtime; uses `ATLAS_ANTHROPIC_API_KEY` and optional `ATLAS_ASSISTANT_MODEL`. |
| `openai` | OpenAI Responses API; uses `ATLAS_OPENAI_API_KEY` and optional `ATLAS_ASSISTANT_MODEL`. |
| `gemini` | Google Gemini generateContent API; uses `ATLAS_GEMINI_API_KEY` and optional `ATLAS_ASSISTANT_MODEL`. |

Apple providers report readiness in the panel and offer retry. They never
silently switch to a cloud provider. The cloud choice is wired, but the app
does not ship a PCC entitlement: enable it in the signed target after Apple
approves access. Cloud quotas and device/account availability still apply.
Apple inference and dictation are unavailable in a web browser; text input
continues to work with the configured Anthropic, OpenAI, or Google Gemini provider.

Open the map assistant, draw an area, and press the microphone. Speech is
transcribed locally in English. Press stop, review or edit the question, then
send it. The app requests microphone access on that first press, and offers
an explicit download if the English speech assets are missing. Closing the
panel stops capture. Typed questions remain available without microphone
permission. With a cloud inference provider, the submitted text goes to that
provider; recorded audio is not sent to it.

Try: “What are the population and median household income for the census
tracts touching this area?” The assistant can inspect the current map, draw
circles/rectangles, list addresses, read the selected parcel, and retrieve
Census figures. It uses **in-process Dart tools**, shared by all providers;
no MCP server is configured or required. It does not yet geocode arbitrary
spoken place names: select the location on the map or provide coordinates.
The Census tool covers the measures declared in `censusVariables`, rather
than arbitrary Census tables.

The assistant also receives camera and layer capabilities before each answer.
Try “Which Flock cameras are in this area?” or “Find the published lidar layers
and turn one on.” The shared tools include:

- `get_map_capabilities`: camera availability, loaded camera samples, active
  overlays, imagery captures, source attribution and limitations.
- `query_map_cameras`: OpenStreetMap ALPR/Flock records for the exact drawn
  shape or viewport, including coordinates, vendor, operator, direction and
  source links. It works with the camera layer hidden, supports `flockOnly`,
  and returns pages of 60 records using `nextOffset`. Queries require live
  mode and an extent spanning at most one degree on each axis.
- `list_map_layers`: lists available portals, then searches one returned
  `portalRoot` for published services, including inactive lidar and elevation
  layers. `query` filters names/themes; `nextOffset` pages through results.
- `describe_map_layer`: reads source metadata and advertised capabilities
  for a returned `layerId`.
- `set_map_layer_visibility`: enables or disables a returned `layerId`, or
  `alpr_cameras`, using the same controls as the map.

Camera records are crowdsourced locations, not a complete inventory or live
feeds. Lidar/elevation layers expose catalog metadata and map rendering;
these tools do not read raster pixels, sample heights or retrieve point clouds.

**Data in this area** checks the drawn area or visible map after zooming in.
Expand the row in the sidebar or compact Layers sheet to see populated layers,
their publishers and the number of sampled records. Select one to draw its
specific sublayer. **Check more layers** continues a partial scan. Public
coverage and server availability vary by area.

**Household education** ranks up to five tracts in the selected county by
estimated households whose householder has a bachelor’s degree or higher.
Select a tract to center the map. The figures come from ACS B25013 via Esri
Living Atlas. Each result carries the available 90% margin of error. This
comparison works without an AI provider or Census API key.

The assistant reads schema, source URLs, sample counts and aggregate
statistics. The app omits owner values and raw feature attributes from
automatic context and tool results. Cloud chat requests explicit permission
to share questions and map context, including selected addresses. Text a user
enters into a question is sent to the chosen provider.

Answers appear in the conversation, and drawn areas remain on the map.
Census responses identify the source and configured dataset (`2023/acs/acs5`).
These are whole-tract figures, not estimates inside the drawn circle; median
values are ranges across tracts. A free Census key is still required by this
app for figures, even with local inference. Map/Census retrieval uses the
network. Long conversations or large tool results can exhaust the local
model's context; start a new conversation and use a smaller area.

Validation:

```shell
flutter test test/apple_assistant_backend_test.dart \
  test/assistant_dictation_test.dart test/map_assistant_test.dart \
  test/map_assistant_tools_test.dart test/host_bootstrap_test.dart
# Real local inference, with fixture Census results and no microphone access:
flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/apple_assistant_test.dart -d macos
```

The native integration test requires a ready Apple Intelligence model. Live
microphone capture and PCC access also need testing on the intended signed
app/device; unit tests cover permission denial, asset download, transcription
updates and cancellation without recording audio.

## Route planning

Use the map’s **Build a route** button, or ask the assistant to route between
places. **Find initial routes** proposes road alternatives; selecting one checks
its ALPR/Flock camera exposure. Valhalla excludes exposed road crossings
and softly favors the selected roads while choosing departures and rejoining.
Every candidate is checked against full camera clearance areas.
Camera queries are cached over a wider corridor; newly discovered cameras can
trigger further road searches within the selected detour time limit. Routes include
draggable stops and turn directions. Unresolved camera areas remain marked on
the best checked path instead of leaving a blank map.
They cannot guarantee camera-free travel or determine lane-specific visibility.
See [routing setup, behavior, and limitations](docs/routing.md).

## iPhone workspace

Phone windows use a map-first toolbar and one expandable workspace sheet.
AI chat, address search, route-stop search, county selection, and external
research open as full-screen views. Chat keeps its draft and reading position
when returning to the map, and the composer stays above the keyboard.
Property details and area CSV exports offer native sharing.

See [iOS UX validation](docs/ios-ux.md) for device tests and remaining manual checks.
