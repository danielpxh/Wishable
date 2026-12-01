/// Building share links (sharing spec).
///
/// A share link opens the web build of Wishable on the visitor route
/// `/s/<token>`. The app uses Flutter's default hash URL strategy, so the
/// route goes in the fragment: `https://app.example.com/#/s/<token>`. That
/// works on any static host without server-side rewrites.
library wishable.application.account.share_links;

import '../../domain/account/sharing.dart';

/// The public URL of the deployed web app, from `--dart-define`.
///
/// Native builds need this to produce links friends can open. Web builds fall
/// back to the address they are served from.
const String kWebAppUrl =
    String.fromEnvironment('WISHABLE_WEB_URL', defaultValue: '');

/// The visitor route path for [token], e.g. `/s/abc123`.
String sharePath(ShareToken token) => '/s/$token';

/// Builds the link for [token] on the web app at [appBase].
///
/// Any query or fragment on [appBase] is dropped (a web build may be sitting
/// on `/#/settings` when this runs), and the path is kept so an app hosted
/// under a sub-path still resolves.
Uri shareLinkFor(Uri appBase, ShareToken token) {
  String path = appBase.path;
  if (path.isEmpty) {
    path = '/';
  } else if (!path.endsWith('/')) {
    // A file name such as /app/index.html stays; a bare directory gets "/".
    if (!path.split('/').last.contains('.')) {
      path = '$path/';
    }
  }
  return Uri(
    scheme: appBase.scheme,
    host: appBase.host,
    port: appBase.hasPort ? appBase.port : null,
    path: path,
    fragment: sharePath(token),
  );
}

/// The web app base to build links from, or `null` when this build cannot
/// produce a link friends can open.
///
/// [configured] is [kWebAppUrl]; [servedFrom] is `Uri.base` on web and `null`
/// elsewhere.
Uri? resolveWebAppBase({required String configured, Uri? servedFrom}) {
  if (configured.isNotEmpty) {
    final Uri? parsed = Uri.tryParse(configured);
    if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
      return parsed;
    }
  }
  if (servedFrom != null &&
      (servedFrom.scheme == 'http' || servedFrom.scheme == 'https')) {
    return servedFrom;
  }
  return null;
}
