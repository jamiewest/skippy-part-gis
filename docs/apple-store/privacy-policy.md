# Atlas Privacy Policy

> **Draft for publication** — Replace `[TODO: ...]` placeholders with your live support email and public policy URL before submitting to App Store Connect.

**Effective Date:** `[TODO: YYYY-MM-DD]`  
**App:** Atlas (`dev.jamiewest.skippy`)  
**Developer:** Skippy (`[TODO: Legal Entity / Developer Name]`)  
**Contact:** `[TODO: privacy@example.com]`  
**Public Policy URL:** `[TODO: https://example.com/atlas/privacy]`

---

## 1. Summary

Atlas is a map-first public GIS explorer. We do not require user accounts, we do not operate a developer backend that collects your data, and we do not include advertising or third-party analytics/tracking SDKs.

## 2. Information Stored Locally on Your Device

- **Offline Map Snapshots & Settings:** When you download an offline county or area snapshot, Atlas stores public address points and parcel boundaries in a local SQLite database inside the app's `Application Support` directory and stores app preferences in standard platform preferences (`UserDefaults` / `SharedPreferences`) on your device.
  - Published parcel **owner names are never cached** in the local database (Drift schema 7 removes legacy owner tables) and are excluded from offline snapshots and diagnostics.
- **Optional AI Provider Settings & API Keys:**
  - **macOS:** Provider and model selections are stored in local preferences; any cloud API key you enter is kept **in memory only** for the active session and is cleared when you quit Atlas. Atlas never reads, writes, or migrates macOS login Keychain items.
  - **iOS / iPadOS:** If you enter a third-party AI provider API key, it is stored locally in the iOS Keychain (`flutter_secure_storage`) on your device until you clear it.
- **CSV Exports:** Address-list CSV exports are saved only when you choose **Save CSV** or **Share CSV** (via the native Save panel on macOS, or the app's Files folder / share sheet on iOS).

## 3. Direct Queries to Public GIS & Map Services

When you pan the map, search places, inspect parcels, check **Data in this area**, run **Inspect spot**, or calculate a route, your device connects directly via HTTPS to third-party public services, which receive standard network metadata (such as your IP address and the geographic bounds, coordinates, or search query requested):

- **Basemaps & Crowdsourced Layers:** U.S. Geological Survey The National Map (`basemap.nationalmap.gov`, public domain) by default, Overpass API (`overpass-api.de`) for optional license-plate reader overlays, and (when routing is enabled) Photon (`photon.komoot.io`) for place geocoding and Valhalla (`valhalla1.openstreetmap.de`) for routing.
- **Government & Public GIS Portals:** U.S. Census Bureau (`tigerweb.geo.census.gov`, `api.census.gov`), Esri ArcGIS Online (`www.arcgis.com`, `services.arcgis.com`), and municipal, county, state, and federal ArcGIS REST services covering the map viewport (for example, Riverside County, San Bernardino County, City of St. Louis, St. Louis County, NOAA, USDA, and state GIS portals).
- **Optional Web Search Handoff:** If you tap **Research** on a selected record or layer source, Atlas opens the search URL in an in-app Safari sheet (`SFSafariViewController` on iOS) or your default browser (`macOS` / web). That browser session is governed by Google's or the destination site's own privacy policy.

## 4. Optional AI Map Assistant

The AI assistant is closed by default and is not initialized until you open the chat panel.

- **On-Device Apple Intelligence:** When **Apple** is selected with Private Cloud Compute disabled, prompts run on-device using Apple Foundation Models. If you enable **Private Cloud Compute**, Apple's privacy policy and Private Cloud Compute terms apply.
- **Third-Party Cloud Providers (Bring Your Own Key):** If you configure **Anthropic**, **OpenAI**, or **Google Gemini** with your own API key, Atlas asks for your explicit permission in-app before sending any prompt to that named provider (`Share this chat with <Provider>?`).
  - Prompts may include text you type or dictate, the active map viewport/area, selected situs addresses or parcel numbers (APNs), GIS schema/field names, and aggregate Census estimates.
  - **Parcel owner values and raw full-feature attribute payloads are excluded** from automatic assistant context and tool responses.

## 5. Optional Voice Dictation (Microphone & Speech Recognition)

If you tap the microphone button in the assistant composer, Atlas requests **Microphone** and **Speech Recognition** permissions to transcribe your question on-device using Apple's Speech framework (`SpeechAnalyzer` / `SFSpeechRecognizer`). Audio is not recorded or uploaded to any Skippy server.

## 6. Children's Privacy & Data Retention

Atlas does not knowingly collect personal information from anyone, including children under 13. Because Skippy operates no user-data servers, all locally stored preferences, snapshots, and iOS Keychain credentials remain solely under your control and are removed when you clear them in the app or uninstall Atlas.

## 7. Changes & Contact

Updates to this policy will be posted at `[TODO: public policy URL]`. For privacy questions, contact `[TODO: privacy@example.com]`.
