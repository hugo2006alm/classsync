import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/academic/local_academic_backup_payload.dart';
import '../../domain/academic/local_academic_restore_comparison.dart';
import '../../domain/academic/local_academic_restore_decisions.dart';
import '../../l10n/classsync_localization.dart';

/// Dormant, standalone review surface for already supplied synthetic-shaped
/// portable snapshots. No registered route, persistence, file access, provider,
/// restore/apply callback or ownership authority. The caller-supplied boundary
/// is only input to the pure domain review model.
class LocalAcademicRestoreReviewPreview extends StatefulWidget {
  const LocalAcademicRestoreReviewPreview({
    super.key,
    required this.target,
    required this.incoming,
    required this.boundary,
    required this.verifiedSubjectLabels,
  });

  final LocalAcademicBackupPayload target;
  final LocalAcademicBackupPayload incoming;
  final LocalAcademicRestoreBoundary boundary;

  /// User-readable, unambiguous labels for the exact supplied verified IDs.
  /// Neither the record's portable hint nor its subject name is a choice.
  final Map<String, String> verifiedSubjectLabels;

  @override
  State<LocalAcademicRestoreReviewPreview> createState() =>
      _LocalAcademicRestoreReviewPreviewState();
}

enum _ReviewAvailability { ready, stale, unavailable }

enum _ReviewError { missing, capacity, invalid }

