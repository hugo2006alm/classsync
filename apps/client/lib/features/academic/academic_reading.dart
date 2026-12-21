part of 'academic_screen.dart';

/// The ledger separates the absence allowance from the number of lessons.
/// Never distribute an aggregate or infer a missed class from an hour count.
class _AttendanceLedger extends ConsumerWidget {
  const _AttendanceLedger({required this.values});
  final List<AbsenceSummary> values;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    int priority(AbsenceSummary value) {
      final rows = value.byType.where(
        (row) => !row.isEstimate && row.remaining != null,
      );
      if (rows.any((row) => (row.overLimit ?? 0) > 0)) return 0;
      if (rows.any((row) => row.remaining == 0)) return 1;
      return 2;
    }

    final sorted = [...values]
      ..sort((a, b) {
        final rank = priority(a).compareTo(priority(b));
        return rank == 0 ? a.subjectName.compareTo(b.subjectName) : rank;
      });
    final url = values
        .where((v) => v.sourceUrl.isNotEmpty)
        .firstOrNull
        ?.sourceUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Absence limits',
                style: theme.textTheme.headlineSmall,
              ),
            ),
            if (url != null)
              IconButton(
                tooltip: 'Open absences in Portal',
                onPressed: () => unawaited(
                  ref.read(academicHubActionsProvider).openSource(url),
                ),
                icon: const Icon(Icons.open_in_new_rounded),
              ),
          ],
        ),
        Text(
          'Missed / allowed, by class type',
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, c) {
            final width = c.maxWidth >= 740
                ? (c.maxWidth - 12) / 2
                : c.maxWidth;
            return Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                for (final v in sorted)
                  SizedBox(
                    width: width,
                    child: _AttendanceCourse(value: v),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        Text(
          'The standard limit is one third of the planned lessons, rounded down separately for each type. Special statuses can have different rules.',
          style: theme.textTheme.bodyMedium,
        ),
      ],
    );
  }
}

