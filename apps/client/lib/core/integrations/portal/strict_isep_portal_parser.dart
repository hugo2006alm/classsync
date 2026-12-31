import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../../../domain/academic/academic_hub_models.dart';
import '../../../domain/academic/portal_record_validation.dart';
import '../integration_exception.dart';
import 'isep_portal_client.dart';
import 'portal_course_page.dart';

/// Fail-closed wrapper around the legacy Portal table parser.
///
/// The ISEP Portal still uses WebForms layout tables. Those tables can contain
/// navigation labels and inline JavaScript whose text accidentally resembles
/// short data headers such as `UC`, `valor`, or `servico`. The base parser is
/// intentionally tolerant of header variations, so production parsing first
/// narrows the HTML to tables that have a plausible schema for the feature.
class StrictIsepPortalParser extends IsepPortalParser {
  const StrictIsepPortalParser();

  @override
  List<GradeComponent> parseGrades(
    String html, {
    required String sourceUrl,
    bool forceHistorical = false,
  }) {
    if (!forceHistorical && _hasBoundedPartialGradeData(html)) {
      final values = super.parseGrades(
        html,
        sourceUrl: sourceUrl,
        forceHistorical: false,
      );
      return _rejectMarkupNoise(
        values,
        (item) => '${item.subjectCode} ${item.subjectName} ${item.name}',
        'grades',
      );
    }
    final historyHtml = forceHistorical
        ? _latestDatedStudentFileSection(html)
        : html;
    final values = super.parseGrades(
      _filterTables(historyHtml, [
        _subjectHeaders,
        ['ects', 'nota', 'classificacao', 'componente', 'elemento avaliacao'],
      ]),
      sourceUrl: sourceUrl,
      forceHistorical: forceHistorical,
    );
    final checked = _rejectMarkupNoise(
      values,
      (item) => '${item.subjectCode} ${item.subjectName} ${item.name}',
      forceHistorical ? 'academic history' : 'grades',
    );
    if (!forceHistorical) return checked;
    final byId = <String, GradeComponent>{};
    for (final item in checked) {
      final old = byId[item.externalId];
      if (old != null &&
          jsonEncode(old.toJson()) != jsonEncode(item.toJson())) {
        throw _invalidRows('academic history');
      }
      byId[item.externalId] = item;
    }
    return byId.values.toList();
  }

  static final _yearHeading = RegExp(r'\b\d{4}\s*[/\-]');
  static final _yearRange = RegExp(r'\b(\d{4})\s*[/\-]\s*(\d{2,4})\b');

  static int? _consecutiveAcademicYear(String label) {
    final matches = _yearRange.allMatches(label).toList();
    if (matches.length != 1) return null;
    final start = int.parse(matches.single.group(1)!);
    final end = matches.single.group(2)!;
    return (end == '${start + 1}' ||
            end == '${(start + 1) % 100}'.padLeft(2, '0'))
        ? start
        : null;
  }

  static String _latestDatedStudentFileSection(String html) {
    final document = html_parser.parse(html);
    final accordions = document.querySelectorAll('#accordionStudentFile');
    if (accordions.isEmpty) return html;
    if (accordions.length != 1) throw _invalidRows('academic history');

    // Keep headings even when the corresponding panel is missing. Otherwise a
    // truncated current curriculum can be mistaken for a verified older one.
    final candidates = <({int year, List<Element> panels})>[];
    List<Element>? panels;
    for (final child in accordions.single.children) {
      if (child.localName == 'h3') {
        panels = null;
        if (!_yearHeading.hasMatch(child.text)) continue;
        final year = _consecutiveAcademicYear(child.text);
        if (year == null) throw _invalidRows('academic history');
        panels = <Element>[];
        candidates.add((year: year, panels: panels));
      } else {
        panels?.add(child);
      }
    }
    if (candidates.isEmpty) throw _invalidRows('academic history');
    candidates.sort((a, b) => b.year.compareTo(a.year));
    final latest = candidates.first;
    if ((candidates.length > 1 && latest.year == candidates[1].year) ||
        latest.panels.length != 1) {
      throw _invalidRows('academic history');
    }
    return latest.panels.single.outerHtml;
  }

