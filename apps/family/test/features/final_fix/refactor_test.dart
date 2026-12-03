import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_family/app/app.dart';
import 'package:mudarris_family/app/di.dart';
import 'package:mudarris_family/core/async_body.dart';
import 'package:mudarris_family/core/labels.dart';
import 'package:mudarris_family/data/child_groups.dart';
import 'package:mudarris_family/data/family_read_repository.dart';
import 'package:mudarris_family/data/keyring_store.dart';
import 'package:mudarris_family/data/scope_recheck.dart';
import 'package:mudarris_family/features/shell/shell_cubit.dart';
import 'package:mudarris_kit/mudarris_kit.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' show Database;

import '../month/month_harness.dart';
import '../notifications/notifications_harness.dart';

Widget _host(Widget child) => MaterialApp(
  theme: MdTheme.light(),
  home: Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(body: child),
  ),
);

void main() {
  setUp(() async => resetDependencies());
  tearDown(() async => resetDependencies());

  group('B-I3: one loading / failed / data body', () {
    testWidgets('data wins over everything', (t) async {
      await t.pumpWidget(
        _host(
          AsyncBody(
            data: const Text('DATA'),
            loading: true,
            skeletons: const [10],
            onRefresh: () async {},
          ),
        ),
      );
      expect(find.text('DATA'), findsOneWidget);
      expect(find.byType(KitSkeleton), findsNothing);
    });

    testWidgets('loading shows one skeleton per height', (t) async {
      await t.pumpWidget(
        _host(
          AsyncBody(
            data: null,
            loading: true,
            skeletons: const [120, 96, 96],
            onRefresh: () async {},
          ),
        ),
      );
      expect(find.byType(KitSkeleton), findsNWidgets(3));
      expect(find.text(homeLoadFailed), findsNothing);
    });

    testWidgets('failed shows the Arabic text and a working retry', (t) async {
      var retried = 0;
      await t.pumpWidget(
        _host(
          AsyncBody(
            data: null,
            loading: false,
            skeletons: const [10],
            onRefresh: () async => retried++,
            failedLeading: const Text('LEAD'),
          ),
        ),
      );
      expect(find.text(homeLoadFailed), findsOneWidget);
      expect(find.text('LEAD'), findsOneWidget);
      await t.tap(find.text(homeRetry));
      expect(retried, 1);
    });

    testWidgets('every state can be pulled to refresh', (t) async {
      for (final loading in [true, false]) {
        await t.pumpWidget(
          _host(
            AsyncBody(
              data: null,
              loading: loading,
              skeletons: const [10],
              onRefresh: () async {},
            ),
          ),
        );
        expect(find.byType(RefreshIndicator), findsOneWidget);
      }
    });

    test('no page keeps its own copy of the skeleton / failed switch', () {
      for (final f in Directory('lib').listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        if (f.path.endsWith('async_body.dart') ||
            f.path.endsWith('core/labels.dart') ||
            f.path.contains('/gen/')) {
          continue;
        }
        final s = f.readAsStringSync();
        expect(
          s.contains('label: homeRetry'),
          isFalse,
          reason: '${f.path} builds its own failed state',
        );
        // The one inline skeleton left is the exams list's "loading more" row.
        expect(
          s.contains('KitSkeleton.box') &&
              !f.path.endsWith('exams/exams_page.dart'),
          isFalse,
          reason: '${f.path} builds its own skeleton list',
        );
      }
    });
  });

  group('B-I4: one scope service', () {
    testWidgets('a scope change by the service reaches a live shell cubit', (
      t,
    ) async {
      late NotesBoot b;
      await t.runAsync(
        () async => b = await bootNotes([
          (
            scope: FamilyScope.student,
            student: 'عمر',
            tenant: 'أ. سامي',
            bodies: <String, Object?>{},
          ),
        ]),
      );
      final id = b.entries.single.entryId;
      await t.runAsync(() async {
        // The phone believes it is a parent key; the server says student.
        await getIt<Database>().update('keys', {'scope': 'parent'});
      });
      final shell = getIt<ShellCubit>();
      addTearDown(shell.close);
      await t.runAsync(() async {
        await shell.load(b.entries.single.groupId);
        expect(shell.state.entry!.scope, FamilyScope.parent);
        // Not through the shell: the notifications page's way.
        final changed = await getIt<ScopeRechecker>().recheck(id);
        expect(changed, isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      expect(shell.state.entry!.scope, FamilyScope.student);
    });

    testWidgets('the inbox and the prefs page never build a second shell', (
      t,
    ) async {
      t.view.physicalSize = const Size(800, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      late NotesBoot b;
      await t.runAsync(
        () async => b = await bootNotes([
          (
            scope: FamilyScope.parent,
            student: 'عمر',
            tenant: 'أ. سامي',
            bodies: {
              inboxPath: notePage([note('a1')]),
            },
          ),
        ]),
      );
      var built = 0;
      getIt
        ..unregister<ShellCubit>()
        ..registerFactory<ShellCubit>(() {
          built++;
          return ShellCubit(
            groups: getIt<ChildGroups>(),
            keyring: getIt<KeyringStore>(),
            reads: getIt<FamilyReadRepository>(),
            api: getIt<FamilyApi>(),
            scope: getIt<ScopeRechecker>(),
          );
        });
      await t.pumpWidget(FamilyApp(router: getIt<GoRouter>()));
      getIt<GoRouter>().go('/notifications');
      await settleMonth(t);
      getIt<GoRouter>().push(
        '/notifications/prefs/${b.entries.single.entryId}',
      );
      await settleMonth(t);
      expect(built, 0);
    });
  });
}
