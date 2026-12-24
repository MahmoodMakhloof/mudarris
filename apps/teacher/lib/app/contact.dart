import '../features/money/receipt_share.dart' show LinkLauncher, launchExternal;
import 'env.dart';

const kContactLabel = 'كلّمنا';

/// The website's page with the number and the mail of the people who run the platform. A page, not the number itself: the
/// owner changes it in the admin panel, and every installed app follows.
final Uri contactUri = Uri.parse('${Env.webBaseUrl}/contact');

/// What is kept about whom, and for how long.
final Uri privacyUri = Uri.parse('${Env.webBaseUrl}/privacy');

Future<bool> openContact([LinkLauncher? launch]) =>
    (launch ?? launchExternal)(contactUri);
