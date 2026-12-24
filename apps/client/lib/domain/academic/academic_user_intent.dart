import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'academic_hub_models.dart';

/// Explicitly authored intent only. An overlay does not contain a provider
/// record, cached evidence, lecture metadata, credentials or a notification ID.
enum AcademicUserIntentType {
  evaluationTypeReminder,
  academicUpdates,
  moodleCourseSubject,
  importedEvaluationReminder,
  lectureTitle,
  lectureDescription,
  lectureDeadline,
  lectureStatus,
}

enum AcademicUserIntentMode { set, inherit }

class AcademicUserIntent {
  const AcademicUserIntent._(this.type, this.target, this.mode, this.value);
  final AcademicUserIntentType type;
  final String target;
  final AcademicUserIntentMode mode;
  final Object? value;

  /// Singleton identity: the same field on the same verified target converges
  /// causally, even when two devices first create the overlay independently.
  String get recordId =>
      'intent-${sha256.convert(utf8.encode(jsonEncode([type.name, target])))}';

  factory AcademicUserIntent.set(
    AcademicUserIntentType type,
    String target,
    Object? value,
  ) => AcademicUserIntent._validated(
    type,
    _normalizeTarget(type, target),
    AcademicUserIntentMode.set,
    value,
  );
  factory AcademicUserIntent.inherit(
    AcademicUserIntentType type,
    String target,
  ) => AcademicUserIntent._validated(
    type,
    _normalizeTarget(type, target),
    AcademicUserIntentMode.inherit,
    null,
  );

  factory AcademicUserIntent.fromJson(Map<String, Object?> json) {
    if (json.length != 4 ||
        !const {'type', 'target', 'mode', 'value'}.every(json.containsKey)) {
      throw const FormatException(
        'Unknown or incomplete academic user intent.',
      );
    }
    final type = AcademicUserIntentType.values
        .where((t) => t.name == json['type'])
        .firstOrNull;
    final mode = AcademicUserIntentMode.values
        .where((m) => m.name == json['mode'])
        .firstOrNull;
    final target = json['target'];
    if (type == null ||
        mode == null ||
        target is! String ||
        _normalizeTarget(type, target) != target) {
      throw const FormatException('Invalid academic user intent identity.');
    }
    return AcademicUserIntent._validated(type, target, mode, json['value']);
  }

  factory AcademicUserIntent._validated(
    AcademicUserIntentType type,
    String target,
    AcademicUserIntentMode mode,
    Object? value,
  ) {
    if (mode == AcademicUserIntentMode.inherit) {
      if (value != null) {
        throw const FormatException(
          'Inherited intent cannot contain an override.',
        );
      }
    } else {
      switch (type) {
        case AcademicUserIntentType.evaluationTypeReminder:
        case AcademicUserIntentType.importedEvaluationReminder:
          if (value != null && (value is! int || value < 0 || value > 525600)) {
            throw const FormatException('Invalid academic reminder choice.');
          }
        case AcademicUserIntentType.academicUpdates:
          if (value is! bool) {
            throw const FormatException('Invalid update preference.');
          }
        case AcademicUserIntentType.moodleCourseSubject:
          if (value != null) _text(value, 500);
        case AcademicUserIntentType.lectureTitle:
          _text(value, 300);
        case AcademicUserIntentType.lectureDescription:
          _text(value, 4000, allowEmpty: true);
        case AcademicUserIntentType.lectureDeadline:
          if (value != null) {
            final date = value is String && value.length <= 30
                ? DateTime.tryParse(value)
                : null;
            if (date == null ||
                !date.isUtc ||
                date.toIso8601String() != value) {
              throw const FormatException('Invalid academic task deadline.');
            }
          }
        case AcademicUserIntentType.lectureStatus:
          if (!const {'pending', 'completed', 'dismissed'}.contains(value)) {
            throw const FormatException('Invalid academic task status.');
          }
      }
    }
    return AcademicUserIntent._(type, target, mode, value);
  }

  Map<String, Object?> toJson() => {
    'type': type.name,
    'target': target,
    'mode': mode.name,
    'value': value,
  };

  static String _normalizeTarget(AcademicUserIntentType type, String target) {
    switch (type) {
      case AcademicUserIntentType.evaluationTypeReminder:
        final normalized = SubjectMapper.normalize(target);
        return _text(normalized, 100);
      case AcademicUserIntentType.academicUpdates:
        return switch (target) {
          'portal' || 'portalNotification' => 'portal',
          'moodle' || 'moodleAnnouncement' => 'moodle',
          _ => throw const FormatException('Unknown academic update provider.'),
        };
      default:
        if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(target)) {
          throw const FormatException('Invalid opaque academic target.');
        }
        return target;
    }
  }

  static String _text(Object? value, int limit, {bool allowEmpty = false}) {
    if (value is! String ||
        value.length > limit ||
        (!allowEmpty && value.trim().isEmpty) ||
        value.contains('\u0000')) {
      throw const FormatException('Invalid academic user intent value.');
    }
    return value;
  }
}

