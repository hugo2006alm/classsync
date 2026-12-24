import 'dart:convert';

import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

const evalKind = AcademicSnapshotKind.manualEvaluation;
const gradeKind = AcademicSnapshotKind.manualGrade;

Map<String, Map<String, Object?>> evaluation({int? minutes = 30}) => {
  'subject': {'subjectId': 'subject-a', 'subjectName': 'Synthetic subject'},
  'label': {'title': 'First exercise', 'type': 'Test'},
  'schedule': {
    'start': '2027-01-03T10:00:00.000Z',
    'end': '2027-01-03T11:00:00.000Z',
    'location': null,
  },
  'reminder': {'minutes': minutes},
};

Map<String, Map<String, Object?>> grade({double? value}) => {
  'subject': {'subjectId': null, 'subjectName': 'Synthetic subject'},
  'label': {'name': 'Project', 'assessmentLabel': null, 'academicYear': null},
  'mark': {'value': value, 'weight': 0.4, 'minimum': null},
};

AcademicSnapshot seed() => AcademicSnapshot.empty('account-a').edit(
  kind: evalKind,
  id: 'record-a',
  writer: 'seed-device',
  changes: evaluation(),
);

AcademicSnapshot change(
  AcademicSnapshot base,
  String writer,
  Map<String, Map<String, Object?>> changes, {
  bool resolve = false,
}) => base.edit(
  kind: evalKind,
  id: 'record-a',
  writer: writer,
  changes: changes,
  resolveConflict: resolve,
);

AcademicSnapshotRecord record(AcademicSnapshot snapshot) =>
    snapshot.record(evalKind, 'record-a')!;

AcademicSnapshot roundTrip(AcademicSnapshot snapshot) =>
    AcademicSnapshot.decode(snapshot.encode(), expectedAccountId: 'account-a');

Map<String, dynamic> raw(AcademicSnapshot snapshot) =>
    jsonDecode(snapshot.encode()) as Map<String, dynamic>;

String encodeCanonical(Object? value) => jsonEncode(sortJson(value));
Object? sortJson(Object? value) => switch (value) {
  Map<String, Object?> map => {
    for (final key in (map.keys.toList()..sort())) key: sortJson(map[key]),
  },
  List list => list.map(sortJson).toList(),
  _ => value,
};

