import 'dart:convert';
import 'dart:io';

import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/portal/isep_portal_client.dart';
import 'package:classsync/core/integrations/portal/strict_isep_portal_parser.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const parser = IsepPortalParser();

  test('normalizes enrolment from sanitized Portal fixture', () {
    final values = parser.parseEnrollment(
      _fixture('enrollment'),
      sourceUrl: 'https://portal.isep.ipp.pt/enrollment',
    );
    expect(values.single.code, 'BDAD');
    expect(values.single.academicYear, '2026/2027');
  });

  test('normalizes and deduplicates timetable', () {
    final html = _fixture('timetable');
    final values = parser.parseTimetable(
      '$html$html',
      sourceUrl: 'https://portal.isep.ipp.pt/timetable',
    );
    expect(values, hasLength(1));
    expect(values.single.lessonType, 'TP');
    expect(
      values.single.end.difference(values.single.start),
      const Duration(minutes: 90),
    );
  });

  test('parses live Portal week-calendar script with room and teacher', () {
    final values = parser.parseTimetable(
      _fixture('timetable_script'),
      sourceUrl: 'https://portal.isep.ipp.pt/timetable',
    );
    expect(values, hasLength(1));
    expect(values.single.subjectCode, 'PENGEL');
    expect(values.single.portalSubjectId, '85433');
    expect(values.single.lessonType, 'PL');
    expect(values.single.className, '1DF');
    expect(values.single.room, 'B301');
    expect(values.single.lecturer, 'SSN');
    expect(values.single.start, DateTime(2026, 9, 16, 9, 10));
    expect(values.single.end, DateTime(2026, 9, 16, 11));
  });

  test('normalizes Portal JavaScript dates that cross a month boundary', () {
    const html = '''<script>function getEventData() { return { events: [{
      'start': new Date(2026,8,32,9,10),
      'end': new Date(2026,8,32,10,0),
      'title':'<table><tr><td><a title="Disciplina">TEST</a></td><td><label>TP</label></td></tr></table>',
      'body':'',
      'footer':''
    }] }; }</script>''';

    final values = parser.parseTimetable(
      html,
      sourceUrl: 'https://portal.isep.ipp.pt/timetable',
    );

    expect(values, hasLength(1));
    expect(values.single.start, DateTime(2026, 10, 2, 9, 10));
    expect(values.single.end, DateTime(2026, 10, 2, 10));
  });

  test(
    'an unrelated empty events array cannot erase or verify the timetable',
    () {
      expect(
        () => parser.parseTimetable(
          '<script>window.analytics={events:[]};</script>',
          sourceUrl: 'https://portal.isep.ipp.pt/timetable',
        ),
        throwsA(isA<IntegrationException>()),
      );
    },
  );

  test('accepts recognized empty Portal week calendar', () {
    final values = parser.parseTimetable(
      '<script>return { events: [] };</script>',
      sourceUrl: 'https://portal.isep.ipp.pt/timetable',
    );
    expect(values, isEmpty);
  });

  group('attendance and timetable completeness (#119)', () {
    const source = 'https://portal.isep.ipp.pt/intranet/timetable';
    const slot =
        '<div data-id="slot-1" data-start="2026-09-14T09:00:00" '
        'data-end="2026-09-14T10:00:00" data-subject-code="SYN" '
        'data-subject="Synthetic class" data-type="TP"></div>';
    const item = """{'start': new Date(2026,8,14,9,0),
       'end': new Date(2026,8,14,10,0), 'title':'Synthetic TP',
       'body':'A room [1] and {note}', 'footer':''}""";
    String script(String array) =>
        '<script>function getEventData() '
        '{ return {events:[$array]}; }</script>';
    test('a malformed sibling cannot masquerade as a complete week', () {
      for (final html in [
        '$slot<div data-id="slot-2" data-start="invalid" '
            'data-end="2026-09-15T10:00:00" data-subject="Synthetic class"></div>',
        '$slot<div data-id="slot-2" data-start="2026-09-15T09:00:00" '
            'data-subject="Synthetic class"></div>',
        script('$item, error'),
        script('$item $item'),
        '$slot${script('')}',
      ]) {
        expect(
          () => parser.parseTimetable(html, sourceUrl: source),
          throwsA(isA<IntegrationException>()),
          reason: html,
        );
      }
      expect(
        parser.parseTimetable(script(item), sourceUrl: source),
        hasLength(1),
      );
    });
    test(
      'same external id with contradictory slots is not a verified week',
      () {
        expect(
          () => parser.parseTimetable(
            '$slot${slot.replaceFirst('10:00:00', '11:00:00')}',
            sourceUrl: source,
          ),
          throwsA(isA<IntegrationException>()),
        );
      },
    );
    test('recurring row IDs are distinct across dated occurrences', () {
      final values = parser.parseTimetable(
        '$slot${slot.replaceAll('2026-09-14', '2026-09-21')}',
        sourceUrl: source,
      );
      expect(values, hasLength(2));
      expect(values.map((v) => v.externalId).toSet(), hasLength(2));
    });
    test('simultaneous same-title course editions are distinct', () {
      final a = _fixture('timetable_script');
      final b = a.replaceFirst('id=85433', 'id=85434');
      final values = parser.parseTimetable('$a$b', sourceUrl: source);
      expect(values.map((row) => row.portalSubjectId).toSet(), {
        '85433',
        '85434',
      });
      expect(values.map((row) => row.externalId).toSet(), hasLength(2));
    });
    Map<String, Object?> course(
      int edition,
      List<Map<String, Object?>> types,
    ) => {
      'CDE': edition,
      'Name': 'Synthetic class',
      'FaltasEmHoras': false,
      'TiposAula': types,
    };
    Map<String, Object?> type(
      String id,
      int group,
      int count, {
      int? planned,
    }) => {
      'Id': id,
      'CDET': group,
      'ResumoFaltas': {'Numero': count},
      'AulasPrevistas': ?planned,
    };
    List<AbsenceSummary> attendance(List<Map<String, Object?>> courses) =>
        parser.parseAttendanceData(
          {
            'PeriodosLetivos': [
              {'Name': '1.º Semestre', 'UCs': courses},
            ],
          },
          sourceUrl: source,
          academicYear: '2026/2027',
        );
    test('same-name course editions never overwrite attendance', () {
      final rows = attendance([
        course(91, [type('TP', 1, 0)]),
        course(92, [type('TP', 2, 1)]),
      ]);
      expect(rows.map((row) => row.subjectCode).toSet(), {'91', '92'});
      expect(rows.map((row) => row.id).toSet(), hasLength(2));
    });
    test(
      'duplicated attendance group never double counts a recorded absence',
      () {
        final group = type('TP', 1, 1);
        expect(
          () => attendance([
            course(91, [group, group]),
          ]),
          throwsA(isA<IntegrationException>()),
        );
      },
    );
    test('unidentified groups cannot be counted twice by reordering JSON', () {
      final original = {
        'Sigla': 'TP',
        'ResumoFaltas': {'Numero': 2, 'Horas': 4},
      };
      for (final duplicate in [
        {'ResumoFaltas': original['ResumoFaltas'], 'Sigla': 'TP'},
        {
          'Sigla': 'TP',
          'ResumoFaltas': {'Horas': 4, 'Numero': 2},
        },
        {...original, 'CDET': '  '},
      ]) {
        expect(
          () => attendance([
            course(91, [original, duplicate]),
          ]),
          throwsA(
            isA<IntegrationException>().having(
              (error) => error.code,
              'code',
              'attendance_unverified',
            ),
          ),
        );
      }
    });
    test('one missing group ID cannot prove two otherwise matching rows', () {
      final identified = type('PL', 91, 2);
      final anonymous = {...identified}..remove('CDET');
      for (final pair in [
        [identified, anonymous],
        [anonymous, identified],
      ]) {
        expect(
          () => attendance([course(91, pair)]),
          throwsA(isA<IntegrationException>()),
        );
      }
    });
    test('distinct groups with identical counts retain the official total', () {
      final row = attendance([
        course(91, [type('TP', 1, 2), type('TP', 2, 2)]),
      ]).single;
      expect(row.absences, 4);
      expect(row.byType, isEmpty);
    });
    test('known nonattendance Id cannot be relabelled TC', () {
      final row = attendance([
        course(91, [
          {...type('T', 1, 1), 'Sigla': 'TC'},
        ]),
      ]).single;
      expect(row.absences, 1);
      expect(row.byType, isEmpty);
    });
    test('recorded count is independent of contradictory planned value', () {
      final row = attendance([
        course(91, [type('TC', 1, 5, planned: 3)]),
      ]).single.byType.single;
      expect(row.missedClasses, 5);
      expect(row.plannedClasses, isNull);
      expect(row.limit, isNull);
    });
  });

  test('keeps schedule separate from registration proof', () {
    final values = parser.parseExams(
      _fixture('exams'),
      sourceUrl: 'https://portal.isep.ipp.pt/exams',
    );
    expect(values.single.registrationState, ExamRegistrationState.unknown);
    expect(values.single.location, 'E101');
  });

  test('parses authenticated exam registration separately', () {
    final values = parser.parseExamRegistrations(
      _fixture('exam_registrations'),
      sourceUrl: 'https://portal.isep.ipp.pt/registrations',
    );
    expect(values.single.externalId, 'exam-1');
    expect(values.single.state, ExamRegistrationState.registered);
  });

  test('fallback exam identity survives date changes', () {
    const first =
        '''<table><tr><th>Data</th><th>Hora</th><th>Sigla</th><th>UC</th><th>Época</th></tr>
      <tr><td>18/01/2027</td><td>14:30</td><td>BDAD</td><td>Bases de Dados</td><td>Normal</td></tr></table>''';
    const moved =
        '''<table><tr><th>Data</th><th>Hora</th><th>Sigla</th><th>UC</th><th>Época</th></tr>
      <tr><td>19/01/2027</td><td>09:30</td><td>BDAD</td><td>Bases de Dados</td><td>Normal</td></tr></table>''';
    final firstId = parser
        .parseExams(first, sourceUrl: 'https://portal.isep.ipp.pt/exams')
        .single
        .externalId;
    final movedId = parser
        .parseExams(moved, sourceUrl: 'https://portal.isep.ipp.pt/exams')
        .single
        .externalId;
    expect(movedId, firstId);
  });

  test('parses alternative FUC formulas but requires confirmation', () {
    final values = parser.parseFucFormulas(
      _fixture('fuc'),
      sourceUrl: 'https://portal.isep.ipp.pt/fuc',
    );
    expect(values, hasLength(2));
    expect(values.every((item) => !item.confirmed), isTrue);
    expect(
      values.first.components.fold<double>(
        0,
        (sum, item) => sum + item.weight!,
      ),
      1,
    );
  });

  test(
    'generic FUC keeps missing weight unconfirmed rather than dropping the row',
    () {
      final result = parser
          .parseFucFormulas(
            '<table><tr><th>UC</th><th>Componente</th><th>Peso</th></tr>'
            '<tr><td>Synthetic module</td><td>Lab</td><td>100%</td></tr>'
            '<tr><td>Synthetic module</td><td>Exam</td><td></td></tr></table>',
            sourceUrl: 'https://portal.isep.ipp.pt/fixture',
          )
          .single;
      expect(result.confirmed, isFalse);
      expect(result.components, hasLength(2));
      expect(result.components.last.weight, isNull);
      expect(
        GradeCalculator.calculate(
          result.copyWith(confirmed: true),
          target: 10,
        ).calculable,
        isFalse,
      );
    },
  );

  test('normalizes decimal grades, weights, and thresholds', () {
    final values = parser.parseGrades(
      _fixture('grades'),
      sourceUrl: 'https://portal.isep.ipp.pt/grades',
    );
    expect(values.single.value, 14.5);
    expect(values.single.weight, 0.4);
    expect(values.single.minimum, 8);
    expect(values.single.source, GradeValueSource.officialPortal);
  });

  test('academic history keeps credited rows without a numeric grade', () {
    const html =
        '''<table><tr><th>ID</th><th>Sigla</th><th>UC</th><th>Ano Letivo</th><th>Estado</th><th>ECTS</th><th>Curso</th></tr>
      <tr><td>h-1</td><td>MAT</td><td>Matemática</td><td>2025/2026</td><td>Creditado</td><td>6</td><td>LEI</td></tr></table>''';
    final value = parser
        .parseGrades(
          html,
          sourceUrl: 'https://portal.isep.ipp.pt/history',
          forceHistorical: true,
        )
        .single;
    expect(value.value, isNull);
    expect(value.academicStatus, 'Creditado');
    expect(value.ects, 6);
    expect(value.courseContext, 'LEI');
  });

  test('normalizes registration windows without inferring registration', () {
    const html =
        '''<table><tr><th>ID</th><th>Sigla</th><th>UC</th><th>Época</th><th>Estado</th><th>Início Inscrição</th><th>Fim Inscrição</th><th>Data Exame</th><th>Taxa</th></tr>
      <tr><td>exam-2</td><td>SO</td><td>Sistemas Operativos</td><td>Recurso</td><td>Disponível</td><td>01/02/2027</td><td>08/02/2027</td><td>12/02/2027</td><td>3 EUR</td></tr></table>''';
    final value = parser
        .parseExamRegistrations(
          html,
          sourceUrl: 'https://portal.isep.ipp.pt/registrations',
        )
        .single;
    expect(value.state, ExamRegistrationState.registrationAvailable);
    expect(value.registrationClosesAt, DateTime(2027, 2, 8));
    expect(value.fee, '3 EUR');
  });

  test('registration does not infer a positive state from ambiguous wording', () {
    for (final (message, expected) in [
      ('Inscrição não validada', ExamRegistrationState.unknown),
      ('Inscrição bloqueada', ExamRegistrationState.unknown),
      ('Inscrito?', ExamRegistrationState.unknown),
      ('Inscrição efetuada', ExamRegistrationState.registered),
      ('Não inscrito', ExamRegistrationState.notRegistered),
      ('Inscrição por efetuar', ExamRegistrationState.notRegistered),
    ]) {
      final result = parser
          .parseExamRegistrations(
            '<table><tr><th>ID</th><th>UC</th><th>Época</th><th>Estado</th><th>Data Exame</th></tr>'
            '<tr><td>synthetic</td><td>Module</td><td>Normal</td><td>$message</td><td>15/01/2027</td></tr></table>',
            sourceUrl:
                'https://portal.isep.ipp.pt/intranet/exames/inscricao.aspx',
          )
          .single;
      expect(result.state, expected, reason: message);
    }
  });

  test('normalizes tuition items without retaining full payment references', () {
    const html =
        '''<table><tr><th>ID Cobrança</th><th>Descrição</th><th>Ano Letivo</th><th>Prestação</th><th>Valor</th><th>Por pagar</th><th>Vencimento</th><th>Estado</th><th>Referência Multibanco</th><th>Juros Mora</th></tr>
      <tr><td>fee-1</td><td>Propina</td><td>2026/2027</td><td>2ª Prestação</td><td>120,50 €</td><td>80,50 €</td><td>15/10/2026</td><td>Pendente</td><td>123 456 789</td><td>0,00 €</td></tr></table>''';
    final value = parser
        .parseTuitionCharges(
          html,
          sourceUrl: 'https://portal.isep.ipp.pt/payments',
        )
        .single;
    expect(value.id, 'fee-1');
    expect(value.amount, 120.5);
    expect(value.outstandingAmount, 80.5);
    expect(value.dueAt, DateTime(2026, 10, 15));
    expect(value.state, TuitionPaymentState.pending);
    expect(value.paymentReferenceAvailable, isTrue);
    expect(value.paymentReferenceHint, '•••• 6789');
    expect(value.toJson().values.join(' '), isNot(contains('123456789')));
  });

  test('imports future Portal payment-plan instalments', () {
    const html = '''<table id="tbPlanoPagamentosTotal">
      <tr><td></td><td>Prestação</td><td>Acumulado</td><td>Data Limite</td><td>Data Pagamento</td><td>Propina Paga</td><td>Juros de mora Pago</td><td>Em Dívida</td></tr>
      <tr><td>1ª Prestação</td><td>100,00 €</td><td>100,00 €</td><td>28/09/2026</td><td>27/09/2026</td><td>100,00 €</td><td>0,00 €</td><td>0,00 €</td></tr>
      <tr><td>2ª Prestação</td><td>100,00 €</td><td>200,00 €</td><td>28/10/2026</td><td></td><td>0,00 €</td><td>0,00 €</td><td>0,00 €</td></tr>
    </table>''';
    final values = const StrictIsepPortalParser().parseTuitionCharges(
      html,
      sourceUrl:
          'https://portal.isep.ipp.pt/intranet/propinas/pedidorefmb.aspx',
    );

    expect(values, hasLength(2));
    expect(values.first.state, TuitionPaymentState.paid);
    expect(values.last.state, TuitionPaymentState.pending);
    expect(values.last.id, 'plan:2 prestacao');
    expect(values.last.amount, 100);
    expect(values.last.outstandingAmount, isNull);
    expect(values.last.dueAt, DateTime(2026, 10, 28));
  });

  test('stable tuition identity survives due date change and detects overdue', () {
    const first =
        '''<table><tr><th>Descrição</th><th>Ano Letivo</th><th>Prestação</th><th>Vencimento</th><th>Estado</th></tr>
      <tr><td>Propina</td><td>2026/2027</td><td>1ª Prestação</td><td>10/10/2026</td><td>Pendente</td></tr></table>''';
    const moved =
        '''<table><tr><th>Descrição</th><th>Ano Letivo</th><th>Prestação</th><th>Vencimento</th><th>Estado</th></tr>
      <tr><td>Propina</td><td>2026/2027</td><td>1ª Prestação</td><td>20/10/2026</td><td>Pendente</td></tr></table>''';
    final firstCharge = parser
        .parseTuitionCharges(
          first,
          sourceUrl: 'https://portal.isep.ipp.pt/payments',
        )
        .single;
    final movedCharge = parser
        .parseTuitionCharges(
          moved,
          sourceUrl: 'https://portal.isep.ipp.pt/payments',
        )
        .single;
    expect(movedCharge.id, firstCharge.id);
    expect(firstCharge.isOverdueAt(DateTime(2026, 10, 11)), isTrue);
  });

  test('parses official notices, FUC context, and lesson summaries', () {
    const noticeHtml =
        '''<table><tr><th>ID</th><th>Assunto</th><th>Remetente</th><th>Data</th><th>Mensagem</th><th>Anexos</th></tr>
      <tr><td>n-1</td><td>Prazo</td><td>Secretaria</td><td>07/09/2026</td><td>Consulte o prazo.</td><td>aviso.pdf</td></tr></table>''';
    const fucHtml =
        '''<table><tr><th>ID</th><th>Sigla</th><th>UC</th><th>Ano Letivo</th><th>Docente Responsável</th><th>Objetivos</th><th>Programa</th><th>Metodologias</th><th>Regras Avaliação</th></tr>
      <tr><td>f-1</td><td>IA</td><td>Inteligência Artificial</td><td>2026/2027</td><td>Ana Silva</td><td>Pesquisar;Planear</td><td>A*;CSP</td><td>TP</td><td>Teste 60%;Projeto 40%</td></tr></table>''';
    const summaryHtml =
        '''<table><tr><th>ID</th><th>Sigla</th><th>UC</th><th>Data</th><th>Hora</th><th>Sumário</th><th>Docente</th></tr>
      <tr><td>s-1</td><td>IA</td><td>Inteligência Artificial</td><td>07/09/2026</td><td>10:00</td><td>Pesquisa A* e heurísticas.</td><td>Ana Silva</td></tr></table>''';
    expect(
      parser
          .parseNotifications(
            noticeHtml,
            sourceUrl: 'https://portal.isep.ipp.pt/notices',
          )
          .single
          .sender,
      'Secretaria',
    );
    expect(
      parser
          .parseFucProfiles(
            fucHtml,
            sourceUrl: 'https://portal.isep.ipp.pt/fuc',
          )
          .single
          .syllabus,
      ['A*', 'CSP'],
    );
    expect(
      parser
          .parseLessonSummaries(
            summaryHtml,
            sourceUrl: 'https://portal.isep.ipp.pt/summaries',
          )
          .single
          .text,
      contains('heurísticas'),
    );
  });

  test('layout drift fails closed without partial values', () {
    expect(
      () => parser.parseTimetable(
        '<html><body>changed</body></html>',
        sourceUrl: 'https://portal.isep.ipp.pt',
      ),
      throwsA(
        isA<IntegrationException>().having(
          (error) => error.code,
          'code',
          'portal_layout_changed',
        ),
      ),
    );
  });

  test(
    'authenticates and validates dashboard containing an account password field',
    () async {
      var authenticated = false;
      final requests = <RequestOptions>[];
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://portal.isep.ipp.pt/intranet/',
          responseType: ResponseType.plain,
        ),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            if (options.method == 'POST') {
              expect(options.uri.path, '/intranet/');
              final rawForm = options.data as String;
              final form = Uri.splitQueryString(rawForm);
              expect(form['__VIEWSTATE'], 'sanitized-state');
              expect(
                form['ctl00\$ContentPlaceHolderMain\$txtLoginISEP'],
                'student',
              );
              expect(
                options.headers['cookie'],
                contains('ASP.NET_SessionId=session'),
              );
              expect(options.headers['origin'], 'https://portal.isep.ipp.pt');
              expect(
                options.headers['referer'],
                'https://portal.isep.ipp.pt/intranet/',
              );
              expect(
                options.headers[Headers.contentTypeHeader],
                '${Headers.formUrlEncodedContentType}; charset=ISO-8859-1',
              );
              authenticated = true;
              handler.resolve(_htmlResponse(options, _dashboardHtml));
              return;
            }
            if (options.path.contains('horario.aspx')) {
              handler.resolve(_htmlResponse(options, _fixture('timetable')));
              return;
            }
            if (authenticated) {
              handler.resolve(_htmlResponse(options, _dashboardHtml));
              return;
            }
            handler.resolve(
              _htmlResponse(
                options,
                '<form><input type="hidden" name="__VIEWSTATE" value="sanitized-state">'
                '<input id="ContentPlaceHolderMain_txtLoginISEP">'
                '<input type="password"></form>',
                headers: Headers.fromMap({
                  'set-cookie': ['ASP.NET_SessionId=session; Path=/; HttpOnly'],
                }),
              ),
            );
          },
        ),
      );
      final client = IsepPortalClient(dio: dio);
      final profile = await client.authenticate(
        const PortalCredentials(username: 'student', password: 'password'),
      );
      expect(profile.displayName, 'Student Example');
      expect(await client.validateSession(), isTrue);
      expect(await client.getTimetable(), hasLength(1));
      expect(requests.where((item) => item.method == 'POST'), hasLength(1));
    },
  );

  test(
    'submits legacy Portal credentials using the page Latin-1 charset',
    () async {
      String? postedForm;
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.method == 'POST') {
              postedForm = options.data as String;
              handler.resolve(_htmlResponse(options, _dashboardHtml));
              return;
            }
            handler.resolve(
              _htmlResponse(
                options,
                '<input type="hidden" name="__VIEWSTATE" value="state">'
                '<input id="ContentPlaceHolderMain_txtLoginISEP">'
                '<input type="password">',
              ),
            );
          },
        ),
      );

      await IsepPortalClient(dio: dio).authenticate(
        const PortalCredentials(username: 'aluno', password: 'ação segura'),
      );

      expect(postedForm, contains('a%E7%E3o+segura'));
      expect(postedForm, isNot(contains('a%C3%A7%C3%A3o')));
    },
  );

  test('posts to the form action after the login page redirects', () async {
    final dio = Dio(
      BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'POST') {
            expect(options.uri.path, '/intranet/permit/signin.aspx');
            handler.resolve(_htmlResponse(options, _dashboardHtml));
          } else if (options.uri.path == '/intranet/') {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': ['permit/login.aspx'],
                }),
              ),
            );
          } else {
            handler.resolve(
              _htmlResponse(
                options,
                '<form action="signin.aspx"><input id="ContentPlaceHolderMain_txtLoginISEP"></form>',
              ),
            );
          }
        },
      ),
    );
    await IsepPortalClient(dio: dio).authenticate(
      const PortalCredentials(username: 'student', password: 'secret'),
    );
  });

  for (final failure in {
    'portal_login_incomplete':
        '<input id="ContentPlaceHolderMain_txtLoginISEP">',
  }.entries) {
    test('reports ${failure.key} without blaming credentials', () async {
      var posts = 0;
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.method == 'POST') {
              posts++;
              handler.resolve(
                _htmlResponse(
                  options,
                  posts == 1 ? _dashboardHtml : failure.value,
                  headers: Headers.fromMap({
                    'set-cookie': ['session=old; Path=/'],
                  }),
                ),
              );
            } else {
              expect(options.headers['cookie'], isNull);
              handler.resolve(
                _htmlResponse(
                  options,
                  '<input id="ContentPlaceHolderMain_txtLoginISEP">',
                ),
              );
            }
          },
        ),
      );
      final client = IsepPortalClient(dio: dio);
      const credentials = PortalCredentials(
        username: 'student',
        password: 'secret',
      );
      await client.authenticate(credentials);
      await expectLater(
        client.authenticate(credentials),
        throwsA(
          isA<IntegrationException>().having(
            (e) => e.code,
            'code',
            failure.key,
          ),
        ),
      );
      expect(await client.validateSession(), isFalse);
    });
  }

  test(
    'decodes the live Portal Latin-1 dashboard before route matching',
    () async {
      var authenticated = false;
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.method == 'POST') {
              authenticated = true;
              handler.resolve(
                _bytesResponse(
                  options,
                  '<span id="CurrentUser">Hugo</span>'
                  '<a href="academic/horario.aspx">Horário</a>',
                ),
              );
              return;
            }
            if (authenticated && options.path.contains('horario.aspx')) {
              handler.resolve(_htmlResponse(options, _fixture('timetable')));
              return;
            }
            handler.resolve(
              _bytesResponse(
                options,
                '<input type="hidden" name="__VIEWSTATE" value="state">'
                '<input id="ContentPlaceHolderMain_txtLoginISEP">'
                '<input type="password">',
              ),
            );
          },
        ),
      );

      final client = IsepPortalClient(dio: dio);
      await client.authenticate(
        const PortalCredentials(username: '1234567', password: 'secret'),
      );
      expect(await client.getTimetable(), hasLength(1));
    },
  );

  test(
    'decodes Latin-1 SERAA attendance names without replacement chars',
    () async {
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.path.endsWith('/GetStudentYearEditions')) {
              final body = jsonEncode({
                'd': jsonEncode({
                  'ok': true,
                  'years': [
                    {'code': 2026, 'name': '2026/2027'},
                  ],
                }),
              });
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: ResponseBody.fromBytes(latin1.encode(body), 200),
                ),
              );
              return;
            }
            if (options.uri.path.endsWith('/GetStudentAttendance')) {
              final body = jsonEncode({
                'd': jsonEncode({
                  'ok': true,
                  'faltas': {
                    'PeriodosLetivos': [
                      {
                        'Name': '1.º Semestre',
                        'UCs': [
                          {
                            'CDE': 85433,
                            'Name': 'Programação',
                            'FaltasEmHoras': false,
                            'TiposAula': [
                              {
                                'Sigla': 'TP',
                                'AulasPrevistas': 30,
                                'ResumoFaltas': {'Numero': 2},
                              },
                            ],
                          },
                        ],
                      },
                    ],
                  },
                }),
              });
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: ResponseBody.fromBytes(latin1.encode(body), 200),
                ),
              );
              return;
            }
            if (options.method == 'POST') {
              handler.resolve(
                _htmlResponse(
                  options,
                  '<span id="CurrentUser">Hugo</span>'
                  '<a href="/intranet/areapessoal/estudante.aspx">Ficha Aluno</a>',
                ),
              );
              return;
            }
            if (options.uri.path.endsWith('/areapessoal/estudante.aspx')) {
              handler.resolve(
                _htmlResponse(
                  options,
                  '<script>var student = {cst: 123};</script>',
                ),
              );
              return;
            }
            handler.resolve(
              _htmlResponse(
                options,
                '<input type="hidden" name="__VIEWSTATE" value="state">'
                '<input id="ContentPlaceHolderMain_txtLoginISEP">'
                '<input type="password">',
              ),
            );
          },
        ),
      );

      final client = IsepPortalClient(dio: dio);
      await client.authenticate(
        const PortalCredentials(username: '1234567', password: 'secret'),
      );

      final absence = (await client.getAbsences()).single;
      expect(absence.subjectName, 'Programação');
      expect(absence.subjectName, isNot(contains('�')));
    },
  );

  test(
    'prefers and resolves the live timetable route from the dashboard',
    () async {
      final requestedPaths = <String>[];
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requestedPaths.add(options.uri.path);
            if (options.method == 'POST') {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 302,
                  headers: Headers.fromMap({
                    'location': ['/intranet/conta/AreaDeTrabalho.aspx'],
                  }),
                ),
              );
              return;
            }
            if (options.uri.path == '/intranet/conta/AreaDeTrabalho.aspx') {
              handler.resolve(
                _htmlResponse(
                  options,
                  '<span id="CurrentUser">Student</span>'
                  '<a href="../certidoes/certidao_horario.aspx">Horário PDF</a>'
                  '<a href="../ver_horario/ver_horario.aspx?user=42">Horário</a>',
                ),
              );
              return;
            }
            if (options.uri.path == '/intranet/ver_horario/ver_horario.aspx') {
              expect(options.uri.queryParameters['user'], '42');
              handler.resolve(
                _htmlResponse(options, _fixture('timetable_script')),
              );
              return;
            }
            handler.resolve(
              _htmlResponse(
                options,
                '<input id="ContentPlaceHolderMain_txtLoginISEP">'
                '<input type="password">',
              ),
            );
          },
        ),
      );

      final client = IsepPortalClient(dio: dio);
      await client.authenticate(
        const PortalCredentials(username: 'student', password: 'secret'),
      );
      final timetable = await client.getTimetable();

      expect(timetable, hasLength(1));
      expect(timetable.single.room, 'B301');
      expect(timetable.single.lecturer, 'SSN');
      expect(
        requestedPaths,
        contains('/intranet/ver_horario/ver_horario.aspx'),
      );
      expect(
        requestedPaths,
        isNot(contains('/intranet/certidoes/certidao_horario.aspx')),
      );
    },
  );

  test('reads every enrolled personal week and keeps TP/PL separate', () async {
    final prior = <String>[];
    var aggregatesOnly = false;
    var officialTypeIds = false;
    var contradictoryType = false;
    var flatCalendar = false;
    var conflictingCalendar = false;
    var defaultRoute = false;
    var ownIdentity = '42';
    var weekMode = 'ordinary';
    final dio = Dio(
      BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final path = options.uri.path;
          var body = '';
          if (options.method == 'POST' && path == '/intranet/') {
            body =
                '<span id="CurrentUser">Synthetic learner</span>'
                '<a id="UcYearEdition1_lnkYearEdition">Ano Letivo : 2026/2027</a>'
                '<a href="/intranet/areapessoal/estudante.aspx">Ficha do aluno</a>'
                '<a href="/intranet/ver_horario/ver_horario.aspx?class=123">Course timetable</a>'
                '<a href="/intranet/ver_horario/ver_horario.aspx${defaultRoute ? '' : '?user=42'}">Horario</a>';
          } else if (path.endsWith('/estudante.aspx')) {
            body = '<script>var learner = {cst: 42};</script>';
          } else if (path.endsWith('GetStudentYearEditions')) {
            body = jsonEncode({
              'd': jsonEncode({
                'ok': true,
                'years': [
                  {'code': 26, 'name': '2026/2027'},
                  {'code': 25, 'name': '2025/2026'},
                ],
              }),
            });
          } else if (path.endsWith('GetStudentAttendance')) {
            expect(jsonDecode(options.data as String)['cye'], 26);
            body = jsonEncode({
              'd': jsonEncode({
                'ok': true,
                'faltas': {
                  'PeriodosLetivos': [
                    {
                      'Name': '1.º Semestre',
                      'UCs': [
                        {
                          'CDE': 99,
                          'Name': 'Synthetic class',
                          'FaltasEmHoras': false,
                          'TiposAula': [
                            {
                              if (!aggregatesOnly) 'TipoAula': {'Nome': 'TP'},
                              if (officialTypeIds) 'Id': 'TP',
                              if (contradictoryType) 'Sigla': 'PL',
                              'CDET': 991,
                              'ResumoFaltas': {
                                'Numero': 0,
                                'TotalPresencas': 1,
                              },
                            },
                            {
                              if (!aggregatesOnly) 'Nome': 'PL',
                              if (officialTypeIds) 'Id': 'PL',
                              'CDET': 992,
                              'ResumoFaltas': {
                                'Numero': officialTypeIds ? 2 : 1,
                                'TotalPresencas': 1,
                                'totalFaltasJustificadas': 2,
                              },
                              'ResumoAtrasos': {'Numero': 3},
                            },
                            if (officialTypeIds)
                              {
                                'Id': 'T',
                                'CDET': 993,
                                'ResumoFaltas': {'Numero': 2},
                              },
                          ],
                        },
                      ],
                    },
                  ],
                },
              }),
            });
          } else if (path.endsWith('ver_calendario_escolar.aspx')) {
            body = flatCalendar
                ? '<table><tr><th>Atividade</th><th>Data início</th><th>Data fim</th></tr>'
                      '<tr><td>1.º Semestre</td><td>07/09/2026</td><td>25/09/2026</td></tr>'
                      '${conflictingCalendar ? "<tr><td>1.º Semestre</td><td>08/09/2026</td><td>25/09/2026</td></tr>" : ""}'
                      '<tr><td>Atividades Letivas I</td><td>07/09/2026</td><td>11/09/2026</td></tr>'
                      '<tr><td>Semana +ISEP</td><td>14/09/2026</td><td>18/09/2026</td></tr>'
                      '<tr><td>Atividades Letivas II</td><td>21/09/2026</td><td>25/09/2026</td></tr>'
                      '<tr><td>Avaliação I (exames 1.º semestre)</td><td>28/09/2026</td><td>16/10/2026</td></tr>'
                      '<tr><td>2.º Semestre</td><td>08/02/2027</td><td>09/07/2027</td></tr></table>'
                : '<h3>Primeiro semestre</h3><table><tr><th>Atividade</th><th>Data início</th><th>Data fim</th></tr>'
                      '<tr><td>Aulas</td><td>07/09/2026</td><td>25/09/2026</td></tr>'
                      '<tr><td>Exames 1.º Semestre</td><td>28/09/2026</td><td>16/10/2026</td></tr>'
                      '</table>';
          } else if (path.endsWith('ver_horario.aspx')) {
            expect(
              options.uri.queryParameters,
              defaultRoute ? <String, String>{} : {'user': '42'},
            );
            body =
                '<input id="ContentPlaceHolderMain_hf_code_user" value="$ownIdentity">'
                '<input id="ContentPlaceHolderMain_hf_tipo_user" value="student">'
                '<input id="ContentPlaceHolderMain_hf_code_user_code" value="$ownIdentity">';
          } else if (path.endsWith('getCodeWeekByData')) {
            final data = jsonDecode(options.data as String)['data'] as String;
            prior.add(data);
            body = jsonEncode({'d': prior.length});
          } else if (path.endsWith('mudar_semana')) {
            final index = int.parse(
              jsonDecode(options.data as String)['code_week'] as String,
            );
            final day = index == 2 && weekMode == 'stale'
                ? 7
                : 7 + (index - 1) * 7;
            String slot(
              String tag,
              int delta,
              String type, [
              bool cancelled = false,
              int id = 99,
              String startTime = '10:00:00',
              String endTime = '11:00:00',
            ]) =>
                '<div data-id="$tag" data-start="2026-09-${(day + delta).toString().padLeft(2, '0')}T$startTime" '
                'data-end="2026-09-${(day + delta).toString().padLeft(2, '0')}T$endTime" '
                'data-subject-code="$id" data-subject="Synthetic class" '
                'data-type="$type" data-cancelled="$cancelled"></div>';
            body = jsonEncode({
              'd': [
                if (weekMode == 'label-cancel' && index == 2)
                  slot(
                    'TP$index',
                    0,
                    'TP cancelada',
                  ).replaceFirst(' data-cancelled="false"', '')
                else
                  slot('TP$index', 0, 'TP'),
                slot('PL$index', 1, 'PL'),
                if (index == 2) slot('copy', 1, 'PL'),
                if (index == 2) slot('wrong-edition', 2, 'PL', false, 100),
                if (index == 3) slot('cancelled', 1, 'PL', true),
                if (index == 3)
                  slot(
                    'make-up',
                    2,
                    weekMode == 'makeup' ? 'PL reposição' : 'PL',
                  ),
                if (weekMode == 'overlap' && index == 2)
                  slot('overlap', 1, 'PL', false, 99, '10:30:00', '11:30:00'),
                if (weekMode == 'unknown' && index == 2)
                  slot('unknown', 3, 'Unknown category'),
                if (weekMode == 'theory' && index == 2) slot('theory', 3, 'T'),
                if (weekMode == 'tc' && index == 1) slot('field1', 3, 'TC'),
                if (weekMode == 'tc' && index == 3) slot('field2', 3, 'TC'),
                if (weekMode == 'tc' && index == 3) slot('field3', 4, 'TC'),
              ].join(),
            });
            if (index == 2 && (weekMode == 'bad' || weekMode == 'empty')) {
              final html = weekMode == 'empty'
                  ? '<script>function getEventData() { return {events:[]}; }</script>'
                  : '<script>function getEventData() { return {events:[error]}; }</script>';
              body = jsonEncode({'d': html});
            }
          } else {
            body = '<input id="ContentPlaceHolderMain_txtLoginISEP">';
          }
          handler.resolve(_htmlResponse(options, body));
        },
      ),
    );
    final client = IsepPortalClient(dio: dio);
    await client.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    final absence = (await client.getAbsences(estimateTotals: true)).single;

    expect(prior, ['Mon Sep 07 2026', 'Mon Sep 14 2026', 'Mon Sep 21 2026']);
    expect(absence.byType.map((item) => item.type), [
      AttendanceLessonType.theoreticalPractical,
      AttendanceLessonType.laboratory,
    ]);
    expect(absence.byType.map((item) => item.plannedClasses), [3, 3]);
    expect(absence.byType.map((item) => item.remaining), [1, 0]);
    expect(
      absence.byType.every((item) => item.fromTimetable && !item.isEstimate),
      isTrue,
    );
    prior.clear();
    aggregatesOnly = true;
    final aggregate = (await client.getAbsences(estimateTotals: true)).single;
    expect(aggregate.absences, 1);
    expect(aggregate.byType.map((row) => row.plannedClasses), [3, 3]);
    expect(aggregate.byType.map((row) => row.limit), [1, 1]);
    expect(aggregate.byType.map((row) => row.missedClasses), [null, null]);
    expect(aggregate.byType.map((row) => row.overLimit), [null, null]);
    officialTypeIds = true;
    prior.clear();
    final labelled = (await client.getAbsences(estimateTotals: true)).single;
    expect(labelled.absences, 4); // Includes T, which has no TP/PL cap.
    expect(labelled.byType.map((row) => row.missedClasses), [0, 2]);
    expect(labelled.byType.map((row) => row.plannedClasses), [3, 3]);
    expect(labelled.byType.map((row) => row.limit), [1, 1]);
    expect(labelled.byType.map((row) => row.remaining), [1, 0]);
    expect(labelled.byType.map((row) => row.overLimit), [0, 1]);
    contradictoryType = true;
    prior.clear();
    final conflict = (await client.getAbsences(estimateTotals: true)).single;
    expect(
      {for (final row in conflict.byType) row.type: row.missedClasses},
      {
        AttendanceLessonType.theoreticalPractical: null,
        AttendanceLessonType.laboratory: 2,
      },
    );
    officialTypeIds = false;
    contradictoryType = false;
    // The production calendar has dated semester rows alongside separate
    // teaching blocks, NOT a heading called "First semester" above "Aulas".
    flatCalendar = true;
    prior.clear();
    final flatClient = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    await flatClient.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    final fromFlat = (await flatClient.getAbsences(
      estimateTotals: true,
    )).single;
    expect(prior, ['Mon Sep 07 2026', 'Mon Sep 14 2026', 'Mon Sep 21 2026']);
    expect(fromFlat.byType.map((row) => row.plannedClasses), [3, 3]);
    expect(fromFlat.byType.map((row) => row.limit), [1, 1]);
    expect(fromFlat.byType.map((row) => row.missedClasses), [null, null]);
    conflictingCalendar = true;
    prior.clear();
    final ambiguousClient = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    await ambiguousClient.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    final ambiguous = (await ambiguousClient.getAbsences(
      estimateTotals: true,
    )).single;
    expect(prior, isEmpty);
    expect(ambiguous.byType, isEmpty);
    flatCalendar = false;
    aggregatesOnly = false;
    for (final mode in ['stale', 'bad', 'empty']) {
      prior.clear();
      weekMode = mode;
      final again = (await client.getAbsences(estimateTotals: true)).single;
      expect(
        again.byType.map((v) => v.plannedClasses).toList(),
        mode == 'empty' ? [2, 2] : [null, null],
        reason: mode,
      );
    }
    prior.clear();
    weekMode = 'label-cancel';
    final reduced = (await client.getAbsences(estimateTotals: true)).single;
    expect(reduced.byType.map((row) => row.plannedClasses), [2, 3]);
    expect(reduced.byType.map((row) => row.limit), [0, 1]);
    for (final mode in ['makeup', 'overlap', 'tc', 'unknown', 'theory']) {
      prior.clear();
      weekMode = mode;
      final result = (await client.getAbsences(estimateTotals: true)).single;
      final plans = {
        for (final row in result.byType) row.type: row.plannedClasses,
      };
      expect(
        plans[AttendanceLessonType.theoreticalPractical],
        mode == 'unknown' ? null : 3,
        reason: mode,
      );
      expect(
        plans[AttendanceLessonType.laboratory],
        mode == 'overlap' || mode == 'unknown' ? null : 3,
        reason: mode,
      );
      if (mode == 'tc') {
        final field = result.byType.singleWhere(
          (r) => r.type == AttendanceLessonType.field,
        );
        expect(field.plannedClasses, 3);
        expect(field.limit, 1);
        expect(field.missedClasses, isNull);
      }
    }
    defaultRoute = true;
    weekMode = 'ordinary';
    for (final identity in ['42', '17']) {
      ownIdentity = identity;
      prior.clear();
      final otherClient = IsepPortalClient(dio: dio);
      await otherClient.authenticate(
        const PortalCredentials(username: 'fixture', password: 'fixture'),
      );
      final result = (await otherClient.getAbsences(
        estimateTotals: true,
      )).single;
      expect(
        result.byType.map((v) => v.plannedClasses),
        identity == '42' ? [3, 3] : [null, null],
      );
      expect(prior, identity == '42' ? hasLength(3) : isEmpty);
    }
  });

  group('official FUC global exam weight', () {
    const course = EnrollmentSubject(
      externalId: '12',
      code: 'SYN',
      name: 'Synthetic module',
      academicYear: '2026/2027',
      semester: '1',
    );
    List<AssessmentFormula> formulas({
      String courseworkClass = 'tbPesoNaoRep',
      int courseworkWeight = 50,
      String examRows = _fucGlobalExamRow,
      String expression = 'CF = M1*0.5 + EG*0.5',
    }) => parser.parseEditionFormulas(
      _fucGlobalWeightHtml(
        courseworkClass: courseworkClass,
        courseworkWeight: courseworkWeight,
        examRows: examRows,
        expression: expression,
      ),
      sourceUrl:
          'https://portal.isep.ipp.pt/intranet/education/visualiza_ficha_uc_v10.aspx?cde=12',
      course: course,
    );

    test(
      'imports both components, not the subtotal, from the official grid',
      () {
        final result = formulas().single;
        expect(result.confirmed, isTrue);
        expect(result.components.map((e) => e.name), [
          'M1 - NR',
          'Exame Global / Global Exam',
        ]);
        expect(result.components.map((e) => e.weight), [0.5, 0.5]);
        expect(result.components.last.minimum, 7.5);
      },
    );

    test(
      'imports a friendly assessment name only from an explicitly labelled FUC column',
      () {
        expect(formulas().single.components.first.assessmentLabel, isNull);
        final html = _fucGlobalWeightHtml()
            .replaceFirst(
              'Mín / Min</td>',
              'Mín / Min</td><td>Descrição / Description</td>',
            )
            .replaceFirst(
              'disabled></td><td>-</td></tr>',
              'disabled></td><td>-</td><td>Prototype review</td></tr>',
            );
        final f = parser
            .parseEditionFormulas(
              html,
              sourceUrl:
                  'https://portal.isep.ipp.pt/intranet/education/visualiza_ficha_uc_v10.aspx?cde=12',
              course: course,
            )
            .single;
        final c = AssessmentFormula.fromJson(f.toJson()).components.first;
        expect(c.name, 'M1 - NR');
        expect(c.assessmentLabel, 'Prototype review');
        expect(c.weight, 0.5);
      },
    );
    test(
      'decimal NR coursework and EG must agree exactly with published formula',
      () {
        final html = _fucGlobalWeightHtml(
          examRows: _fucGlobalExamRow.replaceFirst('>50<', '>66,7<'),
          expression: 'CF = M1*0,333 + EG*0,667',
        ).replaceFirst('value="50" disabled', 'value="33,3" disabled');
        final result = parser
            .parseEditionFormulas(
              html,
              sourceUrl:
                  'https://portal.isep.ipp.pt/intranet/education/visualiza_ficha_uc_v10.aspx?cde=12',
              course: course,
            )
            .single;
        expect(result.components[0].weight, closeTo(.333, 1e-10));
        expect(result.components[1].weight, closeTo(.667, 1e-10));
        expect(result.components[0].value, isNull);
        expect(result.components[1].minimum, 7.5);
        final calculation = GradeCalculator.calculate(
          result.copyWith(
            components: [
              result.components[0].copyWith(value: 12),
              result.components[1],
            ],
          ),
          target: 14,
        );
        expect(
          calculation.requiredAverage,
          closeTo((14 - 12 * .333) / .667, 1e-10),
        );
        final malformed = html.replaceFirst('value="7.5"', 'value="NaN"');
        expect(
          parser.parseEditionFormulas(
            malformed,
            sourceUrl: 'https://portal.isep.ipp.pt/fixture',
            course: course,
          ),
          isEmpty,
        );
        final conflicting = html.replaceFirst(
          'class="right tbmin2"></td>',
          'class="right tbmin2"><input class="tbmin2" value="12"></td>',
        );
        expect(
          parser.parseEditionFormulas(
            conflicting,
            sourceUrl: 'https://portal.isep.ipp.pt/fixture',
            course: course,
          ),
          isEmpty,
        );
      },
    );

    test(
      'official weights with conflicting, absent or malformed explicit minimum decline',
      () {
        List<AssessmentFormula> read(
          String rows,
        ) => parser.parseEditionFormulas(
          '<a id="UcYearEdition1_lnkYearEdition">2026/2027</a>'
          '<section><h2>Avaliação</h2><table><tr>'
          '<th>Componente</th><th>Peso</th><th>Nota mínima final</th></tr>$rows</table></section>',
          sourceUrl: 'https://portal.isep.ipp.pt/fixture',
          course: course,
        );
        expect(
          read('<tr><td>Lab</td><td>100%</td><td>9,5</td></tr>'),
          hasLength(1),
        );
        for (final invalid in [
          '<tr><td>Lab</td><td>100%</td><td>21</td></tr>',
          '<tr><td>Lab</td><td>100%</td><td>unknown</td></tr>',
          '<tr><td>Lab</td><td>50%</td><td>9,5</td></tr><tr><td>Exam</td><td>50%</td><td>10</td></tr>',
          '<tr><td>Lab</td><td>100%</td><td>9,5</td></tr><tr><td>Exam</td><td></td><td></td></tr>',
        ]) {
          expect(read(invalid), isEmpty, reason: invalid);
        }
      },
    );

    test('conflicting formula labels cannot share one persisted identity', () {
      final result = parser.parseEditionFormulas(
        '<a id="UcYearEdition1_lnkYearEdition">2026/2027</a>'
        '<section><h2>Avalia&ccedil;&atilde;o</h2><table><tr>'
        '<th>Regime</th><th>Componente</th><th>Peso</th></tr>'
        '<tr><td>Normal</td><td>Exam</td><td>100%</td></tr>'
        '<tr><td>NORMAL</td><td>Lab</td><td>100%</td></tr>'
        '<tr><td>Recurso</td><td>Resit</td><td>100%</td></tr>'
        '</table></section>',
        sourceUrl: 'https://portal.isep.ipp.pt/fixture',
        course: course,
      );
      expect(result.map((f) => f.label), ['Recurso']);
      expect(result.single.id, 'edition:12:recurso');
      expect(
        GradeCalculator.calculate(result.single, target: 10).possible,
        isTrue,
      );
    });

    test('does not add the exam to a complete coursework scheme', () {
      final components = formulas(courseworkWeight: 100).single.components;
      expect(components.map((e) => e.name), ['M1 - NR']);
      expect(components.single.weight, 1);
    });

    test('does not assume the exam adds to repeatable coursework', () {
      expect(formulas(courseworkClass: 'tbPesoRep'), isEmpty);
    });

    test('rejects duplicate or misplaced exams and nonbalancing totals', () {
      expect(
        formulas(examRows: '$_fucGlobalExamRow$_fucGlobalExamRow'),
        isEmpty,
      );
      expect(
        formulas(examRows: _fucGlobalExamRow.replaceFirst('>EG<', '>NR<')),
        isEmpty,
      );
      expect(
        formulas(
          examRows: _fucGlobalExamRow.replaceFirst(
            'lbPesoExameGlobal',
            'label',
          ),
        ),
        isEmpty,
      );
      expect(
        formulas(examRows: _fucGlobalExamRow.replaceFirst('>50<', '>45<')),
        isEmpty,
      );
      expect(
        formulas(examRows: _fucGlobalExamRow.replaceFirst('>50<', '>101<')),
        isEmpty,
      );
    });

    test(
      'requires one explicit formula agreeing with the displayed weights',
      () {
        for (final expression in [
          '',
          'CF = M1*0.6 + EG*0.4',
          'CF = M1*0.5 + EG*0.5<br>CF = M1*0.75 + EG*0.25',
          'CF = M1*0.25 + M1*0.25 + EG*0.5',
          'CF = M2*0.5 + EG*0.5',
        ]) {
          expect(formulas(expression: expression), isEmpty, reason: expression);
        }
      },
    );
  });

  test('visits the enrolled edition and imports the official fiche weights', () async {
    var fromTimetable = false;
    var partial = false;
    var failedFiche = false;
    var publishedGlobalExam = false;
    var conflictingAlternatives = false;
    var unlinkedFiche = false;
    String? directFicheYear;
    var directFicheHasOfficialGrid = true;
    final requested = <String>[];
    final dio = Dio(
      BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final path = options.uri.path;
          requested.add(path);
          if (path.endsWith('ver_edicoes_disciplina.aspx')) {
            expect(options.uri.queryParameters.keys, orderedEquals(['id']));
          }
          if (path.endsWith('visualiza_ficha_uc_v10.aspx')) {
            expect(options.uri.queryParameters.keys, orderedEquals(['cde']));
          }
          if (failedFiche &&
              path.endsWith('visualiza_ficha_uc_v10.aspx') &&
              options.uri.queryParameters['cde'] == '14') {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response<dynamic>(
                  requestOptions: options,
                  statusCode: 404,
                ),
              ),
            );
            return;
          }
          final extraEdition = partial
              ? '<a title="Disciplina" href="/intranet/educacao/ver_edicoes_disciplina.aspx?id=14">Additional course</a>'
              : '';
          final html = switch (path) {
            '/intranet/' when options.method == 'POST' =>
              '<span id="CurrentUser">Synthetic learner</span>'
                  '<a id="UcYearEdition1_lnkYearEdition">2026/2027</a>'
                  '<a href="/intranet/ver_horario/ver_horario.aspx?user=42">Horario</a>'
                  '<a href="/intranet/areapessoal/estudante.aspx">Ficha do aluno</a>',
            '/intranet/areapessoal/estudante.aspx' =>
              '<script>const flags = {cuser:"42"};</script>',
            // The live Windows roster has numeric edition IDs but no
            // canonical links cached, and a JS timetable need not include
            // static edition anchors. Grades must not depend on those anchors.
            '/intranet/ver_horario/ver_horario.aspx'
                when !partial && !fromTimetable =>
              '<section>Horario</section>',
            '/intranet/ver_horario/ver_horario.aspx' =>
              '$extraEdition'
                  '<a title="Disciplina" href="/intranet/educacao/ver_edicoes_disciplina.aspx?id=12">Test course</a>'
                  '<a title="Disciplina" href="https://elsewhere.invalid/intranet/educacao/ver_edicoes_disciplina.aspx?id=13">Not ours</a>'
                  '<a title="Disciplina" href="/intranet/educacao/ver_edicoes_disciplina.aspx?id=11&amp;id=12">Ambiguous</a>',
            '/intranet/areapessoal/estudante.aspx/getDisciplinesEvent'
                when fromTimetable =>
              jsonEncode({
                'd': '<section>Unrecognized enrolment layout</section>',
              }),
            '/intranet/areapessoal/estudante.aspx/getDisciplinesEvent' => jsonEncode({
              'd':
                  '<a href="#tabDiscNew">2026/2027</a><div id="tabDiscNew">'
                  '<a href="/intranet/educacao/ver_edicoes_disciplina.aspx?id=12&amp;hist=saved">Test course</a>'
                  '</div><a href="#tabDiscOld">2025/2026</a><div id="tabDiscOld">'
                  '<a href="/intranet/educacao/ver_edicoes_disciplina.aspx?id=11">Old course</a>'
                  '</div>',
            }),
            '/intranet/educacao/ver_edicoes_disciplina.aspx'
                when unlinkedFiche =>
              '<section>Current edition without a fiche link</section>',
            '/intranet/educacao/ver_edicoes_disciplina.aspx' =>
              '<a href="/intranet/education/visualiza_ficha_uc_v10.aspx?cde=${options.uri.queryParameters['id']}&amp;hist=saved" aria-label="Course unit information"><span></span></a>'
                  '<a href="https://elsewhere.invalid/visualiza_ficha_uc_v10.aspx?cde=12">Ficha</a>',
            '/intranet/education/visualiza_ficha_uc_v10.aspx'
                when conflictingAlternatives =>
              '<a id="UcYearEdition1_lnkYearEdition">2026/2027</a>'
                  '<section><h2>Avalia&ccedil;&atilde;o</h2><table><tr>'
                  '<th>Regime</th><th>Componente</th><th>Peso</th></tr>'
                  '<tr><td>Normal</td><td>Exam</td><td>100%</td></tr>'
                  '<tr><td>NORMAL</td><td>Lab</td><td>invalid</td></tr>'
                  '<tr><td>Recurso</td><td>Resit</td><td>100%</td></tr>'
                  '</table></section>',
            '/intranet/education/visualiza_ficha_uc_v10.aspx'
                when publishedGlobalExam =>
              _fucGlobalWeightHtml(),
            '/intranet/education/visualiza_ficha_uc_v10.aspx' =>
              '''
           ${directFicheYear == null ? '' : '<a id="UcYearEdition1_lnkYearEdition">$directFicheYear</a>'}
           <table id="${directFicheHasOfficialGrid ? 'ContentPlaceHolderMain_tbComponentesAvaliacao' : 'unrelated'}">
           <tr><td>Componentes / Components</td><td>Tipo / Type</td><td>Peso / Weight (%)</td><td>Min</td></tr>
           <tr><td><span class="textlabel thbold">Report</span></td><td></td><td><input class="tbPeso tbPesoNaoRep" value="1"></td><td></td></tr>
           <tr><td><span class="textlabel thbold">Project</span></td><td></td><td><input class="tbPeso tbPesoNaoRep" value="99"></td><td><input class="tbmin2" value="8,5"></td></tr>
           <tr><td>Exame global</td><td></td><td><span id="x_lbPesoExameGlobal">100</span></td><td></td></tr>
           </table>
        ''',
            _ => '<input id="ContentPlaceHolderMain_txtLoginISEP">',
          };
          handler.resolve(_htmlResponse(options, html));
        },
      ),
    );
    final client = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    await client.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    final formula = (await client.getFucFormulas()).single;
    expect(formula.confirmed, isTrue);
    expect(formula.components.map((item) => item.weight), [0.01, 0.99]);
    expect(formula.components.last.minimum, 8.5);
    expect(
      formula.components.every(
        (item) =>
            item.academicYear == '2026/2027' &&
            item.sourceUrl!.endsWith('cde=12'),
      ),
      isTrue,
    );
    expect(
      requested.where((path) => path.endsWith('ver_edicoes_disciplina.aspx')),
      hasLength(1),
    );
    expect(
      requested.where((path) => path.endsWith('visualiza_ficha_uc_v10.aspx')),
      hasLength(1),
    );
    final profile = (await client.getFucProfiles()).single;
    expect(profile.subjectName, 'Test course');
    expect(profile.sourceUrl, endsWith('visualiza_ficha_uc_v10.aspx?cde=12'));
    // The real current-year edition page has no fiche anchor. Follow the
    // canonical read-only CDE backed by that edition, not a guessed title.
    Future<IsepPortalClient> freshClient() async {
      final result = IsepPortalClient(
        dio: dio,
        parser: const StrictIsepPortalParser(),
      );
      await result.authenticate(
        const PortalCredentials(username: 'fixture', password: 'fixture'),
      );
      return result;
    }

    conflictingAlternatives = true;
    final conflictClient = await freshClient();
    final unambiguous = (await conflictClient.getFucFormulas()).single;
    expect(unambiguous.label, 'Recurso');
    expect(unambiguous.id, 'edition:12:recurso');
    expect(unambiguous.components.single.sourceUrl, endsWith('cde=12'));
    conflictingAlternatives = false;

    unlinkedFiche = true;
    directFicheYear = '2026/2027';
    final directClient = await freshClient();
    final directFormula = (await directClient.getFucFormulas()).single;
    expect(directFormula.components.map((e) => e.weight), [0.01, 0.99]);
    expect(directFormula.components.first.sourceUrl, endsWith('cde=12'));
    expect(
      (await directClient.getFucProfiles()).single.subjectName,
      'Test course',
    );
    for (final year in [null, '2025/2026']) {
      directFicheYear = year;
      await expectLater(
        (await freshClient()).getFucFormulas(),
        throwsA(isA<IntegrationException>()),
      );
    }
    directFicheYear = '2026/2027';
    directFicheHasOfficialGrid = false;
    await expectLater(
      (await freshClient()).getFucFormulas(),
      throwsA(isA<IntegrationException>()),
    );
    unlinkedFiche = false;
    directFicheYear = null;
    directFicheHasOfficialGrid = true;
    partial = true;
    final partialClient = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    await partialClient.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    final augmented = await partialClient.getFucFormulas();
    expect(
      augmented.map((f) => f.subjectName),
      unorderedEquals(['Test course', 'Additional course']),
    );
    expect(
      augmented.every((f) => f.components.length == 2 && f.confirmed),
      isTrue,
    );
    failedFiche = true;
    final interrupted = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    await interrupted.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    await expectLater(
      interrupted.getFucFormulas(),
      throwsA(isA<IntegrationException>()),
    );
    failedFiche = false;
    partial = false;
    fromTimetable = true;
    requested.clear();
    final fallback = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    await fallback.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    final recovered = (await fallback.getFucFormulas()).single;
    expect(recovered.components.map((e) => e.weight), [0.01, 0.99]);
    expect(
      requested.where((path) => path.endsWith('ver_edicoes_disciplina.aspx')),
      hasLength(1),
    );

    // Exercise the same authenticated client entry point with the real
    // bilingual grid shape rather than only testing the parser in isolation.
    publishedGlobalExam = true;
    final globalClient = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    await globalClient.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    final global = (await globalClient.getFucFormulas()).single;
    expect(global.confirmed, isTrue);
    expect(global.components.map((e) => e.weight), [0.5, 0.5]);
    expect(global.components.last.name, 'Exame Global / Global Exam');
    expect(global.components.last.minimum, 7.5);
  });

  test('only posts the authenticated read-only exam filters', () async {
    const year = r'ctl00$ContentPlaceHolderMain$ddAnoLectivo';
    const season = r'ctl00$ContentPlaceHolderMain$ddTipoCalendario';
    const prefix = r'ctl00$ContentPlaceHolderMain$';
    const nativeOnchange =
        "javascript:setTimeout('__doPostBack(\\'$season\\',\\'\\')', 0)";
    final filters = <String>[];
    String expectedFormSeason = '';
    var mode = 'valid';
    var onchange = nativeOnchange;
    var serverContextRejections = 0;
    Map<String, String> context(String selected) => {
      '${prefix}hdCodeUser': ' synthetic+profile&é ',
      '${prefix}isStudent': 'True',
      '${prefix}hdTipoCalendario': 'state:$selected',
      '${prefix}hdCYE': 'fixture-academic-year',
      '${prefix}hdCodeCourse': 'fixture-course',
      '${prefix}hdddEstatuto': selected.isEmpty ? '' : 'rendered-$selected',
    };
    String hidden(String name, String value, [String type = 'hidden']) =>
        '<input type="$type" name="$name" value="${const HtmlEscape().convert(value)}">';
    String contextualFields(String selected) {
      final fields = context(selected);
      const control = '${prefix}hdCodeUser';
      final original = fields[control]!;
      if (mode == 'missing') fields.remove(control);
      if (mode == 'too long') fields[control] = 'a' * 1025;
      if (mode == 'empty') fields[control] = '';
      return [
        for (final entry in fields.entries)
          if (entry.key == '${prefix}hdddEstatuto' && selected.isEmpty)
            '<input type="hidden" name="${entry.key}">'
          else
            hidden(
              entry.key,
              entry.value,
              mode == 'wrong type' && entry.key == control ? 'text' : 'hidden',
            ),
        if (mode == 'duplicate') hidden(control, original),
      ].join();
    }

    var hasGrid = true;
    var action = './inscricao.aspx';
    var method = 'post';
    var replayRedirect = false;
    var failedSeason = false;
    var transportFailure = false;
    var contradictorySeason = false;
    var specialEnabled = false;
    var initialSelection = 'n';
    var formReads = 0;
    String page(String selected) =>
        '''
      <form method="$method" action="$action">
      <input type="hidden" name="__VIEWSTATE" value="${selected.isEmpty ? 'initial' : selected}">
      <input type="hidden" name="__VIEWSTATEGENERATOR" value="ABC123">
      <input type="hidden" name="__LASTFOCUS" value="">
      <input type="hidden" name="__SCROLLPOSITIONX" value="0">
      <input type="hidden" name="__SCROLLPOSITIONY" value="20">
      <input type="hidden" name="__EVENTTARGET" value="ignored">
      <input type="hidden" name="__EVENTARGUMENT" value="ignored">
      <input type="hidden" name="unsafeWidget" value="must not resend">
      <input type="hidden" name="${prefix}row123\$hdCodeUser" value="no row context">
      <input type="hidden" name="${prefix}hdPayment" value="do not send">
      <input type="hidden" name="${prefix}hdConfirmation" value="do not send">
      ${contextualFields(selected)}
      <select name="$year"><option value="2026" selected>2026/2027</option></select>
      <select name="$season" onchange="$onchange">
        <option value="" ${selected.isEmpty ? 'selected' : ''}>Escolha</option>
        <option value="c">Avaliação Contínua</option>
        <option value="r" ${selected == 'r' ? 'selected' : ''}>Época de Recurso</option>
        ${specialEnabled ? '<option value="e" ${selected == 'e' ? 'selected' : ''}>Época Especial de Setembro</option>' : ''}
        <option value="f">Fora de Época</option>
        <option value="n" ${selected == 'n' ? 'selected' : ''}>Época Normal</option>
        <option value="s">Regimes Especiais</option>
      </select>
      <button name="register">Inscrever</button>
      <input type="checkbox" name="confirm" value="yes" checked>
      ${selected == 'n' && hasGrid ? '''
      <table><tr><th></th><th>Ano</th><th>Período</th><th>Disciplina</th><th>Data de exame</th>
      <th>Tipo de Exame</th><th>Valor</th><th>Multa</th><th>Obs</th></tr>
      <tr><td></td><td>2026/2027</td><td>1</td><td>Synthetic module</td>
          <td>15/01/2027 09:30</td><td></td><td></td><td></td><td></td></tr>
      <tr><td><input type="checkbox" disabled></td><td>2026/2027</td><td>1</td>
          <td>Undated Portal placeholder</td><td></td><td></td><td></td><td></td><td></td></tr></table>
      ''' : ''}
      ${selected == 'r' ? '''
      <table><tr><th></th><th>Ano</th><th>Período</th><th>Disciplina</th><th>Data de exame</th>
      <th>Tipo de Exame</th><th>Valor</th><th>Multa</th><th>Obs</th></tr>
      <tr><td><input type="checkbox" disabled></td><td>2026/2027</td><td>1</td>
          <td>Undated Portal placeholder</td><td></td><td></td><td></td><td></td><td></td></tr></table>
      ''' : ''}
      ${selected == 'e' ? '''
      <table><tr><th>Disciplina</th><th>Época de exame</th><th>Data do exame</th><th>Situação da inscrição</th></tr>
      <tr><td>Verified special exam</td><td>${contradictorySeason ? 'Época Normal' : 'Época Especial de Setembro'}</td><td>15/09/2027 09:30</td><td>Inscrição efetuada</td></tr></table>
      ''' : ''}
      </form>
      <form><input type="hidden" name="__VIEWSTATE" value="other form"></form>
    ''';
    final dio = Dio(
      BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final path = options.uri.path;
          var body = '';
          if (options.method == 'POST' && path == '/intranet/') {
            body = '<span id="CurrentUser">Synthetic learner</span>';
          } else if (path == '/intranet/exames/inscricao.aspx') {
            if (options.method == 'GET') {
              formReads++;
              expectedFormSeason = initialSelection;
              body = page(expectedFormSeason);
            } else {
              final data = Uri.splitQueryString(
                options.data as String,
                encoding: latin1,
              );
              final expectedContext = context(expectedFormSeason);
              if (expectedContext.entries.any(
                (entry) => data[entry.key] != entry.value,
              )) {
                serverContextRejections++;
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': ['/intranet/erro.aspx'],
                    }),
                  ),
                );
                return;
              }
              expect(data.keys.toSet(), {
                '__VIEWSTATE',
                '__VIEWSTATEGENERATOR',
                '__LASTFOCUS',
                '__SCROLLPOSITIONX',
                '__SCROLLPOSITIONY',
                '__EVENTTARGET',
                '__EVENTARGUMENT',
                year,
                season,
                ...expectedContext.keys,
              });
              expect(data['__EVENTTARGET'], season);
              expect(data['__EVENTARGUMENT'], '');
              expect(
                data['__VIEWSTATE'],
                expectedFormSeason.isEmpty ? 'initial' : expectedFormSeason,
              );
              expect(data['__VIEWSTATEGENERATOR'], 'ABC123');
              expect(data['__LASTFOCUS'], '');
              expect(data['__SCROLLPOSITIONX'], '0');
              expect(data['__SCROLLPOSITIONY'], '20');
              expect(data[year], '2026');
              filters.add(data[season]!);
              if (replayRedirect) {
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 307,
                    headers: Headers.fromMap({
                      'location': ['/intranet/exames/other-operation.aspx'],
                    }),
                  ),
                );
                return;
              }
              if (transportFailure && data[season] == 'r') {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    response: Response<dynamic>(
                      requestOptions: options,
                      statusCode: 503,
                    ),
                    type: DioExceptionType.badResponse,
                  ),
                );
                return;
              }
              if (failedSeason && data[season] == 'r') {
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 302,
                    headers: Headers.fromMap({
                      'location': ['/intranet/erro.aspx'],
                    }),
                  ),
                );
                return;
              }
              expectedFormSeason = data[season]!;
              body = page(expectedFormSeason);
            }
          } else if (path == '/intranet/erro.aspx') {
            expect(options.method, 'GET');
            expect(options.data, isNull);
            body = '<p>Erro do Portal</p>';
          } else {
            expect(path, isNot('/intranet/exames/other-operation.aspx'));
            body = '<input id="ContentPlaceHolderMain_txtLoginISEP">';
          }
          handler.resolve(_htmlResponse(options, body));
        },
      ),
    );
    final client = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    Future<PortalProfile> connect() => client.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    await connect();
    final registration = (await client.getExamRegistrations()).single;
    expect(filters, ['r']);
    expect(registration.examAt, DateTime(2027, 1, 15, 9, 30));
    expect(registration.examType, 'Época Normal');
    expect(registration.subjectName, 'Synthetic module');
    expect(registration.state, ExamRegistrationState.unknown);
    transportFailure = true;
    filters.clear();
    await connect();
    await expectLater(
      client.getExamRegistrations(),
      throwsA(
        isA<PartialExamRegistrationRead>()
            .having((error) => error.statusCode, 'status', 503)
            .having(
              (error) => error.registrations.single.examType,
              'last verified season',
              'Época Normal',
            )
            .having(
              (error) => error.registrations.single.sourceUrl,
              'source',
              contains('/intranet/exames/inscricao.aspx'),
            ),
      ),
    );
    expect(filters, ['r']);
    transportFailure = false;
    specialEnabled = true;
    contradictorySeason = true;
    filters.clear();
    await connect();
    await expectLater(
      client.getExamRegistrations(),
      throwsA(
        isA<PartialExamRegistrationRead>().having(
          (error) => error.registrations.single.examType,
          'only verified season',
          'Época Normal',
        ),
      ),
    );
    contradictorySeason = false;
    specialEnabled = false;
    filters.clear();
    await connect();
    hasGrid = false;
    await expectLater(
      client.getExamRegistrations(),
      throwsA(
        isA<PartialExamRegistrationRead>().having(
          (error) => error.registrations,
          'verified empty Recurso list',
          isEmpty,
        ),
      ),
    );
    hasGrid = true;
    for (final unsafe in [
      'https://elsewhere.invalid/intranet/exames/inscricao.aspx',
      './inscricao.aspx?command=confirm',
      './other-operation.aspx',
    ]) {
      action = unsafe;
      filters.clear();
      await connect();
      await expectLater(
        client.getExamRegistrations(),
        throwsA(isA<IntegrationException>()),
      );
      expect(filters, isEmpty);
    }
    action = './inscricao.aspx';
    method = 'get';
    await connect();
    await expectLater(
      client.getExamRegistrations(),
      throwsA(isA<IntegrationException>()),
    );
    expect(filters, isEmpty);
    method = 'post';
    replayRedirect = true;
    await connect();
    await expectLater(
      client.getExamRegistrations(),
      throwsA(isA<IntegrationException>()),
    );
    expect(filters, ['r']);

    // On the real blank initial form, every supported read-only season can
    // be loaded. Each postback must send the fresh preceding form context.
    replayRedirect = false;
    specialEnabled = true;
    initialSelection = '';
    filters.clear();
    formReads = 0;
    await connect();
    final list = await client.getExamRegistrations();
    expect(filters, ['r', 'e', 'n']);
    expect(formReads, 1);
    expect(list.map((item) => item.examType), [
      'Época Especial de Setembro',
      'Época Normal',
    ]);
    expect(list.last.state, ExamRegistrationState.unknown);
    expect(serverContextRejections, 0);

    // Reproduce the Portal error and check that later seasons keep using
    // the fresh authenticated form rather than reusing rejected state.
    failedSeason = true;
    filters.clear();
    formReads = 0;
    await connect();
    await expectLater(
      client.getExamRegistrations(),
      throwsA(
        isA<PartialExamRegistrationRead>()
            .having(
              (error) => error.registrations.first.examType,
              'season',
              'Época Especial de Setembro',
            )
            .having(
              (error) => error.registrations.first.state,
              'state',
              ExamRegistrationState.registered,
            ),
      ),
    );
    expect(filters, ['r', 'e', 'n']);
    expect(formReads, 2);
    expect(serverContextRejections, 0);

    failedSeason = false;
    for (final mutation in [
      'duplicate',
      'missing',
      'too long',
      'empty',
      'wrong type',
    ]) {
      filters.clear();
      mode = mutation;
      await connect();
      await expectLater(
        client.getExamRegistrations(),
        throwsA(isA<IntegrationException>()),
      );
      expect(filters, isEmpty, reason: mutation);
      expect(serverContextRejections, 0, reason: mutation);
    }
    mode = 'valid';
    onchange = "__doPostBack('different_action',''); console.log('$season')";
    await connect();
    await expectLater(
      client.getExamRegistrations(),
      throwsA(isA<IntegrationException>()),
    );
    expect(filters, isEmpty);
    onchange = nativeOnchange;

    // Dropdown state already rendered by the server requires no postback for
    // the selected season, but does not hide an unselected Normal view.
    failedSeason = false;
    specialEnabled = false;
    initialSelection = 'r';
    filters.clear();
    await connect();
    expect(
      (await client.getExamRegistrations()).single.examType,
      'Época Normal',
    );
    expect(filters, ['n']);
  });

  test('loads the requested timetable week and four weeks forward', () async {
    var authenticated = false;
    var weekIndex = 0;
    var firstWeek = DateTime(2026, 9, 14);
    final requestedDates = <String>[];
    final dio = Dio(
      BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final path = options.uri.path;
          if (options.method == 'POST' && path == '/intranet/') {
            authenticated = true;
            handler.resolve(
              _htmlResponse(
                options,
                '<span id="CurrentUser">Student</span>'
                '<a href="ver_horario/ver_horario.aspx">Horário</a>',
              ),
            );
            return;
          }
          if (path.endsWith('/getCodeWeekByData')) {
            final body = jsonDecode(options.data as String) as Map;
            requestedDates.add(body['data'] as String);
            handler.resolve(
              _htmlResponse(options, jsonEncode({'d': 'week-$weekIndex'})),
            );
            return;
          }
          if (path.endsWith('/mudar_semana')) {
            final start = DateTime(
              firstWeek.year,
              firstWeek.month,
              firstWeek.day + weekIndex * 7,
            );
            final script =
                '''<script>function getEventData() { return { events: [{
              'start': new Date(${start.year},${start.month - 1},${start.day},9,10),
              'end': new Date(${start.year},${start.month - 1},${start.day},10,0),
              'title':'<table><tr><td><a title="Disciplina">UC$weekIndex</a></td></tr></table>',
              'body':'', 'footer':''
            }] }; }</script>''';
            weekIndex++;
            handler.resolve(_htmlResponse(options, jsonEncode({'d': script})));
            return;
          }
          if (authenticated &&
              path == '/intranet/ver_horario/ver_horario.aspx') {
            handler.resolve(
              _htmlResponse(
                options,
                '<input id="ContentPlaceHolderMain_hf_code_user" value="user">'
                '<input id="ContentPlaceHolderMain_hf_tipo_user" value="student">'
                '<input id="ContentPlaceHolderMain_hf_code_user_code" value="code">',
              ),
            );
            return;
          }
          handler.resolve(
            _htmlResponse(
              options,
              '<input type="hidden" name="__VIEWSTATE" value="state">'
              '<input id="ContentPlaceHolderMain_txtLoginISEP">'
              '<input type="password">',
            ),
          );
        },
      ),
    );
    final client = IsepPortalClient(dio: dio);
    await client.authenticate(
      const PortalCredentials(username: 'student', password: 'secret'),
    );

    final values = await client.getTimetable(
      from: DateTime(2026, 9, 16),
      weeks: 5,
    );

    expect(values, hasLength(5));
    expect(requestedDates, [
      'Mon Sep 14 2026',
      'Mon Sep 21 2026',
      'Mon Sep 28 2026',
      'Mon Oct 05 2026',
      'Mon Oct 12 2026',
    ]);
    requestedDates.clear();
    weekIndex = 0;
    firstWeek = DateTime(2026, 10, 19);
    expect(
      await client.getTimetable(from: DateTime(2026, 10, 21), weeks: 5),
      hasLength(5),
    );
    expect(requestedDates, [
      'Mon Oct 19 2026',
      'Mon Oct 26 2026',
      'Mon Nov 02 2026',
      'Mon Nov 09 2026',
      'Mon Nov 16 2026',
    ]);
    requestedDates.clear();
    weekIndex = 0;
    firstWeek = DateTime(2027, 3, 22);
    expect(
      await client.getTimetable(from: DateTime(2027, 3, 28), weeks: 2),
      hasLength(2),
    );
    expect(requestedDates, ['Mon Mar 22 2027', 'Mon Mar 29 2027']);
  });

  test(
    'loads current grades and history through Portal page methods',
    () async {
      final requestedMethods = <String>[];
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.path.endsWith('/getPartialGradesEvent')) {
              requestedMethods.add('getPartialGradesEvent');
              expect(options.method, 'POST');
              expect(jsonDecode(options.data as String), {'cuser': '123456'});
              handler.resolve(
                _htmlResponse(
                  options,
                  jsonEncode({
                    'd': '''
                    <table>
                      <tr><th>Unidade Curricular</th><th>Elemento Avaliação</th><th>Classificação</th></tr>
                      <tr><td>Operating Systems</td><td>Project</td><td>16</td></tr>
                    </table>
                  ''',
                  }),
                  headers: Headers.fromMap({
                    Headers.contentTypeHeader: ['application/json'],
                  }),
                ),
              );
              return;
            }
            if (options.uri.path.endsWith('/getStudentFileEvent')) {
              requestedMethods.add('getStudentFileEvent');
              final latin1Json = latin1.encode(
                jsonEncode({
                  'd': '''
                    <table>
                      <tr><th>Unidade Curricular</th><th>Classificação</th><th>Ano Letivo</th><th>ECTS</th><th>Estado</th></tr>
                      <tr><td>Álgebra</td><td>14</td><td>2025/2026</td><td>6</td><td>Aprovado</td></tr>
                    </table>
                  ''',
                }),
              );
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: ResponseBody.fromBytes(latin1Json, 200),
                ),
              );
              return;
            }
            if (options.uri.path.endsWith('/areapessoal/estudante.aspx')) {
              handler.resolve(
                _htmlResponse(
                  options,
                  '<script>var dados = {cuser: "123456"};</script>',
                ),
              );
              return;
            }
            if (options.method == 'POST') {
              handler.resolve(_htmlResponse(options, _dashboardHtml));
              return;
            }
            handler.resolve(
              _htmlResponse(
                options,
                '<input id="ContentPlaceHolderMain_txtLoginISEP">'
                '<input type="password">',
              ),
            );
          },
        ),
      );

      final client = IsepPortalClient(dio: dio);
      await client.authenticate(
        const PortalCredentials(username: 'student', password: 'secret'),
      );

      expect((await client.getGrades()).single.value, 16);
      final history = (await client.getAcademicHistory()).single;
      expect(history.ects, 6);
      expect(history.subjectName, 'Álgebra');
      expect(requestedMethods, [
        'getPartialGradesEvent',
        'getStudentFileEvent',
      ]);
    },
  );

  test(
    'rejects cross-host feature links before attaching session cookies',
    () async {
      var authenticated = false;
      final requestedHosts = <String>[];
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requestedHosts.add(options.uri.host);
            if (options.method == 'POST') {
              authenticated = true;
              handler.resolve(
                _htmlResponse(
                  options,
                  '<span id="CurrentUser">Student</span>'
                  '<a href="https://attacker.example/timetable">Horário</a>',
                ),
              );
              return;
            }
            handler.resolve(
              _htmlResponse(
                options,
                authenticated
                    ? '<span id="CurrentUser">Student</span>'
                    : '<input type="hidden" name="__VIEWSTATE" value="state">'
                          '<input id="ContentPlaceHolderMain_txtLoginISEP">'
                          '<input type="password">',
              ),
            );
          },
        ),
      );
      final client = IsepPortalClient(dio: dio);
      await client.authenticate(
        const PortalCredentials(username: 'student', password: 'password'),
      );
      await expectLater(
        client.getTimetable(),
        throwsA(
          isA<IntegrationException>().having(
            (error) => error.code,
            'code',
            'unsafe_portal_url',
          ),
        ),
      );
      expect(requestedHosts, everyElement('portal.isep.ipp.pt'));
    },
  );

  test(
    'conflicting duplicate registration IDs are partial evidence, not last-write-wins',
    () async {
      var conflicting = false;
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final path = options.uri.path;
            if (path == '/intranet/exames/inscricao.aspx') {
              expect(options.method, 'GET');
              handler.resolve(
                _htmlResponse(
                  options,
                  '<table><tr><th>ID</th><th>UC</th><th>Época</th><th>Estado Inscrição</th></tr>'
                  '<tr><td>shared</td><td>Module A</td><td>Normal</td><td>Inscrito</td></tr>'
                  '${conflicting ? '<tr><td>shared</td><td>Module A</td><td>Recurso</td><td>Não inscrito</td></tr>' : '<tr><td>shared</td><td>Module A</td><td>Normal</td><td>Inscrito</td></tr>'}'
                  '<tr><td>unrelated</td><td>Module B</td><td>Especial</td><td>Inscrito</td></tr></table>',
                ),
              );
            } else {
              handler.resolve(
                _htmlResponse(
                  options,
                  options.method == 'POST'
                      ? '<span id="CurrentUser">Synthetic learner</span>'
                      : '<input id="ContentPlaceHolderMain_txtLoginISEP">',
                ),
              );
            }
          },
        ),
      );
      final client = IsepPortalClient(
        dio: dio,
        parser: const StrictIsepPortalParser(),
      );
      await client.authenticate(
        const PortalCredentials(username: 'fixture', password: 'fixture'),
      );
      expect((await client.getExamRegistrations()).map((r) => r.externalId), [
        'shared',
        'unrelated',
      ]);
      conflicting = true;
      await expectLater(
        client.getExamRegistrations(),
        throwsA(
          isA<PartialExamRegistrationRead>().having(
            (e) => e.registrations.single.externalId,
            'retained row',
            'unrelated',
          ),
        ),
      );
    },
  );

  test(
    'exam calendar and registrations use distinct authenticated feature links',
    () async {
      var authenticated = false;
      final paths = <String>[];
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.method == 'POST') {
              authenticated = true;
              handler.resolve(
                _htmlResponse(request, '''
          <h1>Área do aluno</h1>
          <a href="areapessoal/estudante.aspx">Ficha Aluno</a>
          <a href="registo.aspx" aria-label="Minhas inscrições em exames">Registo</a>
          <a href="calendario.aspx" aria-label="Calendário de Exames">Calendário</a>
        '''),
              );
              return;
            }
            if (!authenticated) {
              handler.resolve(
                _htmlResponse(
                  request,
                  '<input type="hidden" name="__VIEWSTATE" value="state">'
                  '<input id="ContentPlaceHolderMain_txtLoginISEP">'
                  '<input type="password">',
                ),
              );
              return;
            }
            paths.add(request.uri.path);
            if (request.path.endsWith('calendario.aspx')) {
              handler.resolve(
                _htmlResponse(request, '''
          <table><tr><th>Unidade Curricular</th><th>Código</th><th>Data</th><th>Hora</th><th>Época</th></tr>
          <tr><td>Estruturas de Dados</td><td>EDAD</td><td>20/01/2027</td><td>09:30</td><td>Normal</td></tr></table>
        '''),
              );
            } else {
              expect(request.uri.path, '/intranet/exames/inscricao.aspx');
              handler.resolve(
                _htmlResponse(
                  request,
                  '<div>Neste momento não existe nenhum período de inscrição em exames.</div>',
                ),
              );
            }
          },
        ),
      );
      final client = IsepPortalClient(dio: dio);
      await client.authenticate(
        const PortalCredentials(username: 'fixture', password: 'fixture'),
      );
      final exams = await client.getExams();
      expect(exams.single.subjectCode, 'EDAD');
      expect(exams.single.registrationState.name, 'unknown');
      expect(await client.getExamRegistrations(), isEmpty);
      expect(paths.map((path) => path.split('/').last), [
        'calendario.aspx',
        'inscricao.aspx',
      ]);
    },
  );

  test(
    'a changed calendar layout still verifies dated personal timetable exams',
    () async {
      final dio = Dio(
        BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
      );
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final path = request.uri.path;
            final body = request.method == 'POST'
                ? '<span id="CurrentUser">Synthetic learner</span>'
                      '<a href="areapessoal/estudante.aspx">Ficha do aluno</a>'
                      '<a href="calendario.aspx">Calendario de exames do aluno</a>'
                      '<a href="ver_horario/ver_horario.aspx?user=42">Horario</a>'
                : path.endsWith('calendario.aspx')
                ? '<article>Unrecognized layout</article>'
                : path.endsWith('ver_horario.aspx')
                ? _fixture(
                    'timetable_script',
                  ).replaceFirst('>PL&nbsp;', '>Exame&nbsp;')
                : '<input id="ContentPlaceHolderMain_txtLoginISEP">';
            handler.resolve(_htmlResponse(request, body));
          },
        ),
      );
      final client = IsepPortalClient(
        dio: dio,
        parser: const StrictIsepPortalParser(),
      );
      await client.authenticate(
        const PortalCredentials(username: 'fixture', password: 'fixture'),
      );
      final exams = await client.getExams();
      expect(exams.single.subjectCode, 'PENGEL');
      expect(exams.single.registrationState.name, 'unknown');
      expect(
        Uri.parse(exams.single.provenance.single.url!).path,
        '/intranet/ver_horario/ver_horario.aspx',
      );
    },
  );

  test('bounds Portal response bodies', () async {
    var authenticated = false;
    final dio = Dio(
      BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'POST') {
            authenticated = true;
            handler.resolve(_htmlResponse(options, _dashboardHtml));
            return;
          }
          if (authenticated && options.path.contains('horario.aspx')) {
            handler.resolve(
              _htmlResponse(
                options,
                'small',
                headers: Headers.fromMap({
                  'content-length': ['2097153'],
                }),
              ),
            );
            return;
          }
          handler.resolve(
            _htmlResponse(
              options,
              '<input type="hidden" name="__VIEWSTATE" value="state">'
              '<input id="ContentPlaceHolderMain_txtLoginISEP">'
              '<input type="password">',
            ),
          );
        },
      ),
    );
    final client = IsepPortalClient(dio: dio);
    await client.authenticate(
      const PortalCredentials(username: 'student', password: 'password'),
    );
    await expectLater(
      client.getTimetable(),
      throwsA(
        isA<IntegrationException>().having(
          (error) => error.code,
          'code',
          'response_too_large',
        ),
      ),
    );
  });

  test('retries a transient Portal GET once', () async {
    var attempts = 0;
    final dio = Dio(
      BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'GET' && attempts++ == 0) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
              ),
            );
            return;
          }
          if (options.method == 'POST') {
            handler.resolve(_htmlResponse(options, _dashboardHtml));
            return;
          }
          handler.resolve(
            _htmlResponse(
              options,
              '<input type="hidden" name="__VIEWSTATE" value="state">'
              '<input id="ContentPlaceHolderMain_txtLoginISEP">'
              '<input type="password">',
            ),
          );
        },
      ),
    );
    final client = IsepPortalClient(dio: dio);
    await client.authenticate(
      const PortalCredentials(username: 'student', password: 'password'),
    );
    expect(attempts, 2);
  });

  test('loads student records through the live read-only endpoints', () async {
    var authenticated = false;
    final studentMethods = <String>[];
    final dio = Dio(
      BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'POST' && options.uri.path == '/intranet/') {
            authenticated = true;
            handler.resolve(
              _htmlResponse(
                options,
                '<span id="CurrentUser">Student</span>'
                '<a href="/intranet/areapessoal/estudante.aspx?hist=true">Ficha Aluno</a>',
              ),
            );
            return;
          }
          if (options.method == 'POST' &&
              options.uri.path.contains('/estudante.aspx/')) {
            final method = options.uri.pathSegments.last;
            studentMethods.add(method);
            expect(jsonDecode(options.data as String), {'cuser': '123456'});
            final body = switch (method) {
              'getPartialGradesEvent' =>
                '<table><tr><th>Unidade Curricular</th><th>ECTS</th><th>Nota</th><th>Data</th></tr>'
                    '<tr><td>Bases de Dados</td><td>6</td><td>15</td><td>2026-07-01</td></tr></table>',
              'getDisciplinesEvent' =>
                '<table><tr><th>Unidade Curricular</th><th>ECTS</th><th>Ano Letivo</th><th>Estado</th></tr>'
                    '<tr><td>Bases de Dados</td><td>6</td><td>2025/2026</td><td>Inscrito</td></tr></table>',
              'getStudentFileEvent' =>
                '<table><tr><th>Unidade Curricular</th><th>ECTS</th><th>Nota</th><th>Ano Letivo</th><th>Estado</th></tr>'
                    '<tr><td>Bases de Dados</td><td>6</td><td>15</td><td>2025/2026</td><td>Aprovado</td></tr></table>',
              _ => throw StateError('Unexpected Portal method $method'),
            };
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {'d': body},
              ),
            );
            return;
          }
          if (authenticated &&
              options.uri.path.endsWith('/areapessoal/estudante.aspx')) {
            handler.resolve(
              _htmlResponse(
                options,
                '<script>var dados = {cuser: "123456"};</script>',
              ),
            );
            return;
          }
          if (authenticated &&
              options.uri.path.endsWith('/propinas/pedidorefmb.aspx')) {
            handler.resolve(
              _htmlResponse(
                options,
                '<table><tr><th>Data</th><th>Nº Documento</th><th>Artigo(s)</th><th>Valor Doc.</th><th>Valor Pendente</th><th>Estado</th></tr>'
                '<tr><td>2026-08-24</td><td>FT-1</td><td>Propina</td><td>69.70€</td><td>0.00€</td><td>Liquidada</td></tr></table>',
              ),
            );
            return;
          }
          handler.resolve(
            _htmlResponse(
              options,
              '<input type="hidden" name="__VIEWSTATE" value="state">'
              '<input id="ContentPlaceHolderMain_txtLoginISEP">'
              '<input type="password">',
            ),
          );
        },
      ),
    );
    final client = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    await client.authenticate(
      const PortalCredentials(username: 'student', password: 'password'),
    );

    expect((await client.getEnrollment()).single.name, 'Bases de Dados');
    expect((await client.getGrades()).single.value, 15);
    expect((await client.getAcademicHistory()).single.ects, 6);
    expect((await client.getTuitionCharges()).single.outstandingAmount, 0);
    expect(studentMethods, [
      'getDisciplinesEvent',
      'getPartialGradesEvent',
      'getStudentFileEvent',
    ]);
  });
}

