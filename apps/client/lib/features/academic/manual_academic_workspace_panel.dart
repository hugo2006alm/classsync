import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../../core/academic/manual_academic_workspace_controller.dart';
import '../../domain/academic/academic_models.dart';
import '../../domain/academic/academic_snapshot.dart';
import 'academic_global_intent_panel.dart';

typedef _Groups = Map<String, Map<String, Object?>>;

/// Prepare, edits, conflict resolution and network sync require explicit
/// actions. Only an injected synthetic reminder fixture can reconcile local
/// effects on mount/resume/preferences changes. The default gate never mounts.
class ManualAcademicWorkspacePanel extends StatefulWidget {
  const ManualAcademicWorkspacePanel({
    super.key,
    required this.controller,
    this.subjects = const [],
    this.notificationsEnabled,
  });
  final ManualAcademicWorkspaceController controller;
  final List<AcademicSubject> subjects;
  final bool? notificationsEnabled;
  @override
  State<ManualAcademicWorkspacePanel> createState() => _PanelState();
}

class _PanelState extends State<ManualAcademicWorkspacePanel>
    with WidgetsBindingObserver {
  ManualAcademicWorkspaceState? _state;
  bool _busy = false, _failed = false, _refreshPending = false;
  int _epoch = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _run(_openWorkspace);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<ManualAcademicWorkspaceState> _openWorkspace() async {
    final controller = widget.controller;
    final state = await controller.load();
    if (!mounted ||
        controller != widget.controller ||
        state.reminderStatus ==
            ManualAcademicPreviewReminderStatus.unavailable) {
      return state;
    }
    return controller.reconcileLocalReminders(state);
  }

  void _refreshLocalEffects() {
    if (_busy) {
      _refreshPending = true;
      return;
    }
    // A previous command may have committed data before failing. The UI
    // intentionally clears stale state on error, so reload locally instead
    // of requiring that stale state as proof of reminder eligibility.
    if (_failed) {
      unawaited(_run(_openWorkspace));
      return;
    }
    final status = _state?.reminderStatus;
    if (status == null ||
        status == ManualAcademicPreviewReminderStatus.unavailable) {
      return;
    }
    unawaited(_run(_openWorkspace));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshLocalEffects();
  }

  @override
  void didUpdateWidget(ManualAcademicWorkspacePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _epoch++;
      _state = null;
      _busy = false;
      _refreshPending = false;
      _run(_openWorkspace);
    } else if (oldWidget.notificationsEnabled != widget.notificationsEnabled) {
      _refreshLocalEffects();
    }
  }

  Future<void> _run(
    Future<ManualAcademicWorkspaceState> Function() action,
  ) async {
    if (_busy) return;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final result = await action();
      if (mounted && epoch == _epoch) setState(() => _state = result);
    } catch (_) {
      // Clear stale values and never show account credentials or exception data.
      if (mounted && epoch == _epoch) {
        setState(() {
          _state = null;
          _failed = true;
        });
      }
    } finally {
      if (mounted && epoch == _epoch) {
        setState(() => _busy = false);
        if (_refreshPending) {
          _refreshPending = false;
          _refreshLocalEffects();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Manual academic records',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          if (_busy) const LinearProgressIndicator(),
          if (_failed) ...[
            const Text(
              'Could not open or update this workspace. Local records were kept. Reopen to check the latest saved state.',
            ),
            TextButton(
              onPressed: _busy ? null : () => _run(_openWorkspace),
              child: const Text('Reopen workspace'),
            ),
          ] else if (_state == null)
            const Text('Opening local records…')
          else
            ..._body(_state!),
        ],
      ),
    ),
  );
  List<Widget> _body(ManualAcademicWorkspaceState state) {
    switch (state.status) {
      case ManualAcademicWorkspaceStatus.unpaired:
        return [
          const Text('Pair a device in Settings to use this preview.'),
          TextButton(
            onPressed: _busy ? null : () => _run(_openWorkspace),
            child: const Text('Check pairing'),
          ),
        ];
      case ManualAcademicWorkspaceStatus.needsPreparation:
        return [
          const Text(
            'Prepare existing manual evaluations and grades. This step keeps your records on this device.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(
              onPressed: _busy
                  ? null
                  : () => _run(() => widget.controller.prepare(state)),
              child: const Text('Prepare local records'),
            ),
          ),
        ];
      case ManualAcademicWorkspaceStatus.needsMigrationReview:
        return [
          const Text(
            'These local records need review before sync. No records have been deleted or uploaded by preparation.',
          ),
          for (final issue in state.migrationIssues)
            ListTile(
              dense: true,
              leading: const Icon(Icons.info_outline),
              title: Text(issue.label),
              subtitle: Text(issue.kindLabel),
            ),
          const Text(
            'Keep the original records and review the unsupported fields before retrying. Do not remove them just to continue.',
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => _run(() => widget.controller.prepare(state)),
            child: const Text('Check again'),
          ),
        ];
      case ManualAcademicWorkspaceStatus.needsWriterRecovery:
        return [
          Text(
            'Review restored copy',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text(
            'The restored copy contains ${state.view!.checkpoint.snapshot.records.length} saved records and choices. Adopt a fresh local writer before editing or syncing. Existing records and history are kept.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(
              onPressed: _busy
                  ? null
                  : () => _run(
                      () => widget.controller.completeWriterRecovery(state),
                    ),
              child: const Text('Adopt restored copy'),
            ),
          ),
        ];
      case ManualAcademicWorkspaceStatus.ready:
        final view = state.view!;
        final records = view.checkpoint.snapshot.records
            .where(
              (r) =>
                  r.kind != AcademicSnapshotKind.userIntent &&
                  r.resolvedGroups != null,
            )
            .toList();
        return [
          AcademicGlobalIntentPanel(
            state: state,
            busy: _busy,
            onSave: (intent, createOnly) => _run(
              () => widget.controller.saveGlobalIntent(
                expected: state,
                intent: intent,
                createOnly: createOnly,
              ),
            ),
            onResolve: (selected) => _run(
              () => widget.controller.resolveGlobalIntent(
                expected: state,
                selected: selected,
              ),
            ),
            onImport: (candidate) => _run(
              () => widget.controller.importLegacyPreference(
                expected: state,
                candidate: candidate,
              ),
            ),
          ),
          Text(
            state.pending
                ? 'Saved on this device · changes pending'
                : 'Saved on this device',
          ),
          if (!state.canSync) const Text('Local preview · Sync unavailable'),
          if (state.reminderStatus ==
              ManualAcademicPreviewReminderStatus.checked)
            const Text('Local reminder requests checked'),
          if (state.reminderStatus ==
              ManualAcademicPreviewReminderStatus.needsCheck)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('Records saved · Reminder check pending'),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _run(
                          () =>
                              widget.controller.reconcileLocalReminders(state),
                        ),
                  child: const Text('Check reminders'),
                ),
              ],
            ),
          if (view.conflicts.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '${view.conflicts.length} ${view.conflicts.length == 1 ? 'record needs' : 'records need'} review',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const Text(
              'Unresolved values are not counted in grades or shown as scheduled evaluations.',
            ),
            for (final conflict in view.conflicts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.warning_amber_rounded),
                title: Text(_title(conflict)),
                subtitle: Text(
                  conflict.isDeleted
                      ? 'Deleted on another device'
                      : 'Different edits on your devices',
                ),
                trailing: TextButton(
                  onPressed: _busy ? null : () => _review(state, conflict),
                  child: const Text('Review'),
                ),
              ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton.tonalIcon(
                onPressed: _busy
                    ? null
                    : () => _edit(state, AcademicSnapshotKind.manualEvaluation),
                icon: const Icon(Icons.add),
                label: const Text('Evaluation'),
              ),
              FilledButton.tonalIcon(
                onPressed: _busy
                    ? null
                    : () => _edit(state, AcademicSnapshotKind.manualGrade),
                icon: const Icon(Icons.add),
                label: const Text('Grade'),
              ),
              if (state.canSync)
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _run(() => widget.controller.syncNow(state)),
                  icon: const Icon(Icons.sync),
                  label: const Text('Sync now'),
                ),
            ],
          ),
          if (records.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Manage ${records.length} saved manual records'),
              children: [
                for (final record in records)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(_title(record)),
                    subtitle: Text(
                      record.resolvedGroups!['subject']!['subjectName']
                          as String,
                    ),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'Manage ${_title(record)}',
                      enabled: !_busy,
                      onSelected: (choice) async {
                        if (choice == 'edit') {
                          await _edit(state, record.kind, record: record);
                        } else {
                          await _remove(state, record);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
              ],
            ),
          const Text(
            'Preview · reminder choices are saved, but scheduling is not active.',
          ),
        ];
    }
  }

  Future<void> _edit(
    ManualAcademicWorkspaceState state,
    AcademicSnapshotKind kind, {
    AcademicSnapshotRecord? record,
    _Groups? restore,
  }) async {
    final groups = await showDialog<_Groups>(
      context: context,
      builder: (_) => _Editor(
        kind: kind,
        initial: restore ?? record?.resolvedGroups ?? const {},
        subjects: widget.subjects,
        restoring: restore != null,
      ),
    );
    if (!mounted || groups == null) return;
    if (restore != null) {
      await _run(
        () => widget.controller.restoreDeleted(
          expected: state,
          kind: kind,
          id: record!.id,
          groups: groups,
        ),
      );
    } else {
      await _run(
        () => widget.controller.save(
          expected: state,
          kind: kind,
          id: record?.id,
          groups: groups,
        ),
      );
    }
  }

  Future<void> _remove(
    ManualAcademicWorkspaceState state,
    AcademicSnapshotRecord record,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete manual record?'),
        content: Text(
          '${_title(record)} will be removed on paired devices after synchronization. Official records are unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete record'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _run(
        () => widget.controller.remove(
          expected: state,
          kind: record.kind,
          id: record.id,
        ),
      );
    }
  }

  Future<void> _review(
    ManualAcademicWorkspaceState state,
    AcademicSnapshotRecord conflict,
  ) async {
    final decision = await showDialog<_ConflictDecision>(
      context: context,
      builder: (_) => _ConflictReview(record: conflict),
    );
    if (!mounted || decision == null) return;
    if (decision.keepDeleted) {
      await _run(
        () => widget.controller.keepDeleted(
          expected: state,
          kind: conflict.kind,
          id: conflict.id,
        ),
      );
    } else if (conflict.isDeleted) {
      await _edit(
        state,
        conflict.kind,
        record: conflict,
        restore: decision.groups,
      );
    } else {
      await _run(
        () => widget.controller.resolve(
          expected: state,
          kind: conflict.kind,
          id: conflict.id,
          selections: decision.groups,
        ),
      );
    }
  }
}

