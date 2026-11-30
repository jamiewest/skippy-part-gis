/// Release identity, legal copyright, and optional support/privacy URLs.
const atlasAppName = 'Atlas';
const atlasVersion = '1.0.0';
const atlasBuildNumber = '1';
const atlasCopyright = 'Copyright © 2026 Skippy. All rights reserved.';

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