void main() {
  test(
    'canonical scope and account round-trip; input/output maps are immutable',
    () {
      final input = evaluation();
      final created = AcademicSnapshot.empty('account-a').edit(
        kind: evalKind,
        id: 'record-a',
        writer: 'device-a',
        changes: input,
      );
      input['label']!['title'] = 'Mutated external map';
      final copy = roundTrip(created);
      expect(copy.encode(), created.encode());
      expect(record(copy).resolvedValue('label')!['title'], 'First exercise');
      expect(
        () => record(copy).resolvedValue('label')!['title'] = 'x',
        throwsUnsupportedError,
      );
      expect(() => copy.clock['device-a'] = 7, throwsUnsupportedError);
      expect(raw(copy)['scope'], 'academic');
      expect(raw(copy)['schemaVersion'], 1);
    },
  );

  test('missing is not deletion and disjoint devices edit independently', () {
    final base = seed();
    final left = change(base, 'windows', {
      'label': {'title': 'Updated exercise', 'type': 'Test'},
    });
    final right = change(base, 'iphone', {
      'reminder': {'minutes': null},
    });
    final merged = roundTrip(left.merge(right));
    expect(merged.encode(), right.merge(left).encode());
    expect(merged.encode(), merged.merge(base).encode());
    expect(merged.encode(), merged.merge(merged).encode());
    expect(record(merged).conflictingGroups, isEmpty);
    expect(record(merged).resolvedValue('label')!['title'], 'Updated exercise');
    expect(record(merged).resolvedValue('reminder'), {'minutes': null});
    expect(
      merged.merge(AcademicSnapshot.empty('account-a')).encode(),
      merged.encode(),
    );
  });

  test(
    'concurrent same-group updates survive with deterministic explicit resolution',
    () {
      final base = seed();
      final left = change(base, 'windows', {
        'label': {'title': 'Left', 'type': 'Test'},
      });
      final right = change(base, 'iphone', {
        'label': {'title': 'Right', 'type': 'Test'},
      });
      final merged = roundTrip(left.merge(right));
      expect(merged.encode(), right.merge(left).encode());
      expect(record(merged).conflictingGroups, {'label'});
      expect(record(merged).resolvedValue('label'), isNull);
      expect(record(merged).resolvedGroups, isNull);
      expect(
        record(merged).valuesFor('label').map((item) => item['title']).toSet(),
        {'Left', 'Right'},
      );
      expect(
        () => change(merged, 'windows', {
          'label': {'title': 'Selected', 'type': 'Test'},
        }),
        throwsFormatException,
      );
      final resolved = change(merged, 'windows', {
        'label': {'title': 'Selected', 'type': 'Test'},
      }, resolve: true);
      expect(record(resolved).resolvedValue('label')!['title'], 'Selected');
      expect(resolved.merge(left).merge(right).encode(), resolved.encode());
    },
  );

  test('same concurrent value is not a user-visible conflict', () {
    final base = seed();
    const edit = {
      'reminder': {'minutes': 45},
    };
    final merged = change(
      base,
      'windows',
      edit,
    ).merge(change(base, 'iphone', edit));
    expect(record(merged).conflictingGroups, isEmpty);
    expect(record(merged).valuesFor('reminder'), [edit['reminder']]);
    expect(roundTrip(merged).encode(), merged.encode());
  });

  test('three-device merge is associative, commutative and idempotent', () {
    final base = seed();
    final a = change(base, 'a', {
      'reminder': {'minutes': 10},
    });
    final b = change(base, 'b', {
      'label': {'title': 'New', 'type': 'Test'},
    });
    final c = change(base, 'c', {
      'reminder': {'minutes': 15},
    });
    final expected = a.merge(b).merge(c).encode();
    for (final (first, second, third) in [
      (a, b, c),
      (a, c, b),
      (b, a, c),
      (b, c, a),
      (c, a, b),
      (c, b, a),
    ]) {
      expect(first.merge(second.merge(third)).encode(), expected);
      expect(first.merge(second).merge(third).merge(first).encode(), expected);
    }
  });

  test(
    'deletion removes observed values, cannot resurrect from stale device',
    () {
      final base = seed();
      final deleted = base.remove(
        kind: evalKind,
        id: 'record-a',
        writer: 'iphone',
      );
      expect(record(deleted).isDeleted, isTrue);
      expect(record(deleted).resolvedGroups, isNull);
      expect(record(deleted).valuesFor('label'), isEmpty);
      expect(deleted.encode(), deleted.merge(base).encode());
      expect(deleted.encode(), base.merge(deleted).encode());
      expect(roundTrip(deleted).encode(), deleted.encode());
      expect(
        () => change(deleted, 'windows', {
          'reminder': {'minutes': 5},
        }),
        throwsFormatException,
      );
      final restored = deleted.edit(
        kind: evalKind,
        id: 'new-record',
        writer: 'windows',
        changes: evaluation(),
      );
      expect(restored.record(evalKind, 'new-record')!.isDeleted, isFalse);
      expect(record(restored).isDeleted, isTrue);
    },
  );

  test(
    'concurrent edit of deleted record stays hidden but available for review',
    () {
      final base = seed();
      final edited = change(base, 'windows', {
        'label': {'title': 'Offline edit', 'type': 'Test'},
      });
      final deleted = base.remove(
        kind: evalKind,
        id: 'record-a',
        writer: 'iphone',
      );
      final conflict = roundTrip(deleted.merge(edited));
      expect(conflict.encode(), edited.merge(deleted).encode());
      expect(record(conflict).isDeleted, isTrue);
      expect(record(conflict).conflictingGroups, {'label'});
      expect(record(conflict).resolvedValue('label'), isNull);
      expect(
        record(conflict).valuesFor('label').single['title'],
        'Offline edit',
      );
      expect(record(conflict).valuesFor('schedule'), isEmpty);
      final resolved = conflict.remove(
        kind: evalKind,
        id: 'record-a',
        writer: 'iphone',
      );
      expect(record(resolved).conflictingGroups, isEmpty);
      expect(resolved.merge(edited).encode(), resolved.encode());
    },
  );

  test('same causal clock with conflicting value fails closed', () {
    final base = seed();
    final a = change(base, 'restored-writer', {
      'reminder': {'minutes': 10},
    });
    final b = change(base, 'restored-writer', {
      'reminder': {'minutes': 20},
    });
    expect(() => a.merge(b), throwsFormatException);
    expect(record(a).resolvedValue('reminder'), {'minutes': 10});
  });

  test('manual unknown grade stays null, actual zero stays zero', () {
    final base = AcademicSnapshot.empty('account-a').edit(
      kind: gradeKind,
      id: 'grade-a',
      writer: 'device-a',
      changes: grade(),
    );
    expect(
      roundTrip(
        base,
      ).record(gradeKind, 'grade-a')!.resolvedValue('mark')!['value'],
      isNull,
    );
    final zero = base.edit(
      kind: gradeKind,
      id: 'grade-a',
      writer: 'device-a',
      changes: {'mark': grade(value: 0)['mark']!},
    );
    expect(
      roundTrip(
        zero,
      ).record(gradeKind, 'grade-a')!.resolvedValue('mark')!['value'],
      0.0,
    );
    expect(zero.merge(base).encode(), zero.encode());
  });

  test('grade fields that share numeric invariants conflict as a group', () {
    final base = AcademicSnapshot.empty('account-a').edit(
      kind: gradeKind,
      id: 'grade-a',
      writer: 'seed',
      changes: grade(value: 12),
    );
    final left = base.edit(
      kind: gradeKind,
      id: 'grade-a',
      writer: 'windows',
      changes: {
        'mark': {'value': 15, 'weight': 0.4, 'minimum': null},
      },
    );
    final right = base.edit(
      kind: gradeKind,
      id: 'grade-a',
      writer: 'iphone',
      changes: {
        'mark': {'value': 12, 'weight': 0.7, 'minimum': null},
      },
    );
    final result = left.merge(right).record(gradeKind, 'grade-a')!;
    expect(result.conflictingGroups, {'mark'});
    expect(result.resolvedValue('mark'), isNull);
    expect(result.resolvedGroups, isNull);
    expect(result.valuesFor('mark').length, 2);
  });

  test(
    'reject foreign account and scope/version before accepting any state',
    () {
      final base = seed();
      expect(
        () => AcademicSnapshot.decode(
          base.encode(),
          expectedAccountId: 'account-b',
        ),
        throwsFormatException,
      );
      expect(
        () => base.merge(AcademicSnapshot.empty('account-b')),
        throwsFormatException,
      );
      for (final (key, value) in [
        ('scope', 'jobs'),
        ('schemaVersion', 2),
        ('schemaVersion', 1.0),
        ('secret', 'not-allowed'),
      ]) {
        final invalid = raw(base)..[key] = value;
        expect(
          () => AcademicSnapshot.decode(
            encodeCanonical(invalid),
            expectedAccountId: 'account-a',
          ),
          throwsFormatException,
        );
      }
    },
  );

  test('reject duplicate record identities and duplicate JSON object keys', () {
    final base = seed();
    final invalid = raw(base);
    (invalid['records'] as List).add((invalid['records'] as List).first);
    expect(
      () => AcademicSnapshot.decode(
        encodeCanonical(invalid),
        expectedAccountId: 'account-a',
      ),
      throwsFormatException,
    );
    final duplicate = base.encode().replaceFirst(
      '"scope":"academic"',
      '"scope":"jobs","scope":"academic"',
    );
    expect(
      () => AcademicSnapshot.decode(duplicate, expectedAccountId: 'account-a'),
      throwsFormatException,
    );
  });

  test(
    'reject imported records, unapproved cache fields and missing nullable fields',
    () {
      final base = seed();
      final imported = raw(base);
      (imported['records'] as List).first['kind'] = 'portalExam';
      expect(
        () => AcademicSnapshot.decode(
          encodeCanonical(imported),
          expectedAccountId: 'account-a',
        ),
        throwsFormatException,
      );
      expect(
        () => change(base, 'windows', {
          'label': {
            'title': 'New',
            'type': 'Exam',
            'transcript': 'synthetic secret',
          },
        }),
        throwsFormatException,
      );
      expect(
        () => change(base, 'windows', {
          'schedule': {'start': '2027-01-03T10:00:00.000Z', 'end': null},
        }),
        throwsFormatException,
      );
      expect(
        () => AcademicSnapshot.empty('account-a').edit(
          kind: evalKind,
          id: 'incomplete',
          writer: 'device',
          changes: {
            'reminder': {'minutes': null},
          },
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'reject malformed causal metadata, missing group and future variant clock',
    () {
      final base = seed();
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (value) => value['clock'] = {'seed-device': 0},
        (value) => value['clock'] = {'seed-device': 9007199254740992},
        (value) => (value['records'] as List).first['groups'].remove('subject'),
        (value) =>
            (value['records'] as List)
                    .first['groups']['label'][0]['clock']['seed-device'] =
                2,
      ]) {
        final invalid = raw(base);
        mutate(invalid);
        expect(
          () => AcademicSnapshot.decode(
            encodeCanonical(invalid),
            expectedAccountId: 'account-a',
          ),
          throwsFormatException,
        );
      }
    },
  );

  test('reject malformed dates, quantities and identity strings', () {
    final base = seed();
    for (final start in [
      '2027-02-31T10:00:00.000Z',
      '2027-01-03T10:00:00',
      'garbage',
    ]) {
      expect(
        () => change(base, 'windows', {
          'schedule': {'start': start, 'end': null, 'location': null},
        }),
        throwsFormatException,
      );
    }
    expect(
      () => change(base, 'windows', {
        'schedule': {
          'start': '2027-01-03T11:00:00.000Z',
          'end': '2027-01-03T10:00:00.000Z',
          'location': null,
        },
      }),
      throwsFormatException,
    );
    expect(
      () => change(base, 'bad\n', {
        'reminder': {'minutes': 5},
      }),
      throwsFormatException,
    );
    expect(
      () => change(base, 'windows', {
        'reminder': {'minutes': -1},
      }),
      throwsFormatException,
    );
    for (final value in [-1.0, 21.0, double.nan, double.infinity]) {
      expect(
        () => AcademicSnapshot.empty('account-a').edit(
          kind: gradeKind,
          id: 'grade',
          writer: 'device',
          changes: grade(value: value),
        ),
        throwsFormatException,
      );
    }
  });

  test(
    'reject speculative clock entries with no supporting mutation or tombstone',
    () {
      final invalid = raw(seed());
      // Merely claiming to have observed an unseen device's mutation could later
      // make an unrelated local edit appear to causally supersede that mutation.
      invalid['clock']['unseen-device'] = 1;
      expect(
        () => AcademicSnapshot.decode(
          encodeCanonical(invalid),
          expectedAccountId: 'account-a',
        ),
        throwsFormatException,
      );
      final empty = raw(AcademicSnapshot.empty('account-a'));
      empty['clock']['unseen-device'] = 1;
      expect(
        () => AcademicSnapshot.decode(
          encodeCanonical(empty),
          expectedAccountId: 'account-a',
        ),
        throwsFormatException,
      );
    },
  );

  test('bounds overflow is an error; never truncate other device edits', () {
    final base = seed();
    var merged = base;
    for (var i = 0; i < AcademicSnapshot.maxWriters - 1; i++) {
      merged = merged.merge(
        change(base, 'writer-$i', {
          'reminder': {'minutes': i},
        }),
      );
    }
    final prior = merged.encode();
    expect(
      () => merged.merge(
        change(base, 'writer-overflow', {
          'reminder': {'minutes': 90},
        }),
      ),
      throwsFormatException,
    );
    expect(merged.encode(), prior);
    expect(
      () => AcademicSnapshot.decode(
        'x' * (AcademicSnapshot.maxPlaintextBytes + 1),
        expectedAccountId: 'account-a',
      ),
      throwsFormatException,
    );
  });
}
