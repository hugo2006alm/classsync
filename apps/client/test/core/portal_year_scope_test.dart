import 'dart:convert';

import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/portal/isep_portal_client.dart';
import 'package:classsync/core/integrations/portal/strict_isep_portal_parser.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

String roster(String year, String panel, String label, int id) =>
    '<a href="#$panel">$year</a><div id="$panel">'
    '<a href="../educacao/ver_edicoes_disciplina.aspx?id=$id">$label</a></div>';

String curriculum(String subject) =>
    '<div><table><tr><th>Unidade Curricular</th><th>Nota</th><th>ECTS</th><th>Data</th></tr>'
    '<tr><td>$subject</td><td>15</td><td>6</td><td>2026-07-01</td></tr></table></div>';

void main() {
  test('student-file refresh rejects ambiguous year scopes independently', () async {
    final oldRoster = roster('2025/2026', 'tabDiscOld', 'Past course', 21);
    final currentRoster = roster('2026/27', 'tabDiscNew', 'Current course', 22);
    final priorHistory =
        '<h3>Course plan 2025/2026</h3>${curriculum('Past course')}';
    final currentHistory =
        '<h3>Course plan 2026/27</h3>${curriculum('Current course')}';
    String enrolmentResponse = '$oldRoster$currentRoster';
    String historyResponse =
        '<div id="accordionStudentFile">$priorHistory$currentHistory</div>';
    final dio = Dio(
      BaseOptions(baseUrl: 'https://portal.isep.ipp.pt/intranet/'),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final path = options.uri.path;
          final String body;
          if (path.endsWith('/getDisciplinesEvent')) {
            body = jsonEncode({'d': enrolmentResponse});
          } else if (path.endsWith('/getStudentFileEvent')) {
            body = jsonEncode({'d': historyResponse});
          } else if (path.endsWith('/estudante.aspx')) {
            body = '<script>var dados = {cuser: "123456"};</script>';
          } else if (options.method == 'POST' && path == '/intranet/') {
            body =
                '<span id="CurrentUser">Student</span>'
                '<a href="/intranet/areapessoal/estudante.aspx?hist=true">Ficha Aluno</a>';
          } else if (options.method == 'GET' && path == '/intranet/') {
            body =
                '<input type="hidden" name="__VIEWSTATE" value="state">'
                '<input id="ContentPlaceHolderMain_txtLoginISEP"><input type="password">';
          } else {
            throw StateError('Unexpected fixture request');
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              data: body,
              statusCode: 200,
            ),
          );
        },
      ),
    );
    final client = IsepPortalClient(
      dio: dio,
      parser: const StrictIsepPortalParser(),
    );
    Future<PortalProfile> startRefresh() => client.authenticate(
      const PortalCredentials(username: 'fixture', password: 'fixture'),
    );
    await startRefresh();
    expect((await client.getEnrollment()).single.name, 'Current course');
    expect(
      (await client.getAcademicHistory()).single.subjectName,
      'Current course',
    );

    final invalid = throwsA(
      isA<IntegrationException>().having(
        (e) => e.code,
        'code',
        'portal_layout_changed',
      ),
    );
    for (final body in [
      '$oldRoster${roster('2026/2028', 'tabDiscNew', 'New course', 22)}',
      '$oldRoster${roster('2026/27 2027/28', 'tabDiscNew', 'New course', 22)}',
      '$oldRoster<a href="#tabDiscOld">2026/27</a>',
      '$oldRoster$currentRoster<div id="tabDiscNew"><a href="../educacao/ver_edicoes_disciplina.aspx?id=23">Other course</a></div>',
    ]) {
      enrolmentResponse = body;
      await startRefresh();
      await expectLater(client.getEnrollment(), invalid);
      expect(
        (await client.getAcademicHistory()).single.subjectName,
        'Current course',
      );
    }
    enrolmentResponse = '$oldRoster$currentRoster';

    for (final content in [
      '$priorHistory<h3>Course plan 2026/2028</h3>${curriculum('New course')}',
      '$priorHistory<h3>Course plan 2026/27</h3>',
      '$priorHistory<h3>Course plan 2026/2</h3>${curriculum('New course')}',
      '$priorHistory<h3>Course plan 2026/27 2027/28</h3>${curriculum('New course')}',
    ]) {
      historyResponse = '<div id="accordionStudentFile">$content</div>';
      await startRefresh();
      await expectLater(client.getAcademicHistory(), invalid);
      expect((await client.getEnrollment()).single.name, 'Current course');
    }
    historyResponse =
        '<div id="accordionStudentFile">$priorHistory</div>'
        '<div id="accordionStudentFile">$currentHistory</div>';
    await startRefresh();
    await expectLater(client.getAcademicHistory(), invalid);
  });
}