class _LocalAcademicRestoreReviewPreviewState
    extends State<LocalAcademicRestoreReviewPreview> {
  final _scroll = ScrollController();
  final _errorAnchor = GlobalKey();
  final _errorFocus = FocusNode(debugLabel: 'Restore review message');
  final _choices = <LocalAcademicRestoreIdentity, LocalAcademicRestoreChoice>{};

  late LocalAcademicBackupPayload _target;
  late LocalAcademicBackupPayload _incoming;
  late LocalAcademicRestoreBoundary _boundary;
  late Map<String, String> _labels;
  late LocalAcademicRestoreComparison _comparison;
  late Map<LocalAcademicRestoreIdentity, Object> _targetRecords;
  late Map<LocalAcademicRestoreIdentity, Object> _incomingRecords;
  late _ReviewAvailability _availability;
  LocalAcademicRestoreReviewedChoices? _summary;
  _ReviewError? _error;
  bool _onlyUnresolved = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _captureReview();
  }

  @override
  void didUpdateWidget(covariant LocalAcademicRestoreReviewPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_closed) return;
    final current = _checkCurrent();
    // Once invalidated, an old review cannot become current silently.
    _availability =
        _availability != _ReviewAvailability.ready &&
            current == _ReviewAvailability.ready
        ? _ReviewAvailability.stale
        : current;
    if (_availability != _ReviewAvailability.ready) {
      _summary = null;
      _error = null;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _errorFocus.dispose();
    super.dispose();
  }

  void _captureReview() {
    _target = widget.target;
    _incoming = widget.incoming;
    _boundary = widget.boundary;
    _labels = _validCatalog(widget.boundary, widget.verifiedSubjectLabels)
        ? Map.unmodifiable(widget.verifiedSubjectLabels)
        : const {};
    _comparison = LocalAcademicRestoreComparison.compare(
      target: _target,
      incoming: _incoming,
    );
    _targetRecords = _recordIndex(_target);
    _incomingRecords = _recordIndex(_incoming);
    _choices.clear();
    _summary = null;
    _error = null;
    _onlyUnresolved = false;
    _availability = _checkCurrent();
  }

  _ReviewAvailability _checkCurrent() {
    if (!widget.boundary.eligibleLocalWorkspace ||
        !_validCatalog(widget.boundary, widget.verifiedSubjectLabels)) {
      return _ReviewAvailability.unavailable;
    }
    try {
      LocalAcademicRestoreReviewedChoices.requireCurrentReview(
        reviewedTarget: _target,
        reviewedIncoming: _incoming,
        reviewedBoundary: _boundary,
        recheckedTarget: widget.target,
        recheckedIncoming: widget.incoming,
        recheckedBoundary: widget.boundary,
      );
    } on FormatException {
      return _ReviewAvailability.stale;
    }
    return _sameLabels(_labels, widget.verifiedSubjectLabels)
        ? _ReviewAvailability.ready
        : _ReviewAvailability.stale;
  }

  Iterable<LocalAcademicRestoreEntry> get _actionable =>
      _comparison.entries.where(
        (entry) =>
            entry.status == LocalAcademicRestoreStatus.conflict ||
            entry.status == LocalAcademicRestoreStatus.incomingOnly,
      );

  bool _resolved(LocalAcademicRestoreEntry entry) {
    final choice = _choices[(entry.kind, entry.id)];
    return choice != null &&
        (!_selectsIncoming(choice.choice) ||
            entry.kind == LocalAcademicRestoreKind.task ||
            choice.subject != null);
  }

  int get _remaining => _actionable.where((entry) => !_resolved(entry)).length;
  int get _additions => _choices.values
      .where(
        (choice) => choice.choice == LocalAcademicRestoreChoiceKind.addIncoming,
      )
      .length;

  void _choose(
    LocalAcademicRestoreEntry entry,
    LocalAcademicRestoreChoiceKind choice,
  ) {
    final identity = (entry.kind, entry.id);
    if (_choices[identity]?.choice == choice) return;
    setState(() {
      // Changing disposition discards the old subject decision. It is never
      // inferred or silently reused on selecting the incoming value again.
      _choices[identity] = LocalAcademicRestoreChoice(
        kind: entry.kind,
        id: entry.id,
        choice: choice,
      );
      _error = null;
    });
  }

  void _chooseSubject(
    LocalAcademicRestoreEntry entry,
    LocalAcademicRestoreSubjectChoice subject,
  ) {
    final prior = _choices[(entry.kind, entry.id)];
    if (prior == null || !_selectsIncoming(prior.choice)) return;
    setState(() {
      _choices[prior.identity] = LocalAcademicRestoreChoice(
        kind: prior.kind,
        id: prior.id,
        choice: prior.choice,
        subject: subject,
      );
      _error = null;
    });
  }

  void _top() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _showError(_ReviewError error) {
    setState(() {
      _error = error;
      _onlyUnresolved = error == _ReviewError.missing;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _errorAnchor.currentContext;
      if (!mounted || anchor == null) return;
      Scrollable.ensureVisible(anchor, duration: Duration.zero, alignment: 0);
      _errorFocus.requestFocus();
    });
  }

  void _review() {
    final availability = _checkCurrent();
    if (availability != _ReviewAvailability.ready) {
      setState(() {
        _availability = availability;
        _summary = null;
        _error = null;
      });
      _top();
      return;
    }
    if (_remaining > 0) {
      _showError(_ReviewError.missing);
      return;
    }
    if (_additions > _boundary.availableAdditionSlots) {
      _showError(_ReviewError.capacity);
      return;
    }
    try {
      final review = LocalAcademicRestoreReviewedChoices.validate(
        reviewedTarget: _target,
        reviewedIncoming: _incoming,
        reviewedBoundary: _boundary,
        recheckedTarget: widget.target,
        recheckedIncoming: widget.incoming,
        recheckedBoundary: widget.boundary,
        proposedChoices: _choices.values,
      );
      setState(() {
        _summary = review;
        _error = null;
      });
      _top();
    } on FormatException {
      // Do not display raw exception content or user-entered values.
      _showError(_ReviewError.invalid);
    }
  }

  void _close() {
    setState(() {
      _choices.clear();
      _summary = null;
      _error = null;
      _closed = true;
    });
    _top();
  }

  @override
  Widget build(BuildContext context) {
    final text = context.l10n;
    return Scaffold(
      body: SafeArea(
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
          child: Focus(
            child: FocusTraversalGroup(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final padding = constraints.maxWidth < 600 ? 16.0 : 32.0;
                  final summary = _summary;
                  final active =
                      !_closed &&
                      _availability == _ReviewAvailability.ready &&
                      summary == null;
                  // Keep choices first, in their original stable kind/ID
                  // order. Preserved records remain inspectable in All.
                  final visible = active
                      ? [
                          ..._actionable.where(
                            (entry) => !_onlyUnresolved || !_resolved(entry),
                          ),
                          if (!_onlyUnresolved)
                            ..._comparison.entries.where(
                              (entry) => !_isActionable(entry),
                            ),
                        ]
                      : const <LocalAcademicRestoreEntry>[];
                  return Column(
                    children: [
                      Expanded(
                        child: CustomScrollView(
                          controller: _scroll,
                          slivers: [
                            SliverToBoxAdapter(
                              child: _constrain(
                                padding,
                                _closed
                                    ? _notice(
                                        text.restoreClosedTitle,
                                        text.restoreNothingChanged,
                                      )
                                    : _availability != _ReviewAvailability.ready
                                    ? _notice(
                                        text.restoreReviewTitle,
                                        _availability ==
                                                _ReviewAvailability.stale
                                            ? text.restoreStale
                                            : text.restoreUnavailable,
                                        alert: true,
                                      )
                                    : summary != null
                                    ? _reviewSummary(summary)
                                    : _header(),
                              ),
                            ),
                            if (active)
                              SliverList.builder(
                                itemCount: visible.length,
                                itemBuilder: (context, index) {
                                  final entry = visible[index];
                                  final identity = (entry.kind, entry.id);
                                  return _constrain(
                                    padding,
                                    _recordCard(
                                      entry,
                                      _targetRecords[identity],
                                      _incomingRecords[identity],
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                      if (!_closed)
                        _footer(active: active, summary: summary != null),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _constrain(double padding, Widget child) => Padding(
    padding: EdgeInsets.fromLTRB(padding, 10, padding, 8),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: SizedBox(width: double.infinity, child: child),
      ),
    ),
  );

  Widget _heading(String label) => Semantics(
    header: true,
    child: Text(label, style: Theme.of(context).textTheme.headlineSmall),
  );

  Widget _notice(String heading, String body, {bool alert = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _heading(heading),
      const SizedBox(height: 12),
      Semantics(liveRegion: alert, child: Text(body)),
    ],
  );

  Widget _header() {
    final text = context.l10n;
    final remaining = _remaining;
    final total = _actionable.length;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(text.restoreReviewTitle),
        const SizedBox(height: 8),
        Text(text.restoreReviewOnly),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      text.restoreReviewProgress(total - remaining, total),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 6),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final counts = [
                        Text(
                          text.restoreConflictCount(
                            _comparison.count(
                              status: LocalAcademicRestoreStatus.conflict,
                            ),
                          ),
                        ),
                        Text(
                          text.restoreIncomingCount(
                            _comparison.count(
                              status: LocalAcademicRestoreStatus.incomingOnly,
                            ),
                          ),
                        ),
                        Text(
                          text.restoreUnchangedCount(
                            _comparison.count(
                              status: LocalAcademicRestoreStatus.unchanged,
                            ),
                          ),
                        ),
                        Text(
                          text.restoreTargetOnlyCount(
                            _comparison.count(
                              status: LocalAcademicRestoreStatus.targetOnly,
                            ),
                          ),
                        ),
                      ];
                      return constraints.maxWidth /
                                  MediaQuery.textScalerOf(context).scale(1) >=
                              450
                          ? Wrap(spacing: 20, runSpacing: 4, children: counts)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: counts,
                            );
                    },
                  ),
                  const SizedBox(height: 6),
                  Text(
                    text.restoreCapacityCount(
                      _additions,
                      _boundary.availableAdditionSlots,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          text.restoreReviewScope,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        if (total == 0) Text(text.restoreNoActionable),
        if (total > 0)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: Text(text.restoreAllRecords),
                selected: !_onlyUnresolved,
                onSelected: (_) => setState(() => _onlyUnresolved = false),
              ),
              ChoiceChip(
                label: Text(text.restoreNeedsChoice),
                selected: _onlyUnresolved,
                onSelected: (_) => setState(() => _onlyUnresolved = true),
              ),
            ],
          ),
        if (_error case final error?)
          Focus(
            focusNode: _errorFocus,
            skipTraversal: true,
            child: Semantics(
              liveRegion: true,
              child: Container(
                key: _errorAnchor,
                width: double.infinity,
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(switch (error) {
                  _ReviewError.missing => text.restoreMissingChoices(remaining),
                  _ReviewError.capacity => text.restoreCapacityError,
                  _ReviewError.invalid => text.restoreReviewInvalid,
                }, style: TextStyle(color: scheme.onErrorContainer)),
              ),
            ),
          ),
      ],
    );
  }

  Widget _recordCard(
    LocalAcademicRestoreEntry entry,
    Object? current,
    Object? incoming,
  ) {
    final text = context.l10n;
    final identity = (entry.kind, entry.id);
    final choice = _choices[identity];
    final actionable = _isActionable(entry);
    final conflict = entry.status == LocalAcademicRestoreStatus.conflict;
    final blocked = _boundary.blockedIdentities.contains(identity);
    final title = _recordTitle(incoming ?? current!);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey(identity),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  conflict
                      ? Icons.compare_arrows
                      : actionable
                      ? Icons.add_circle_outline
                      : Icons.lock_outline,
                  size: 18,
                  color: conflict ? scheme.tertiary : scheme.primary,
                ),
                Text(
                  '${_statusLabel(text, entry.status)} · ${_kindLabel(text, entry.kind)}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ],
            ),
            Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 6),
            if (current != null)
              _recordBrief(text.restoreCurrent, current, title),
            if (incoming != null &&
                entry.status != LocalAcademicRestoreStatus.unchanged)
              _recordBrief(text.restoreBackup, incoming, title),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text(text.restoreAllFields),
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final panels = [
                      if (current != null)
                        _fieldPanel(text.restoreCurrent, current),
                      if (incoming != null &&
                          entry.status != LocalAcademicRestoreStatus.unchanged)
                        _fieldPanel(text.restoreBackup, incoming),
                    ];
                    if (panels.length == 2 &&
                        constraints.maxWidth /
                                MediaQuery.textScalerOf(context).scale(1) >=
                            680) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: panels.first),
                          const SizedBox(width: 12),
                          Expanded(child: panels.last),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: panels,
                    );
                  },
                ),
              ],
            ),
            if (actionable) ...[
              if (blocked) Text(text.restoreBlockedRecord),
              RadioGroup<LocalAcademicRestoreChoiceKind>(
                groupValue: choice?.choice,
                onChanged: (selected) {
                  if (selected != null) _choose(entry, selected);
                },
                child: Column(
                  children: [
                    _choiceTile(
                      entry,
                      title,
                      conflict
                          ? LocalAcademicRestoreChoiceKind.retainTarget
                          : LocalAcademicRestoreChoiceKind.addIncoming,
                      conflict ? text.restoreKeepCurrent : text.addAction,
                      enabled: conflict || !blocked,
                    ),
                    _choiceTile(
                      entry,
                      title,
                      conflict
                          ? LocalAcademicRestoreChoiceKind.useIncoming
                          : LocalAcademicRestoreChoiceKind.skipIncoming,
                      conflict ? text.restoreUseBackup : text.restoreSkip,
                      enabled: !conflict || !blocked,
                    ),
                  ],
                ),
              ),
              if (choice != null &&
                  _selectsIncoming(choice.choice) &&
                  entry.kind != LocalAcademicRestoreKind.task)
                _subjectPanel(entry, choice, title),
            ],
          ],
        ),
      ),
    );
  }

  Widget _choiceTile(
    LocalAcademicRestoreEntry entry,
    String recordTitle,
    LocalAcademicRestoreChoiceKind choice,
    String label, {
    required bool enabled,
  }) => RadioListTile<LocalAcademicRestoreChoiceKind>(
    key: ValueKey((entry.kind, entry.id, choice)),
    value: choice,
    enabled: enabled,
    contentPadding: EdgeInsets.zero,
    minTileHeight: 48,
    title: Text(label, semanticsLabel: '$label · $recordTitle'),
  );

  Widget _subjectPanel(
    LocalAcademicRestoreEntry entry,
    LocalAcademicRestoreChoice choice,
    String recordTitle,
  ) {
    final text = context.l10n;
    final ordered = _labels.entries.toList()
      ..sort((left, right) => left.value.compareTo(right.value));
    final options = <((bool, String?), String)>[
      ((false, null), text.restoreUnlinked),
      // The supplied name can literally equal the localized unlinked text.
      // Present selecting an exact verified ID as an explicit linking action
      // in both radio and dropdown groups, never as the bare subject label.
      for (final item in ordered)
        ((true, item.key), text.restoreLinkVerifiedSubject(item.value)),
    ];
    final selected = choice.subject == null
        ? null
        : (choice.subject!.targetId != null, choice.subject!.targetId);
    void select((bool, String?)? value) {
      if (value == null) return;
      _chooseSubject(
        entry,
        value.$1
            ? LocalAcademicRestoreSubjectChoice.chooseTarget(value.$2!)
            : const LocalAcademicRestoreSubjectChoice.leaveUnlinked(),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        Semantics(
          header: true,
          child: Text(
            text.restoreChooseSubject,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        Text(text.restoreHintWarning),
        if (_labels.isEmpty) Text(text.restoreNoVerifiedSubjects),
        if (options.length <= 6)
          RadioGroup<(bool, String?)>(
            groupValue: selected,
            onChanged: select,
            child: Column(
              children: [
                for (final option in options)
                  RadioListTile<(bool, String?)>(
                    key: ValueKey((entry.kind, entry.id, option.$1)),
                    value: option.$1,
                    contentPadding: EdgeInsets.zero,
                    minTileHeight: 48,
                    title: Text(
                      option.$2,
                      semanticsLabel: '${option.$2} · $recordTitle',
                    ),
                  ),
              ],
            ),
          )
        else
          DropdownButton<(bool, String?)>(
            isExpanded: true,
            itemHeight: null,
            value: selected,
            hint: Text(text.restoreChooseSubject),
            items: [
              for (final option in options)
                DropdownMenuItem(value: option.$1, child: Text(option.$2)),
            ],
            onChanged: select,
          ),
      ],
    );
  }

  Widget _recordBrief(
    String label,
    Object record,
    String headingTitle,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        if (_recordTitle(record) != headingTitle) Text(_recordTitle(record)),
        Text(switch (record) {
          LocalBackupEvaluation item => _date(context, item.startUtc),
          LocalBackupGrade item => _number(context, item.value),
          LocalBackupTask item =>
            '${_taskStatus(context.l10n, item.status)} · ${_date(context, item.dueAtUtc)}',
          _ => context.l10n.restoreNoValue,
        }, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  Widget _fieldPanel(String title, Object record) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(10),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          for (final field in _fields(context, record)) ...[
            const SizedBox(height: 8),
            Text(field.$1, style: Theme.of(context).textTheme.labelMedium),
            Text(field.$2),
          ],
        ],
      ),
    );
  }

  Widget _reviewSummary(LocalAcademicRestoreReviewedChoices summary) {
    final text = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _heading(text.restoreReviewedTitle),
        const SizedBox(height: 8),
        Text(text.restoreNothingChanged),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${text.addAction}: ${summary.count(LocalAcademicRestoreChoiceKind.addIncoming)}',
                ),
                Text(
                  '${text.restoreUseBackup}: ${summary.count(LocalAcademicRestoreChoiceKind.useIncoming)}',
                ),
                Text(
                  '${text.restoreKeepCurrent}: ${summary.count(LocalAcademicRestoreChoiceKind.retainTarget)}',
                ),
                Text(
                  '${text.restoreSkip}: ${summary.count(LocalAcademicRestoreChoiceKind.skipIncoming)}',
                ),
                Text(text.restoreUnchangedCount(summary.unchangedRecords)),
                Text(text.restoreTargetOnlyCount(summary.targetOnlyRecords)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _footer({required bool active, required bool summary}) {
    final text = context.l10n;
    final actions = [
      TextButton(
        onPressed: _close,
        child: Text(active ? text.cancelAction : text.restoreClose),
      ),
      if (active)
        FilledButton(onPressed: _review, child: Text(text.restoreReviewAction)),
      if (summary)
        FilledButton(
          onPressed: () {
            setState(() => _summary = null);
            _top();
          },
          child: Text(text.restoreBackToChoices),
        ),
      if (_availability == _ReviewAvailability.stale)
        FilledButton(
          onPressed: () {
            setState(_captureReview);
            _top();
          },
          child: Text(text.restoreCompareAgain),
        ),
    ];
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 4,
            children: actions,
          ),
        ),
      ),
    );
  }
}

