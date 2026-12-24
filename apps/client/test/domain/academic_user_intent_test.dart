import 'dart:convert';

import 'package:classsync/domain/academic/academic_hub_models.dart';
import 'package:classsync/domain/academic/academic_models.dart';
import 'package:classsync/domain/academic/academic_intent_projection.dart';
import 'package:classsync/domain/academic/academic_snapshot.dart';
import 'package:classsync/domain/academic/academic_user_intent.dart';
import 'package:classsync/domain/academic/manual_academic_snapshot_codec.dart';
import 'package:flutter_test/flutter_test.dart';

const owner = 'synthetic-owner';
const updates = AcademicUserIntentType.academicUpdates;
const defaults = AcademicUserIntentType.evaluationTypeReminder;
const status = AcademicUserIntentType.lectureStatus;
const title = AcademicUserIntentType.lectureTitle;
const description = AcademicUserIntentType.lectureDescription;
const deadline = AcademicUserIntentType.lectureDeadline;
const mapping = AcademicUserIntentType.moodleCourseSubject;
const reminders = AcademicUserIntentType.importedEvaluationReminder;
final key = List<int>.generate(32, (i) => i);
final site = Uri.parse('https://moodle.synthetic.test/site/');
final identity = AcademicOverlayIdentity(accountId: owner, key: key);
final course = identity
    .moodleCourse(site: site, verifiedUserId: '100', courseId: '20')
    .digest;
final taskId = identity
    .lectureTask(sourceLectureId: 'synthetic-job', taskId: 'synthetic-task')
    .digest;
final task = LectureTask(
  id: 'synthetic-task',
  title: 'Generated title',
  description: 'Generated description',
  sourceLectureId: 'synthetic-job',
  sourceLectureTitle: 'Sensitive lecture title',
  confidence: LectureActionConfidence.ambiguous,
  supportingSegment: 'Synthetic evidence never sent',
  status: LectureTaskStatus.pending,
  dueAt: DateTime.utc(2027, 1, 1),
);

AcademicIntentChoice choice(
  AcademicSnapshot s,
  AcademicUserIntentType t,
  String target,
) => AcademicIntentChoice.forTarget(s, t, target);

