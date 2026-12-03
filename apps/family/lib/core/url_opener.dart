import 'package:url_launcher/url_launcher.dart';

/// Opens an external link. An interface so tests never launch anything.
abstract interface class UrlOpener {
  /// True when something handled [uri].
  Future<bool> open(Uri uri);
}

/// The production opener: another app (WhatsApp, a browser) takes the link.
class UrlLauncherOpener implements UrlOpener {
  const UrlLauncherOpener();

  @override
  Future<bool> open(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object {
      return false;
    }
  }
}