bool _isActionable(LocalAcademicRestoreEntry entry) =>
    entry.status == LocalAcademicRestoreStatus.conflict ||
    entry.status == LocalAcademicRestoreStatus.incomingOnly;

bool _selectsIncoming(LocalAcademicRestoreChoiceKind choice) =>
    choice == LocalAcademicRestoreChoiceKind.addIncoming ||
    choice == LocalAcademicRestoreChoiceKind.useIncoming;

bool _validCatalog(
  LocalAcademicRestoreBoundary boundary,
  Map<String, String> labels,
) =>
    labels.length == boundary.verifiedSubjectIds.length &&
    labels.keys.every(boundary.verifiedSubjectIds.contains) &&
    labels.values.toSet().length == labels.length &&
    labels.values.every(
      (label) =>
          label.isNotEmpty &&
          label == label.trim() &&
          label.length <= 500 &&
          !label.contains('\u0000'),
    );

bool _sameLabels(Map<String, String> left, Map<String, String> right) =>
    left.length == right.length &&
    left.entries.every((entry) => right[entry.key] == entry.value);

Map<LocalAcademicRestoreIdentity, Object> _recordIndex(
  LocalAcademicBackupPayload payload,
) => {
  for (final item in payload.manualEvaluations)
    (LocalAcademicRestoreKind.evaluation, item.id): item,
  for (final item in payload.manualGrades)
    (LocalAcademicRestoreKind.grade, item.id): item,
  for (final item in payload.localTasks)
    (LocalAcademicRestoreKind.task, item.id): item,
};