  static bool _hasBoundedPartialGradeData(String html) {
    final document = html_parser.parse(html);
    final links = document.querySelectorAll('a[href]').where((link) {
      final href = link.attributes['href'] ?? '';
      return RegExp(
        r'^\s*javascript:\s*detailsDialog\s*\(\s*\{',
        caseSensitive: false,
      ).hasMatch(href);
    }).toList();
    return links.isNotEmpty &&
        links.length <= 500 &&
        links.every((link) => (link.attributes['href'] ?? '').length <= 20000);
  }

  @override
  List<EnrollmentSubject> parseEnrollment(
    String html, {
    required String sourceUrl,
  }) {
    final document = html_parser.parse(html);
    final tabs = document.querySelectorAll('a[href^="#tabDisc"]');
    if (tabs.isNotEmpty) {
      final years = tabs.map((a) => _consecutiveAcademicYear(a.text)).toList();
      if (years.any((year) => year == null)) throw _invalidRows('enrolment');
      final latestYear = years.cast<int>().reduce((a, b) => a > b ? a : b);
      final latest = tabs
          .where((a) => _consecutiveAcademicYear(a.text) == latestYear)
          .toList();
      if (latest.length != 1) throw _invalidRows('enrolment');
      final tab = latest.single;
      final href = tab.attributes['href']!;
      if (tabs
              .where((candidate) => candidate.attributes['href'] == href)
              .length !=
          1) {
        throw _invalidRows('enrolment');
      }
      final panelId = href.substring(1);
      final panels = document
          .querySelectorAll('[id]')
          .where((element) => element.id == panelId)
          .toList();
      if (panels.length != 1) throw _invalidRows('enrolment');
      final panel = panels.single;
      final anchors = panel
          .querySelectorAll('a[href]')
          .where(
            (a) => (a.attributes['href'] ?? '').toLowerCase().contains(
              'ver_edicoes_disciplina.aspx',
            ),
          );
      final rows = <String, EnrollmentSubject>{};
      for (final a in anchors) {
        final uri = portalCoursePage(
          Uri.parse(sourceUrl),
          a.attributes['href'],
        );
        if (uri == null || a.text.trim().isEmpty) {
          throw _invalidRows('enrolment');
        }
        final id = uri.queryParameters['id']!;
        final candidate = EnrollmentSubject(
          externalId: id,
          code: '',
          name: a.text.trim(),
          academicYear: tab.text.trim(),
          semester: a.parent?.querySelector('strong')?.text ?? '',
          sourceUrl: sourceUrl,
          editionUrl: uri.toString(),
        );
        final previous = rows[id];
        if (previous != null &&
            (previous.name != candidate.name ||
                previous.semester != candidate.semester ||
                previous.editionUrl != candidate.editionUrl)) {
          throw _invalidRows('enrolment');
        }
        rows[id] = candidate;
      }
      if (rows.isEmpty) throw _invalidRows('enrolment');
      return rows.values.toList();
    }
    final values = super.parseEnrollment(
      _filterTables(html, [_subjectHeaders, _enrollmentHeaders]),
      sourceUrl: sourceUrl,
    );
    final checked = _rejectMarkupNoise(
      values,
      (item) => '${item.code} ${item.name}',
      'enrolment',
    );
    final byId = <String, EnrollmentSubject>{};
    for (final item in checked) {
      final old = byId[item.externalId];
      if (old != null &&
          jsonEncode(old.toJson()) != jsonEncode(item.toJson())) {
        throw _invalidRows('enrolment');
      }
      byId[item.externalId] = item;
    }
    return byId.values.toList();
  }

  @override
  List<ExamRegistration> parseExamRegistrations(
    String html, {
    required String sourceUrl,
    String? verifiedSeason,
  }) {
    final source = _filterTables(html, [
      _subjectHeaders,
      _examRegistrationHeaders,
    ]);
    final verifiedGrid = verifiedSeason == null
        ? null
        : _verifiedRegistrationGrid(source);
    if (verifiedGrid case (_, false)) return const [];
    final parsed = super.parseExamRegistrations(
      verifiedGrid?.$1 ?? source,
      sourceUrl: sourceUrl,
      verifiedSeason: verifiedGrid == null ? null : verifiedSeason,
    );
    final values = _rejectMarkupNoise(
      parsed,
      (item) => '${item.subjectCode} ${item.subjectName} ${item.examType}',
      'exam registration',
    );
    bool evidenced(ExamRegistration item) =>
        isValidPortalRegistration(item.toJson());
    if (verifiedGrid != null) {
      // An authenticated, selected roster can legitimately contain no exams.
      // Filter after parsing instead of guessing every possible placeholder.
      return values.where(evidenced).toList();
    }
    if (!values.every(evidenced)) {
      throw _invalidRows('exam registration');
    }
    return values;
  }

