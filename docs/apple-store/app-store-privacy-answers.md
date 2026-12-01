# App Store Connect App Privacy & Privacy Manifest Reference

## 1. App Store Connect App Privacy Questionnaire

Based on the current codebase (`release/apple-store-readiness`):

- **Do you or your third-party partners collect data from this app?**
  - **Developer-collected data:** **No** — Atlas has no developer backend, no user accounts, no analytics, no crash reporting SDK, and no advertising/tracking SDKs.
  - **Note for App Review / compliance:** When a user actively searches, pans the map, taps **Research** (which opens `SFSafariViewController` / external browser), or configures their own third-party AI API key, requests go directly from the user's device to those independent public GIS endpoints or the user-chosen AI provider (covered in [privacy-policy.md](privacy-policy.md) and gated by the in-app cloud consent prompt).
- **Data Used to Track You:** **None** (`NSPrivacyTracking = false` across app and plugin manifests).
- **Data Linked to You:** **None**.
- **Data Not Linked to You:** **None** collected by developer.

---

## 2. App-Level `PrivacyInfo.xcprivacy` Declarations

Added to both `ios/Runner/PrivacyInfo.xcprivacy` and `macos/Runner/PrivacyInfo.xcprivacy` and registered in both Xcode projects' `Resources` build phases:

| Field / API Category | Declared Value / Reason | Justification in Codebase |
| --- | --- | --- |
| `NSPrivacyTracking` | `false` | No cross-app or cross-site tracking |
| `NSPrivacyTrackingDomains` | `[]` | None |
| `NSPrivacyCollectedDataTypes` | `[]` | No developer data collection |
| `NSPrivacyAccessedAPICategoryUserDefaults` | `CA92.1` | `shared_preferences_foundation` (`AssistantSettingsStore` on macOS, `SharedPreferences`) |
| `NSPrivacyAccessedAPICategoryFileTimestamp` | `C617.1` | Local SQLite DB (`drift` / `sqlite3` in `Application Support`), `path_provider`, and `csv_export_native.dart` inside app container |

---

## 3. Native Apple Pod Audit (ITMS-90683 & Privacy Manifests)

Removing the unused `agents_flutter: ^0.8.0` dependency from `pubspec.yaml` eliminated **10 unused transitive native Apple pods** (including `geolocator_apple`, which links `CoreLocation` and can trigger **ITMS-90683** missing-purpose-string rejections):

| Removed Unused Native Pods | Reason Removed |
| --- | --- |
| `geolocator_apple` | Transitive via `agents_flutter`; Atlas does not use device GPS/CoreLocation |
| `geocoding_darwin` | Transitive via `agents_flutter`; Atlas uses ArcGIS/Census/Photon HTTP APIs |
| `flutter_inappwebview_ios` / `_macos` | Transitive via `agents_flutter`; unused |
| `webview_flutter_wkwebview` | Removed from `pubspec.yaml`; **Research** now uses `url_launcher` (`SFSafariViewController` on iOS / external browser on macOS) |
| `background_downloader` | Transitive via `agents_flutter`; unused |
| `connectivity_plus`, `network_info_plus` | Transitive via `agents_flutter`; unused |
| `device_info_plus`, `flutter_timezone`, `package_info_plus`, `wakelock_plus` | Transitive via `agents_flutter`; unused |

### Remaining Native Pods Linked in iOS (8) & macOS (7)

Every remaining CocoaPod ships its own `PrivacyInfo.xcprivacy` (plus `OrderedSet` transitive pod):

| Pod | iOS | macOS | Privacy Manifest Present | Notes |
| --- | --- | --- | --- | --- |
| `apple_speech` | Yes | Yes | Yes (`Resources/PrivacyInfo.xcprivacy`) | Imports `Speech` (`SFSpeechRecognizer`, `SpeechAnalyzer`) & `AVFoundation` → requires both `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` (both present in `Info.plist`) |
| `foundation_models` (local `third_party/foundation_models`) | Yes | Yes | Yes (`Resources/PrivacyInfo.xcprivacy`) | On-device Apple Intelligence bridge |
| `flutter_secure_storage_darwin` | Yes | Yes | Yes (`Resources/PrivacyInfo.xcprivacy`) | Used on iOS only (`AssistantSettingsStore.sessionKeysOnly` is `true` on macOS) |
| `shared_preferences_foundation` | Yes | Yes | Yes (`Resources/PrivacyInfo.xcprivacy`) | `UserDefaults` (`CA92.1`) |
| `share_plus` | Yes | Yes | Yes (`PrivacyInfo.xcprivacy`) | Native share sheet (`ContentSharing`) |
| `url_launcher_ios` / `url_launcher_macos` | Yes | Yes | Yes (`Resources/PrivacyInfo.xcprivacy`) | External links and `SFSafariViewController` research handoff |
| `integration_test` | Yes (dev) | No | N/A (dev dependency) | Excluded from release archives unless testing |
