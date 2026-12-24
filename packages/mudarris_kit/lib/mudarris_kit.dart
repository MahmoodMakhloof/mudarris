/// App-level Mudarris («مدرِس») widgets on top of `mudarris_design` that need
/// `mudarris_api` types: amounts, digit-normalising text controllers, status
/// pill tones, the stale-data banner, skeletons and branding accents.
///
/// The core widgets (`MdButton`, `MdTextField`, `MdPill`, ...) live in
/// `mudarris_design`; this package never re-creates them.
library;

export 'src/accent.dart';
export 'src/amount_text.dart';
export 'src/app_update.dart';
export 'src/normalizing_controller.dart';
export 'src/server_trust.dart';
export 'src/skeleton.dart';
export 'src/stale_banner.dart';
export 'src/status_pills.dart';
