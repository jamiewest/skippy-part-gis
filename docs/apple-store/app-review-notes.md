# Atlas App Review Notes (iOS & macOS)

> Copy the **Notes for Review** section below into App Store Connect when submitting **Atlas** (`com.skippy.riversideAtlas`).

## Release Metadata Summary

| Field | Value |
| --- | --- |
| App Name | Atlas |
| Bundle Identifier | `com.skippy.riversideAtlas` |
| Version / Build | `1.0.0` (`1`) — from `pubspec.yaml` |
| Platforms | iOS / iPadOS (15.0+) and macOS (12.0+) |
| Primary Category | Navigation |
| Secondary Category | Reference |
| Export Compliance | `ITSAppUsesNonExemptEncryption = false` (HTTPS/TLS only) |
| Age Rating | `4+` (no user-generated content feeds, ads, or restricted material) |
| Account / Sign-in Required | None |

---

## Notes for Review (Paste into App Store Connect)

Atlas is a map-first public GIS and civic data explorer for the United States. **No account, sign-in, or API key is required** to use the map, parcel inspector, spatial layer discovery, spot X-ray, or Census tract comparison features.

### Reproducible Reviewer Walkthrough

1. **Public Parcel & Local Owner Inspection (St. Louis City Hall)**
   - Open the county picker and select **St. Louis city, MO** (or search `1200 Market St` in **Find an address**).
   - Enable **Parcel outlines** and tap the parcel at **1200 Market St** (St. Louis City Hall).
   - **What to expect:** Atlas queries the City of St. Louis's published ArcGIS parcel service (`maps6.stlouis-mo.gov/arcgis/rest/services/St_Louis_Parcels/MapServer/0/query`) directly from the device and displays the situs address and the city-published owner field locally in the inspector. St. Louis city and neighboring St. Louis County use separate official municipal/county services.
   - **Privacy & Guideline 5.1 / 5.2 safeguards:** Owner values are never cached in the local SQLite database (Drift schema 7 dropped all legacy owner tables), never included in offline snapshots, diagnostics, or CSV exports, and never sent to any AI assistant or third-party backend. Absent, ambiguous, or withheld fields stop owner lookup automatically.

2. **Multi-Agency Layer Discovery & Spatial Spot X-Ray**
   - Zoom into any US city or county (zoom 9+ or draw a rectangle) and open **Data in this area** (desktop sidebar or compact **Layers** sheet).
   - Use **Topic** filters or **Jurisdiction stack** (`City`, `County & local`, `State`, `Federal`) to browse live public municipal, county, state, and federal ArcGIS services and toggle individual sublayers or server-rendered overlays with publisher symbology and legends.
   - Click **Inspect spot** (desktop toolbar) or **Map tools → Inspect a spot** (compact layout) and tap any point on the map—or tap **What covers this spot?** from a selected parcel—to run a point-in-polygon / identify X-ray across covering government agencies. Failed checks, partial scans, and zero-feature responses are reported distinctly.