String _recordTitle(Object record) => switch (record) {
  LocalBackupEvaluation item => item.title,
  LocalBackupGrade item => item.name,
  LocalBackupTask item => item.title,
  _ => throw StateError('Unsupported reviewed record.'),
};

String _statusLabel(AppLocalizations text, LocalAcademicRestoreStatus status) =>
    switch (status) {
      LocalAcademicRestoreStatus.conflict => text.restoreConflictLabel,
      LocalAcademicRestoreStatus.incomingOnly => text.restoreIncomingLabel,
      LocalAcademicRestoreStatus.unchanged => text.restoreUnchangedLabel,
      LocalAcademicRestoreStatus.targetOnly => text.restoreTargetOnlyLabel,
    };

String _kindLabel(AppLocalizations text, LocalAcademicRestoreKind kind) =>
    switch (kind) {
      LocalAcademicRestoreKind.evaluation => text.manualEvaluation,
      LocalAcademicRestoreKind.grade => text.restoreGrade,
      LocalAcademicRestoreKind.task => text.taskLabel,
    };

String _taskStatus(AppLocalizations text, LocalBackupTaskStatus status) =>
    switch (status) {
      LocalBackupTaskStatus.pending => text.restoreTaskPending,
      LocalBackupTaskStatus.completed => text.restoreTaskCompleted,
      LocalBackupTaskStatus.dismissed => text.restoreTaskDismissed,
    };