void main() {
  test(
    'opaque account-keyed identities distinguish source, record, user, site and account',
    () {
      expect(
        course,
        identity
            .moodleCourse(
              site: Uri.parse('https://MOODLE.synthetic.test/site'),
              verifiedUserId: '100',
              courseId: '20',
            )
            .digest,
      );
      final alternatives = [
        identity
            .moodleCourse(site: site, verifiedUserId: '101', courseId: '20')
            .digest,
        identity
            .moodleCourse(site: site, verifiedUserId: '100', courseId: '21')
            .digest,
        identity
            .moodleCourse(
              site: Uri.parse('https://moodle.synthetic.test/other'),
              verifiedUserId: '100',
              courseId: '20',
            )
            .digest,
        identity
            .moodleAssignment(
              site: site,
              verifiedUserId: '100',
              courseId: '20',
              assignmentId: '20',
            )
            .digest,
        AcademicOverlayIdentity(accountId: 'other-owner', key: key)
            .moodleCourse(site: site, verifiedUserId: '100', courseId: '20')
            .digest,
        AcademicOverlayIdentity(accountId: owner, key: List.filled(32, 9))
            .moodleCourse(site: site, verifiedUserId: '100', courseId: '20')
            .digest,
        identity
            .portalEvaluation(
              site: site,
              verifiedUserId: '100',
              edition: '20',
              season: 'normal',
              externalId: '20',
            )
            .digest,
        identity
            .portalEvaluation(
              site: site,
              verifiedUserId: '100',
              edition: '20',
              season: 'recurso',
              externalId: '20',
            )
            .digest,
        taskId,
      ];
      expect(alternatives.toSet().length, alternatives.length);
      expect(alternatives, isNot(contains(course)));
      expect(course, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(
        () => identity
            .moodleCourse(
              site: Uri.parse('http://moodle.test'),
              verifiedUserId: '100',
              courseId: '20',
            )
            .digest,
        throwsFormatException,
      );
      expect(
        () => identity
            .moodleCourse(site: site, verifiedUserId: '0', courseId: '20')
            .digest,
        throwsFormatException,
      );
    },
  );
  test(
    'v1 canonical bytes unchanged; v2 only with intent and strict round-trip',
    () {
      final legacy = AcademicSnapshot.empty(owner);
      expect(legacy.wireSchemaVersion, 1);
      expect(
        legacy.encode(),
        '{"accountId":"synthetic-owner","clock":{},"records":[],"schemaVersion":1,"scope":"academic"}',
      );
      final intent = AcademicUserIntent.set(mapping, course, 'subject-a');
      final updated = legacy.editUserIntent(intent, 'writer-a');
      expect(updated.wireSchemaVersion, 2);
      expect(
        AcademicSnapshot.decode(
          updated.encode(),
          expectedAccountId: owner,
        ).encode(),
        updated.encode(),
      );
      expect(updated.encode(), isNot(contains(site.host)));
      expect(updated.encode(), isNot(contains('synthetic-job')));
      expect(
        () => AcademicSnapshot.decode(
          updated.encode().replaceFirst(
            '"schemaVersion":2',
            '"schemaVersion":1',
          ),
          expectedAccountId: owner,
        ),
        throwsFormatException,
      );
      expect(
        () => AcademicSnapshot.decode(
          legacy.encode().replaceFirst(
            '"schemaVersion":1',
            '"schemaVersion":2',
          ),
          expectedAccountId: owner,
        ),
        throwsFormatException,
      );
      expect(
        () => AcademicSnapshot.decode(
          updated.encode(),
          expectedAccountId: 'other-owner',
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'concurrent independent intents commute; same-field choices require explicit resolution',
    () {
      final base = AcademicSnapshot.empty(owner);
      final a = base.editUserIntent(
        AcademicUserIntent.set(status, taskId, 'completed'),
        'a',
      );
      final b = base.editUserIntent(
        AcademicUserIntent.set(title, taskId, 'Authored title'),
        'b',
      );
      expect(a.merge(b).encode(), b.merge(a).encode());
      final c = base.editUserIntent(
        AcademicUserIntent.set(status, taskId, 'dismissed'),
        'c',
      );
      final merged = a.merge(b).merge(c);
      expect(choice(merged, status, taskId).requiresReview, true);
      final fabricated = AcademicUserIntent.set(status, taskId, 'pending');
      expect(
        () => merged.resolveUserIntent(fabricated, 'b'),
        throwsFormatException,
      );
      expect(
        () => merged.editUserIntent(fabricated, 'b'),
        throwsFormatException,
      );
      final resolved = merged.resolveUserIntent(
        AcademicUserIntent.set(status, taskId, 'completed'),
        'b',
      );
      expect(choice(resolved, status, taskId).value, 'completed');
      expect(choice(resolved, title, taskId).value, 'Authored title');
      expect(resolved.merge(c).encode(), resolved.encode());
    },
  );
  test(
    'missing, explicit off, zero and inherit are distinct; singleton is reusable',
    () {
      final base = AcademicSnapshot.empty(owner);
      expect(choice(base, defaults, 'Exame').alternatives, isEmpty);
      final off = AcademicUserIntent.set(defaults, 'Éxame', null);
      final s = base.editUserIntent(off, 'a');
      expect(choice(s, defaults, 'exame').hasOverride, true);
      expect(choice(s, defaults, 'exame').value, isNull);
      final zero = AcademicUserIntent.set(defaults, 'exame', 0);
      expect(zero.recordId, off.recordId);
      final t = s.editUserIntent(zero, 'a');
      expect(choice(t, defaults, 'Exame').value, 0);
      final reset = t.editUserIntent(
        AcademicUserIntent.inherit(defaults, 'exame'),
        'a',
      );
      expect(
        choice(reset, defaults, 'Exame').resolved!.mode,
        AcademicUserIntentMode.inherit,
      );
      expect(choice(reset, defaults, 'Exame').hasOverride, false);
      expect(
        () => reset.remove(
          kind: AcademicSnapshotKind.userIntent,
          id: zero.recordId,
          writer: 'a',
        ),
        throwsFormatException,
      );
      expect(reset.editUserIntent(off, 'a').records.length, 1);
    },
  );
  test(
    'reject malformed values, extra evidence, forged target or record id',
    () {
      final good = AcademicUserIntent.set(
        description,
        taskId,
        'Explicit comment',
      );
      final base = AcademicSnapshot.empty(owner);
      expect(
        () => AcademicUserIntent.set(title, taskId, ''),
        throwsFormatException,
      );
      expect(
        () => AcademicUserIntent.set(deadline, taskId, '2027-01-03'),
        throwsFormatException,
      );
      expect(
        () => AcademicUserIntent.set(status, taskId, 'invalid'),
        throwsFormatException,
      );
      expect(
        () => AcademicUserIntent.set(mapping, 'course-id', 'subject-a'),
        throwsFormatException,
      );
      expect(
        () => AcademicUserIntent.set(updates, 'portal', 1),
        throwsFormatException,
      );
      expect(
        () => AcademicUserIntent.fromJson({
          ...good.toJson(),
          'supportingSegment': 'synthetic evidence',
        }),
        throwsFormatException,
      );
      expect(
        () =>
            AcademicUserIntent.fromJson({...good.toJson(), 'mode': 'inherit'}),
        throwsFormatException,
      );
      expect(
        () => base.edit(
          kind: AcademicSnapshotKind.userIntent,
          id: 'forged',
          writer: 'a',
          changes: {'intent': good.toJson()},
        ),
        throwsFormatException,
      );
      final encoded = base.editUserIntent(good, 'a').encode();
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      (decoded['records'] as List).single['id'] = 'forged';
      expect(
        () => AcademicSnapshot.decode(
          jsonEncode(decoded),
          expectedAccountId: owner,
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'lecture projection uses verified matching local job and leaves evidence local',
    () {
      final snap = AcademicSnapshot.empty(owner)
          .editUserIntent(
            AcademicUserIntent.set(title, taskId, 'Explicit title'),
            'a',
          )
          .editUserIntent(AcademicUserIntent.set(description, taskId, ''), 'a')
          .editUserIntent(AcademicUserIntent.set(deadline, taskId, null), 'a')
          .editUserIntent(
            AcademicUserIntent.set(status, taskId, 'completed'),
            'a',
          );
      final projected = LectureIntentProjection.apply(
        snapshot: snap,
        identity: identity,
        localBaseline: task,
        sourceIgnored: false,
      ).task!;
      expect(projected.title, 'Explicit title');
      expect(projected.description, '');
      expect(projected.dueAt, isNull);
      expect(projected.status, LectureTaskStatus.completed);
      expect(projected.supportingSegment, task.supportingSegment);
      expect(snap.encode(), isNot(contains(task.sourceLectureTitle)));
      expect(snap.encode(), isNot(contains(task.supportingSegment)));
      expect(snap.encode(), isNot(contains(task.sourceLectureId)));
      final other = AcademicOverlayIdentity(
        accountId: 'other-account',
        key: key,
      );
      expect(
        () => LectureIntentProjection.apply(
          snapshot: snap,
          identity: other,
          localBaseline: task,
          sourceIgnored: false,
        ),
        throwsFormatException,
      );
      final conflicted = snap.merge(
        AcademicSnapshot.empty(owner).editUserIntent(
          AcademicUserIntent.set(title, taskId, 'Other title'),
          'b',
        ),
      );
      final review = LectureIntentProjection.apply(
        snapshot: conflicted,
        identity: identity,
        localBaseline: task,
        sourceIgnored: false,
      );
      expect(review.task, isNull);
      expect(review.conflicts, [title]);
    },
  );
  test(
    'Moodle mapping applies only to exact verified account and available subject',
    () {
      final snap = AcademicSnapshot.empty(owner).editUserIntent(
        AcademicUserIntent.set(mapping, course, 'subject-a'),
        'a',
      );
      MoodleSubjectIntentProjection project(
        String user,
        Set<String> subjects, {
        AcademicSnapshot? from,
      }) => MoodleSubjectIntentProjection.apply(
        snapshot: from ?? snap,
        identity: identity,
        site: site,
        verifiedUserId: user,
        verifiedCourseId: '20',
        locallyAvailableSubjectIds: subjects,
      );
      expect(project('100', {'subject-a'}).subjectId, 'subject-a');
      expect(project('100', {}).requiresReview, true);
      expect(project('101', {'subject-a'}).hasOverride, false);
      final unmap = snap.editUserIntent(
        AcademicUserIntent.set(mapping, course, null),
        'a',
      );
      expect(project('100', {'subject-a'}, from: unmap).hasOverride, true);
      expect(project('100', {'subject-a'}, from: unmap).subjectId, isNull);
    },
  );
  test(
    'only explicit legacy preferences become candidates, never imported cache or lecture evidence',
    () {
      AcademicRecord row(
        Map<String, dynamic> payload, {
        String id = 'updates:portal',
        AcademicSource source = AcademicSource.manual,
      }) => AcademicRecord(
        key: AcademicRecord.keyFor(
          source,
          AcademicRecordKind.reminderPreference,
          id,
        ),
        source: source,
        kind: AcademicRecordKind.reminderPreference,
        externalId: id,
        title: 'Synthetic preference',
        payload: payload,
        syncedAt: DateTime.utc(2027),
      );
      expect(
        LegacyAcademicIntentCandidates.preference(
          row({'source': 'portal', 'enabled': false}),
        )!.value,
        false,
      );
      expect(
        LegacyAcademicIntentCandidates.preference(
          row({'type': 'Exame', 'minutes': 60}, id: 'exame'),
        )!.value,
        60,
      );
      expect(
        LegacyAcademicIntentCandidates.preference(
          row({'type': 'Exame', 'minutes': null}, id: 'exame'),
        ),
        isNull,
      );
      expect(
        LegacyAcademicIntentCandidates.preference(
          row({'source': 'portal', 'enabled': false, 'data': 'cache'}),
        ),
        isNull,
      );
      expect(
        LegacyAcademicIntentCandidates.preference(
          row({
            'source': 'portal',
            'enabled': false,
          }, source: AcademicSource.portal),
        ),
        isNull,
      );
      final snapshot = AcademicSnapshot.empty(owner).editUserIntent(
        AcademicUserIntent.set(mapping, course, 'subject-a'),
        'a',
      );
      final manual = ManualAcademicSnapshotCodec.project(
        snapshot,
        projectedAt: DateTime.utc(2027),
      );
      expect(manual.visible, isEmpty);
      expect(manual.hiddenKeys, isEmpty);
      expect(manual.conflicts, isEmpty);
    },
  );

  test('ignored recording cannot be revived by stale user intent', () {
    final snapshot = AcademicSnapshot.empty(
      owner,
    ).editUserIntent(AcademicUserIntent.set(status, taskId, 'pending'), 'a');
    final projected = LectureIntentProjection.apply(
      snapshot: snapshot,
      identity: identity,
      localBaseline: task,
      sourceIgnored: true,
    );
    expect(projected.task, isNull);
    expect(projected.conflicts, isEmpty);
  });
}
