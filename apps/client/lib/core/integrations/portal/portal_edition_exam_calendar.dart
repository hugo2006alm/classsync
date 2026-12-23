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
        portalEditionId: editionId,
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
  Iterable<AcademicRecord> incoming, [
  Iterable<AcademicRecord> context = const [],
]) {
  final oldRows = existing.toList();
  final incomingByKey = {for (final row in incoming) row.key: row};
  final allEvents = {
    for (final row in [...oldRows, ...incomingByKey.values])
      row.key: EvaluationEvent.fromJson(row.payload),
  };
  final match = _examMatcher(allEvents.values, context).match;
  bool fromEdition(EvaluationEvent e) => e.provenance.any((p) {
    if (p.source != AcademicSource.portal) return false;
    final uri = Uri.tryParse(p.url ?? '');
    return p.externalId.startsWith('edition-exam:') ||
        (uri != null && portalCoursePage(uri, uri.toString()) == uri);
  });
  bool sameReceipt(EvaluationEvent a, EvaluationEvent b) => a.provenance.any(
    (left) => b.provenance.any(
      (right) =>
          left.source == right.source && left.externalId == right.externalId,
    ),
  );
  // Distinct IDs from the same feed are not duplicates merely because a
  // subject/season/time is shared. A previously coalesced receipt may recur.
  bool canPair(EvaluationEvent a, EvaluationEvent b) =>
      match(a, b) && (sameReceipt(a, b) || fromEdition(a) != fromEdition(b));

  final merged = {for (final row in oldRows) row.key: row};
  for (final record in incomingByKey.values) {
    final event = allEvents[record.key]!;
    final old = merged[record.key];
    if (old != null) {
      final previous = EvaluationEvent.fromJson(old.payload);
      if (isPartialPortalExam(previous) || !isPartialPortalExam(event)) {
        merged[record.key] = record.copyWith(
          payload: event
              .copyWith(
                reminderMinutes:
                    previous.reminderMinutes ?? event.reminderMinutes,
                registrationState:
                    isPartialPortalExam(event) &&
                        event.registrationState ==
                            ExamRegistrationState.unknown &&
                        match(previous, event)
                    ? previous.registrationState
                    : event.registrationState,
              )
              .toJson(),
        );
      }
      continue;
    }
    final equivalents = merged.values
        .where(
          (candidate) =>
              canPair(EvaluationEvent.fromJson(candidate.payload), event),
        )
        .toList();
    if (equivalents.isEmpty) {
      merged[record.key] = record;
    } else if (equivalents.length == 1) {
      final preferred = equivalents.single;
      final previous = EvaluationEvent.fromJson(preferred.payload);
      // Check the reverse match against the original complete evidence set,
      // not just the processed prefix. Otherwise both parallel sittings can
      // disappear behind one cached row with an unknown room.
      final alternate = allEvents.entries.any(
        (other) =>
            other.key != record.key &&
            other.key != preferred.key &&
            canPair(previous, other.value),
      );
      if (alternate) {
        merged[record.key] = record;
        continue;
      }
      if (!isPartialPortalExam(previous)) continue;
      final edition = fromEdition(event);
      final richer = edition && (event.subjectName?.isNotEmpty ?? false);
      final combined = previous.copyWith(
        reminderMinutes: previous.reminderMinutes ?? event.reminderMinutes,
        registrationState:
            previous.registrationState == ExamRegistrationState.unknown
            ? event.registrationState
            : previous.registrationState,
        provenance: [
          ...previous.provenance,
          for (final p in event.provenance)
            if (!previous.provenance.any(
              (old) => old.source == p.source && old.externalId == p.externalId,
            ))
              p,
        ],
      );
      merged[preferred.key] = preferred.copyWith(
        payload: {
          ...preferred.payload,
          ...combined.toJson(),
          if (richer) 'subjectName': event.subjectName,
          if (richer) 'title': event.title,
          if (previous.portalEditionId == null && event.portalEditionId != null)
            'portalEditionId': event.portalEditionId,
          if (previous.end == null && event.end != null)
            'end': event.end!.toIso8601String(),
          if (previous.location == null && event.location != null)
            'location': event.location,
        },
      );
    } else {
      // Ambiguous distinct sittings must not disappear.
      merged[record.key] = record;
    }
  }
  return merged.values.toList();
}

