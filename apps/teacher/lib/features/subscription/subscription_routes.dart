import 'package:url_launcher/url_launcher.dart';

/// المزيد > الاشتراك. Visible to every signed-in staff member (read only); the paying
/// actions inside are owner only. A top-level /more section: no nested pages (the plan
/// comparison is a sheet), so `_moreRedirect` needs no extra rule.
const kSubscriptionRoute = '/more/subscription';

/// Google Play mitigation hook (spec §14): when Play objects to a purchase flow started
/// from the app, flip this to false. The screen then shows status only: no upgrade,
/// renew or plan-change button anywhere, and the limit sheet explains instead of selling.
const bool kBillingInAppCta = true;

/// Opens [url]; tests record the call. The checkout page always opens in the external
/// browser (`LaunchMode.externalApplication`), never in a webview inside the app.
typedef UrlOpener = Future<bool> Function(Uri url, {required LaunchMode mode});

/// The platform opener.
Future<bool> launchExternalUrl(Uri url, {required LaunchMode mode}) =>
    launchUrl(url, mode: mode);