String _value(AppLocalizations text, String? value) => value == null
    ? text.restoreNoValue
    : value.isEmpty
    ? text.restoreEmptyText
    : value;

String _number(BuildContext context, num? value) {
  if (value == null) return context.l10n.restoreNoValue;
  final exact = value.toString();
  return context.l10n.localeName.startsWith('pt')
      ? exact.replaceAll('.', ',')
      : exact;
}

String _date(BuildContext context, DateTime? value) {
  if (value == null) return context.l10n.restoreNoValue;
  final locale = AppLocalizations.of(context)?.localeName;
  final ordinary = DateFormat.yMMMd(locale).add_Hms().format(value);
  // Do not hide a distinct sub-second canonical value through display rounding.
  final fraction = value.millisecond == 0 && value.microsecond == 0
      ? ''
      : '.${value.millisecond.toString().padLeft(3, '0')}${value.microsecond.toString().padLeft(3, '0')}';
  return '$ordinary$fraction UTC';
}

List<(String, String)> _fields(BuildContext context, Object record) {
  final text = context.l10n;
  return switch (record) {
    LocalBackupEvaluation item => [
      (text.titleLabel, item.title),
      (text.subjectLabel, item.subjectName),
      (text.restoreReference, _value(text, item.subjectIdHint)),
      (text.assessmentType, item.type),
      (text.restoreStart, _date(context, item.startUtc)),
      (text.restoreEnd, _date(context, item.endUtc)),
      (text.restoreLocation, _value(text, item.location)),
      (text.restoreReminder, _number(context, item.reminderMinutes)),
      (text.restoreFieldRecordId, item.id),
    ],
    LocalBackupGrade item => [
      (text.assessmentLabel, item.name),
      (text.subjectLabel, item.subjectName),
      (text.restoreReference, _value(text, item.subjectIdHint)),
      (text.restoreAcademicYear, _value(text, item.academicYear)),
      (text.restoreAssessmentComponent, _value(text, item.assessmentLabel)),
      (text.restoreGrade, _number(context, item.value)),
      (
        text.gradeWeight,
        _number(context, item.weight == null ? null : item.weight! * 100),
      ),
      (text.restoreWeightFraction, _number(context, item.weight)),
      (text.restoreMinimum, _number(context, item.minimum)),
      (text.restoreFieldRecordId, item.id),
    ],
    LocalBackupTask item => [
      (text.titleLabel, item.title),
      (text.subjectLabel, _value(text, item.subjectName)),
      (text.detailsLabel, _value(text, item.description)),
      (text.restoreDue, _date(context, item.dueAtUtc)),
      (text.restoreTaskStatus, _taskStatus(text, item.status)),
      (text.restoreFieldRecordId, item.id),
    ],
    _ => throw StateError('Unsupported reviewed record.'),
  };
}
