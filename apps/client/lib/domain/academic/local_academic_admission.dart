/// An observation of standalone workspace eligibility, not permission to
/// export, pair, restore, mutate or otherwise authorize a local profile.
/// Cross-connection transition coordination and a durable write fence are
/// separate prerequisites for runtime use.
enum LocalAcademicAdmissionStatus {
  standaloneCandidate,
  ambiguousSettings,
  notCompletedLocalWorkspace,
  checkpointPresent,
  lectureJobsPresent,
  incompatibleCredentialPresent,
  invalidPairingGeneration,
  changedDuringProbe,
  unavailable,
}

/// Pure interpretation of already-supplied admission facts. A caller cannot
/// establish ownership or a durable transaction boundary from these booleans.
LocalAcademicAdmissionStatus assessLocalAcademicAdmission({
  required int persistedSettingsCount,
  required bool completedLocalWorkspace,
  required bool hasCheckpoint,
  required bool hasLectureJobs,
  required bool hasIncompatibleCredential,
  required bool validPairingGeneration,
}) {
  if (persistedSettingsCount != 1) {
    return LocalAcademicAdmissionStatus.ambiguousSettings;
  }
  if (!completedLocalWorkspace) {
    return LocalAcademicAdmissionStatus.notCompletedLocalWorkspace;
  }
  if (hasCheckpoint) {
    return LocalAcademicAdmissionStatus.checkpointPresent;
  }
  if (hasLectureJobs) {
    return LocalAcademicAdmissionStatus.lectureJobsPresent;
  }
  if (hasIncompatibleCredential) {
    return LocalAcademicAdmissionStatus.incompatibleCredentialPresent;
  }
  if (!validPairingGeneration) {
    return LocalAcademicAdmissionStatus.invalidPairingGeneration;
  }
  return LocalAcademicAdmissionStatus.standaloneCandidate;
}

final _pairingGeneration = RegExp(
  r'[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}',
);

/// A generation alone can remain after an unpaired disconnect and is not
/// ownership. If present, require exactly the existing UUIDv4 spelling,
/// including no whitespace or empty residual value. An inconsistent presence
/// report is not equivalent to absence.
bool validLocalAcademicPairingGeneration({
  required bool present,
  required String? generation,
}) {
  if (!present) return generation == null;
  return generation != null &&
      _pairingGeneration.matchAsPrefix(generation)?.end == generation.length;
}