/// A local target handle binds the opaque digest to its source domain and
/// account key. It is not serialized and is not itself proof of a remote
/// enrolment: create it only from an independently verified local identity.
class AcademicScopedTarget {
  const AcademicScopedTarget._(
    this.digest,
    this._account,
    this._keyFingerprint,
    this._domain,
  );
  final String digest;
  final String _account, _keyFingerprint, _domain;

  bool authorizes(AcademicUserIntent intent, String accountId, List<int> key) {
    final type = intent.type;
    final allowed = switch (_domain) {
      'moodle-course' => type == AcademicUserIntentType.moodleCourseSubject,
      'moodle-assignment' || 'portal-evaluation' =>
        type == AcademicUserIntentType.importedEvaluationReminder,
      'lecture-task' => const {
        AcademicUserIntentType.lectureTitle,
        AcademicUserIntentType.lectureDescription,
        AcademicUserIntentType.lectureDeadline,
        AcademicUserIntentType.lectureStatus,
      }.contains(type),
      _ => false,
    };
    return allowed &&
        digest == intent.target &&
        _account == accountId &&
        key.length == 32 &&
        sha256.convert(key).toString() == _keyFingerprint;
  }
}

/// Generate opaque, account-keyed identities only from verified local provider
/// identities. The caller must obtain the provider account from its current
/// authenticated API response (never a display name or cached guess). A
/// receiving device recomputes the identity from its own verified evidence,
/// rather than accepting a remote overlay as proof of provider enrolment.
class AcademicOverlayIdentity {
  AcademicOverlayIdentity({required String accountId, required List<int> key})
    : _accountId = AcademicUserIntent._text(accountId, 128),
      _key = List.unmodifiable(key) {
    if (key.length != 32 || key.any((b) => b < 0 || b > 255)) {
      throw const FormatException('Invalid opaque target key.');
    }
  }
  final String _accountId;
  final List<int> _key;
  bool matchesAccount(String accountId) => _accountId == accountId;

  AcademicScopedTarget moodleCourse({
    required Uri site,
    required String verifiedUserId,
    required String courseId,
  }) => _target('moodle-course', [
    _site(site),
    _positiveId(verifiedUserId),
    _positiveId(courseId),
  ]);
  AcademicScopedTarget moodleAssignment({
    required Uri site,
    required String verifiedUserId,
    required String courseId,
    required String assignmentId,
  }) => _target('moodle-assignment', [
    _site(site),
    _positiveId(verifiedUserId),
    _positiveId(courseId),
    _positiveId(assignmentId),
  ]);
  AcademicScopedTarget portalEvaluation({
    required Uri site,
    required String verifiedUserId,
    required String edition,
    required String season,
    required String externalId,
  }) => _target('portal-evaluation', [
    _site(site),
    AcademicUserIntent._text(verifiedUserId, 128),
    AcademicUserIntent._text(edition, 500),
    AcademicUserIntent._text(season, 100),
    AcademicUserIntent._text(externalId, 500),
  ]);
  AcademicScopedTarget lectureTask({
    required String sourceLectureId,
    required String taskId,
  }) => _target('lecture-task', [
    AcademicUserIntent._text(sourceLectureId, 500),
    AcademicUserIntent._text(taskId, 500),
  ]);

  AcademicScopedTarget _target(String domain, List<String> fields) =>
      AcademicScopedTarget._(
        Hmac(sha256, _key)
            .convert(
              utf8.encode(
                jsonEncode([
                  'ClassSync academic user intent target v1',
                  _accountId,
                  domain,
                  ...fields,
                ]),
              ),
            )
            .toString(),
        _accountId,
        sha256.convert(_key).toString(),
        domain,
      );

  static String _positiveId(String value) {
    if (value.length > 32 || !RegExp(r'^[1-9][0-9]*$').hasMatch(value)) {
      throw const FormatException('Unverified Moodle resource identity.');
    }
    return value;
  }

  static String _site(Uri value) {
    if (value.scheme != 'https' ||
        value.host.isEmpty ||
        value.userInfo.isNotEmpty ||
        value.hasQuery ||
        value.hasFragment ||
        value.pathSegments.any((v) => v == '.' || v == '..')) {
      throw const FormatException('Invalid academic provider origin.');
    }
    return value.toString().replaceFirst(RegExp(r'/+$'), '');
  }
}
