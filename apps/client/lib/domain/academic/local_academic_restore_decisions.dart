import 'local_academic_backup_payload.dart';
import 'local_academic_restore_comparison.dart';

typedef LocalAcademicRestoreIdentity = (LocalAcademicRestoreKind, String);

/// An ephemeral marker for a caller's supplied workspace scope. This is not a
/// persisted owner ID, an authentication credential, a durable lock or proof
/// of ownership. A real caller must establish/recheck the actual unpaired
/// local workspace under its write guard; this marker alone authorizes nothing.
final class LocalAcademicRestoreScopeMarker {}

/// A supplied, previously inspected target boundary, not a database reader or
/// a security authority. IDs are exact candidates already verified by the
/// caller for this workspace. Fresh local-only workspaces may have none.
///
/// The later guarded caller must establish ownership/eligibility, inspect all
/// destination collision namespaces (including excluded rows), and determine
/// actual capacity. The addition slot count is a count constraint only, not a
/// storage/byte-capacity promise. The domain model does not establish any of
/// those facts or acquire a lock.
final class LocalAcademicRestoreBoundary {
  LocalAcademicRestoreBoundary({
    required this.scope,
    required this.eligibleLocalWorkspace,
    required Set<String> verifiedSubjectIds,
    required Set<LocalAcademicRestoreIdentity> blockedIdentities,
    required this.availableAdditionSlots,
  }) : verifiedSubjectIds = _checkedSubjectIds(verifiedSubjectIds),
       blockedIdentities = _checkedBlockedIdentities(blockedIdentities) {
    if (availableAdditionSlots < 0) {
      throw const FormatException('Invalid supplied restore capacity.');
    }
  }

  final LocalAcademicRestoreScopeMarker scope;
  final bool eligibleLocalWorkspace;
  final Set<String> verifiedSubjectIds;
  final Set<LocalAcademicRestoreIdentity> blockedIdentities;
  final int availableAdditionSlots;
}

/// These are explicit review choices, not operations to execute.
enum LocalAcademicRestoreChoiceKind {
  retainTarget,
  useIncoming,
  addIncoming,
  skipIncoming,
}

/// A consciously chosen subject disposition. The optional target ID is never
/// inferred from an incoming hint, subject name or portable origin. An empty
/// target catalog still permits an explicitly unlinked manual record.
final class LocalAcademicRestoreSubjectChoice {
  const LocalAcademicRestoreSubjectChoice.leaveUnlinked() : targetId = null;
  const LocalAcademicRestoreSubjectChoice.chooseTarget(String id)
    : targetId = id;

  final String? targetId;
}

/// A proposed per-identity choice. A subject choice is required only when
/// selecting an incoming evaluation or grade; a local task carries no subject
/// identity. Retain/skip decisions cannot change the subject association.
final class LocalAcademicRestoreChoice {
  const LocalAcademicRestoreChoice({
    required this.kind,
    required this.id,
    required this.choice,
    this.subject,
  });

  final LocalAcademicRestoreKind kind;
  final String id;
  final LocalAcademicRestoreChoiceKind choice;
  final LocalAcademicRestoreSubjectChoice? subject;

  LocalAcademicRestoreIdentity get identity => (kind, id);
}

/// Pure validation of explicit choices against already supplied reviewed and
/// rechecked snapshots. This is a descriptive confirmation result, **not** a
/// write permit, apply plan, backup format, or restore executor. It retains
/// only the choices/identities and counts; no user-entered values/hints,
/// payloads, boundary, scope marker or catalog are retained.
///
/// The future real flow must independently establish durable ownership and
/// local-only admission, re-read guarded state and all collision namespaces,
/// resolve target subject identity and compare the actual reviewed context,
/// check storage/byte capacity, and commit transactionally. Reuse of a result
/// cannot authorize a subsequent restore or bypass those checks.
final class LocalAcademicRestoreReviewedChoices {
  LocalAcademicRestoreReviewedChoices._({
    required List<LocalAcademicRestoreChoice> choices,
    required this.unchangedRecords,
    required this.targetOnlyRecords,
  }) : choices = List.unmodifiable(choices);