3. **Keyless Census Tract Comparison (Household Education)**
   - Select **Riverside County, CA** and expand **Household education** in the sidebar/sheet.
   - Select the top tract (e.g. **Tract 406.09**) to center the map on that Census tract and inspect the ACS 5-year estimate (householders with a bachelor's degree or higher), survey release attribution, and 90% margin of error via Esri's public keyless ACS feature service.

4. **Route Builder & Crowdsourced ALPR Layer (Informational Routing)**
   - Open **Route builder** (bottom toolbar **Route** on phone or FAB on desktop/tablet) to plan driving routes between user-chosen stops via Valhalla (`valhalla1.openstreetmap.de`) and Photon (`photon.komoot.io`).
   - Users can optionally choose **Lower camera exposure** or **Avoid mapped coverage** and filter **All ALPRs, including Flock** vs. **Known Flock readers only**.
   - **Data provenance & safety:** Mapped reader points come strictly from public crowdsourced OpenStreetMap tags (`man_made=surveillance` and `surveillance:type=ALPR`) queried via Overpass API (`overpass-api.de`). Atlas does not access camera feeds, license plate images, or live telemetry, and reports incomplete queries or unmet constraints plainly.

5. **Optional AI Assistant & On-Device Dictation**
   - The AI chat panel is closed by default and AI providers are only initialized when opened.
   - Users can choose **Apple** (on-device Apple Intelligence where supported; Private Cloud Compute is hidden unless explicitly enabled at build time with an approved entitlement) or enter their own API key for **Anthropic**, **OpenAI**, or **Google Gemini**.
   - Before sending any message to a cloud provider, Atlas displays an explicit permission dialog naming the recipient provider (`Share this chat with <Provider>?`) and explaining what allowlisted map context may be included (viewport bounds, selected situs address/APN, GIS field names, Census estimates; owner values are always excluded).
   - On macOS, user-entered API keys are kept in memory only for the current session (never read from or written to the macOS login Keychain). On iOS/iPadOS, keys are stored locally in the iOS Keychain until cleared.
   - Dictation (microphone button in the assistant composer) uses on-device Apple speech recognition (`SpeechAnalyzer` / `SFSpeechRecognizer`) and only requests Microphone and Speech Recognition permissions when tapped.

6. **External Web Research & Default Basemap**
   - Tapping **Research** on a selected property or **Research source** on a layer opens the URL in an in-app Safari sheet (`SFSafariViewController` on iOS via `url_launcher`) or the default browser on macOS, without an embedded `WKWebView`.
   - Default topographic basemap tiles load over HTTPS from **USGS The National Map** (`basemap.nationalmap.gov`, U.S. Federal Public Domain) unless a custom tile template is configured at build time (`ATLAS_BASEMAP_TILE_URL`).

### Entitlements & Usage Descriptions Justification

- **macOS App Sandbox (`Release.entitlements`)**:
  - `com.apple.security.app-sandbox`: App Sandbox enabled.
  - `com.apple.security.network.client`: Outbound HTTPS connections from the user's device to public GIS/Census/USGS/OpenStreetMap endpoints and user-selected AI providers.
  - `com.apple.security.device.audio-input`: Optional voice dictation in the assistant composer.
  - `com.apple.security.files.user-selected.read-write`: Used only when the user clicks **Save CSV** on a drawn-area address export and explicitly picks a destination in the native macOS `NSSavePanel` (`MainFlutterWindow.swift`).
- **iOS (`Info.plist`)**:
  - `NSMicrophoneUsageDescription` & `NSSpeechRecognitionUsageDescription`: Requested only if the user taps the dictation microphone in the AI assistant composer.
  - `UIFileSharingEnabled` & `LSSupportsOpeningDocumentsInPlace`: Allows the user to access CSV address exports saved via **Save CSV** inside the **Atlas** folder in the iOS **Files** app. The app's internal SQLite snapshot database (`riverside_atlas`) is stored separately in `Application Support` so database files are never exposed in the Files app.

---

## Remaining Pre-Submission Work (Outside This Docs/Config Pass)

- [x] **Design and implement dedicated Settings and About pages** (accessible from the desktop/tablet sidebar Settings button, phone **Map tools → Settings / About Atlas**, and macOS `Atlas → Settings…` `⌘,`):
  - **Settings page:** persisted theme mode (`System` / `Light` / `Dark`), active county live/offline data-mode & snapshot summary, AI assistant & privacy summary (without pre-initializing AI), and About/Licenses navigation.
  - **About page:** app version/copyright, in-app Privacy summary (plus optional `ATLAS_PRIVACY_POLICY_URL` and `ATLAS_SUPPORT_URL` links), USGS / OpenStreetMap (ODbL) / U.S. Census / Esri / agency / Photon / Valhalla attributions, and Open Source Licenses (`showLicensePage`).
- [x] **Replace embedded Google Search `WKWebView` with `SFSafariViewController` / external browser handoff** (`webview_flutter` removed).
- [x] **Replace `tile.openstreetmap.org` default basemap with public-domain USGS The National Map** (and `--dart-define=ATLAS_BASEMAP_TILE_URL` override).
- [x] **Move Drift SQLite database to `Application Support`** so `Documents/` in the iOS Files app contains only user-saved CSV exports.
- [ ] **Publish the Privacy Policy** at a stable HTTPS URL (see [privacy-policy.md](privacy-policy.md)), pass `--dart-define=ATLAS_PRIVACY_POLICY_URL=https://...` (and `--dart-define=ATLAS_SUPPORT_URL=https://...`) on release builds, replace `[TODO]` placeholders, and add that URL to App Store Connect.
- [ ] **Archive & upload via Xcode** with Distribution signing certificates (`Mac App Distribution` / `Apple Distribution`) and provisioning profiles for team `U352758U5C`.
