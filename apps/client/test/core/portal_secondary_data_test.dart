import 'dart:convert';

import 'package:classsync/core/integrations/integration_exception.dart';
import 'package:classsync/core/integrations/portal/strict_isep_portal_parser.dart';
import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:flutter_test/flutter_test.dart';

const parser = StrictIsepPortalParser();
const portal = 'https://portal.isep.ipp.pt/intranet/';

String plan(String rows) =>
    '<table id="tbPlanoPagamentosTotal">'
    '<tr><td></td><td>Prestação</td><td>Acumulado</td><td>Data Limite</td><td>Data Pagamento</td><td>Propina Paga</td><td>Juros de mora Pago</td><td>Em Dívida</td></tr>'
    '$rows</table>';
const futureRow =
    '<tr><td>2ª Prestação</td><td>100,00 €</td><td>200,00 €</td><td>28/10/2026</td><td></td><td>0,00 €</td><td>0,00 €</td><td>0,00 €</td></tr>';
const partialRow =
    '<tr><td>1ª Prestação</td><td>100,00 €</td><td>100,00 €</td><td>28/09/2026</td><td>27/09/2026</td><td>40,00 €</td><td>0,00 €</td><td>60,00 €</td></tr>';
String doc(String rows) =>
    '<table><tr><th>ID Cobrança</th><th>Descrição</th><th>Prestação</th><th>Valor</th><th>Por pagar</th><th>Vencimento</th><th>Estado</th><th>Referência Multibanco</th><th>Juros Mora</th></tr>$rows</table>';
final layoutChanged = isA<IntegrationException>().having(
  (e) => e.code,
  'code',
  'portal_layout_changed',
);