  /// Stable kind/ID order. Unchanged and target-only records never receive a
  /// choice or an implied deletion. Explicit retain/skip remain choices.
  final List<LocalAcademicRestoreChoice> choices;
  final int unchangedRecords;
  final int targetOnlyRecords;

  int count(LocalAcademicRestoreChoiceKind choice) =>
      choices.where((item) => item.choice == choice).length;

  /// Reuse the same pure reviewed/current check before showing choices or
  /// continuing a review. It does not validate any choices, acquire a lock,
  /// establish ownership or authorize a write; the caller must still inspect
  /// the real context independently before any later restore operation.
  static void requireCurrentReview({
    required LocalAcademicBackupPayload reviewedTarget,
    required LocalAcademicBackupPayload reviewedIncoming,
    required LocalAcademicRestoreBoundary reviewedBoundary,
    required LocalAcademicBackupPayload recheckedTarget,
    required LocalAcademicBackupPayload recheckedIncoming,
    required LocalAcademicRestoreBoundary recheckedBoundary,
  }) {
    _requireSameBoundary(reviewedBoundary, recheckedBoundary);
    // Compare actual typed values, not just the classification: two different
    // targets could have the very same conflict status.
    if (!_samePayload(reviewedTarget, recheckedTarget) ||
        !_samePayload(reviewedIncoming, recheckedIncoming)) {
      throw const FormatException('Local restore review is stale.');
    }
  }

  factory LocalAcademicRestoreReviewedChoices.validate({
    required LocalAcademicBackupPayload reviewedTarget,
    required LocalAcademicBackupPayload reviewedIncoming,
    required LocalAcademicRestoreBoundary reviewedBoundary,
    required LocalAcademicBackupPayload recheckedTarget,
    required LocalAcademicBackupPayload recheckedIncoming,
    required LocalAcademicRestoreBoundary recheckedBoundary,
    required Iterable<LocalAcademicRestoreChoice> proposedChoices,
  }) {
    requireCurrentReview(
      reviewedTarget: reviewedTarget,
      reviewedIncoming: reviewedIncoming,
      reviewedBoundary: reviewedBoundary,
      recheckedTarget: recheckedTarget,
      recheckedIncoming: recheckedIncoming,
      recheckedBoundary: recheckedBoundary,
    );

    final comparison = LocalAcademicRestoreComparison.compare(
      target: recheckedTarget,
      incoming: recheckedIncoming,
    );
    final byIdentity =
        <LocalAcademicRestoreIdentity, LocalAcademicRestoreChoice>{};
    for (final choice in proposedChoices) {
      if (byIdentity.length >= LocalAcademicBackupPayload.maxRecords ||
          byIdentity.containsKey(choice.identity)) {
        throw const FormatException('Duplicate or excessive restore choices.');
      }
      byIdentity[choice.identity] = choice;
    }

    final ordered = <LocalAcademicRestoreChoice>[];
    var additions = 0;
    for (final entry in comparison.entries) {
      final identity = (entry.kind, entry.id);
      final choice = byIdentity.remove(identity);
      switch (entry.status) {
        case LocalAcademicRestoreStatus.unchanged:
        case LocalAcademicRestoreStatus.targetOnly:
          if (choice != null) {
            throw const FormatException('Restore record must be preserved.');
          }
          continue;
        case LocalAcademicRestoreStatus.conflict:
          if (choice == null ||
              (choice.choice != LocalAcademicRestoreChoiceKind.retainTarget &&
                  choice.choice !=
                      LocalAcademicRestoreChoiceKind.useIncoming)) {
            throw const FormatException('Explicit conflict choice required.');
          }
        case LocalAcademicRestoreStatus.incomingOnly:
          if (choice == null ||
              (choice.choice != LocalAcademicRestoreChoiceKind.addIncoming &&
                  choice.choice !=
                      LocalAcademicRestoreChoiceKind.skipIncoming)) {
            throw const FormatException('Explicit incoming choice required.');
          }
      }

      _validateSubjectAndCollision(choice, recheckedBoundary);
      if (choice.choice == LocalAcademicRestoreChoiceKind.addIncoming) {
        additions++;
      }
      ordered.add(choice);
    }
    if (byIdentity.isNotEmpty) {
      throw const FormatException('Unknown restore choice identity.');
    }
    if (additions > recheckedBoundary.availableAdditionSlots) {
      throw const FormatException('Insufficient supplied restore capacity.');
    }
    return LocalAcademicRestoreReviewedChoices._(
      choices: ordered,
      unchangedRecords: comparison.count(
        status: LocalAcademicRestoreStatus.unchanged,
      ),
      targetOnlyRecords: comparison.count(
        status: LocalAcademicRestoreStatus.targetOnly,
      ),
    );
  }
}