  /// The official selected-season grid lists the roster even when no exams
  /// exist. Its season, fee, remarks and checkbox are not evidence by
  /// themselves. The parser filters out rows with no positive evidence.
  static (String, bool)? _verifiedRegistrationGrid(String html) {
    final doc = html_parser.parse(html);
    List<Element> directRows(Element t) => t.querySelectorAll('tr').where((r) {
      Element? parent = r.parent;
      while (parent != null && parent.localName != 'table') {
        parent = parent.parent;
      }
      return parent == t;
    }).toList();
    const expected = [
      '',
      'ano',
      'periodo',
      'disciplina',
      'data de exame',
      'tipo de exame',
      'valor',
      'multa',
      'obs',
    ];
    bool hasHeader(Element table) {
      final rows = directRows(table);
      if (rows.isEmpty) return false;
      final cells = rows.first.children;
      return cells.length == expected.length &&
          List.generate(
            cells.length,
            (i) => SubjectMapper.normalize(cells[i].text) == expected[i],
          ).every((e) => e);
    }

    final grids = doc.querySelectorAll('table').where(hasHeader).toList();
    if (grids.length != 1) return null;
    final grid = grids.single;
    final gridRows = directRows(grid);
    final dataRows = gridRows.skip(1);
    // The final column is free-form notes. Forward only explicit status text,
    // never infer registration from a checkbox, fee or a note fragment.
    const explicitStatuses = {
      'inscrito',
      'inscrita',
      'nao inscrito',
      'nao inscrita',
      'inscricao efetuada',
      'inscricao nao efetuada',
      'inscricao por efetuar',
      'inscricao validada',
      'inscricao aberta',
      'inscricao disponivel',
      'inscricao encerrada',
      'exame agendado',
      'exame marcado',
    };
    for (final row in dataRows) {
      final cells = row.children;
      if (cells.length != expected.length) return null;
      final subject = cells[3].text.trim();
      if (subject.isEmpty ||
          subject.length > 240 ||
          isPortalInterfaceText(subject)) {
        return null;
      }
      final status = SubjectMapper.normalize(cells[8].text);
      cells[8].text = explicitStatuses.contains(status) ? status : '';
    }
    gridRows.first.children.last.text = 'Estado da inscrição';
    return (grid.outerHtml, directRows(grid).length > 1);
  }

  @override
  List<AbsenceSummary> parseAbsences(String html, {required String sourceUrl}) {
    final values = super.parseAbsences(
      _filterTables(html, [_subjectHeaders, _absenceHeaders]),
      sourceUrl: sourceUrl,
    );
    return _rejectMarkupNoise(
      values,
      (item) => '${item.subjectCode} ${item.subjectName}',
      'student absences',
    );
  }

  @override
  List<SchoolCalendarEntry> parseSchoolCalendar(
    String html, {
    required String sourceUrl,
  }) {
    final document = html_parser.parse(html);
    final hasLiveGrid = document
        .querySelectorAll('table')
        .any(
          (table) => _directRows(table).take(6).any((row) {
            final headers = _directCells(
              row,
            ).map((cell) => SubjectMapper.normalize(cell.text)).toList();
            return headers.length >= 3 &&
                headers[1] == 'data inicio' &&
                headers[2] == 'data fim';
          }),
        );
    final checked = hasLiveGrid
        ? html
        : _filterTables(html, [
            [
              'atividade',
              'tipo de atividade',
              'descricao',
              'designacao',
              'evento',
              'periodo letivo',
              'periodo',
            ],
            ['inicio', 'data inicio', 'de', 'datas', 'data'],
            [
              'fim',
              'data fim',
              'ate',
              'termino',
              'datas',
              'data',
              'categoria',
              'tipo',
            ],
          ]);
    final values = super.parseSchoolCalendar(checked, sourceUrl: sourceUrl);
    return _rejectMarkupNoise(values, (item) => item.title, 'school calendar');
  }

  @override
  List<FucProfile> parseFucProfiles(String html, {required String sourceUrl}) {
    final values = super.parseFucProfiles(
      _filterTables(html, [_subjectHeaders, _fucDetailHeaders]),
      sourceUrl: sourceUrl,
    );
    return _rejectMarkupNoise(
      values,
      (item) => '${item.subjectCode} ${item.subjectName}',
      'FUC details',
    );
  }

