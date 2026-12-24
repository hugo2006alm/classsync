import 'dart:convert';

import 'package:classsync/app/theme/classsync_theme.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/logging/diagnostics_export.dart';
import 'package:classsync/core/providers.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/settings/app_settings.dart';
import 'package:classsync/features/settings/settings_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _NoCredentials extends SecureCredentialStore {
  final reads = <CredentialKey>[];
  final writes = <CredentialKey>[];
  @override
  Future<String?> read(CredentialKey key) async {
    reads.add(key);
    return null;
  }

  @override
  Future<void> write(CredentialKey key, String value) async => writes.add(key);
  @override
  Future<void> delete(CredentialKey key) async => writes.add(key);
}

Future<ProviderContainer> _open(
  WidgetTester t,
  ClassSyncDatabase db,
  _NoCredentials credentials,
  Size size,
  double scale,
) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      databaseProvider.overrideWithValue(db),
      credentialStoreProvider.overrideWithValue(credentials),
      settingsProvider.overrideWith(
        (ref) => Stream.value(AppSettings.defaults),
      ),
      syncJobsProvider.overrideWith((ref) => Stream.value([])),
      syncAccountProvider.overrideWith((ref) async => null),
    ],
  );
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ClassSyncTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const Scaffold(body: SettingsScreen()),
      ),
    ),
  );
  await t.pumpAndSettle();
  return container;
}

Future<void> _navigateToDiagnostics(WidgetTester t) async {
  final destination = find.text('Diagnostics');
  await t.scrollUntilVisible(
    destination,
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await t.pumpAndSettle();
  await t.tap(destination);
  await t.pumpAndSettle();
}

void main() {
  for (final (caseName, size, scale) in [
    ('matching', const Size(390, 844), 1.0),
    ('mismatch', const Size(320, 568), 2.0),
    ('unavailable', const Size(760, 600), 2.0),
  ]) {
    testWidgets(
      'Settings Diagnostics reports $caseName schema, not integrity, at ${size.width}×${size.height} / $scale',
      (t) async {
        final db = ClassSyncDatabase(NativeDatabase.memory());
        await db.initialize();
        final expected = db.schemaVersion;
        final actual = caseName == 'mismatch' ? expected - 1 : expected;
        if (caseName == 'mismatch') {
          await db.customStatement('PRAGMA user_version = $actual');
        }
        final closed = caseName == 'unavailable';
        if (closed) await db.close();
        final credentials = _NoCredentials();
        final c = await _open(t, db, credentials, size, scale);
        try {
          await _navigateToDiagnostics(t);
          final status = switch (caseName) {
            'matching' => 'Matches v$expected',
            'mismatch' => 'Mismatch: v$actual; expected v$expected',
            _ => 'Unavailable (expected v$expected)',
          };
          expect(
            find.text('Ready'),
            findsNothing,
            reason: 'A schema marker must not imply database integrity.',
          );
          expect(find.text('Database schema'), findsOneWidget);
          expect(find.text(status), findsOneWidget);
          await t.ensureVisible(find.text('Export redacted diagnostics'));
          await t.pumpAndSettle();
          final export =
              jsonDecode(
                    await buildDiagnosticsExport(
                      database: db,
                      settings: AppSettings.defaults,
                      jobs: [],
                      version: '0.0.0-fixture',
                      platform: 'synthetic',
                      generatedAt: DateTime.utc(2026, 12, 24),
                    ),
                  )
                  as Map<String, dynamic>;
          expect(export['diagnosticsFormatVersion'], 2);
          expect(export['database'], {
            'status': switch (caseName) {
              'matching' => 'ready',
              'mismatch' => 'schema_mismatch',
              _ => 'unavailable',
            },
            'schemaVersion': closed ? null : actual,
            'expectedSchemaVersion': expected,
          });
          if (!closed) {
            expect(
              (await db.customSelect('PRAGMA user_version').getSingle())
                  .read<int>('user_version'),
              actual,
            );
          }
          expect(credentials.reads, isEmpty);
          expect(credentials.writes, isEmpty);
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox.shrink());
          c.dispose();
          await t.pumpAndSettle();
          if (!closed) await db.close();
        }
      },
    );
  }
}
