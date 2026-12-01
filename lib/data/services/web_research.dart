import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// Callback that opens an external research URL.
typedef WebResearchLauncher = Future<bool> Function(Uri uri);

/// Builds the Google search URL for a selected street address or query.
Uri googleResearchUri(String query) =>
    Uri.https('www.google.com', '/search', {'q': query});

/// Opens [uri] using an in-app Safari/Chrome browser sheet on mobile, or the
/// default browser on desktop and web.
Future<bool> launchWebResearch(Uri uri) async {
  final useInAppBrowser =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  try {
    return await launchUrl(
      uri,
      mode: useInAppBrowser
          ? LaunchMode.inAppBrowserView
          : LaunchMode.externalApplication,
    );
  } catch (_) {
    return false;
  }
}
