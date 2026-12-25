import 'dart:io';

import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/platform/desktop/desktop_automation_menu_action.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

final _full = AppSettings.defaults.copyWith(
  setupComplete: true,
  notionSubjectsDataSourceId: 'fixture-subjects',
  notionSummariesDataSourceId: 'fixture-summaries',
  relayBaseUrl: 'https://fixture.invalid',
);
final _local = _full.copyWith(
  automaticSync: false,
  relayBaseUrl: null,
  notionSubjectsDataSourceId: null,
  notionSummariesDataSourceId: null,
);

final class _WriteAudit extends QueryInterceptor {
  final writes = <String>[];
  int transactions = 0;
  bool active = false;
  bool failRead = false;
  bool failUpdate = false;

  void start() {
    active = true;
    writes.clear();
    transactions = 0;
  }

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    if (active) transactions++;
    return super.beginTransaction(parent);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (failRead) throw StateError('synthetic unavailable read');
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active) writes.add(statement);
    if (failUpdate) throw StateError('synthetic unavailable write');
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active) writes.add(statement);
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (active) writes.add(statement);
    return super.runCustom(executor, statement, args);
  }
}

void main() {
  late ClassSyncDatabase db;
  late AppSettings displayed;
  late int refreshes;
  late _WriteAudit audit;

  setUp(() async {
    audit = _WriteAudit();
    db = ClassSyncDatabase(NativeDatabase.memory().interceptWith(audit));
    await db.initialize();
    displayed = _full;
    await db.saveSettings(displayed);
    refreshes = 0;
  });
  tearDown(() => db.close());

  Future<DesktopAutomationMenuAction> render() =>
      DesktopAutomationMenuAction.load(db, () async {
        refreshes++;
      });

  Future<Map<String, Object?>> physical() async =>
      (await db
              .customSelect('SELECT * FROM settings_records WHERE id=1')
              .getSingle())
          .data;

  test('stale cached Pause changes only its intended field', () async {
    final menu = await render();
    expect(menu.label, 'Pause automation');
    await db.saveSettings(
      displayed.copyWith(
        displayName: 'newer name',
        pollingMinutes: 45,
        diagnosticsRetentionDays: 99,
        notificationsEnabled: false,
        summaryLanguage: 'newer language',
      ),
    );
    final before = await physical();
    audit.start();
    expect(await menu.invoke(), isTrue);
    expect(await physical(), {...before, 'automatic_sync': 0});
    expect(audit.transactions, 1);
    expect(audit.writes, hasLength(1));
    expect(
      audit.writes.single.toLowerCase(),
      matches(
        RegExp(
          r'^update "settings_records" set "automatic_sync" = \? where "id" = \?;$',
        ),
      ),
    );
    expect(refreshes, 1);
  });

  test('old displayed Pause cannot reverse a later current Pause', () async {
    final menu = await render();
    expect(menu.label, 'Pause automation');
    displayed = displayed.copyWith(automaticSync: false);
    await db.saveSettings(displayed);
    final before = await physical();
    audit.start();
    expect(await menu.invoke(), isFalse);
    expect(await physical(), before);
    expect(audit.writes, isEmpty);
    expect(refreshes, 1);
  });

  test('old full Pause cannot reinstate cleared local-only mappings', () async {
    final menu = await render();
    await db.saveSettings(_local.copyWith(automaticSync: true));
    final before = await physical();
    audit.start();
    expect(await menu.invoke(), isFalse);
    expect(await physical(), before);
    expect(audit.writes, isEmpty);
    expect((await db.readSettings()).isLocalAcademicOnly, isTrue);
    expect(refreshes, 1);
  });

  test(
    'old local Resume cannot overwrite a completed full workspace',
    () async {
      displayed = _local;
      await db.saveSettings(displayed);
      final menu = await render();
      expect(menu.label, 'Resume automation');
      await db.saveSettings(_full.copyWith(automaticSync: false));
      final before = await physical();
      expect(await menu.invoke(), isFalse);
      expect(await physical(), before);
      expect(refreshes, 1);
    },
  );

  test('fresh local academic workspace can resume and pause', () async {
    displayed = _local;
    await db.saveSettings(displayed);
    final resume = await render();
    expect(resume.label, 'Resume automation');
    final before = await physical();
    expect(await resume.invoke(), isTrue);
    expect(await physical(), {...before, 'automatic_sync': 1});
    displayed = await db.readSettings();
    final pause = await render();
    expect(pause.label, 'Pause automation');
    expect(await pause.invoke(), isTrue);
    expect(await physical(), before);
    expect((await db.readSettings()).isLocalAcademicOnly, isTrue);
    expect(refreshes, 2);
  });

  test('valid full direct polling with no relay is still eligible', () async {
    for (final relay in [null, '', 'https://fixture.invalid']) {
      await db.saveSettings(
        _full.copyWith(relayBaseUrl: relay, academicIntegrationsEnabled: false),
      );
      final menu = await render();
      expect(menu.enabled, isTrue);
      final before = await physical();
      expect(await menu.invoke(), isTrue);
      expect(await physical(), {...before, 'automatic_sync': 0});
    }
  });

  test(
    'valid changed mapping, relay or academic mode refuses stale action',
    () async {
      for (final changed in [
        _full.copyWith(notionSubjectsDataSourceId: 'different-subjects'),
        _full.copyWith(notionSummariesDataSourceId: 'different-summaries'),
        _full.copyWith(relayBaseUrl: 'https://other.invalid'),
        _full.copyWith(relayBaseUrl: null),
        _full.copyWith(academicIntegrationsEnabled: false),
        _full.copyWith(notionSubjectsDataSourceId: ' fixture-subjects '),
      ]) {
        audit.active = false;
        await db.saveSettings(_full);
        final stale = await render();
        await db.saveSettings(changed);
        final before = await physical();
        audit.start();
        expect(await stale.invoke(), isFalse);
        expect(audit.writes, isEmpty);
        expect(await physical(), before);
        final fresh = await render();
        expect(fresh.label, 'Pause automation');
        expect(await fresh.invoke(), isTrue);
        expect(await physical(), {...before, 'automatic_sync': 0});
      }
    },
  );

  test(
    'source account epoch and checkpoint owner changes refuse stale clicks',
    () async {
      await db.saveSettings(_local.copyWith(automaticSync: true));
      final oldSource = await render();
      await db.clearAcademicSourceCache(portal: true);
      final before = await physical();
      audit.start();
      expect(await oldSource.invoke(), isFalse);
      expect(audit.writes, isEmpty);
      expect(await physical(), before);
      audit.active = false;
      final oldOwner = await render();
      await db.initializeAcademicCheckpoint(
        accountId: 'fixture-A',
        seed: (_) => AcademicSnapshot.empty('fixture-A'),
      );
      audit.start();
      expect(await oldOwner.invoke(), isFalse);
      expect(audit.writes, isEmpty);
      expect(await physical(), before);
      audit.active = false;
      final firstOwner = await render();
      // Synthetic persisted marker change only; not a real account migration.
      await db.customStatement(
        "UPDATE academic_snapshot_checkpoints SET owner_account_id='fixture-B'",
      );
      audit.start();
      expect(await firstOwner.invoke(), isFalse);
      expect(audit.writes, isEmpty);
      expect(await physical(), before);
      final fresh = await render();
      expect(await fresh.invoke(), isTrue);
      expect(await physical(), {...before, 'automatic_sync': 0});
    },
  );

  test(
    'ordinary checkpoint metadata change does not lose a valid intent',
    () async {
      await db.initializeAcademicCheckpoint(
        accountId: 'fixture-A',
        seed: (_) => AcademicSnapshot.empty('fixture-A'),
      );
      final menu = await render();
      await db.customStatement(
        'UPDATE academic_snapshot_checkpoints SET generation=1',
      );
      final before = await physical();
      audit.start();
      expect(await menu.invoke(), isTrue);
      expect(await physical(), {...before, 'automatic_sync': 0});
      final checkpoint =
          (await db
                  .customSelect(
                    'SELECT owner_account_id,generation FROM academic_snapshot_checkpoints',
                  )
                  .getSingle())
              .data;
      expect(checkpoint, {'owner_account_id': 'fixture-A', 'generation': 1});
      expect(audit.writes, hasLength(1));
    },
  );

  test(
    'missing or incomplete settings refuse and do not synthesize defaults',
    () async {
      final old = await render();
      await db.saveSettings(AppSettings.defaults);
      final before = await physical();
      final disabled = await render();
      expect(disabled.enabled, isFalse);
      expect(disabled.label, 'Automation unavailable');
      audit.start();
      expect(await disabled.invoke(), isFalse);
      expect(await old.invoke(), isFalse);
      expect(await physical(), before);
      expect(audit.writes, isEmpty);
      audit.active = false;
      await db.customStatement('DELETE FROM settings_records');
      expect(
        (await db.readSettings()).automaticSync,
        isTrue,
      ); // synthesized default
      final missing = await render();
      expect(missing.enabled, isFalse);
      audit.start();
      expect(await missing.invoke(), isFalse);
      expect(
        await db.customSelect('SELECT id FROM settings_records').get(),
        isEmpty,
      );
      expect(audit.writes, isEmpty);
    },
  );

  test('corrupt eligibility and malformed physical scope fail closed', () async {
    final corruptions = [
      "UPDATE settings_records SET setup_complete=2",
      "UPDATE settings_records SET automatic_sync=2",
      "UPDATE settings_records SET academic_integrations_enabled=2",
      "UPDATE settings_records SET notion_subjects_data_source_id=NULL",
      "UPDATE settings_records SET notion_summaries_data_source_id=' '",
      "UPDATE settings_records SET relay_base_url='http://fixture.invalid'",
      "UPDATE settings_records SET notion_subjects_data_source_id=X'6162'",
      "UPDATE settings_records SET notion_subjects_data_source_id=CAST(X'FF' AS TEXT)",
      "UPDATE settings_records SET notion_subjects_data_source_id=char(65279)||notion_subjects_data_source_id",
      "UPDATE settings_records SET id=2",
    ];
    await db.customStatement('PRAGMA ignore_check_constraints=ON');
    for (final corruption in corruptions) {
      audit.active = false;
      await db.customStatement('DELETE FROM settings_records');
      await db.saveSettings(_full);
      final stale = await render();
      await db.customStatement(corruption);
      final disabled = await render();
      expect(disabled.enabled, isFalse, reason: corruption);
      audit.start();
      expect(await disabled.invoke(), isFalse, reason: corruption);
      expect(await stale.invoke(), isFalse, reason: corruption);
      expect(audit.writes, isEmpty, reason: corruption);
    }
    audit.active = false;
    await db.customStatement('DELETE FROM settings_records');
    await db.saveSettings(_full);
    final stale = await render();
    await db.customStatement('UPDATE settings_records SET id=2');
    await db.saveSettings(_full);
    expect((await render()).enabled, isFalse); // two singleton rows
    audit.start();
    expect(await stale.invoke(), isFalse);
    expect(audit.writes, isEmpty);
  });

  test(
    'malformed owner and epoch markers refuse without reading contents',
    () async {
      await db.initializeAcademicCheckpoint(
        accountId: 'fixture-A',
        seed: (_) => AcademicSnapshot.empty('fixture-A'),
      );
      final valid = await render();
      await db.customStatement(
        "UPDATE academic_snapshot_checkpoints SET owner_account_id=char(65279)||owner_account_id",
      );
      expect((await render()).enabled, isFalse);
      audit.start();
      expect(await valid.invoke(), isFalse);
      expect(audit.writes, isEmpty);
      audit.active = false;
      await db.customStatement(
        "UPDATE academic_snapshot_checkpoints SET owner_account_id='fixture-A'",
      );
      final fresh = await render();
      await db.customStatement(
        "INSERT INTO sync_cursors(source,cursor_at) VALUES('account_epoch_academic','malformed')",
      );
      expect((await render()).enabled, isFalse);
      audit.start();
      expect(await fresh.invoke(), isFalse);
      expect(audit.writes, isEmpty);
    },
  );

  test(
    'duplicate clicks and replay after successful Pause/Resume are refused',
    () async {
      final pause = await render();
      audit.start();
      final results = await Future.wait([pause.invoke(), pause.invoke()]);
      expect(results, [true, false]);
      expect(audit.writes, hasLength(1));
      final resume = await render();
      expect(resume.label, 'Resume automation');
      expect(await resume.invoke(), isTrue);
      expect((await db.readSettings()).automaticSync, isTrue);
      audit.start();
      expect(await pause.invoke(), isFalse);
      expect(audit.writes, isEmpty);
      expect((await db.readSettings()).automaticSync, isTrue);
    },
  );

  test(
    'distinct old rendered Pause is refused after tray Pause-Resume ABA',
    () async {
      final oldPause = await render();
      final currentPause = await render();
      expect(await currentPause.invoke(), isTrue);
      final resume = await render();
      expect(await resume.invoke(), isTrue);
      final before = await physical();
      audit.start();
      expect(await oldPause.invoke(), isFalse);
      expect(audit.writes, isEmpty);
      expect(await physical(), before);
    },
  );

  test(
    'read or write failure is not acceptance, and write failure leaves other valid intent usable',
    () async {
      final menu = await render();
      final other = await render();
      final before = await physical();
      audit.failRead = true;
      expect((await render()).enabled, isFalse);
      audit.failRead = false;
      audit.failUpdate = true;
      expect(await menu.invoke(), isFalse);
      audit.failUpdate = false;
      expect(await physical(), before);
      expect(refreshes, 1);
      expect(await menu.invoke(), isFalse);
      expect(await physical(), before);
      expect(await other.invoke(), isTrue);
      expect(await physical(), {...before, 'automatic_sync': 0});
    },
  );

  test('intent is not transferable to a different database instance', () async {
    final intent = (await db.readDesktopAutomationIntent())!;
    final other = ClassSyncDatabase(NativeDatabase.memory());
    try {
      await other.initialize();
      await other.saveSettings(_full);
      expect(await other.applyDesktopAutomationIntent(intent), isFalse);
      expect((await other.readSettings()).automaticSync, isTrue);
      expect(await db.applyDesktopAutomationIntent(intent), isTrue);
      expect((await db.readSettings()).automaticSync, isFalse);
    } finally {
      await other.close();
    }
  });

  test('malformed binary alias of account epoch is not absence', () async {
    final menu = await render();
    await db.customStatement(
      "INSERT INTO sync_cursors(source,cursor_at) VALUES(CAST('account_epoch_academic' AS BLOB),0)",
    );
    expect((await render()).enabled, isFalse);
    audit.start();
    expect(await menu.invoke(), isFalse);
    expect(audit.writes, isEmpty);
  });

  test(
    'nested apply is refused before consumption and cannot invalidate a durable intent',
    () async {
      final nested = await render();
      final legitimate = await render();
      final before = await physical();
      bool? accepted;
      try {
        await db.transaction(() async {
          accepted = await nested.invoke();
          throw StateError('synthetic outer rollback');
        });
      } on StateError {
        // The deliberately aborted outer transaction must not have accepted
        // any nested intent, consumed it, or advanced the tray generation.
      }
      expect(await physical(), before);
      expect(accepted, isFalse);
      expect(await legitimate.invoke(), isTrue);
      expect(await physical(), {...before, 'automatic_sync': 0});
      final retry = await render();
      await db.transaction(() async {
        expect(await retry.invoke(), isFalse);
      });
      expect(await retry.invoke(), isTrue); // same token, top-level attempt
      expect(await physical(), before);
    },
  );

  test(
    'nested render cannot capture rollback-only uncommitted settings',
    () async {
      final before = await physical();
      DesktopAutomationMenuAction? transient;
      try {
        await db.transaction(() async {
          await db.saveSettings(_full.copyWith(automaticSync: false));
          transient = await render();
          throw StateError('synthetic outer rollback');
        });
      } on StateError {
        // Roll back the deliberately uncommitted preference.
      }
      expect(await physical(), before);
      expect(transient!.enabled, isFalse);
      expect(transient!.label, 'Automation unavailable');
      expect(await transient!.invoke(), isFalse);
      final fresh = await render();
      expect(fresh.label, 'Pause automation');
      expect(await fresh.invoke(), isTrue);
      expect(await physical(), {...before, 'automatic_sync': 0});
    },
  );

  test('file-backed independent connection edit remains intact', () async {
    final directory = await Directory.systemTemp.createTemp(
      'classsync-tray-fixture-',
    );
    final file = File('${directory.path}/fixture.sqlite');
    final first = ClassSyncDatabase(NativeDatabase(file));
    final other = ClassSyncDatabase(NativeDatabase(file));
    try {
      await first.initialize();
      await first.saveSettings(_full);
      final pause = await DesktopAutomationMenuAction.load(first, () async {});
      await other.saveSettings(
        _full.copyWith(displayName: 'other connection', pollingMinutes: 30),
      );
      final before =
          (await other
                  .customSelect('SELECT * FROM settings_records')
                  .getSingle())
              .data;
      expect(await pause.invoke(), isTrue);
      final after =
          (await other
                  .customSelect('SELECT * FROM settings_records')
                  .getSingle())
              .data;
      expect(after, {...before, 'automatic_sync': 0});
      final staleResume = await DesktopAutomationMenuAction.load(
        first,
        () async {},
      );
      await other.saveSettings(_local);
      final local =
          (await other
                  .customSelect('SELECT * FROM settings_records')
                  .getSingle())
              .data;
      expect(await staleResume.invoke(), isFalse);
      expect(
        (await other.customSelect('SELECT * FROM settings_records').getSingle())
            .data,
        local,
      );
    } finally {
      await other.close();
      await first.close();
      await directory.delete(recursive: true);
    }
  });
}