String _roomsKey(String src) =>
    (RegExp(
            r'[\p{L}\p{N}]+',
            unicode: true,
          ).allMatches(src.toLowerCase()).map((m) => m[0]!).toSet().toList()
          ..sort())
        .join(' ');
bool _conflicting(EvaluationEvent a, EvaluationEvent b) =>
    (a.subjectId != null &&
        b.subjectId != null &&
        a.subjectId != b.subjectId) ||
    (a.portalEditionId != null &&
        b.portalEditionId != null &&
        a.portalEditionId != b.portalEditionId) ||
    (a.location != null &&
        b.location != null &&
        _roomsKey(a.location!) != _roomsKey(b.location!)) ||
    (a.end != null && b.end != null && !a.end!.isAtSameMomentAs(b.end!)) ||
    (a.reminderMinutes != null &&
        b.reminderMinutes != null &&
        a.reminderMinutes != b.reminderMinutes) ||
    (a.registrationState != ExamRegistrationState.unknown &&
        b.registrationState != ExamRegistrationState.unknown &&
        a.registrationState != b.registrationState);
bool _samePortalExam(EvaluationEvent a, EvaluationEvent b) {
  if (!a.start.isAtSameMomentAs(b.start) ||
      _season(a.type).isEmpty ||
      _season(a.type) != _season(b.type) ||
      _conflicting(a, b)) {
    return false;
  }
  if (a.portalEditionId != null && a.portalEditionId == b.portalEditionId) {
    return true;
  }
  if (a.subjectId != null && a.subjectId == b.subjectId) return true;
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

// Use the same academic-year/edition evidence before staging a partial
// response as when rendering or persisting the final calendar.
({
  String? Function(EvaluationEvent) identity,
  bool Function(EvaluationEvent, EvaluationEvent) match,
})
_examMatcher(
  Iterable<EvaluationEvent> events,
  Iterable<AcademicRecord> context,
) {
  final aliases = <(int, String), Set<String>>{};
  void bind(int year, String? term, String? id) {
    final t = SubjectMapper.normalize(term ?? '');
    if (t.isNotEmpty && id != null && id.isNotEmpty) {
      (aliases[(year, t)] ??= {}).add(id);
    }
  }

  int year(DateTime d) => d.month >= 9 ? d.year : d.year - 1;
  for (final r in context.where((r) => r.source == AcademicSource.portal)) {
    final p = r.payload;
    if (r.kind == AcademicRecordKind.timetable && r.startsAt != null) {
      for (final k in ['subjectName', 'subjectCode']) {
        bind(
          year(r.startsAt!),
          p[k] is String ? p[k] as String : null,
          p['portalSubjectId']?.toString(),
        );
      }
    } else if (r.kind == AcademicRecordKind.enrollment ||
        r.kind == AcademicRecordKind.absence) {
      final y = int.tryParse(
        (p['academicYear']?.toString() ?? '')
            .split(RegExp(r'[/–-]'))
            .first
            .trim(),
      );
      if (y == null) continue;
      final absence = r.kind == AcademicRecordKind.absence;
      final edition = absence ? p['subjectCode']?.toString() : r.externalId;
      if (!RegExp(r'^\d+$').hasMatch(edition ?? '')) continue;
      bind(y, p[absence ? 'subjectName' : 'name']?.toString(), edition);
      if (!absence) bind(y, p['code']?.toString(), edition);
    }
  }
  String? direct(EvaluationEvent e) {
    if (e.portalEditionId != null) return e.portalEditionId;
    for (final source in e.provenance) {
      final uri = Uri.tryParse(source.url ?? '');
      if (uri != null && portalCoursePage(uri, uri.toString()) == uri) {
        return uri.queryParameters['id'];
      }
    }
    return null;
  }

  for (final e in events) {
    for (final k in [e.subjectCode, e.subjectName]) {
      bind(year(e.start), k, direct(e));
    }
  }
  Set<String> possibleIdentities(EvaluationEvent e) {
    if (direct(e) case final id?) return {id};
    return {
      for (final k in [e.subjectCode, e.subjectName])
        ...?aliases[(year(e.start), SubjectMapper.normalize(k ?? ''))],
    };
  }

  String? identity(EvaluationEvent e) {
    final ids = possibleIdentities(e);
    return ids.length == 1 ? ids.single : null;
  }

  bool match(EvaluationEvent a, EvaluationEvent b) {
    if (!a.start.isAtSameMomentAs(b.start) ||
        _season(a.type).isEmpty ||
        _season(a.type) != _season(b.type)) {
      return false;
    }
    if (_conflicting(a, b)) return false;
    final aIds = possibleIdentities(a), bIds = possibleIdentities(b);
    // An ambiguous alias is evidence against fallback matching by name.
    if (aIds.length > 1 || bIds.length > 1) return false;
    if (aIds.isNotEmpty && bIds.isNotEmpty) return aIds.single == bIds.single;
    return _samePortalExam(a, b);
  }

  return (identity: identity, match: match);
}

/// Coalesce edition/timetable copies, including those already in an old cache.
/// This projection is also used before persistence so repeat notifications and
/// display follow the same identity. Never match different student events by time alone.
List<AcademicRecord> coalescePortalExamCopies(
  List<AcademicRecord> input,
  Iterable<AcademicRecord> context,
) {
  final exams = <AcademicRecord, EvaluationEvent>{
    for (final r in input)
      if (r.source == AcademicSource.portal &&
          r.kind == AcademicRecordKind.evaluation)
        r: EvaluationEvent.fromJson(r.payload, changedFields: r.changedFields),
  };
  final (:identity, :match) = _examMatcher(exams.values, context);
  bool edition(EvaluationEvent e) =>
      e.provenance.any((p) => p.externalId.startsWith('edition-exam:'));
  final ignored = <String>{};
  final replacements = <String, AcademicRecord>{};
  for (final entry in exams.entries) {
    final a = entry.value;
    if (!edition(a) || ignored.contains(entry.key.key)) continue;
    final candidates = exams.entries
        .where((t) => !edition(t.value) && match(a, t.value))
        .toList();
    if (candidates.length != 1) continue;
    final peer = candidates.single, b = peer.value;
    if (exams.values.where((e) => edition(e) && match(e, b)).length != 1) {
      continue;
    }
    if (a.reminderMinutes != null &&
        b.reminderMinutes != null &&
        a.reminderMinutes != b.reminderMinutes) {
      continue;
    }
    if (a.registrationState != ExamRegistrationState.unknown &&
        b.registrationState != ExamRegistrationState.unknown &&
        a.registrationState != b.registrationState) {
      continue;
    }
    final primary = b.reminderMinutes != null ? peer.key : entry.key;
    final secondary = identical(primary, entry.key) ? peer.key : entry.key;
    final src = exams[primary]!;
    final provenance = <AcademicProvenance>[...src.provenance];
    for (final p in [...a.provenance, ...b.provenance]) {
      if (!provenance.any(
        (o) => o.source == p.source && o.externalId == p.externalId,
      )) {
        provenance.add(p);
      }
    }
    final preferredTitle = (a.subjectName ?? '').trim().isNotEmpty
        ? a.title
        : src.title;
    final event = src.copyWith(
      reminderMinutes: a.reminderMinutes ?? b.reminderMinutes,
      registrationState: a.registrationState == ExamRegistrationState.unknown
          ? b.registrationState
          : a.registrationState,
      provenance: provenance,
    );
    replacements[primary.key] = primary.copyWith(
      payload: {
        ...primary.payload,
        ...event.toJson(),
        'title': preferredTitle,
        'subjectName': a.subjectName ?? b.subjectName,
        'subjectCode': b.subjectCode ?? a.subjectCode,
        'end': (a.end ?? b.end)?.toIso8601String(),
        'portalEditionId': identity(a) ?? identity(b),
        'location': a.location ?? b.location,
      },
    );
    ignored.add(secondary.key);
  }
  return [
    for (final r in input)
      if (!ignored.contains(r.key)) replacements[r.key] ?? r,
  ];
}
