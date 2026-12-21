import 'package:html/parser.dart' as html_parser;

import '../../../domain/academic/academic_hub_models.dart';
import 'portal_course_page.dart';

/// Decodes the authenticated edition's `showDivExame` calendar fragment.
///
/// Null means unverified, not "no exams". The caller must independently verify
/// that the edition belongs to the student and to the given academic year.
/// This fragment does not establish enrolment, registration, or roster
/// completeness.
List<EvaluationEvent>? parsePortalEditionExamCalendar(
  String fragment, {
  required Uri editionUrl,
  required String subjectName,
  required String subjectCode,
  required int academicYear,
}) {
  if (fragment.length > 200000 ||
      subjectName.trim().isEmpty ||
      academicYear < 2000 ||
      academicYear > 2100 ||
      portalCoursePage(editionUrl, editionUrl.toString()) != editionUrl) {
    return null;
  }

  final editionId = editionUrl.queryParameters['id']!;
  final doc = html_parser.parse(fragment);
  final cards = doc.querySelectorAll('td > div > span.titlelabel');
  if (cards.isEmpty || cards.length > 24) return null;
  final events = <EvaluationEvent>[];
  final seen = <String>{};
  for (final heading in cards) {
    final title = _compact(heading.text);
    final season = switch (title.toLowerCase()) {
      'época normal' => 'normal',
      'época de recurso' => 'recurso',
      'época especial' => 'especial',
      'fora de época' => 'fora-de-epoca',
      _ => null,
    };
    if (season == null) return null;
    final fields = <String, String>{};
    final nodes = heading.parent!.children;
    for (
      var index = nodes.indexOf(heading) + 1;
      index < nodes.length;
      index++
    ) {
      final label = nodes[index];
      if (!label.classes.contains('textlabel')) continue;
      final key = _compact(label.text).toLowerCase();
      var next = index + 1;
      while (next < nodes.length && nodes[next].localName == 'br') {
        next++;
      }
      if (next >= nodes.length ||
          !nodes[next].classes.contains('textlabel2') ||
          fields.containsKey(key)) {
        return null;
      }
      fields[key] = _compact(nodes[next].text);
    }
    final start = _dateTime(fields['data'], fields['hora início']);
    final endField = fields['hora fim'];
    final end = endField == null ? null : _dateTime(fields['data'], endField);
    if (start == null ||
        (start.month >= 9 ? start.year : start.year - 1) != academicYear ||
        (endField != null && (end == null || !end.isAfter(start)))) {
      return null;
    }
    final id = 'edition-exam:$editionId:$season:${start.toIso8601String()}';
    if (!seen.add(id)) return null;
    final rooms = fields['salas'] ?? fields['sala'];
    events.add(
      EvaluationEvent(
        externalId: id,
        title: '$title · $subjectName',
        type: title,
        subjectName: subjectName,
        subjectCode: subjectCode.trim().isEmpty ? null : subjectCode,
        start: start,
        end: end,
        location: rooms == null || rooms.isEmpty ? null : rooms,
        registrationState: ExamRegistrationState.unknown,
        provenance: [
          AcademicProvenance(
            source: AcademicSource.portal,
            externalId: id,
            url: editionUrl.toString(),
          ),
        ],
      ),
    );
  }
  return events..sort((a, b) => a.start.compareTo(b.start));
}

