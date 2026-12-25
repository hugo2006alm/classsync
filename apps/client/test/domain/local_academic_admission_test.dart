import 'package:classsync/domain/academic/local_academic_admission.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  LocalAcademicAdmissionStatus assess({
    int settingsCount = 1,
    bool local = true,
    bool checkpoint = false,
    bool jobs = false,
    bool credential = false,
    bool validGeneration = true,
  }) => assessLocalAcademicAdmission(
    persistedSettingsCount: settingsCount,
    completedLocalWorkspace: local,
    hasCheckpoint: checkpoint,
    hasLectureJobs: jobs,
    hasIncompatibleCredential: credential,
    validPairingGeneration: validGeneration,
  );

  test('only the exact complete standalone facts yield a candidate status', () {
    expect(assess(), LocalAcademicAdmissionStatus.standaloneCandidate);
    for (final count in [-1, 0, 2, 10000]) {
      expect(
        assess(settingsCount: count),
        LocalAcademicAdmissionStatus.ambiguousSettings,
      );
    }
    expect(
      assess(local: false),
      LocalAcademicAdmissionStatus.notCompletedLocalWorkspace,
    );
    expect(
      assess(checkpoint: true),
      LocalAcademicAdmissionStatus.checkpointPresent,
    );
    expect(assess(jobs: true), LocalAcademicAdmissionStatus.lectureJobsPresent);
    expect(
      assess(credential: true),
      LocalAcademicAdmissionStatus.incompatibleCredentialPresent,
    );
    expect(
      assess(validGeneration: false),
      LocalAcademicAdmissionStatus.invalidPairingGeneration,
    );
  });

  test(
    'every mixed blocked fact remains blocked, without inferring ownership',
    () {
      for (var mask = 1; mask < 32; mask++) {
        final result = assess(
          local: (mask & 1) == 0,
          checkpoint: (mask & 2) != 0,
          jobs: (mask & 4) != 0,
          credential: (mask & 8) != 0,
          validGeneration: (mask & 16) == 0,
        );
        expect(result, isNot(LocalAcademicAdmissionStatus.standaloneCandidate));
      }
    },
  );

  test('absent marker or exact UUIDv4 generation only; no normalization', () {
    const good = '00000000-0000-4000-8000-000000000001';
    expect(
      validLocalAcademicPairingGeneration(present: false, generation: null),
      isTrue,
    );
    expect(
      validLocalAcademicPairingGeneration(present: true, generation: good),
      isTrue,
    );
    expect(
      validLocalAcademicPairingGeneration(present: false, generation: good),
      isFalse,
    );
    for (final invalid in [
      null,
      '',
      ' ',
      ' $good',
      '$good\n',
      '\ufeff$good',
      '00000000-0000-4000-7000-000000000001',
      '00000000-0000-5000-8000-000000000001',
      'A0000000-0000-4000-8000-000000000001',
      'not-a-generation',
    ]) {
      expect(
        validLocalAcademicPairingGeneration(present: true, generation: invalid),
        isFalse,
      );
    }
  });
}
