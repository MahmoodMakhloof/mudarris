import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/features/staff/staff_presets.dart';

// test/fixtures/role_presets.json is generated from the API sources by
// `node tool/gen_role_presets_fixture.mjs` (run in apps/teacher). When this test fails,
// regenerate the fixture and update staff_presets.dart to match (ruling P3-26f).
Map<String, dynamic> _fixture() =>
    jsonDecode(File('test/fixtures/role_presets.json').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  test('the Dart permission list equals the server enum, in order', () {
    expect(kAllPermissions, (_fixture()['permissions'] as List).cast<String>());
    expect(kAllPermissions, hasLength(24));
  });

  test('the Dart role presets equal role-presets.ts exactly', () {
    final presets = (_fixture()['presets'] as Map).cast<String, dynamic>();
    expect(kRolePresets.keys.toList()..sort(), presets.keys.toList()..sort());
    expect(kStaffRoles, ['supervisor', 'cashier', 'assistant']);
    for (final e in presets.entries) {
      expect(
        kRolePresets[e.key],
        (e.value as List).cast<String>(),
        reason: e.key,
      );
    }
  });

  test('every server permission has an Arabic label', () {
    for (final p in (_fixture()['permissions'] as List).cast<String>()) {
      final label = kPermissionLabelsAr[p];
      expect(label, isNotNull, reason: p);
      expect(label!.trim(), isNotEmpty, reason: p);
    }
    expect(kPermissionLabelsAr.keys.toSet(), kAllPermissions.toSet());
  });

  test('every permission is in exactly one display group', () {
    final all = [for (final g in kPermissionGroups) ...g.permissions];
    expect(all.toSet(), kAllPermissions.toSet());
    expect(all, hasLength(kAllPermissions.length));
  });

  test('every preset that edits invoices also views payments (R15)', () {
    for (final e in kRolePresets.entries) {
      if (e.value.contains('edit_invoices')) {
        expect(e.value, contains('view_payments'), reason: e.key);
      }
    }
  });
}