String _title(AcademicSnapshotRecord record) {
  final key = record.kind == AcademicSnapshotKind.manualGrade
      ? 'name'
      : 'title';
  final titles = record.valuesFor('label').map((v) => v[key] as String).toSet();
  return titles.isEmpty
      ? (record.kind == AcademicSnapshotKind.manualGrade
            ? 'Manual grade'
            : 'Manual evaluation')
      : titles.join(' / ');
}

String _describe(Map<String, Object?> value) {
  if (value.containsKey('subjectName')) {
    final id = value['subjectId'];
    return id == null
        ? "${value['subjectName']} · unlinked"
        : "${value['subjectName']} · saved subject ($id)";
  }
  if (value.containsKey('title')) return "${value['title']} · ${value['type']}";
  if (value.containsKey('name')) {
    return [
      value['name'] as String,
      if (value['assessmentLabel'] != null) value['assessmentLabel'] as String,
      if (value['academicYear'] != null) value['academicYear'] as String,
    ].join(' · ');
  }
  if (value.containsKey('start')) {
    String at(Object? raw) => raw == null
        ? 'Not set'
        : DateFormat(
            'yyyy-MM-dd HH:mm:ss.SSS',
          ).format(DateTime.parse(raw as String).toLocal());
    return 'Start: ${at(value['start'])}\nEnd: ${at(value['end'])}\nLocation: ${value['location'] ?? 'Not set'}';
  }
  if (value.containsKey('minutes')) {
    return value['minutes'] == null
        ? 'Reminder off'
        : "${value['minutes']} minutes before";
  }
  final weight = value['weight'] as num?;
  return 'Mark: ${value['value'] ?? 'Not set'}/20\nWeight: ${weight == null ? 'Not set' : '${weight * 100}%'}\nMinimum: ${value['minimum'] ?? 'Not set'}';
}

