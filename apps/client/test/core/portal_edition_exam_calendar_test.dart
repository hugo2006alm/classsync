import 'dart:convert';

import 'package:classsync/core/integrations/portal/isep_portal_client.dart';
import 'package:classsync/core/integrations/moodle/moodle_client.dart';
import 'package:classsync/core/academic/academic_sync_service.dart';
import 'package:classsync/core/academic/academic_user_intent_repository.dart';
import 'package:classsync/core/academic/manual_academic_snapshot_repository.dart';
import 'package:classsync/core/database/classsync_database.dart';
import 'package:classsync/core/integrations/relay/account_sync_client.dart';
import 'package:classsync/core/notifications/classsync_notification_service.dart';
import 'package:classsync/core/security/secure_credential_store.dart';
import 'package:classsync/domain/academic/academic_user_intent.dart';
import 'package:drift/native.dart';
import 'package:classsync/core/integrations/portal/strict_isep_portal_parser.dart';
import 'package:dio/dio.dart';
import 'package:classsync/core/integrations/portal/portal_edition_exam_calendar.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _normal = '''
<td><div><span class="titlelabel">Época Normal</span><br><br>
<span class="textlabel">Data</span><br><span class="textlabel2">21/01/2027</span><br>
<span class="textlabel">Hora Início</span><br><span class="textlabel2">09:30</span><br>
<span class="textlabel">Vigilantes</span><br><span class="textlabel2">Ignorado</span><br>
<span class="textlabel">Salas</span><br><span class="textlabel2">
<a href="../infra_estruturas/ver_salas.aspx?id=1">B102</a>, <a href="../infra_estruturas/ver_salas.aspx?id=2">B104</a></span>
</div><div></div></td>
''';
final _recurso = _normal
    .replaceFirst('Época Normal', 'Época de Recurso')
    .replaceFirst('21/01/2027', '03/02/2027')
    .replaceFirst('09:30', '14:30');
final _url = Uri.parse(
  'https://portal.isep.ipp.pt/intranet/educacao/ver_edicoes_disciplina.aspx?id=42',
);

List<EvaluationEvent>? _parse(
  String contents, {
  Uri? url,
  int academicYear = 2026,
}) => parsePortalEditionExamCalendar(
  '<table><tr>$contents</tr></table>',
  editionUrl: url ?? _url,
  subjectName: 'Cadeira de teste',
  subjectCode: 'TEST',
  academicYear: academicYear,
);

AcademicRecord _record(EvaluationEvent event) => AcademicRecord(
  key: AcademicRecord.keyFor(
    AcademicSource.portal,
    AcademicRecordKind.evaluation,
    event.externalId,
  ),
  source: AcademicSource.portal,
  kind: AcademicRecordKind.evaluation,
  externalId: event.externalId,
  title: event.title,
  startsAt: event.start,
  payload: event.toJson(),
  syncedAt: DateTime(2026, 12, 20),
);

void main() {
  test(
    'mixed-source partial batches refresh full keys but keep confirmed partial registration',
    () {
      final edition = _parse(_normal)!.single;
      final oldPartial = edition.copyWith(
        registrationState: ExamRegistrationState.registered,
        reminderMinutes: 45,
      );
      final full = EvaluationEvent(
        externalId: 'full',
        title: 'Full',
        type: 'Normal',
        start: edition.start,
        subjectCode: 'OTHER',
        provenance: const [
          AcademicProvenance(source: AcademicSource.portal, externalId: 'full'),
        ],
      );
      final moved = EvaluationEvent.fromJson({
        ...full.toJson(),
        'start': full.start.add(const Duration(days: 2)).toIso8601String(),
      });
      final rows = mergePartialPortalExams(
        [_record(oldPartial), _record(full)],
        [_record(edition), _record(moved)],
      );
      final events = {
        for (final row in rows)
          row.externalId: EvaluationEvent.fromJson(row.payload),
      };
      expect(
        events[edition.externalId]!.registrationState,
        ExamRegistrationState.registered,
      );
      expect(events[edition.externalId]!.reminderMinutes, 45);
      expect(events['full']!.start, moved.start);
    },
  );

  test(
    'unresolved full slot cannot absorb two possible edition or same-origin sittings',
    () {
      final edition = _parse(_normal)!.single;
      EvaluationEvent slot(
        String id, {
        String? room,
        bool fromEdition = false,
      }) {
        return EvaluationEvent(
          externalId: id,
          title: 'Same',
          type: edition.type,
          start: edition.start,
          subjectCode: 'TEST',
          location: room,
          portalEditionId: fromEdition ? '42' : null,
          provenance: [
            AcademicProvenance(
              source: AcademicSource.portal,
              externalId: id,
              url: fromEdition
                  ? _url.toString()
                  : 'https://portal.isep.ipp.pt/intranet/exames/calendario.aspx',
            ),
          ],
        );
      }

      final old = _record(slot('old'));
      final a = _record(slot('edition-exam:a', room: 'A', fromEdition: true));
      final b = _record(slot('edition-exam:b', room: 'B', fromEdition: true));
      for (final order in [
        [a, b],
        [b, a],
      ]) {
        final rows = coalescePortalExamCopies(
          mergePartialPortalExams([old], order),
          [],
        );
        expect(
          rows.map((r) => r.externalId),
          unorderedEquals(['old', 'edition-exam:a', 'edition-exam:b']),
        );
      }
      final newFull = _record(slot('distinct-provider-id'));
      expect(
        mergePartialPortalExams([old], [newFull]).map((r) => r.externalId),
        unorderedEquals(['old', 'distinct-provider-id']),
      );
    },
  );

  test('reads both authenticated edition calendar cards, not registration', () {
    final rows = _parse('$_recurso$_normal')!;
    expect(rows.map((item) => item.start), [
      DateTime(2027, 1, 21, 9, 30),
      DateTime(2027, 2, 3, 14, 30),
    ]);
    expect(rows.map((item) => item.type), ['Época Normal', 'Época de Recurso']);
    expect(rows.first.location, 'B102, B104');
    expect(rows.first.subjectCode, 'TEST');
    expect(rows.first.provenance.single.url, _url.toString());
    expect(
      rows.every(
        (row) => row.registrationState == ExamRegistrationState.unknown,
      ),
      isTrue,
    );
    expect(rows.map((item) => item.externalId).toSet().length, 2);
  });

  test(
    'invalid or incomplete fragments cannot appear as complete calendars',
    () {
      expect(_parse(''), isNull);
      expect(_parse('$_normal${_recurso.replaceFirst('14:30', '')}'), isNull);
      expect(_parse(_normal, academicYear: 2027), isNull);
      expect(_parse(_normal.replaceFirst('21/01', '31/02')), isNull);
      expect(_parse(_normal.replaceFirst('09:30', '24:00')), isNull);
      expect(_parse('$_normal$_normal'), isNull);
      expect(_parse(_normal, url: _url.replace(host: 'example.com')), isNull);
      expect(_parse(_normal, url: _url.replace(query: 'id=42&id=43')), isNull);
    },
  );
  test(
    'partial edition matches retain saved keys, registrations and reminders',
    () {
      final edition = _parse(_normal)!.single;
      final timetable = EvaluationEvent(
        externalId: 'original-42',
        title: 'Exame · Cadeira de teste',
        type: 'Exame · Época Normal',
        subjectCode: 'TEST',
        start: edition.start,
        registrationState: ExamRegistrationState.registered,
        reminderMinutes: 45,
        provenance: const [
          AcademicProvenance(
            source: AcademicSource.portal,
            externalId: 'original-42',
            url:
                'https://portal.isep.ipp.pt/intranet/ver_horario/ver_horario.aspx?user=42',
          ),
        ],
      );
      final old = EvaluationEvent(
        externalId: 'saved-elsewhere',
        title: 'Saved Recurso',
        type: 'Época de Recurso',
        subjectCode: 'TEST',
        start: DateTime(2027, 2, 1, 9),
        provenance: const [
          AcademicProvenance(
            source: AcademicSource.portal,
            externalId: 'saved-elsewhere',
            url: 'https://portal.isep.ipp.pt/intranet/exames/calendario.aspx',
          ),
        ],
      );
      expect(isPartialPortalExam(edition), isTrue);
      expect(isPartialPortalExam(timetable), isTrue);
      expect(isPartialPortalExam(old), isFalse);
      final merged = mergePartialPortalExams(
        [_record(timetable), _record(old)],
        [_record(edition), _record(edition)],
      );
      expect(merged.map((row) => row.externalId), [
        'original-42',
        'saved-elsewhere',
      ]);
      final same = EvaluationEvent.fromJson(merged.first.payload);
      expect(same.registrationState, ExamRegistrationState.registered);
      expect(same.reminderMinutes, 45);
      expect(same.provenance.length, 2);
      expect(merged.last.payload, old.toJson());
    },
  );
  test(
    'pairs old cache rows with the official course alias and keeps the reminder owner',
    () {
      final edition = _parse(_normal)!.single;
      final oldEdition = EvaluationEvent.fromJson({
        ...edition.toJson(),
        'portalEditionId': null,
        'subjectCode': null,
      });
      final slots = EvaluationEvent(
        externalId: 'slot',
        type: 'Exame · Época Normal',
        title: 'Exame · TEST',
        subjectName: 'TEST',
        subjectCode: 'TEST',
        start: edition.start,
        location: 'B104 · B102',
        reminderMinutes: 45,
        provenance: const [
          AcademicProvenance(source: AcademicSource.portal, externalId: 'slot'),
        ],
      );
      final evidence = AcademicRecord(
        key: 'slot',
        source: AcademicSource.portal,
        kind: AcademicRecordKind.timetable,
        externalId: 'teaching',
        title: 'TEST',
        startsAt: edition.start,
        payload: const {'subjectCode': 'TEST', 'portalSubjectId': '42'},
        syncedAt: edition.start,
      );
      final input = [_record(oldEdition), _record(slots)];
      expect(coalescePortalExamCopies(input, []), hasLength(2));
      final saved = coalescePortalExamCopies(input, [evidence]).single;
      final result = EvaluationEvent.fromJson(saved.payload);
      expect(saved.externalId, 'slot');
      expect(result.reminderMinutes, 45);
      expect(result.subjectName, 'Cadeira de teste');
      expect(result.provenance, hasLength(2));
      for (final diff in <Map<String, dynamic>>[
        {
          'start': edition.start
              .add(const Duration(minutes: 1))
              .toIso8601String(),
        },
        {'type': 'Época de Recurso'},
        {'location': 'C100'},
        {'portalEditionId': '777'},
      ]) {
        final other = _record(
          EvaluationEvent.fromJson({...slots.toJson(), ...diff}),
        );
        expect(
          coalescePortalExamCopies([input.first, other], [evidence]),
          hasLength(2),
          reason: diff.toString(),
        );
      }
      final manual = AcademicRecord(
        key: 'manual',
        source: AcademicSource.manual,
        kind: AcademicRecordKind.evaluation,
        externalId: 'manual',
        title: 'My exam',
        startsAt: edition.start,
        payload: EvaluationEvent.fromJson({
          ...slots.toJson(),
          'provenance': [
            {'source': 'manual', 'externalId': 'manual'},
          ],
        }).toJson(),
        syncedAt: edition.start,
      );
      expect(
        coalescePortalExamCopies([...input, manual], [evidence]),
        hasLength(2),
      );
    },
  );
  test('homonymous edition aliases cannot force a calendar merge', () {
    final edition = _parse(_normal)!.single;
    final peer = EvaluationEvent(
      externalId: 'ambiguous-slot',
      title: 'Same day and name',
      type: 'Exame · Época Normal',
      subjectName: edition.subjectName,
      start: edition.start,
      provenance: const [
        AcademicProvenance(
          source: AcademicSource.portal,
          externalId: 'ambiguous-slot',
        ),
      ],
    );
    final conflicting = AcademicRecord(
      key: 'other-edition',
      source: AcademicSource.portal,
      kind: AcademicRecordKind.timetable,
      externalId: 'other-edition',
      title: 'Same title',
      startsAt: edition.start,
      payload: {'subjectName': edition.subjectName, 'portalSubjectId': '777'},
      syncedAt: edition.start,
    );
    expect(
      coalescePortalExamCopies([_record(edition), _record(peer)], []),
      hasLength(1),
    );
    expect(
      coalescePortalExamCopies(
        [_record(edition), _record(peer)],
        [conflicting],
      ),
      hasLength(2),
    );
  });

  test('fallback only reads the bound active-year edition calendar', () async {
    const editionPath = '/intranet/educacao/ver_edicoes_disciplina.aspx';
    final requests = <RequestOptions>[];
    final client = _fixturePortal(requests);
    await client.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    final exams = await client.getExams();
    expect(exams.map((e) => e.type), ['Época Normal', 'Época de Recurso']);
    expect(exams.every(isPartialPortalExam), isTrue);
    final scheduleReads = requests.where(
      (r) => r.uri.path == '$editionPath/showDivExame',
    );
    expect(scheduleReads.single.method, 'POST');
    expect(jsonDecode(scheduleReads.single.data as String), {
      'id_discipline': '42',
    });
    expect(requests.any((r) => r.uri.queryParameters['id'] == '41'), isFalse);
  });
  test(
    'verified exact edition receipts are account-bound and fail closed',
    () async {
      final client = _fixturePortal([]);
      await client.authenticate(_portalCredentials);
      final exams = await client.getExams();
      final proof = client.verifiedExamFeed!;
      final normal = exams.first;
      final target = proof.targetFor(
        account: _identity,
        credentials: _portalCredentials,
        event: normal,
      )!;
      expect(
        target.digest,
        _identity
            .portalEvaluation(
              site: Uri.https('portal.isep.ipp.pt'),
              verifiedUserId: '42',
              edition: '42',
              season: 'normal',
              externalId: normal.externalId,
            )
            .digest,
      );
      expect(
        proof
            .targetFor(
              account: _identity,
              credentials: _portalCredentials,
              event: exams.last,
            )!
            .digest,
        isNot(target.digest),
      );
      EvaluationEvent changed(Map<String, dynamic> fields) =>
          EvaluationEvent.fromJson({...normal.toJson(), ...fields});
      for (final event in [
        changed({'portalEditionId': '43'}),
        changed({'type': 'Recurso'}),
        changed({
          'start': normal.start.add(const Duration(days: 1)).toIso8601String(),
        }),
        changed({
          'provenance': [
            {
              'source': 'portal',
              'externalId': normal.externalId,
              'url': 'https://example.com/',
            },
          ],
        }),
        changed({
          'provenance': [
            {'source': 'portal', 'externalId': 'name-only'},
          ],
        }),
      ]) {
        expect(
          proof.targetFor(
            account: _identity,
            credentials: _portalCredentials,
            event: event,
          ),
          isNull,
        );
      }
      expect(
        proof.targetFor(
          account: _identity,
          credentials: const PortalCredentials(
            username: 'fixture',
            password: 'replacement',
          ),
          event: normal,
        ),
        isNull,
      );
      client.invalidateExamProof();
      expect(
        proof.targetFor(
          account: _identity,
          credentials: _portalCredentials,
          event: normal,
        ),
        isNull,
      );
    },
  );

  test('ambiguous and queried student record has no overlay identity', () async {
    for (final client in [
      _fixturePortal(
        [],
        studentBody:
            '<script>const flags={cuser:"42"}; const other={cuser:"777"};</script>',
      ),
      _fixturePortal([], studentQuery: '?hist=true'),
      _fixturePortal([], contradict: true),
    ]) {
      await client.authenticate(_portalCredentials);
      // Existing read access is preserved, but never upgraded into identity.
      final exams = await client.getExams();
      expect(exams, isNotEmpty);
      expect(client.verifiedExamFeed, isNull);
    }
  });

  test(
    'actual sync binds the saved Portal row and rejects duplicate or stale source',
    () async {
      final db = ClassSyncDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.initialize();
      await db.saveSettings(
        (await db.readSettings()).copyWith(academicIntegrationsEnabled: true),
      );
      final creds = _Credentials();
      final client = _fixturePortal([]);
      final service = AcademicSyncService(
        database: db,
        credentials: creds,
        portal: client,
        moodle: MoodleClient(
          dio: Dio()
            ..interceptors.add(
              InterceptorsWrapper(
                onRequest: (options, handler) =>
                    throw StateError('Unexpected Moodle request'),
              ),
            ),
        ),
        notifications: _NoNotifications(),
      );
      addTearDown(service.dispose);
      expect(service.portalIntentScope, isNull);
      final result = await service.synchronize(onlyStages: {'exams'});
      expect(result.saved, greaterThan(0));
      final scope = service.portalIntentScope!;
      final rows = await db.readAcademicRecords(
        source: AcademicSource.portal,
        kind: AcademicRecordKind.evaluation,
      );
      final normal = rows.firstWhere(
        (r) => r.payload['type'] == 'Época Normal',
      );
      final proof = (await scope.targetFor(account: _paired, record: normal))!;
      final duplicateId = 'duplicate-source';
      final duplicate = AcademicRecord(
        key: AcademicRecord.keyFor(
          AcademicSource.portal,
          AcademicRecordKind.evaluation,
          duplicateId,
        ),
        source: AcademicSource.portal,
        kind: AcademicRecordKind.evaluation,
        externalId: duplicateId,
        title: normal.title,
        startsAt: normal.startsAt,
        syncedAt: normal.syncedAt,
        payload: {...normal.payload, 'externalId': duplicateId},
      );
      await db.upsertAcademicRecord(duplicate);
      expect(await scope.targetFor(account: _paired, record: normal), isNull);
      await db.deleteAcademicRecord(duplicate.key);
      expect(
        (await scope.targetFor(account: _paired, record: normal))!.digest,
        proof.digest,
      );
      final repo = ManualAcademicSnapshotRepository(
        database: db,
        credentials: creds,
      );
      final initial = await repo.initialize(
        _paired.id,
        expectedSession: _paired,
      );
      final intents = AcademicUserIntentRepository(repo);
      final intent = AcademicUserIntent.set(
        AcademicUserIntentType.importedEvaluationReminder,
        proof.digest,
        30,
      );
      var calls = 0;
      await expectLater(
        intents.save(
          account: _paired,
          expected: initial,
          intent: intent,
          verifiedTarget: proof,
          reverifyTarget: () async {
            if (++calls == 2) {
              creds.values[CredentialKey.portalPassword] = 'replacement';
            }
            return scope.validateInsideGuard(account: _paired, record: normal);
          },
        ),
        throwsFormatException,
      );
      expect(
        (await repo.read(
          _paired.id,
          expectedSession: _paired,
        )).checkpoint.snapshot.records,
        isEmpty,
      );
      expect(await scope.targetFor(account: _paired, record: normal), isNull);
      creds.values[CredentialKey.portalPassword] = 'fixture';
      expect(
        await scope.targetFor(account: _paired, record: normal),
        isNotNull,
      );
      client.invalidateExamProof();
      expect(await scope.targetFor(account: _paired, record: normal), isNull);
    },
  );
}

IsepPortalClient _fixturePortal(
  List<RequestOptions> requests, {
  String studentBody = '<script>const flags = {cuser:"42"};</script>',
  String studentQuery = '',
  bool contradict = false,
}) {
  const editionPath = '/intranet/educacao/ver_edicoes_disciplina.aspx';
  const studentPath = '/intranet/areapessoal/estudante.aspx';
  final dio = Dio(BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        requests.add(request);
        final path = request.uri.path;
        final content = switch (path) {
          '/intranet/' when request.method == 'POST' =>
            '<span id="CurrentUser">Synthetic learner</span>'
                '<a id="UcYearEdition1_lnkYearEdition">2026/2027</a>'
                '<a href="$studentPath$studentQuery">Ficha do aluno</a>'
                '${contradict ? '<a href="$studentPath?other=1">Ficha do aluno</a>' : ''}'
                '<a href="ver_horario/ver_horario.aspx?user=42">Horario</a>',
          studentPath => studentBody,
          '/intranet/exames/inscricao.aspx' =>
            '<div>Neste momento não existe nenhum período de inscrição em exames.</div>',
          '$studentPath/getDisciplinesEvent' => jsonEncode({
            'd':
                '<a href="#tabDiscNew">2026/2027</a><div id="tabDiscNew">'
                '<a href="$editionPath?id=42">Cadeira de teste</a>'
                '<a href="$editionPath?id=43">Incorrect binding</a>'
                '</div><a href="#tabDiscOld">2025/2026</a><div id="tabDiscOld">'
                '<a href="$editionPath?id=41">Older edition</a></div>',
          }),
          editionPath =>
            '<a id="UcYearEdition1_lnkYearEdition">2026/2027</a>'
                '<a href="#tab4" id="ContentPlaceHolderMain_a4">Calendário das provas de avaliação</a>'
                '<section id="tab4"><div id="div_exame"></div></section>'
                '<input type="hidden" id="ContentPlaceHolderMain_hidden" class="hidden" value="42">',
          '$editionPath/showDivExame' => jsonEncode({
            'd': '<table><tr>$_normal$_recurso</tr></table>',
          }),
          '/intranet/ver_horario/ver_horario.aspx' =>
            '<article>Unrecognized layout</article>',
          _ => '<input id="ContentPlaceHolderMain_txtLoginISEP">',
        };
        handler.resolve(
          Response(
            requestOptions: request,
            statusCode: 200,
            data: ResponseBody.fromString(content, 200),
          ),
        );
      },
    ),
  );
  return IsepPortalClient(dio: dio, parser: const StrictIsepPortalParser());
}

const _portalCredentials = PortalCredentials(
  username: 'fixture',
  password: 'fixture',
);
const _paired = SyncAccount(
  id: 'synthetic-account',
  authSecret: 'synthetic-auth',
  encryptionKey: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=',
  deviceId: 'synthetic-device',
);
final _identity = AcademicOverlayIdentity(
  accountId: _paired.id,
  key: List.generate(32, (i) => i),
);

class _Credentials extends SecureCredentialStore {
  final values = <CredentialKey, String>{
    CredentialKey.portalUsername: 'fixture',
    CredentialKey.portalPassword: 'fixture',
    CredentialKey.syncAccountId: _paired.id,
    CredentialKey.syncLocalOwnerId: _paired.id,
    CredentialKey.syncAccountAuthSecret: _paired.authSecret,
    CredentialKey.syncEncryptionKey: _paired.encryptionKey,
    CredentialKey.syncDeviceId: _paired.deviceId,
  };
  @override
  Future<String?> read(CredentialKey key) async => values[key];
  @override
  Future<void> write(CredentialKey key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(CredentialKey key) async {
    values.remove(key);
  }
}

class _NoNotifications extends ClassSyncNotificationService {
  @override
  Future<void> cancelAcademicReminder(String id) async {}
  @override
  Future<void> scheduleAcademicReminder({
    required String id,
    required String title,
    required DateTime scheduledAt,
    int section = 2,
    bool repeatDaily = false,
  }) async => throw StateError('No real reminder actions in synthetic test');
  @override
  Future<void> requestPermissions() async =>
      throw StateError('No permission prompts');
}
