# Route planning

Open **Build a route** (the route icon on the map). Choose addresses, places,
coordinates, or use each stop's pin button to pick on the map. Add, remove,
reorder, or reverse up to eight stops. Tap **Find initial routes** to display
road alternatives without waiting for camera checks. Select a route card or
**Use selected route** to check that route and search for local camera detours.
Progress and remaining camera areas stay visible while the search runs. Click
directions to locate a maneuver, and drag numbered map markers to recalculate. Copy directions includes the coverage limitations.

## Drag a route onto another street

Drag the selected line (blue, red, or orange) onto a nearby drivable street.
A white handle snaps to the street; a purple dotted line previews the new road
route after a short pause. The preview has **not** been checked for cameras.
Release to rebuild directions, time, distance, and camera coverage over the
new corridors. The map stays in place; use **Fit route** to reframe it.

Each successful drag adds an unnumbered shaping point without adding a stop.
Further drags keep earlier street choices. Move a handle to change its street,
or use **Chosen streets** in the route panel to remove a point, **Undo** an
edit, or **Reset route edits**. These actions also reroute and recheck cameras.
Up to eight shaping points can be used alongside the existing eight stops.

Chosen streets remain mandatory even when they cross mapped camera coverage.
The maximum detour applies beyond the fastest route through those streets;
unmet avoidance and incomplete camera queries remain visible. The best checked
route stays on the map with remaining camera areas marked, even when strict
avoidance cannot be satisfied. Unverified routes are labeled explicitly.
A snapping or routing failure keeps the previous route. Escape or pointer cancellation cancels a drag.

Snapping uses the nearest eligible road within 24 screen pixels and at most
75 meters. Zoom in to distinguish nearby roads. A route must follow the chosen
road geometry, rather than merely intersect it. Roads unavailable to driving,
disconnected streets, or a chosen point requiring an illegal turn may fail.
Geometrically overlapping road levels remain limited by the provider's road
correlation; this is not lane-level editing.

Route previews debounce for 350 ms, with at most one preview operation in flight
and no more than one start per second. Only release invokes camera queries and
the full avoidance search. Later edits, cancellation, and county changes discard
late responses. Settings changes keep shaping points; changing, reordering,
reversing, or replacing stops clears them and undo history. Edits are session-only.
Area selection and stop picking take precedence over line dragging.

The assistant uses the same planner and state. For example:

> Route me from Riverside City Hall to the Riverside Municipal Airport, avoid
> mapped ALPR coverage, and allow up to 15 extra minutes.

Numbered address searches first check the current county address records,
then Photon. House numbers are preserved, and street-only or different-house
Photon results are rejected. Include a city or ZIP to distinguish matches;
if no numbered match exists, pick the exact location on the map. Street
suffixes are normalized for county prefix searches. Editing a stop retains
its full address, and changing search text invalidates older results. Selected
results are saved before search closes, independently of keyboard-driven panel
rebuilds. A persistent status line shows saved stop count, routing progress,
errors, and when no route meets avoidance.
Place searches return candidates; ambiguous addresses need clarification.
Routing supports driving on roads, with estimated travel times. This is a
route planner, not live GPS navigation, voice guidance, or live traffic.

## Preferences

- **Fastest:** shortest travel time among returned candidates; still reports
  estimated camera exposure when the camera query succeeds.
- **Lower camera exposure:** minimizes the number of intersected camera
  footprints among checked candidates within the detour limit, then travel time.
- **Avoid mapped coverage (default):** requires zero footprint intersections and a
  completed camera query within the detour limit to report success. If no
  candidate qualifies, the best checked route and directions remain visible,
  with remaining camera areas marked and avoidance labeled unsatisfied. Retry,
  increase the detour limit, or choose another initial route.

The default reader filter includes all ALPR vendors, including Flock. Flock-only
uses explicit manufacturer/brand evidence and excludes unknown vendors.
Missing direction is treated conservatively; it is never taken as evidence
that a reader cannot see a road.