void main() {
  test('conflicting explicit tuition installment evidence cannot count twice', () {
    const header =
        '<table><tr><th>ID Cobrança</th><th>Descrição</th><th>Prestação</th><th>Valor</th><th>Por pagar</th><th>Vencimento</th><th>Estado</th><th>Referência Multibanco</th><th>Juros Mora</th></tr>';
    const matching =
        '<tr><td>fee-a</td><td>Propina</td><td>2ª Prestação</td><td>100</td><td>100</td><td>28/10/2026</td><td>Pendente</td><td></td><td>0</td></tr>';
    final conflictingDate = matching.replaceFirst('28/10/2026', '29/10/2026');
    final conflictingAmount = matching.replaceFirst('>100<', '>110<');
    for (final rows in [
      conflictingDate,
      conflictingAmount,
      matching.replaceFirst('>100<', '><'),
      matching.replaceFirst('28/10/2026', ''),
      matching + conflictingDate.replaceFirst('fee-a', 'fee-b'),
    ]) {
      expect(
        () => parser.parseTuitionCharges(
          '${plan(futureRow)}$header$rows</table>',
          sourceUrl: portal,
        ),
        throwsA(layoutChanged),
      );
    }
    final unrelated = conflictingDate.replaceFirst('Propina', 'Seguro Escolar');
    expect(
      parser.parseTuitionCharges(
        '${plan(futureRow)}$header$unrelated</table>',
        sourceUrl: portal,
      ),
      hasLength(2),
    );
    expect(
      parser.parseTuitionCharges(
        '${plan(futureRow)}$header$matching</table>',
        sourceUrl: portal,
      ),
      hasLength(1),
    );
  });

  test(
    'malformed explicit outstanding balance or payment date cannot certify a charge',
    () {
      const header =
          '<table><tr><th>ID</th><th>Descricao</th><th>Valor</th><th>Por pagar</th><th>Vencimento</th><th>Estado</th><th>Data pagamento</th></tr>';
      const row =
          '<tr><td>fee-a</td><td>Propina</td><td>100</td><td>60</td><td>28/10/2026</td><td>Pendente</td><td>27/10/2026</td></tr>';
      expect(
        parser.parseTuitionCharges('$header$row</table>', sourceUrl: portal),
        hasLength(1),
      );
      for (final broken in [
        row.replaceFirst('>60<', '>unavailable<'),
        row.replaceFirst('27/10/2026', '31/02/2026'),
      ]) {
        expect(
          () => parser.parseTuitionCharges(
            '$header$broken</table>',
            sourceUrl: portal,
          ),
          throwsA(layoutChanged),
        );
      }
      // A genuinely absent optional monetary value is not malformed.
      expect(
        parser
            .parseTuitionCharges(
              '$header${row.replaceFirst('>60<', '><')}</table>',
              sourceUrl: portal,
            )
            .single
            .outstandingAmount,
        isNull,
      );
    },
  );
  test('complete plan preserves future and partial installments', () {
    final values = parser.parseTuitionCharges(
      plan('$partialRow$futureRow'),
      sourceUrl: portal,
    );
    expect(values, hasLength(2));
    expect(values.first.state, TuitionPaymentState.partial);
    expect(values.first.outstandingAmount, 60);
    expect(values.last.state, TuitionPaymentState.pending);
    expect(values.last.outstandingAmount, isNull);
  });
  test('short or changed official plan and a debt-free banner fail closed', () {
    for (final html in [
      plan('$futureRow<tr><td>3ª Prestação</td><td>100</td></tr>'),
      plan(
        '$futureRow<tr><td>2ª Prestação</td><td>80</td><td>200</td><td>28/10/2026</td><td></td><td>0</td><td>0</td><td>0</td></tr>',
      ),
      plan(futureRow).replaceFirst('Acumulado', 'Unknown field'),
      '<p>Não existem dívidas</p>',
      '${plan('')}<p>Não existem dívidas</p>',
    ]) {
      expect(
        () => parser.parseTuitionCharges(html, sourceUrl: portal),
        throwsA(layoutChanged),
      );
    }
  });
  test(
    'does not equate unrelated same-date same-value charges with an installment',
    () {
      final unrelated = doc(
        '<tr><td>fee-a</td><td>Seguro Escolar</td><td></td><td>100</td><td>100</td><td>28/10/2026</td><td>Pendente</td><td></td><td>0</td></tr>',
      );
      expect(
        () => parser.parseTuitionCharges(
          plan(futureRow) + unrelated,
          sourceUrl: portal,
        ),
        throwsA(layoutChanged),
      );
      final matching = doc(
        '<tr><td>fee-b</td><td>Propina</td><td>2ª Prestação</td><td>100</td><td>100</td><td>28/10/2026</td><td>Pendente</td><td>123 456 789</td><td>0</td></tr>',
      );
      final value = parser
          .parseTuitionCharges(plan(futureRow) + matching, sourceUrl: portal)
          .single;
      expect(value.id, 'plan:2 prestacao');
      expect(value.paymentReferenceHint, '•••• 6789');
      expect(value.hasLateInterest, isFalse);
    },
  );
  test(
    'status, impossible dates, contradictory paid balance and raw reference safety',
    () {
      final paid = parser
          .parseTuitionCharges(
            doc(
              '<tr><td>123456789</td><td>Propina</td><td>1</td><td>100</td><td>0</td><td>28/10/2026</td><td>Pagamento efetuado</td><td>123 456 789</td><td>0</td></tr>',
            ),
            sourceUrl: portal,
          )
          .single;
      expect(paid.state, TuitionPaymentState.paid);
      expect(paid.hasLateInterest, isFalse);
      expect(jsonEncode(paid.toJson()), isNot(contains('123456789')));
      for (final row in [
        '<tr><td>a</td><td>Propina</td><td>1</td><td>100</td><td>60</td><td>28/10/2026</td><td>Pago</td><td></td><td>0</td></tr>',
        '<tr><td>b</td><td>Propina</td><td>1</td><td>100</td><td>60</td><td>31/02/2026</td><td>Pendente</td><td></td><td>0</td></tr>',
      ]) {
        expect(
          () => parser.parseTuitionCharges(doc(row), sourceUrl: portal),
          throwsA(layoutChanged),
        );
      }
      final short = parser
          .parseTuitionCharges(
            doc(
              '<tr><td>9876</td><td>Propina</td><td>1</td><td>100</td><td></td><td>28/10/2026</td><td>Desconhecido</td><td>9876</td><td>0</td></tr>',
            ),
            sourceUrl: portal,
          )
          .single;
      expect(short.paymentReferenceHint, isNull);
      expect(jsonEncode(short.toJson()), isNot(contains('9876')));
      final ambiguous = parser
          .parseTuitionCharges(
            doc(
              '<tr><td>uncertain</td><td>Propina</td><td>1</td><td>100</td><td></td><td>28/10/2026</td><td>Sem atraso</td><td></td><td>0</td></tr>',
            ),
            sourceUrl: portal,
          )
          .single;
      expect(ambiguous.state, TuitionPaymentState.unknown);
      expect(short.state, TuitionPaymentState.unknown);
      expect(short.isOpenAt(DateTime(2026, 11)), isFalse);
      expect(short.isOverdueAt(DateTime(2026, 11)), isFalse);
      final raw = TuitionCharge(
        id: 'sample',
        title: 'Fee',
        state: TuitionPaymentState.pending,
        sourceUrl: portal,
        paymentReferenceHint: '987654321',
        dueAt: DateTime(2026, 12, 1),
      );
      expect(raw.toJson()['paymentReferenceHint'], isNull);
      expect(raw.isOverdueAt(DateTime(2026, 12, 1, 23, 59)), isFalse);
      expect(raw.isOverdueAt(DateTime(2026, 12, 2)), isTrue);
    },
  );
  test(
    'notice parser refuses incomplete and conflicting lists, retains exact clones once',
    () {
      const header =
          '<table><tr><th>ID</th><th>Assunto</th><th>Data</th><th>Mensagem</th></tr>';
      const row =
          '<tr><td>n1</td><td>Prazo</td><td>2026-10-28</td><td>Read this.</td></tr>';
      expect(
        parser.parseNotifications('$header$row$row</table>', sourceUrl: portal),
        hasLength(1),
      );
      for (final bad in [
        row.replaceFirst('2026-10-28', '2026-02-31'),
        row.replaceFirst('Read this.', 'Changed'),
      ]) {
        expect(
          () => parser.parseNotifications(
            '$header$row$bad</table>',
            sourceUrl: portal,
          ),
          throwsA(layoutChanged),
        );
      }
    },
  );
  test(
    'official lesson summaries refuse a partial row or conflicting identifier',
    () {
      const header =
          '<table><tr><th>ID</th><th>UC</th><th>Data</th><th>Hora</th><th>Sumário</th></tr>';
      const row =
          '<tr><td>s1</td><td>Subject A</td><td>01/10/2026</td><td>10:00</td><td>Official notes</td></tr>';
      expect(
        parser.parseLessonSummaries(
          '$header$row$row</table>',
          sourceUrl: portal,
        ),
        hasLength(1),
      );
      for (final bad in [
        row.replaceFirst('Official notes', ''),
        row.replaceFirst('Official notes', 'Different notes'),
      ]) {
        expect(
          () => parser.parseLessonSummaries(
            '$header$row$bad</table>',
            sourceUrl: portal,
          ),
          throwsA(layoutChanged),
        );
      }
    },
  );
  test('calendar validates grouped row continuity, impossible and reversed dates', () {
    const header =
        '<table><tr><th>Atividade</th><th>Data Início</th><th>Data Fim</th></tr>';
    const first =
        '<tr><td rowspan="2">Aulas</td><td>01/10/2026</td><td>20/10/2026</td></tr>';
    const second = '<tr><td>03/11/2026</td><td>10/11/2026</td></tr>';
    expect(
      parser.parseSchoolCalendar(
        '$header$first$second</table>',
        sourceUrl: portal,
      ),
      hasLength(2),
    );
    for (final html in [
      '$header$first</table>',
      '$header$first${second.replaceFirst('03/11/2026', '31/02/2026')}</table>',
      '$header$first${second.replaceFirst('03/11/2026', '30/11/2026')}</table>',
    ]) {
      expect(
        () => parser.parseSchoolCalendar(html, sourceUrl: portal),
        throwsA(layoutChanged),
      );
    }
  });
  test(
    'historical curriculum cannot fall back to unscoped or duplicate latest year',
    () {
      const table =
          '<table><tr><th>Unidade Curricular</th><th>Nota</th><th>ECTS</th><th>Data</th></tr><tr><td>Subject A</td><td>15</td><td>6</td><td>2026-07-01</td></tr></table>';
      for (final source in [
        '<div id="accordionStudentFile"><h3>Unscoped</h3><div>$table</div></div>',
        '<div id="accordionStudentFile"><h3>2025/2026</h3><div>$table</div><h3>2025/2026</h3><div>$table</div></div>',
        table.replaceFirst('<td>6</td>', '<td>broken</td>'),
      ]) {
        expect(
          () => parser.parseGrades(
            source,
            sourceUrl: portal,
            forceHistorical: true,
          ),
          throwsA(layoutChanged),
        );
      }
    },
  );
  test(
    'conflicting duplicate current enrollment anchor never picks first silently',
    () {
      const page =
          '<a href="#tabDiscA">2026/2027</a><div id="tabDiscA"><a href="../educacao/ver_edicoes_disciplina.aspx?id=21">Subject A</a><a href="../educacao/ver_edicoes_disciplina.aspx?id=21">Subject B</a></div>';
      expect(
        () => parser.parseEnrollment(
          page,
          sourceUrl: '${portal}areapessoal/estudante.aspx',
        ),
        throwsA(layoutChanged),
      );
    },
  );
  test(
    'confirmed earned ECTS excludes fails, negated statuses and duplicate attempts',
    () {
      GradeComponent grade(
        String id,
        String label,
        double? mark,
        double credits, {
        String? code,
        String? status,
        bool historical = true,
      }) => GradeComponent(
        externalId: id,
        subjectName: label,
        subjectCode: code,
        name: 'Final',
        value: mark,
        ects: credits,
        isFinal: true,
        isHistorical: historical,
        academicStatus: status,
        source: GradeValueSource.officialPortal,
      );
      expect(
        confirmedEarnedEcts([
          grade('1', 'A', 15, 6, code: 'A001'),
          grade('2', 'A', 16, 6), // same course in another export
          grade('3', 'B', 8, 6),
          grade('4', 'C', null, 5, status: 'Creditado'),
          grade('5', 'D', null, 6, status: 'Não aprovado'),
          grade('6', 'E', 17, 6, historical: false),
          grade('7', 'F', null, 6),
          grade('8', 'G', 14, 5),
          grade('9', 'G', 14, 6), // conflicting course credit values
        ]),
        11,
      );
    },
  );
}
