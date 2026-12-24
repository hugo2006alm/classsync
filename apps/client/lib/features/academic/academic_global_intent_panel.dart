import 'package:material_ui/material_ui.dart';

import '../../core/academic/manual_academic_workspace_controller.dart';
import '../../domain/academic/academic_snapshot.dart';
import '../../domain/academic/academic_user_intent.dart';

/// Internal review UI for global preferences. Scoped choices need their independently
/// verified source context; show their count rather than raw opaque identities.
class AcademicGlobalIntentPanel extends StatelessWidget {
  const AcademicGlobalIntentPanel({
    super.key,
    required this.state,
    required this.busy,
    required this.onSave,
    required this.onResolve,
    required this.onImport,
  });
  final ManualAcademicWorkspaceState state;
  final bool busy;
  final void Function(AcademicUserIntent intent, bool createOnly) onSave;
  final ValueChanged<AcademicUserIntent> onResolve;
  final ValueChanged<LegacyAcademicPreferenceCandidate> onImport;

  @override
  Widget build(BuildContext context) {
    final records = state.view!.checkpoint.snapshot.records
        .where((r) => r.kind == AcademicSnapshotKind.userIntent)
        .toList();
    final global = <String, List<AcademicUserIntent>>{};
    var scoped = 0, scopedConflicts = 0;
    for (final record in records) {
      final choices = record
          .valuesFor('intent')
          .map(AcademicUserIntent.fromJson)
          .toList();
      if (choices.isEmpty) continue;
      if (_isGlobal(choices.first.type)) {
        global[record.id] = choices;
      } else {
        scoped++;
        if (choices.length > 1) scopedConflicts++;
      }
    }
    final conflicts = global.values.where((v) => v.length > 1).length;
    final candidates = state.legacyPreferences;
    return ExpansionTile(
      title: Text(
        conflicts == 0
            ? 'Account choices'
            : 'Account choices · $conflicts to review',
      ),
      initiallyExpanded: conflicts > 0,
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      children: [
        const Text(
          'Preview · saved choices do not yet change source alerts or schedule notifications.',
        ),
        for (final source in ['portal', 'moodle'])
          _choiceTile(
            context,
            AcademicUserIntent.inherit(
              AcademicUserIntentType.academicUpdates,
              source,
            ),
            global[AcademicUserIntent.inherit(
                  AcademicUserIntentType.academicUpdates,
                  source,
                ).recordId] ??
                const [],
          ),
        for (final alternatives in global.values.where(
          (v) => v.first.type == AcademicUserIntentType.evaluationTypeReminder,
        ))
          _choiceTile(context, alternatives.first, alternatives),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: busy
                ? null
                : () => _editReminder(context, null, createOnly: true),
            icon: const Icon(Icons.add),
            label: const Text('Reminder default'),
          ),
        ),
        if (candidates.isNotEmpty) ...[
          const Divider(),
          Text(
            'Existing local choices',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const Text(
            'Import only choices you want to synchronize. Original local settings are kept.',
          ),
          for (final candidate in candidates)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(candidate.label),
              subtitle: Text(_value(candidate.intent)),
              trailing: TextButton(
                onPressed: busy
                    ? null
                    : () => _confirmImport(context, candidate),
                child: const Text('Import'),
              ),
            ),
        ],
        if (state.unsupportedPreferences > 0)
          Text(
            '${state.unsupportedPreferences} older local choices need separate review and have not been imported.',
          ),
        if (scoped > 0)
          Text(
            '$scoped source-specific choices preserved${scopedConflicts > 0 ? ' · $scopedConflicts need verified-source conflict review' : ''}. Open their verified source to review them in a future preview.',
          ),
      ],
    );
  }

  static bool _isGlobal(AcademicUserIntentType type) =>
      type == AcademicUserIntentType.academicUpdates ||
      type == AcademicUserIntentType.evaluationTypeReminder;
  static String _label(AcademicUserIntent intent) =>
      intent.type == AcademicUserIntentType.academicUpdates
      ? (intent.target == 'portal'
            ? 'Portal notice alerts'
            : 'Moodle announcement alerts')
      : '${intent.target} · default reminder';
  static String _value(AcademicUserIntent intent) {
    if (intent.mode == AcademicUserIntentMode.inherit) return 'Use default';
    if (intent.type == AcademicUserIntentType.academicUpdates) {
      return intent.value == true ? 'On' : 'Off';
    }
    return intent.value == null ? 'Off' : '${intent.value} min before';
  }

  Widget _choiceTile(
    BuildContext context,
    AcademicUserIntent identity,
    List<AcademicUserIntent> alternatives,
  ) {
    final conflict = alternatives.length > 1;
    final chosen = !conflict && alternatives.isNotEmpty
        ? alternatives.single
        : null;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(_label(identity)),
      subtitle: Text(
        conflict
            ? 'Different saved choices'
            : chosen == null
            ? 'Not configured'
            : _value(chosen),
      ),
      trailing: conflict
          ? TextButton(
              onPressed: busy ? null : () => _review(context, alternatives),
              child: const Text('Review'),
            )
          : identity.type == AcademicUserIntentType.academicUpdates
          ? PopupMenuButton<String>(
              tooltip: 'Change ${_label(identity)}',
              enabled: !busy,
              onSelected: (choice) => onSave(
                choice == 'default'
                    ? AcademicUserIntent.inherit(identity.type, identity.target)
                    : AcademicUserIntent.set(
                        identity.type,
                        identity.target,
                        choice == 'on',
                      ),
                false,
              ),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'on', child: Text('On')),
                PopupMenuItem(value: 'off', child: Text('Off')),
                PopupMenuItem(value: 'default', child: Text('Use default')),
              ],
            )
          : TextButton(
              onPressed: busy
                  ? null
                  : () => _editReminder(
                      context,
                      chosen ?? identity,
                      createOnly: false,
                    ),
              child: const Text('Edit'),
            ),
    );
  }

  Future<void> _editReminder(
    BuildContext context,
    AcademicUserIntent? previous, {
    required bool createOnly,
  }) async {
    final intent = await showDialog<AcademicUserIntent>(
      context: context,
      builder: (_) => _ReminderChoiceEditor(previous: previous),
    );
    if (context.mounted && intent != null) onSave(intent, createOnly);
  }

  Future<void> _confirmImport(
    BuildContext context,
    LegacyAcademicPreferenceCandidate candidate,
  ) async {
    final accept = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Import local choice?'),
        content: Text(
          '${candidate.label}: ${_value(candidate.intent)}. This saves an account choice without removing the existing local setting.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Import choice'),
          ),
        ],
      ),
    );
    if (context.mounted && accept == true) onImport(candidate);
  }

  Future<void> _review(
    BuildContext context,
    List<AcademicUserIntent> alternatives,
  ) async {
    int? selected;
    final chosen = await showDialog<AcademicUserIntent>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text('Review ${_label(alternatives.first)}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Choose one of the recorded values. No choice is selected automatically.',
                ),
                for (final entry in alternatives.indexed)
                  ChoiceChip(
                    label: Text(_value(entry.$2)),
                    selected: selected == entry.$1,
                    onSelected: (yes) =>
                        setState(() => selected = yes ? entry.$1 : null),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: selected == null
                  ? null
                  : () => Navigator.pop(context, alternatives[selected!]),
              child: const Text('Keep selected choice'),
            ),
          ],
        ),
      ),
    );
    if (context.mounted && chosen != null) onResolve(chosen);
  }
}