  @override
  List<PortalNotification> parseNotifications(
    String html, {
    required String sourceUrl,
  }) => super.parseNotifications(
    _filterTables(html, [
      ['assunto', 'titulo', 'notificacao', 'mensagem', 'conteudo', 'texto'],
      ['data', 'enviado em'],
      [
        'remetente',
        'emissor',
        'de',
        'mensagem',
        'conteudo',
        'texto',
        'assunto',
        'titulo',
      ],
    ]),
    sourceUrl: sourceUrl,
  );

  @override
  List<OfficialLessonSummary> parseLessonSummaries(
    String html, {
    required String sourceUrl,
  }) => super.parseLessonSummaries(
    _filterTables(html, [
      [
        'unidade curricular',
        'disciplina',
        'uc',
        'codigo',
        'sigla',
        'codigo uc',
      ],
      ['sumario', 'conteudo', 'descricao'],
      ['data', 'dia'],
    ]),
    sourceUrl: sourceUrl,
  );

  @override
  List<TuitionCharge> parseTuitionCharges(
    String html, {
    required String sourceUrl,
  }) {
    final filtered = _filterTables(html, [
      _tuitionIdentityHeaders,
      _tuitionEvidenceHeaders,
    ]);
    final plans = html_parser
        .parse(html)
        .querySelectorAll('#tbPlanoPagamentosTotal');
    if (plans.length > 1 ||
        (plans.isNotEmpty &&
            html_parser
                    .parse(filtered)
                    .querySelectorAll('#tbPlanoPagamentosTotal')
                    .length !=
                1)) {
      throw _invalidRows('tuition and payments');
    }
    final values = super.parseTuitionCharges(filtered, sourceUrl: sourceUrl);
    if (values.any((item) => !isValidPortalTuition(item.toJson()))) {
      throw _invalidRows('tuition and payments');
    }
    return _rejectMarkupNoise(
      values,
      (item) => item.title,
      'tuition and payments',
    );
  }

  static const _subjectHeaders = <String>[
    'codigo',
    'codigo uc',
    'sigla',
    'unidade curricular',
    'disciplina',
    'uc',
    'nome',
    'nome uc',
    'designacao uc',
    'cadeira',
    'codigo da uc',
    'cod uc',
  ];

  static const _enrollmentHeaders = <String>[
    'ano letivo',
    'academic year',
    'semestre',
    'periodo',
    'ects',
    'creditos',
    'estado',
    'situacao',
  ];

  static const _examRegistrationHeaders = <String>[
    'epoca',
    'epoca de exame',
    'epoca exame',
    'epoca de avaliacao',
    'tipo',
    'tipo de exame',
    'avaliacao',
    'estado inscricao',
    'estado da inscricao',
    'situacao inscricao',
    'situacao da inscricao',
    'estado pedido',
    'situacao pedido',
    'estado',
    'situacao',
    'inscricao',
    'inicio inscricao',
    'inicio da inscricao',
    'data inicio inscricao',
    'abertura',
    'abertura inscricao',
    'fim inscricao',
    'fim da inscricao',
    'fecho',
    'fecho inscricao',
    'limite inscricao',
    'data limite inscricao',
    'data limite de inscricao',
    'prazo inscricao',
    'prazo de inscricao',
    'data exame',
    'data do exame',
    'taxa',
    'valor',
    'emolumento',
    'emolumentos',
    'inscrever',
    'acao',
    'opcoes',
  ];

  static const _absenceHeaders = <String>[
    'faltas',
    'numero de faltas',
    'n faltas',
    'total faltas',
    'faltas registadas',
    'injustificadas',
  ];

  static const _fucDetailHeaders = <String>[
    'ano letivo',
    'versao',
    'docente responsavel',
    'responsavel',
    'docentes',
    'carga horaria',
    'horas contacto',
    'objetivos',
    'resultados aprendizagem',
    'programa',
    'conteudos',
    'bibliografia',
    'metodologias',
    'metodo avaliacao',
    'avaliacao',
  ];

  static const _tuitionIdentityHeaders = <String>[
    'artigo(s)',
    'nº documento',
    'tipo',
    'descricao',
    'designacao',
    'rubrica',
    'servico',
    'servicos',
    'encargo',
    'prestacao',
    'parcela',
    'documento',
    'numero documento',
  ];