class _ConflictDecision {
  const _ConflictDecision(this.groups, {this.keepDeleted = false});
  final _Groups groups;
  final bool keepDeleted;
}

class _ConflictReview extends StatefulWidget {
  const _ConflictReview({required this.record});
  final AcademicSnapshotRecord record;
  @override
  State<_ConflictReview> createState() => _ConflictReviewState();
}

class _ConflictReviewState extends State<_ConflictReview> {
  final Map<String, int> _selected = {};
  bool _confirmedDeletion = false;
  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final groups = record.conflictingGroups.toList()..sort();
    final ready = _selected.length == groups.length;
    return AlertDialog(
      title: Text(
        record.isDeleted ? 'Review deletion' : 'Choose saved changes',
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_title(record)),
              Text(
                record.isDeleted
                    ? 'This record was deleted and edited independently. Restoring creates a new manual record.'
                    : 'Choose a saved version for every conflicting group. Other unchanged fields are kept.',
              ),
              for (final group in groups) ...[
                const SizedBox(height: 16),
                Text(switch (group) {
                  'mark' => 'Grade, weight and minimum',
                  'label' => 'Title and type',
                  'subject' => 'Subject',
                  'schedule' => 'Date, time and location',
                  'reminder' => 'Reminder',
                  _ => group,
                }, style: Theme.of(context).textTheme.titleSmall),
                for (final entry in record.valuesFor(group).indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: ChoiceChip(
                      label: Text(
                        'Version ${entry.$1 + 1}\n${_describe(entry.$2)}',
                      ),
                      selected: _selected[group] == entry.$1,
                      onSelected: (selected) => setState(() {
                        if (selected) {
                          _selected[group] = entry.$1;
                          _confirmedDeletion = false;
                        } else {
                          _selected.remove(group);
                        }
                      }),
                    ),
                  ),
              ],
              if (record.isDeleted)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Keep deleted and discard conflicting edits',
                  ),
                  value: _confirmedDeletion,
                  onChanged: (value) => setState(() {
                    _confirmedDeletion = value == true;
                    if (_confirmedDeletion) _selected.clear();
                  }),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (record.isDeleted)
          TextButton(
            onPressed: _confirmedDeletion
                ? () => Navigator.pop(
                    context,
                    const _ConflictDecision({}, keepDeleted: true),
                  )
                : null,
            child: const Text('Keep deleted'),
          ),
        FilledButton(
          onPressed: ready && !_confirmedDeletion
              ? () => Navigator.pop(
                  context,
                  _ConflictDecision({
                    for (final entry in _selected.entries)
                      entry.key: record.valuesFor(entry.key)[entry.value],
                  }),
                )
              : null,
          child: Text(
            record.isDeleted ? 'Restore as new' : 'Keep selected changes',
          ),
        ),
      ],
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor({
    required this.kind,
    required this.initial,
    required this.subjects,
    required this.restoring,
  });
  final AcademicSnapshotKind kind;
  final _Groups initial;
  final List<AcademicSubject> subjects;
  final bool restoring;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  final _form = GlobalKey<FormState>();
  final _fields = <String, TextEditingController>{};
  final _format = DateFormat('yyyy-MM-dd HH:mm');
  String? _subjectId, _subjectName, _error;
  bool get _grade => widget.kind == AcademicSnapshotKind.manualGrade;
  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _subjectId = initial['subject']?['subjectId'] as String?;
    _subjectName = initial['subject']?['subjectName'] as String?;
    void field(String name, Object? value) {
      _fields[name] = TextEditingController(text: value?.toString() ?? '');
    }

    field('subjectName', _subjectName);
    final label = initial['label'] ?? {};
    if (_grade) {
      field('title', label['name']);
      field('assessmentLabel', label['assessmentLabel']);
      field('academicYear', label['academicYear']);
      final mark = initial['mark'] ?? {};
      final weight = mark['weight'] as num?;
      field('value', mark['value']);
      field('weight', weight == null ? null : weight * 100);
      field('minimum', mark['minimum']);
    } else {
      field('title', label['title']);
      field('type', label['type'] ?? (widget.restoring ? null : 'Test'));
      final schedule = initial['schedule'] ?? {};
      field('start', _displayDate(schedule['start']));
      field('end', _displayDate(schedule['end']));
      field('location', schedule['location']);
      field('reminder', initial['reminder']?['minutes']);
    }
  }

  String? _displayDate(Object? date) => date == null
      ? null
      : _format.format(DateTime.parse(date as String).toLocal());
  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _text(String key) => _fields[key]!.text;
  String? _optional(String key) =>
      _text(key).trim().isEmpty ? null : _text(key);
  Widget _field(
    String key,
    String label,
    int limit, {
    bool required = false,
    bool number = false,
    String? hint,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: _fields[key],
      decoration: InputDecoration(labelText: label, hintText: hint),
      keyboardType: number
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      validator: (value) {
        final text = value ?? '';
        if (required && text.trim().isEmpty) return 'Required';
        if (text.length > limit || text.contains('\u0000')) {
          return 'Text is too long or invalid';
        }
        return null;
      },
    ),
  );
  double? _decimal(String key, double max) {
    final value = _optional(key);
    if (value == null) return null;
    final parsed = double.tryParse(value.replaceAll(',', '.'));
    if (parsed == null || !parsed.isFinite || parsed < 0 || parsed > max) {
      throw const FormatException(
        'Check the grade, weight and minimum limits.',
      );
    }
    return parsed;
  }

  String? _date(String key, {bool required = false}) {
    final value = _optional(key);
    if (value == null) {
      if (required) {
        throw const FormatException('Enter the start date and time.');
      }
      return null;
    }
    final original = widget.initial['schedule']?[key];
    // Preserve the exact instant, including sub-minute precision, if unchanged.
    if (original != null && value == _displayDate(original)) {
      return original as String;
    }
    try {
      final local = _format.parseStrict(value);
      if (_format.format(local) != value) throw const FormatException();
      return local.toUtc().toIso8601String();
    } on FormatException {
      throw const FormatException('Use YYYY-MM-DD HH:mm for dates and times.');
    }
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    try {
      final subject = _text('subjectName');
      final groups = <String, Map<String, Object?>>{
        'subject': {
          'subjectId': subject == _subjectName ? _subjectId : null,
          'subjectName': subject,
        },
      };
      if (_grade) {
        final weight = _decimal('weight', 100);
        final oldWeight = widget.initial['mark']?['weight'] as double?;
        groups['label'] = {
          'name': _text('title'),
          'assessmentLabel': _optional('assessmentLabel'),
          'academicYear': _optional('academicYear'),
        };
        groups['mark'] = {
          'value': _decimal('value', 20),
          'weight': weight == null
              ? null
              : oldWeight != null && weight == oldWeight * 100
              ? oldWeight
              : weight / 100,
          'minimum': _decimal('minimum', 20),
        };
      } else {
        final start = _date('start', required: true)!;
        final end = _date('end');
        if (end != null &&
            DateTime.parse(end).isBefore(DateTime.parse(start))) {
          throw const FormatException(
            'End time cannot precede the start time.',
          );
        }
        final reminder = _optional('reminder');
        final minutes = reminder == null ? null : int.tryParse(reminder);
        if (reminder != null &&
            (minutes == null || minutes < 0 || minutes > 525600)) {
          throw const FormatException(
            'Enter reminder minutes from 0 to 525600, or leave blank.',
          );
        }
        groups['label'] = {'title': _text('title'), 'type': _text('type')};
        groups['schedule'] = {
          'start': start,
          'end': end,
          'location': _optional('location'),
        };
        groups['reminder'] = {'minutes': minutes};
      }
      Navigator.pop(context, groups);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.restoring
          ? 'Restore as a new record'
          : _grade
          ? 'Manual grade'
          : 'Manual evaluation',
    ),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Manual values are not official Portal or Moodle records.',
              ),
              const SizedBox(height: 12),
              if (widget.subjects.isNotEmpty)
                PopupMenuButton<AcademicSubject>(
                  tooltip: 'Choose saved subject',
                  onSelected: (subject) => setState(() {
                    _subjectId = subject.notionId;
                    _subjectName = subject.name;
                    _fields['subjectName']!.text = subject.name;
                  }),
                  itemBuilder: (_) => [
                    for (final subject in widget.subjects)
                      PopupMenuItem(value: subject, child: Text(subject.name)),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text('Choose a saved subject'),
                  ),
                ),
              _field('subjectName', 'Subject', 500, required: true),
              _field(
                'title',
                _grade ? 'Assessment' : 'Title',
                300,
                required: true,
              ),
              if (_grade) ...[
                _field('value', 'Mark /20 (optional)', 32, number: true),
                _field('weight', 'Weight % (optional)', 32, number: true),
                _field('minimum', 'Minimum /20 (optional)', 32, number: true),
                _field('assessmentLabel', 'Assessment label (optional)', 300),
                _field('academicYear', 'Academic year (optional)', 32),
              ] else ...[
                _field('type', 'Type', 100, required: true),
                _field(
                  'start',
                  'Starts (local time)',
                  32,
                  required: true,
                  hint: 'YYYY-MM-DD HH:mm',
                ),
                _field('end', 'Ends (optional)', 32, hint: 'YYYY-MM-DD HH:mm'),
                _field('location', 'Location (optional)', 300),
                _field(
                  'reminder',
                  'Reminder minutes (blank = off)',
                  6,
                  number: true,
                ),
              ],
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save manual record')),
    ],
  );
}