## Geometry and search limits

The analyzer intersects complete polyline segments with estimated viewing
footprints, including segments whose endpoints lie outside the footprint.
All readers use a 150 m clearance buffer, even with a known bearing. The
90 m, 50° display cones remain illustrative: mapped direction and road
centerlines do not establish which nearby lanes a reader can capture. Route
overlays show the clearance actually used for avoidance. This conservative
margin can exclude nearby roads behind or beside a reader; it is a routing
policy, not a claim about measured optics or physical line of sight.

Both travel directions count within clearance. Ways and relations use their
reported centers. OSM's inventory is incomplete, so clearance from mapped
readers is not a guarantee against capture.

Readers loaded by the map are also retained by the planner for this workspace,
including when the map layer is later hidden. A corridor response cannot erase
those readers. If a new map reader intersects a displayed avoidance route,
the route remains visible with that camera marked and a prompt to retry.

The planner first obtains ordinary Valhalla alternatives without querying
cameras. Only after selection does it query and analyze the selected corridor.
The selected route's travel time is the detour baseline, including on retries.

Camera checks prefetch a corridor extending at least 2 km from the path in
0.05° grid cells. Nearby cameras are included before the first bypass request,
not just cameras intersecting the original line. Completed query batches are
cached for 10 minutes (at most eight batches); subsequent corridors query only
uncovered cells. Failed or partial queries never populate the coverage cache.
A transient HTTP 502, 503, or 504 response is retried once after one second;
rate-limited responses are not immediately retried.
A cache hit retains the original fetch time. If wide prefetch exceeds the
120-cell limit, the service checks the full route with at least 200 m padding.

Each avoidance request excludes the **exposed road crossings encountered so far**
using Valhalla's `exclude_locations`. Points lie on the provider's road geometry,
inside an exposed segment rather than on a camera pole or at a junction. Each
continuous visit to a camera area contributes a crossing; another road through
the same area contributes another. Every candidate is still checked against
the full 150 m footprints of **all known cameras**, including prefetched readers.
The public server limits requests to 50 exclusion locations, 10,000 m total
polygon perimeter, and 100 polygon vertices. Above 50 crossings, nearby points
are grouped into enclosing search radii of at most 200 m. Isolated overflow
groups use compact triangular polygons enclosing their road points; larger
groups stay in the location allowance to reduce polygon perimeter. No crossing
is dropped to fit a limit. Grouping can exclude additional nearby roads. If a
request still exceeds capacity, it remains an explicit failed search, never
verified success.

The request also sends the selected road geometry as a `linear_cost_factors`
GeoJSON LineString with factor `0.8`. This gently favors the original corridor while allowing Valhalla
to choose where to leave and rejoin. There are no automatic departure/rejoin
waypoints. Only numbered stops and manually chosen streets are mandatory.
The app uses Valhalla's HTTP API; it does not embed a native engine or FFI.

The engine uses automobile access and turn restrictions with hierarchy pruning
disabled for avoidance requests. It can return alternative routes, and the app
checks actual travel time against the selected-route detour allowance. If the
preferred route search fails or exceeds the limit, a second request removes
only the soft corridor preference. Road exclusions and chosen streets remain
mandatory. This also provides a fallback when a provider cannot apply linear
cost factors. Provider warnings and error details appear in Coverage and method.

Every accepted candidate is a complete provider road route with provider
directions. The app verifies manual street traversal and travel time, and never
stitches unrelated polylines. A candidate with camera intersections can inform
the next search but cannot satisfy strict avoidance.
The full candidate corridor is checked against cached cells plus fresh queries
for newly reached cells. Exposed crossings are added to the exclusions for the
next complete road search. All prior road exclusions remain active, including
crossings identified using partial queries and cameras loaded by the map.

Search ends when a checked route avoids all known cameras, when both costing
requests have been tried for the same set of exposed road crossings, or after 40 requests.
Identical failed searches are not repeated to fill the budget. Rejection counts
explain unmet street choices, duplicate routes, incomplete
camera checks, or travel times beyond the limit. A failed search is not proof
that no qualifying path exists.

