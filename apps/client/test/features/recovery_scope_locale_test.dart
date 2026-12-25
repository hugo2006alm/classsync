import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/features/settings/academic_only_settings.dart';
import 'package:classsync/features/settings/device_sync_settings.dart';
import 'package:classsync/features/settings/settings_screen.dart';
import 'package:classsync/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/academic_only_fixture.dart';
import '../support/onboarding_locale_fixture.dart';
import '../support/recovery_scope_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadOnboardingFonts);

  test('save-code instructions do not promise backup of manual records', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final pt = lookupAppLocalizations(const Locale('pt', 'PT'));
    expect(
      en.setupAccountSaveCodeHelp,
      contains('does not back up manual academic records'),
    );
    expect(
      pt.setupAccountSaveCodeHelp,
      contains('Não faz cópia de segurança dos registos académicos manuais'),
    );
    expect(en.setupRecoveryCodeSecurity, contains('password manager'));
    expect(pt.setupRecoveryCodeSecurity, contains('gestor de palavras-passe'));
  });

  for (final (locale, isPt) in [
    (const Locale('en'), false),
    (const Locale('pt', 'PT'), true),
  ]) {
    final language = isPt ? 'PT-PT' : 'EN';
    String copy(String en, String pt) => isPt ? pt : en;

    testWidgets(
      '$language onboarding warns before local-only and recovery choices',
      (t) async {
        final f = AcademicOnlyFixture();
        await f.initialize();
        try {
          await mountOnboarding(t, f, locale: locale);
          await showRecoveryScope(
            t,
            find.textContaining(
              copy('no in-app backup', 'nem cópia de segurança na app'),
            ),
          );
          await showRecoveryScope(
            t,
            find.textContaining(
              copy(
                'not a full data backup',
                'não é uma cópia de segurança completa dos dados',
              ),
            ),
          );
          expect((await f.database.readSettings()).setupComplete, isFalse);
          expectNoOnboardingEffects(f);
        } finally {
          await f.dispose(t);
        }
      },
    );

    testWidgets(
      '$language recovery entry explains the exclusions before a join',
      (t) async {
        final f = AcademicOnlyFixture();
        await f.initialize();
        try {
          await mountOnboarding(t, f, locale: locale);
          await tapOnboarding(
            t,
            find.text(copy('Use recovery code', 'Usar código de recuperação')),
          );
          await showRecoveryScope(
            t,
            find.textContaining(
              copy(
                'Manual evaluations and grades, standalone tasks',
                'As avaliações e notas manuais, as tarefas locais',
              ),
            ),
          );
          final field = find.widgetWithText(
            TextField,
            copy(
              'Recovery code from your first device',
              'Código de recuperação do primeiro dispositivo',
            ),
          );
          expect(field, findsOneWidget);
          expect(t.widget<TextField>(field).obscureText, isTrue);
          await tapOnboarding(t, find.text(copy('Back', 'Voltar')));
          expect((await f.database.readSettings()).setupComplete, isFalse);
          expectNoOnboardingEffects(f);
        } finally {
          await f.dispose(t);
        }
      },
    );

    testWidgets(
      '$language local settings explains the recovery limitation without account action',
      (t) async {
        final f = AcademicOnlyFixture();
        await f.initialize();
        try {
          await f.database.saveSettings(
            localAcademicSettings.copyWith(automaticSync: false),
          );
          await mountRecoveryScope(
            t,
            f.container,
            locale,
            const AcademicOnlySettingsScreen(),
          );
          await showRecoveryScope(
            t,
            find.textContaining(
              copy(
                'An account recovery code cannot recover these records.',
                'Um código de recuperação de conta não recupera estes registos.',
              ),
            ),
          );
          expect(find.byType(DeviceSyncSettings), findsNothing);
          expect((await f.database.readSettings()).isLocalAcademicOnly, isTrue);
          expectNoOnboardingEffects(f);
        } finally {
          await f.dispose(t);
        }
      },
    );

    testWidgets(
      '$language lecture purge describes scope and cancel/confirm preserve unrelated records',
      (t) async {
        final f = AcademicOnlyFixture();
        await f.initialize();
        try {
          await f.database.saveSettings(
            fullAcademicSettings.copyWith(automaticSync: false),
          );
          await f.database.discoverJob(
            id: 'synthetic-job',
            firefliesId: 'synthetic-recording',
            title: 'Synthetic lecture',
            meetingDate: DateTime.utc(2027),
          );
          await f.database.saveTranscript(
            'synthetic-job',
            LectureTranscript(
              firefliesId: 'synthetic-recording',
              title: 'Synthetic lecture',
              date: DateTime.utc(2027),
              sentences: const [
                TranscriptSentence(text: 'synthetic lecture content'),
              ],
            ),
          );
          await f.database.saveSummary(
            'synthetic-job',
            const LectureSummary(
              title: 'Synthetic summary',
              context: 'fixture content',
              sections: [],
            ),
          );
          await f.database.saveNotionPage(
            'synthetic-job',
            'fixture-page',
            'https://fixture.invalid/page',
          );
          final evaluation = EvaluationEvent(
            externalId: 'fixture-manual',
            title: 'Synthetic manual evaluation',
            type: 'Exam',
            start: DateTime.utc(2027, 1, 2),
            provenance: const [],
          );
          final academic = AcademicRecord(
            key: AcademicRecord.keyFor(
              AcademicSource.manual,
              AcademicRecordKind.evaluation,
              evaluation.externalId,
            ),
            source: AcademicSource.manual,
            kind: AcademicRecordKind.evaluation,
            externalId: evaluation.externalId,
            title: evaluation.title,
            startsAt: evaluation.start,
            payload: evaluation.toJson(),
            syncedAt: DateTime.utc(2026, 12, 25),
          );
          await f.database.upsertAcademicRecord(academic);
          final original = (await f.database.readJob('synthetic-job'))!;
          expect(original.transcriptJson, isNotNull);
          expect(original.summaryJson, isNotNull);
          await mountRecoveryScope(
            t,
            f.container,
            locale,
            const SettingsScreen(),
          );
          await tapRecoveryScope(t, find.text('Storage & privacy'));
          await tapRecoveryScope(t, find.text(copy('Purge', 'Apagar')));
          final dialog = find.byType(AlertDialog);
          expect(dialog, findsOneWidget);
          await showRecoveryScope(
            t,
            find.descendant(
              of: dialog,
              matching: find.textContaining(
                copy(
                  'academic records, the account and published Notion pages remain',
                  'os registos académicos, a conta e as páginas publicadas no Notion permanecem',
                ),
              ),
            ),
          );
          await tapRecoveryScope(
            t,
            find.descendant(
              of: dialog,
              matching: find.text(copy('Cancel', 'Cancelar')),
            ),
          );
          expect(find.byType(AlertDialog), findsNothing);
          final cancelled = (await f.database.readJob('synthetic-job'))!;
          expect(cancelled.transcriptJson, original.transcriptJson);
          expect(cancelled.summaryJson, original.summaryJson);
          expect(
            (await f.database.readAcademicRecord(academic.key))?.payload,
            academic.payload,
          );
          // An explicit purge still does only the existing local content
          // deletion on these disposable fixture rows, not academic data.
          await tapRecoveryScope(t, find.text(copy('Purge', 'Apagar')));
          await tapRecoveryScope(
            t,
            find.descendant(
              of: dialog,
              matching: find.text(copy('Purge', 'Apagar')),
            ),
          );
          expect(dialog, findsNothing);
          final purged = (await f.database.readJob('synthetic-job'))!;
          expect(purged.title, original.title);
          expect(purged.notionPageId, original.notionPageId);
          expect(purged.transcriptJson, isNull);
          expect(purged.summaryJson, isNull);
          expect(
            (await f.database.readAcademicRecord(academic.key))?.payload,
            academic.payload,
          );
          expectNoOnboardingEffects(f);
        } finally {
          await f.dispose(t);
        }
      },
    );
  }
}
