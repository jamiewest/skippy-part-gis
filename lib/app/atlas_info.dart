/// Release identity, legal copyright, and optional support/privacy URLs.
const atlasAppName = 'Atlas';
const atlasVersion = String.fromEnvironment(
  'ATLAS_VERSION',
  defaultValue: '1.0.0',
);
const atlasBuildNumber = String.fromEnvironment(
  'ATLAS_BUILD_NUMBER',
  defaultValue: '1',
);
const atlasCopyright = 'Copyright © 2026 Skippy. All rights reserved.';

/// Compile-time gate for Apple Private Cloud Compute (requires entitlement).
const atlasEnableApplePrivateCloud = bool.fromEnvironment(
  'ATLAS_ENABLE_APPLE_PRIVATE_CLOUD',
);

/// Compile-time gate for Route Builder & ALPR avoidance routing.
const atlasEnableRouting = bool.fromEnvironment('ATLAS_ENABLE_ROUTING');

/// Default public-domain U.S. topographic basemap tile template.
const defaultBasemapTileUrl =
    'https://basemap.nationalmap.gov/arcgis/rest/services/USGSTopo/MapServer/tile/{z}/{y}/{x}';

/// Attribution label for [defaultBasemapTileUrl].
const defaultBasemapAttribution = 'USGS The National Map';

/// Attribution URL for [defaultBasemapTileUrl].
const defaultBasemapAttributionUrl =
    'https://www.usgs.gov/programs/national-geospatial-program/national-map';

const _customBasemapTileUrl = String.fromEnvironment('ATLAS_BASEMAP_TILE_URL');
const _customBasemapAttribution = String.fromEnvironment(
  'ATLAS_BASEMAP_ATTRIBUTION',
);
const _customBasemapAttributionUrl = String.fromEnvironment(
  'ATLAS_BASEMAP_ATTRIBUTION_URL',
);
const _customBasemapMaxZoom = int.fromEnvironment('ATLAS_BASEMAP_MAX_ZOOM');

/// Whether a custom basemap tile template was supplied via `--dart-define`.
bool get atlasUsesCustomBasemap => _customBasemapTileUrl.trim().isNotEmpty;

/// Active basemap tile URL template.
String get atlasBasemapTileUrl => atlasUsesCustomBasemap
    ? _customBasemapTileUrl.trim()
    : defaultBasemapTileUrl;

/// Active basemap attribution string.
String get atlasBasemapAttribution =>
    _customBasemapAttribution.trim().isNotEmpty
    ? _customBasemapAttribution.trim()
    : (atlasUsesCustomBasemap ? 'Custom basemap' : defaultBasemapAttribution);

/// Parsed attribution link for the active basemap, if any.
Uri? get atlasBasemapAttributionUri {
  final custom = _customBasemapAttributionUrl.trim();
  if (custom.isNotEmpty) {
    final uri = Uri.tryParse(custom);
    return uri != null && uri.hasScheme ? uri : null;
  }
  return atlasUsesCustomBasemap ? null : Uri.parse(defaultBasemapAttributionUrl);
}

/// Maximum native tile zoom supported by the active basemap.
int get atlasBasemapMaxNativeZoom => _customBasemapMaxZoom > 0
    ? _customBasemapMaxZoom
    : (atlasUsesCustomBasemap ? 19 : 16);

/// Optional HTTPS privacy policy URL supplied at build time via
/// `--dart-define=ATLAS_PRIVACY_POLICY_URL=https://...`.
const atlasPrivacyPolicyUrl = String.fromEnvironment('ATLAS_PRIVACY_POLICY_URL');

/// Optional HTTPS support URL supplied at build time via
/// `--dart-define=ATLAS_SUPPORT_URL=https://...`.
const atlasSupportUrl = String.fromEnvironment('ATLAS_SUPPORT_URL');

/// Parsed [atlasPrivacyPolicyUrl] when configured and non-empty.
Uri? get atlasPrivacyPolicyUri {
  final raw = atlasPrivacyPolicyUrl.trim();
  if (raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  return uri != null && uri.hasScheme ? uri : null;
}

/// Parsed [atlasSupportUrl] when configured and non-empty.
Uri? get atlasSupportUri {
  final raw = atlasSupportUrl.trim();
  if (raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  return uri != null && uri.hasScheme ? uri : null;
}