The best checked path remains visible with unresolved camera areas marked if
strict avoidance fails. Display ranking favors completed checks, fewer camera
intersections, then travel time. **Retry camera detours** searches again from
the displayed path while keeping the original travel-time allowance. Cancel
retains the latest displayed path and its coverage status. A new initial-route
search lets the user choose a different corridor.

Road exclusions can remove both directions of an exposed road edge.
This policy is not lane-specific and cannot establish which lanes a reader
actually captures. Camera requests are capped at 120 cells and 10,000 records;
oversized routes, timeouts, malformed records, and partial responses remain
unverified. Strict avoidance requires a completed check of the candidate's own
corridor with no intersections against all known readers. Camera querying is
independent of zoom, county boundaries, and ALPR layer visibility.

## Services and configuration

Defaults for modest interactive prototype use:

| Setting | Default |
| --- | --- |
| `ATLAS_ROUTING_URL` | `https://valhalla1.openstreetmap.de/route` |
| `ATLAS_ROUTE_SNAP_URL` | Same endpoint with its last path component replaced by `locate` |
| `ATLAS_GEOCODING_URL` | `https://photon.komoot.io/api/` |
| `ATLAS_ROUTE_CAMERA_URL` | `https://overpass-api.de/api/interpreter` |

Use full endpoint URLs. Snapping retains the routing endpoint’s query options;
set `ATLAS_ROUTE_SNAP_URL` when a proxy uses a different locate URL. Native builds accept environment variables; native and
web builds accept `--dart-define`. For example:

```sh
flutter run -d macos \
  --dart-define=ATLAS_ROUTING_URL=http://localhost:8002/route
```

Self-host or arrange suitable hosted capacity before broad deployment. Public
demo services can throttle or become unavailable. Geocoding is explicitly
submitted, not requested on every keystroke. Routing/camera requests have
timeouts and bounded retry-by-detour counts. Web endpoints must support CORS;
HTTPS applications need HTTPS endpoints or a suitable same-origin proxy.

Endpoints receive the requested places/stops/corridor areas. No route history
or plate-read data is stored. Route and camera services remain online even if
parcel data uses an offline snapshot; the route panel identifies online routing.

The engine returns route geometry and turn instructions; the AI does not
invent roads or directions. Provider-independent contracts are in
`lib/domain/repositories/routing_repository.dart`; exposure and orchestration
are in `lib/domain/services`; Flutter state and widgets are under the map feature.
County changes dispose and cancel that county's route state. Editing, clearing,
or cancelling invalidates pending results so late responses cannot overwrite
the current route.

## References

- [Valhalla route API](https://valhalla.github.io/valhalla/api/route/api-reference/)
- [Photon usage and demo-server limits](https://github.com/komoot/photon)
- [OpenStreetMap attribution](https://www.openstreetmap.org/copyright)

## Verification

```sh
flutter analyze --no-pub
flutter test --no-pub test/route_exposure_test.dart test/route_planner_test.dart \
  test/routing_services_test.dart test/route_camera_cache_test.dart test/route_geocoding_test.dart \
  test/route_search_widget_test.dart test/route_assistant_tools_test.dart \
  test/route_builder_widget_test.dart test/route_editing_test.dart \
  test/route_drag_widget_test.dart test/route_snapping_service_test.dart
```

To run an explicit live-service smoke test (makes public API requests):

```sh
flutter test --no-pub tool/check_routing_test.dart tool/check_route_editing_test.dart
```

Platform interaction checks (the native smoke test uses deterministic routing
and camera fixtures to exercise dragging and Undo in the actual map screen):

```sh
flutter test --no-pub --platform chrome test/route_drag_widget_test.dart
flutter test --no-pub -d macos integration_test/route_editing_test.dart
flutter test --no-pub -d <iphone-simulator-id> integration_test/route_search_test.dart
```