  static const _tuitionEvidenceHeaders = <String>[
    'valor doc.',
    'valor pago',
    'valor pendente',
    'valor a pagar',
    'montante',
    'valor',
    'total',
    'em divida',
    'valor em divida',
    'por pagar',
    'saldo',
    'restante',
    'data limite',
    'data vencimento',
    'vencimento',
    'prazo pagamento',
    'referencia multibanco',
    'referencia pagamento',
    'referencia',
    'data pagamento',
    'pago em',
    'juros mora',
  ];

  static String _filterTables(
    String html,
    List<List<String>> requiredHeaderGroups,
  ) {
    final document = html_parser.parse(html);
    for (final element
        in document
            .querySelectorAll('script,style,noscript,template')
            .toList()) {
      element.remove();
    }

    final tables = document
        .querySelectorAll('table')
        .where((table) {
          final rows = _directRows(table);
          if (rows.length < 2) return false;
          return rows.take(8).any((row) {
            final headers = _directCells(row)
                .map((cell) => SubjectMapper.normalize(cell.text))
                .where((value) => value.isNotEmpty)
                .toList();
            if (headers.length < requiredHeaderGroups.length ||
                headers.any((value) => value.length > 120)) {
              return false;
            }
            return _matchesSchema(headers, requiredHeaderGroups);
          });
        })
        .map((table) => table.outerHtml);

    // Retain readable page text as provenance for existing parse diagnostics.
    // A debt-free notice by itself does not establish an empty payment plan.
    final pageText = (document.body?.text ?? '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final escapedText = const HtmlEscape().convert(pageText);
    return '<!doctype html><html><body><p>$escapedText</p>${tables.join()}</body></html>';
  }

  static List<Element> _directRows(Element table) {
    final rows = <Element>[];
    for (final child in table.children) {
      if (child.localName == 'tr') {
        rows.add(child);
      } else if (child.localName == 'thead' ||
          child.localName == 'tbody' ||
          child.localName == 'tfoot') {
        rows.addAll(child.children.where((item) => item.localName == 'tr'));
      }
    }
    return rows;
  }

  static Iterable<Element> _directCells(Element row) => row.children.where(
    (item) => item.localName == 'th' || item.localName == 'td',
  );

  static bool _matchesSchema(
    List<String> headers,
    List<List<String>> requiredHeaderGroups,
  ) {
    final recognized = headers
        .where(
          (header) => requiredHeaderGroups
              .expand((group) => group)
              .any((alias) => _matchesHeader(header, alias)),
        )
        .toSet();
    if (recognized.length < 3) return false;
    final usedIndexes = <int>{};
    for (final group in requiredHeaderGroups) {
      var matchedIndex = -1;
      for (var index = 0; index < headers.length; index++) {
        if (usedIndexes.contains(index)) continue;
        if (group.any((alias) => _matchesHeader(headers[index], alias))) {
          matchedIndex = index;
          break;
        }
      }
      if (matchedIndex < 0) return false;
      usedIndexes.add(matchedIndex);
    }
    return true;
  }

  static bool _matchesHeader(String header, String alias) =>
      header == SubjectMapper.normalize(alias);

  static List<T> _rejectMarkupNoise<T>(
    List<T> values,
    String Function(T) searchableText,
    String feature,
  ) {
    if (values.isEmpty) return values;
    final clean = values
        .where((item) => !_looksLikeMarkupNoise(searchableText(item)))
        .toList();
    if (clean.length == values.length) return clean;
    throw IntegrationException(
      integration: 'ISEP Portal',
      code: 'portal_layout_changed',
      userMessage:
          'ISEP Portal $feature page format was not recognized. No partial data was saved.',
      retryable: false,
    );
  }

  static bool _looksLikeMarkupNoise(String value) {
    final lower = value.toLowerCase();
    return value.length > 240 ||
        lower.contains(r'$(') ||
        lower.contains('function') ||
        lower.contains('menulink') ||
        lower.contains('ui-icon-') ||
        lower.contains('border-style') ||
        lower.contains('contentplaceholdermain');
  }

  static IntegrationException _invalidRows(
    String feature,
  ) => IntegrationException(
    integration: 'ISEP Portal',
    code: 'portal_layout_changed',
    userMessage:
        'ISEP Portal $feature contained unrecognized records. No partial data was saved.',
    retryable: false,
  );
}