Set<String> _checkedSubjectIds(Set<String> supplied) {
  // Bound this review's candidate list without silently dropping choices or
  // treating the portable record count as a workspace storage quota.
  if (supplied.length > LocalAcademicBackupPayload.maxRecords ||
      supplied.any((id) => !_validReference(id, 500))) {
    throw const FormatException('Invalid supplied restore subject catalog.');
  }
  return Set.unmodifiable(supplied);
}

Set<LocalAcademicRestoreIdentity> _checkedBlockedIdentities(
  Set<LocalAcademicRestoreIdentity> supplied,
) {
  if (supplied.length > LocalAcademicBackupPayload.maxRecords * 2 ||
      supplied.any((identity) => !_validReference(identity.$2, 128))) {
    throw const FormatException('Invalid supplied restore collision scope.');
  }
  return Set.unmodifiable(supplied);
}

bool _validReference(String id, int maxLength) {
  if (id.isEmpty ||
      id.length > maxLength ||
      id != id.trim() ||
      id.contains('\u0000')) {
    return false;
  }
  // Reject malformed UTF-16 rather than allow an ambiguous displayed ID.
  for (var index = 0; index < id.length; index++) {
    final unit = id.codeUnitAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (++index >= id.length) return false;
      final next = id.codeUnitAt(index);
      if (next < 0xdc00 || next > 0xdfff) return false;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      return false;
    }
  }
  return true;
}

bool _sameSet<T>(Set<T> left, Set<T> right) =>
    left.length == right.length && left.containsAll(right);

void _requireSameBoundary(
  LocalAcademicRestoreBoundary reviewed,
  LocalAcademicRestoreBoundary current,
) {
  if (!reviewed.eligibleLocalWorkspace ||
      !current.eligibleLocalWorkspace ||
      !identical(reviewed.scope, current.scope)) {
    throw const FormatException('Local restore workspace is not eligible.');
  }
  if (!_sameSet(reviewed.verifiedSubjectIds, current.verifiedSubjectIds) ||
      !_sameSet(reviewed.blockedIdentities, current.blockedIdentities) ||
      reviewed.availableAdditionSlots != current.availableAdditionSlots) {
    throw const FormatException('Local restore target boundary changed.');
  }
}

bool _samePayload(
  LocalAcademicBackupPayload reviewed,
  LocalAcademicBackupPayload current,
) {
  final difference = LocalAcademicRestoreComparison.compare(
    target: reviewed,
    incoming: current,
  );
  return difference.entries.every(
    (entry) => entry.status == LocalAcademicRestoreStatus.unchanged,
  );
}

void _validateSubjectAndCollision(
  LocalAcademicRestoreChoice choice,
  LocalAcademicRestoreBoundary boundary,
) {
  final selectsIncoming =
      choice.choice == LocalAcademicRestoreChoiceKind.addIncoming ||
      choice.choice == LocalAcademicRestoreChoiceKind.useIncoming;
  if (!selectsIncoming) {
    if (choice.subject != null) {
      throw const FormatException(
        'Preserved or skipped subject cannot change.',
      );
    }
    return;
  }
  if (boundary.blockedIdentities.contains(choice.identity)) {
    throw const FormatException('Restore destination identity is blocked.');
  }
  if (choice.kind == LocalAcademicRestoreKind.task) {
    if (choice.subject != null) {
      throw const FormatException(
        'Local task has no portable subject identity.',
      );
    }
    return;
  }
  final subject = choice.subject;
  if (subject == null ||
      (subject.targetId != null &&
          !boundary.verifiedSubjectIds.contains(subject.targetId))) {
    throw const FormatException('Explicit verified subject choice required.');
  }
}