class _AttendanceCourse extends StatelessWidget {
  const _AttendanceCourse({required this.value});
  final AbsenceSummary value;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = [...value.byType]
      ..sort((a, b) => a.type.index.compareTo(b.type.index));
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              value.subjectName,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 5),
            for (final row in rows) _AllowanceRow(row: row),
            if (rows.isEmpty)
              const Text('No separate counts for each class type.'),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(64, 44),
                  alignment: Alignment.centerLeft,
                ),
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  useSafeArea: true,
                  builder: (context) => SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          value.subjectName,
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Portal total: ${_compactNumber(value.absences)} missed ${value.measuredInHours ? 'hours' : 'classes'}.',
                        ),
                        for (final row in rows)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${row.type.label} · ${row.plannedClasses == null ? 'No confirmed lesson plan' : '${row.isEstimate ? 'About ' : ''}${row.plannedClasses} planned lessons'}',
                            ),
                            subtitle: Text(
                              [
                                if (row.limit != null)
                                  'Standard allowance: ${row.limit}',
                                if (row.missedHours != null)
                                  '${_compactNumber(row.missedHours!)} missed hours',
                                if (row.isEstimate)
                                  'Timetable estimate'
                                else if (row.fromTimetable)
                                  'Full Portal timetable',
                              ].join(' · '),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                child: const Text('Lesson totals'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AllowanceRow extends StatelessWidget {
  const _AllowanceRow({required this.row});
  final AttendanceByType row;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final missed = row.missedClasses,
        cap = row.limit,
        over = row.overLimit,
        left = row.remaining;
    final String state;
    final Color tone;
    final IconData icon;
    if (missed == null || cap == null) {
      state = missed == null ? 'Missed count unknown' : 'Limit unknown';
      tone = colors.onSurfaceVariant;
      icon = Icons.help_outline_rounded;
    } else if (row.isEstimate) {
      state = 'Estimated limit';
      tone = colors.onSurfaceVariant;
      icon = Icons.schedule_rounded;
    } else if (over! > 0) {
      state = '$over over limit';
      tone = colors.error;
      icon = Icons.error_outline_rounded;
    } else if (left == 0) {
      state = 'At the limit';
      tone = colors.tertiary;
      icon = Icons.warning_amber_rounded;
    } else {
      state = '$left left';
      tone = colors.onSurfaceVariant;
      icon = Icons.check_circle_outline_rounded;
    }
    final ratio =
        "${missed ?? '—'} / ${row.isEstimate ? '≈' : ''}${cap ?? '—'}";
    return Semantics(
      label:
          "${row.type.label}. Missed: ${missed ?? 'unknown'}. Allowed: ${cap ?? 'unknown'}. $state.",
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Wrap(
          spacing: 16,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 44,
              child: Text(row.type.label, style: theme.textTheme.titleSmall),
            ),
            Text(
              ratio,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17, color: tone),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    state,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tone,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RegistrationArchive extends StatelessWidget {
  const _RegistrationArchive({required this.records});
  final List<AcademicRecord> records;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    DateTime? date(AcademicRecord r) =>
        DateTime.tryParse(r.payload['examAt']?.toString() ?? '')?.toLocal();
    final pending =
        records
            .where((r) => date(r) != null && !date(r)!.isBefore(today))
            .toList()
          ..sort((a, b) => date(a)!.compareTo(date(b)!));
    final past =
        records
            .where((r) => date(r) != null && date(r)!.isBefore(today))
            .toList()
          ..sort((a, b) => date(b)!.compareTo(date(a)!));
    final unknown = records.where((r) => date(r) == null).toList();
    Widget row(AcademicRecord r) {
      final state = r.payload['state'];
      final status = switch (state) {
        'registered' => 'Registered',
        'scheduled' => 'Scheduled',
        'registrationAvailable' => 'Registration open',
        'notRegistered' => 'Not registered',
        'registrationClosed' => 'Registration closed',
        _ => 'Registration not confirmed',
      };
      return ListTile(
        title: Text((r.payload['subjectName'] as String?) ?? r.title),
        subtitle: Text(
          [
            if (date(r) case final d?) DateFormat.MMMd().add_Hm().format(d),
            if (r.payload['examType'] case final String season) season,
            status,
          ].join(' · '),
        ),
      );
    }

    return Card(
      child: ExpansionTile(
        key: const PageStorageKey('registration-archive'),
        title: const Text('Exam registration'),
        subtitle: Text('${pending.length} upcoming · Portal records'),
        children: [
          for (final v in pending) row(v),
          if (unknown.isNotEmpty)
            ExpansionTile(
              key: const PageStorageKey('registration-undated'),
              title: Text('Date not provided (${unknown.length})'),
              children: unknown.map(row).toList(),
            ),
          if (past.isNotEmpty)
            ExpansionTile(
              key: const PageStorageKey('registration-past'),
              title: Text('Past exams (${past.length})'),
              children: past.map(row).toList(),
            ),
        ],
      ),
    );
  }
}

class _WeightLine extends StatelessWidget {
  const _WeightLine({required this.component, required this.hasUnlinked});
  final GradeComponent component;
  final bool hasUnlinked;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final match = RegExp(
      r'^m([1-9]\d?)\s*[-–—]\s*(nr|r)$',
      caseSensitive: false,
    ).firstMatch(component.name.trim());
    final name =
        component.assessmentLabel ??
        (match == null
            ? component.name.split(' / ').first
            : 'Assessment ${match.group(1)}');
    final details = [
      if (match != null)
        '${component.name} · ${match.group(2)!.toLowerCase() == 'nr' ? 'non-repeatable' : 'repeatable'}',
      if (component.minimum != null)
        'Minimum ${_compactNumber(component.minimum!)}/20',
      if (component.value != null)
        'Published mark: ${_compactNumber(component.value!)}/20'
      else if (!hasUnlinked)
        'No linked mark',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(name, style: theme.textTheme.titleMedium)),
              Text(
                '${_compactNumber((component.weight ?? 0) * 100)}%',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (details.isNotEmpty)
            Text(details, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}