const _fucGlobalExamRow = '''
      <tr>
        <td><span class="textlabel thbold">Exame Global / Global Exam</span></td>
        <td><span class="textlabel">EG</span></td>
        <td><span class="lbPesoExameGlobal">50</span></td>
        <td><input type="text" value="7.5" disabled
          id="ContentPlaceHolderMain_txt_MinimoExameGlobal"
          class="right tbmin2"></td>
      </tr>
    ''';

String _fucGlobalWeightHtml({
  String courseworkClass = 'tbPesoNaoRep',
  int courseworkWeight = 50,
  String examRows = _fucGlobalExamRow,
  String expression = 'CF = M1*0.5 + EG*0.5',
}) =>
    '''
      <a id="UcYearEdition1_lnkYearEdition">Ano Letivo : 2026/2027</a>
      <table id="ContentPlaceHolderMain_tbComponentesAvaliacao">
        <tr><td>Componentes / Components</td><td>Tipo / Type</td>
          <td>Peso / Weight (%)</td><td>Mín / Min</td></tr>
        <tr><td><span class="textlabel">M1 - NR</span></td><td>L P R A</td>
          <td><input class="right tbPeso $courseworkClass"
             value="$courseworkWeight" disabled></td><td>-</td></tr>
        <tr><td colspan="2">Média ponderada momentos não repetíveis</td>
          <td><span id="ContentPlaceHolderMain_lbTotalPesoNaoRep">
             $courseworkWeight</span></td><td></td></tr>
        <tr><td colspan="2">Média ponderada momentos repetíveis</td>
          <td><span id="ContentPlaceHolderMain_lbTotalPesoRep">0</span></td>
          <td>-</td></tr>
        $examRows
      </table>
      <table><tr><td>
        <span id="ContentPlaceHolderMain_spanFormula"><br>$expression</span>
      </td></tr></table>
      ''';

String _fixture(String name) =>
    File('test/fixtures/portal/$name.html').readAsStringSync();

const _dashboardHtml = '''
<html><body>
  <span id="CurrentUser">Student Example</span>
  <input type="password" name="accountPassword" style="display:none">
  <a href="academic/horario.aspx">Horário</a>
  <a href="/intranet/areapessoal/estudante.aspx">Ficha Aluno</a>
</body></html>
''';

Response<String> _htmlResponse(
  RequestOptions options,
  String body, {
  Headers? headers,
}) => Response<String>(
  requestOptions: options,
  statusCode: 200,
  data: body,
  headers: headers,
);

Response<List<int>> _bytesResponse(RequestOptions options, String body) =>
    Response<List<int>>(
      requestOptions: options,
      statusCode: 200,
      data: latin1.encode(body),
      headers: Headers.fromMap({
        Headers.contentTypeHeader: ['text/html; charset=iso-8859-1'],
      }),
    );
