import '../../core/database/classsync_database.dart';

/// The label and click share the same persisted snapshot. This platform-free
/// piece is also the boundary used by the desktop tray's actual callback.
final class DesktopAutomationMenuAction {
  DesktopAutomationMenuAction._(this._database, this._intent, this._refresh);

  final ClassSyncDatabase _database;
  final DesktopAutomationIntent? _intent;
  final Future<void> Function() _refresh;

  static Future<DesktopAutomationMenuAction> load(
    ClassSyncDatabase database,
    Future<void> Function() refresh,
  ) async {
    DesktopAutomationIntent? intent;
    try {
      intent = await database.readDesktopAutomationIntent();
    } catch (_) {
      // An unavailable or malformed persisted setting is not a default.
    }
    return DesktopAutomationMenuAction._(database, intent, refresh);
  }

  bool get enabled => _intent != null;
  String get label => switch (_intent?.automaticSync) {
    true => 'Pause automation',
    false => 'Resume automation',
    null => 'Automation unavailable',
  };

  Future<bool> invoke() async {
    final intent = _intent;
    if (intent == null) return false;
    try {
      return await _database.applyDesktopAutomationIntent(intent);
    } catch (_) {
      // A refused/unavailable write must not trigger any other action.
      return false;
    } finally {
      // Refresh even after a stale refusal (which emits no settings update).
      try {
        await _refresh();
      } catch (_) {
        // The tray may be closing or the database still unavailable; the
        // consumed action cannot be replayed and the next rebuild can retry.
      }
    }
  }
}