class _ReminderChoiceEditor extends StatefulWidget {
  const _ReminderChoiceEditor({required this.previous});
  final AcademicUserIntent? previous;
  @override
  State<_ReminderChoiceEditor> createState() => _ReminderChoiceEditorState();
}

class _ReminderChoiceEditorState extends State<_ReminderChoiceEditor> {
  late final _type = TextEditingController(text: widget.previous?.target ?? '');
  late final _minutes = TextEditingController(
    text: widget.previous?.value?.toString() ?? '',
  );
  late String _mode = widget.previous?.mode == AcademicUserIntentMode.inherit
      ? 'default'
      : widget.previous == null
      ? 'minutes'
      : widget.previous!.value == null
      ? 'off'
      : 'minutes';
  String? _error;
  @override
  void dispose() {
    _type.dispose();
    _minutes.dispose();
    super.dispose();
  }

  void _save() {
    final type = _type.text;
    final minutes = int.tryParse(_minutes.text.trim());
    try {
      if (_mode == 'minutes' &&
          (minutes == null || minutes < 0 || minutes > 525600)) {
        throw const FormatException();
      }
      final intent = _mode == 'default'
          ? AcademicUserIntent.inherit(
              AcademicUserIntentType.evaluationTypeReminder,
              type,
            )
          : AcademicUserIntent.set(
              AcademicUserIntentType.evaluationTypeReminder,
              type,
              _mode == 'off' ? null : minutes,
            );
      Navigator.pop(context, intent);
    } on FormatException {
      setState(
        () => _error =
            'Enter a valid evaluation type and reminder minutes (0–525600).',
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Evaluation reminder default'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _type,
            readOnly: widget.previous != null,
            decoration: const InputDecoration(labelText: 'Evaluation type'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _mode,
            decoration: const InputDecoration(labelText: 'Reminder'),
            items: const [
              DropdownMenuItem(value: 'minutes', child: Text('Minutes before')),
              DropdownMenuItem(value: 'off', child: Text('Off')),
              DropdownMenuItem(value: 'default', child: Text('Use default')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _mode = v);
            },
          ),
          if (_mode == 'minutes')
            TextField(
              controller: _minutes,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Minutes'),
            ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save choice')),
    ],
  );
}
