import 'dart:convert';

import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/tables.dart';
import '../sync/command_specs.dart';

/// `profile.patch` wire keys that live under `billing` in the feed (`billingMode` is
/// `billing.mode`, the rest drop the prefix-free name as is).
const Map<String, String> kBillingWireToFeed = {
  'billingMode': 'mode',
  'billDay': 'billDay',
  'halfMonthThreshold': 'halfMonthThreshold',
  'graceDays': 'graceDays',
  'siblingDiscountPercent': 'siblingDiscountPercent',
  'exemptionReasons': 'exemptionReasons',
};

/// Every field `profile.patch` accepts (strict schema, `settings/profile.commands.ts`).
final Set<String> kProfilePatchFields = {
  'displayName',
  'honorific',
  'gender',
  'subjects',
  'gradesTaught',
  'timezone',
  'currency',
  'contactPhone',
  'payWallet',
  'payInstapay',
  'slogan',
  'bio',
  'registrationOpen',
  'accent',
  'pageShowSchedule',
  'dailySummaryEnabled',
  'dailySummaryHour',
  'quietHoursStart',
  'quietHoursEnd',
  'feeReminders',
  ...kBillingWireToFeed.keys,
};

const _manageSettings = 'manage_settings';

/// The command specs of this task; `kCommandSpecs` is built from them.
final Map<String, CommandSpec> profileSpecs = {
  'profile.patch': const CommandSpec(
    type: 'profile.patch',
    permission: _manageSettings,
    labelAr: 'تعديل إعدادات الحساب',
    applyLocal: _applyProfilePatch,
  ),
  'teacher_link.set': const CommandSpec(
    type: 'teacher_link.set',
    permission: _manageSettings,
    labelAr: 'حفظ رابط',
    applyLocal: _applyLinkSet,
  ),
  'teacher_link.delete': const CommandSpec(
    type: 'teacher_link.delete',
    permission: _manageSettings,
    labelAr: 'حذف رابط',
    applyLocal: _applyLinkDelete,
  ),
};

/// Merges the patched fields into the stored profile (billing keys nested). Only the
/// named fields are written, so re-running it after a feed page leaves every other
/// authoritative field alone; with no profile row yet there is nothing to merge into
/// and the feed delivers it later. The pending marker is left as it is: the profile
/// row is never dropped by the acked-projection clearing (ledger P3-8), a rejected
/// patch is undone by the reset that follows (P3-7).
Future<void> _applyProfilePatch(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final rows = await tx.query('teacher_profiles', limit: 1);
  if (rows.isEmpty) return;
  final data = (jsonDecode(rows.first['data']! as String) as Map)
      .cast<String, dynamic>();
  final billing = Map<String, dynamic>.from(data['billing'] as Map? ?? {});
  final fields = (payload['fields'] as Map).cast<String, dynamic>();
  for (final e in fields.entries) {
    final billingKey = kBillingWireToFeed[e.key];
    if (billingKey == null) {
      data[e.key] = e.value;
    } else if (e.key == 'siblingDiscountPercent') {
      billing[billingKey] = (e.value as num).toStringAsFixed(2);
    } else {
      billing[billingKey] = e.value;
    }
  }
  data['billing'] = billing;
  await tx.update(
    'teacher_profiles',
    {'data': jsonEncode(data)},
    where: 'id = ?',
    whereArgs: [rows.first['id']],
  );
}

/// The id of a link projected before the server has assigned one.
String localLinkId(String platform) => 'local-link-$platform';

Future<void> _applyLinkSet(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) async {
  final platform = payload['platform']! as String;
  final url = payload['url']! as String;
  final sortOrder = payload['sortOrder'] as int?;
  final existing = await tx.query(
    'teacher_links',
    where: 'platform = ?',
    whereArgs: [platform],
  );
  if (existing.isNotEmpty) {
    for (final r in existing) {
      final data = (jsonDecode(r['data']! as String) as Map)
          .cast<String, dynamic>();
      data['url'] = url;
      if (sortOrder != null) data['sortOrder'] = sortOrder;
      await tx.update(
        'teacher_links',
        {
          'data': jsonEncode(data),
          // A still-pending projection follows the latest command.
          if (r[kPendingColumn] == 1) kPendingCommandColumn: commandId,
        },
        where: 'id = ?',
        whereArgs: [r['id']],
      );
    }
    return;
  }
  final id = localLinkId(platform);
  final spec = feedTableFor('teacher_links')!;
  await tx.insert(
    spec.table,
    spec.toRow(
      id,
      {
        'id': id,
        'platform': platform,
        'url': url,
        'sortOrder': sortOrder ?? 0,
      },
      pending: true,
      pendingCommandId: commandId,
    ),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
}

Future<void> _applyLinkDelete(
  Transaction tx,
  Map<String, dynamic> payload,
  String commandId,
) => tx.delete(
  'teacher_links',
  where: 'platform = ?',
  whereArgs: [payload['platform']],
);