String _compact(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();

DateTime? _dateTime(String? rawDate, String? rawTime) {
  final date = RegExp(
    r'^(\d{1,2})/(\d{1,2})/(\d{4})$',
  ).firstMatch(rawDate ?? '');
  final time = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(rawTime ?? '');
  if (date == null || time == null) return null;
  final day = int.parse(date[1]!);
  final month = int.parse(date[2]!);
  final year = int.parse(date[3]!);
  final hour = int.parse(time[1]!);
  final minute = int.parse(time[2]!);
  final parsed = DateTime(year, month, day, hour, minute);
  if (parsed.year != year ||
      parsed.month != month ||
      parsed.day != day ||
      parsed.hour != hour ||
      parsed.minute != minute) {
    return null;
  }
  return parsed;
}

/// Only fallback origins proven by the Portal client qualify as partial rows.
/// A mixed batch is still partial unless each event has authoritative evidence.
bool isPartialPortalExam(EvaluationEvent event) =>
    event.provenance.isNotEmpty &&
    event.provenance.every((source) {
      final uri = Uri.tryParse(source.url ?? '');
      return source.source == AcademicSource.portal &&
          uri != null &&
          uri.scheme == 'https' &&
          uri.host == 'portal.isep.ipp.pt' &&
          (uri.path.toLowerCase() == '/intranet/ver_horario/ver_horario.aspx' ||
              portalCoursePage(uri, uri.toString()) == uri);
    });

/// Adds fallback evidence while retaining saved keys, reminders and full data.
List<AcademicRecord> mergePartialPortalExams(
  Iterable<AcademicRecord> existing,
  Iterable<AcademicRecord> incoming,
) {
  final merged = {for (final row in existing) row.key: row};
  for (final record in incoming) {
    final event = EvaluationEvent.fromJson(record.payload);
    final old = merged[record.key];
    if (old != null) {
      final previous = EvaluationEvent.fromJson(old.payload);
      if (isPartialPortalExam(previous)) {
        merged[record.key] = record.copyWith(
          payload: event
              .copyWith(reminderMinutes: previous.reminderMinutes)
              .toJson(),
        );
      }
      continue;
    }
    final equivalents = merged.values
        .where(
          (candidate) => _samePortalExam(
            EvaluationEvent.fromJson(candidate.payload),
            event,
          ),
        )
        .toList();
    if (equivalents.isEmpty) {
      merged[record.key] = record;
    } else if (equivalents.length == 1) {
      final preferred = equivalents.single;
      final previous = EvaluationEvent.fromJson(preferred.payload);
      if (!isPartialPortalExam(previous)) continue;
      merged[preferred.key] = preferred.copyWith(
        payload: previous
            .copyWith(
              registrationState:
                  previous.registrationState == ExamRegistrationState.unknown
                  ? event.registrationState
                  : previous.registrationState,
              provenance: [
                ...previous.provenance,
                for (final source in event.provenance)
                  if (!previous.provenance.any(
                    (old) =>
                        old.url == source.url &&
                        old.externalId == source.externalId,
                  ))
                    source,
              ],
            )
            .toJson(),
      );
    }
    // More than one could match: adding another candidate would duplicate
    // reminders, and selecting between them would guess an identity.
  }
  return merged.values.toList();
}

bool _samePortalExam(EvaluationEvent a, EvaluationEvent b) {
  if (!a.start.isAtSameMomentAs(b.start)) return false;
  final aSeason = _season(a.type);
  if (aSeason.isEmpty || aSeason != _season(b.type)) return false;
  if (a.subjectId != null && b.subjectId != null) {
    return a.subjectId == b.subjectId;
  }
  final aCode = SubjectMapper.normalize(a.subjectCode ?? '');
  final bCode = SubjectMapper.normalize(b.subjectCode ?? '');
  if (aCode.isNotEmpty && bCode.isNotEmpty) return aCode == bCode;
  final aName = SubjectMapper.normalize(a.subjectName ?? '');
  final bName = SubjectMapper.normalize(b.subjectName ?? '');
  return aName.isNotEmpty && aName == bName;
}

String _season(String value) {
  final normalized = SubjectMapper.normalize(value)
      .replaceFirst(RegExp(r'^exames?\s+'), '')
      .replaceFirst(RegExp(r'^epoca\s+(de\s+)?'), '');
  return switch (normalized) {
    'normal' || 'recurso' || 'especial' || 'fora de epoca' => normalized,
    'especial de setembro' => 'especial',
    _ => '',
  };
}
