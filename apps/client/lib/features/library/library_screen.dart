import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../l10n/classsync_localization.dart';

import '../../core/integrations/notion/notion_client.dart';
import '../../core/providers.dart';
import '../../domain/sync/sync_models.dart';
import '../../core/security/trusted_url_launcher.dart';
import '../../domain/academic/academic_models.dart';
import '../shared/page_frame.dart';
import 'library_location.dart';

final Set<String> _trustedNotionContentHosts = {
  ...trustedNotionHosts,
  'fireflies.ai',
};

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  String? _semester;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _semester = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(notionLibraryProvider);
    return PageFrame(
      folio: AtlasFolio.library,
      title: context.l10n.navLibrary,
      subtitle: context.l10n.librarySubtitle,
      actions: [
        OutlinedButton.icon(
          onPressed: () => refreshNotionLists(ref),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(context.l10n.refresh),
        ),
      ],
      child: value.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => _LibraryError(
          message: error.toString(),
          onRetry: () => refreshNotionLists(ref),
        ),
        data: (data) => _body(data),
      ),
    );
  }

  Widget _body(NotionLibraryData data) {
    final scheme = Theme.of(context).colorScheme;
    final semesterLabels =
        data.summaries
            .map((summary) => _semesterFor(summary, data.subjects))
            .toSet()
            .toList()
          ..sort((a, b) => b.compareTo(a));
    final normalizedQuery = _query.trim().toLowerCase();
    final summaries = data.summaries.where((summary) {
      final subject = _subjectFor(summary, data.subjects);
      final matchesQuery =
          normalizedQuery.isEmpty ||
          summary.title.toLowerCase().contains(normalizedQuery) ||
          (subject?.name.toLowerCase().contains(normalizedQuery) ?? false);
      return matchesQuery &&
          (_semester == null ||
              _semesterFor(summary, data.subjects) == _semester);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  hintText: 'Search lectures or classes',
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String?>(
                      isExpanded: true,
                      value: _semester,
                      hint: const Text(
                        'All semesters',
                        overflow: TextOverflow.ellipsis,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text(
                            'All semesters',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        ...semesterLabels.map(
                          (label) => DropdownMenuItem<String?>(
                            value: label,
                            child: Text(label, overflow: TextOverflow.ellipsis),
                          ),
                        ),
                      ],
                      onChanged: (value) => setState(() => _semester = value),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        if (summaries.isEmpty)
          _EmptyLibrary(
            onClear: _query.isNotEmpty || _semester != null
                ? _clearFilters
                : null,
          )
        else
          for (final (index, group) in _grouped(
            summaries,
            data.subjects,
          ).entries.indexed)
            _SemesterSection(
              label: group.key,
              summaries: group.value,
              subjects: data.subjects,
              initiallyExpanded: index == 0,
            ),
      ],
    );
  }
}

Map<String, List<NotionSummaryRecord>> _grouped(
  List<NotionSummaryRecord> summaries,
  Map<String, AcademicSubject> subjects,
) {
  final groups = <String, List<NotionSummaryRecord>>{};
  for (final summary in summaries) {
    groups.putIfAbsent(_semesterFor(summary, subjects), () => []).add(summary);
  }
  return Map.fromEntries(
    groups.entries.toList()..sort((a, b) => b.key.compareTo(a.key)),
  );
}

AcademicSubject? _subjectFor(
  NotionSummaryRecord summary,
  Map<String, AcademicSubject> subjects,
) => summary.subjectIds.isEmpty ? null : subjects[summary.subjectIds.first];

String _semesterFor(
  NotionSummaryRecord summary,
  Map<String, AcademicSubject> subjects,
) {
  final subject = _subjectFor(summary, subjects);
  if (subject == null) return 'Other notes';
  final year = subject.displayYear.trim();
  final semester = subject.semester.trim();
  if (year.isEmpty && semester.isEmpty) return 'Other notes';
  return [
    if (year.isNotEmpty) year,
    if (semester.isNotEmpty) semester,
  ].join(' · ');
}

class _SemesterSection extends StatelessWidget {
  const _SemesterSection({
    required this.label,
    required this.summaries,
    required this.subjects,
    required this.initiallyExpanded,
  });
  final String label;
  final List<NotionSummaryRecord> summaries;
  final Map<String, AcademicSubject> subjects;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final bySubject = <String, List<NotionSummaryRecord>>{};
    for (final summary in summaries) {
      final key = summary.subjectIds.firstOrNull ?? '__unlinked__';
      bySubject.putIfAbsent(key, () => []).add(summary);
    }
    final groups = bySubject.entries.toList()
      ..sort((a, b) {
        final left = subjects[a.key]?.name ?? 'Unlinked notes';
        final right = subjects[b.key]?.name ?? 'Unlinked notes';
        return left.compareTo(right);
      });
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: scheme.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: PageStorageKey('semester:$label'),
            initiallyExpanded: initiallyExpanded,
            title: Text(label, style: text.titleMedium),
            subtitle: Text(
              '${summaries.length} ${summaries.length == 1 ? 'lecture' : 'lectures'} · ${groups.length} ${groups.length == 1 ? 'subject' : 'subjects'}',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            children: [
              Divider(height: 1, color: scheme.outlineVariant),
              for (final (index, group) in groups.indexed) ...[
                _SubjectSection(
                  subject: subjects[group.key],
                  summaries: group.value,
                  subjects: subjects,
                  initiallyExpanded: index == 0,
                ),
                if (index < groups.length - 1)
                  Divider(height: 1, color: scheme.outlineVariant),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SubjectSection extends StatelessWidget {
  const _SubjectSection({
    required this.subject,
    required this.summaries,
    required this.subjects,
    required this.initiallyExpanded,
  });

  final AcademicSubject? subject;
  final List<NotionSummaryRecord> summaries;
  final Map<String, AcademicSubject> subjects;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final ordered = [
      ...summaries,
    ]..sort((a, b) => (b.date ?? DateTime(0)).compareTo(a.date ?? DateTime(0)));
    return ExpansionTile(
      key: PageStorageKey('subject:${subject?.notionId ?? 'unlinked'}'),
      initiallyExpanded: initiallyExpanded,
      tilePadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
      leading: Icon(Icons.book_outlined, size: 18, color: scheme.primary),
      title: Text(
        subject?.name ?? 'Unlinked notes',
        style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${ordered.length} ${ordered.length == 1 ? 'lecture' : 'lectures'}',
        style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      ),
      children: [
        for (var index = 0; index < ordered.length; index++) ...[
          Divider(height: 1, indent: 50, color: scheme.outlineVariant),
          _SummaryTile(summary: ordered[index], subjects: subjects),
        ],
      ],
    );
  }
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({required this.summary, required this.subjects});
  final NotionSummaryRecord summary;
  final Map<String, AcademicSubject> subjects;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final subject = _subjectFor(summary, subjects);
    final date = summary.date == null
        ? 'Date not set'
        : DateFormat.yMMMd().format(summary.date!);
    return InkWell(
      onTap: () => _openSummary(context, summary),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(50, 12, 18, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    summary.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${subject?.name ?? 'Unlinked class'} · $date · Notion',
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class LibraryDetailScreen extends ConsumerWidget {
  const LibraryDetailScreen({
    required this.pageId,
    required this.title,
    this.notionUrl,
    super.key,
  });
  final String pageId;
  final String title;
  final String? notionUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final content = ref.watch(notionPageContentProvider(pageId));
    final library = ref.watch(notionLibraryProvider).valueOrNull;
    final hidden = ref.watch(hiddenNotionPagesProvider).valueOrNull;
    final suppressed = hidden?.contains(notionPageIdentity(pageId)) == true;
    final current = library?.summaries
        .where((summary) => summary.id == pageId)
        .firstOrNull;
    final neighbours = library == null
        ? const _SummaryNeighbours()
        : _summaryNeighbours(current, library.summaries);
    final effectiveTitle = current?.title ?? title;
    final effectiveUrl = current?.url ?? notionUrl;
    final scheme = Theme.of(context).colorScheme;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          } else {
            context.go('/library');
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: scheme.surface,
            surfaceTintColor: Colors.transparent,
            scrolledUnderElevation: 0,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: scheme.outlineVariant),
            ),
            title: Text(
              effectiveTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            actions: [
              if (effectiveUrl != null && !suppressed)
                IconButton(
                  tooltip: 'Open in Notion',
                  onPressed: () async {
                    final opened = await launchTrustedUrl(
                      effectiveUrl,
                      allowedHosts: trustedNotionHosts,
                    );
                    if (!opened && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Could not open this Notion page.'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 20),
                ),
            ],
          ),
          body: SafeArea(
            child: suppressed
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: _EmptyLibrary(
                      message:
                          'This summary is being replaced or has been archived. Open the recording for its current status.',
                    ),
                  )
                : content.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (error, stack) => Padding(
                      padding: const EdgeInsets.all(24),
                      child: _LibraryError(
                        message: error.toString(),
                        onRetry: () =>
                            ref.invalidate(notionPageContentProvider(pageId)),
                      ),
                    ),
                    data: (blocks) => blocks.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(24),
                            child: _EmptyLibrary(
                              message: 'This Notion page has no content yet.',
                            ),
                          )
                        : Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 740),
                              child: ListView.builder(
                                padding: const EdgeInsets.fromLTRB(
                                  24,
                                  24,
                                  24,
                                  56,
                                ),
                                itemCount: blocks.length,
                                itemBuilder: (context, index) => index == 0
                                    ? Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Text(
                                            'Reading room',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelLarge
                                                ?.copyWith(
                                                  color: scheme.primary,
                                                  letterSpacing: 1.2,
                                                ),
                                          ),
                                          const Divider(height: 24),
                                          _NotionBlock(blocks.first),
                                        ],
                                      )
                                    : _NotionBlock(blocks[index]),
                              ),
                            ),
                          ),
                  ),
          ),
          bottomNavigationBar:
              neighbours.previous == null && neighbours.next == null
              ? null
              : SafeArea(
                  top: false,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      border: Border(
                        top: BorderSide(color: scheme.outlineVariant),
                      ),
                    ),
                    child: Center(
                      heightFactor: 1,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 740),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: neighbours.previous == null
                                      ? null
                                      : () => _openSummary(
                                          context,
                                          neighbours.previous!,
                                          replace: true,
                                        ),
                                  icon: const Icon(
                                    Icons.arrow_back_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Previous'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: neighbours.next == null
                                      ? null
                                      : () => _openSummary(
                                          context,
                                          neighbours.next!,
                                          replace: true,
                                        ),
                                  icon: const Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Next'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

void _openSummary(
  BuildContext context,
  NotionSummaryRecord summary, {
  bool replace = false,
}) {
  final location = libraryLocation(
    summary.id,
    title: summary.title,
    url: summary.url,
  );
  if (replace) {
    context.pushReplacement(location);
  } else {
    context.go(location);
  }
}

_SummaryNeighbours _summaryNeighbours(
  NotionSummaryRecord? current,
  List<NotionSummaryRecord> all,
) {
  if (current == null) return const _SummaryNeighbours();
  final subjectId = current.subjectIds.firstOrNull;
  final sameSubject =
      all.where((summary) {
        final candidate = summary.subjectIds.firstOrNull;
        return candidate == subjectId;
      }).toList()..sort((a, b) {
        final byDate = (a.date ?? DateTime(0)).compareTo(b.date ?? DateTime(0));
        return byDate == 0 ? a.id.compareTo(b.id) : byDate;
      });
  final index = sameSubject.indexWhere((summary) => summary.id == current.id);
  if (index < 0) return const _SummaryNeighbours();
  return _SummaryNeighbours(
    previous: index > 0 ? sameSubject[index - 1] : null,
    next: index + 1 < sameSubject.length ? sameSubject[index + 1] : null,
  );
}

class _SummaryNeighbours {
  const _SummaryNeighbours({this.previous, this.next});
  final NotionSummaryRecord? previous;
  final NotionSummaryRecord? next;
}

class _NotionBlock extends StatelessWidget {
  const _NotionBlock(this.block);
  final NotionContentBlock block;

  @override
  Widget build(BuildContext context) {
    if (block.type == 'divider') return const Divider(height: 32);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final headingLevel = switch (block.type) {
      'heading_1' => 1,
      'heading_2' => 2,
      'heading_3' => 3,
      _ => 0,
    };
    final style = switch (headingLevel) {
      1 => theme.textTheme.headlineSmall,
      2 => theme.textTheme.titleLarge,
      3 => theme.textTheme.titleMedium,
      _ => theme.textTheme.bodyLarge,
    };
    final richText = _NotionRichText(
      fallback: block.text,
      spans: block.spans,
      style: style,
    );

    Widget child;
    switch (block.type) {
      case 'callout':
        child = DecoratedBox(
          decoration: BoxDecoration(
            color:
                _notionBackgroundColor(block.color) ??
                scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (block.icon case final icon? when icon.trim().isNotEmpty)
                  Text(icon, style: theme.textTheme.titleMedium)
                else
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.bookmark_outline_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                  ),
                const SizedBox(width: 10),
                Expanded(child: richText),
              ],
            ),
          ),
        );
      case 'code':
        child = DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (block.language case final language?
                    when language.trim().isNotEmpty &&
                        language.toLowerCase() != 'plain text') ...[
                  Text(
                    language,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                _NotionRichText(
                  fallback: block.text,
                  spans: block.spans,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                    fontFamilyFallback: const ['Consolas', 'Menlo', 'Manrope'],
                  ),
                ),
              ],
            ),
          ),
        );
      case 'equation':
        child = Align(
          alignment: Alignment.center,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: SelectableText(
                block.text,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontFamily: 'monospace',
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ),
        );
      case 'quote':
        child = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 3, color: scheme.outlineVariant),
            const SizedBox(width: 12),
            Expanded(child: richText),
          ],
        );
      case 'to_do':
        child = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                block.checked == true
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
                size: 20,
                color: scheme.primary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: richText),
          ],
        );
      case 'bulleted_list_item':
        child = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(width: 4),
            Text('•', style: style),
            const SizedBox(width: 10),
            Expanded(child: richText),
          ],
        );
      case 'numbered_list_item':
        child = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${block.depth + 1}.', style: style),
            const SizedBox(width: 10),
            Expanded(child: richText),
          ],
        );
      default:
        child = richText;
    }

    final background = _notionBackgroundColor(block.color);
    if (background != null &&
        block.type != 'callout' &&
        block.type != 'code' &&
        block.type != 'equation') {
      child = DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: child,
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        12.0 * block.depth,
        headingLevel > 0 ? 20 : 6,
        0,
        6,
      ),
      child: child,
    );
  }
}

class _NotionRichText extends StatefulWidget {
  const _NotionRichText({
    required this.fallback,
    required this.spans,
    required this.style,
  });

  final String fallback;
  final List<NotionRichTextSpan> spans;
  final TextStyle? style;

  @override
  State<_NotionRichText> createState() => _NotionRichTextState();
}

class _NotionRichTextState extends State<_NotionRichText> {
  final Map<String, TapGestureRecognizer> _recognizers = {};

  @override
  void dispose() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _recognizer(String url) => _recognizers.putIfAbsent(
    url,
    () => TapGestureRecognizer()
      ..onTap = () async {
        final opened = await launchTrustedUrl(
          url,
          allowedHosts: _trustedNotionContentHosts,
        );
        if (!opened && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not open this link safely.')),
          );
        }
      },
  );

  @override
  Widget build(BuildContext context) {
    final spans = widget.spans.isEmpty
        ? [NotionRichTextSpan(text: widget.fallback)]
        : widget.spans;
    return SelectableText.rich(
      TextSpan(
        style: widget.style,
        children: [
          for (final span in spans)
            TextSpan(
              text: span.text,
              style: _inlineStyle(context, widget.style, span),
              recognizer: span.href == null ? null : _recognizer(span.href!),
            ),
        ],
      ),
    );
  }
}

TextStyle _inlineStyle(
  BuildContext context,
  TextStyle? base,
  NotionRichTextSpan span,
) {
  final decorations = <TextDecoration>[
    if (span.underline || span.href != null) TextDecoration.underline,
    if (span.strikethrough) TextDecoration.lineThrough,
  ];
  return (base ?? const TextStyle()).copyWith(
    fontWeight: span.bold ? FontWeight.w700 : null,
    fontStyle: span.italic ? FontStyle.italic : null,
    decoration: decorations.isEmpty
        ? null
        : TextDecoration.combine(decorations),
    fontFamily: span.code ? 'monospace' : null,
    color: _notionTextColor(span.color),
    backgroundColor: span.code
        ? Theme.of(context).colorScheme.surfaceContainerHighest
        : _notionBackgroundColor(span.color),
  );
}

Color? _notionTextColor(String? color) => switch (color) {
  'gray' => Colors.grey.shade700,
  'brown' => Colors.brown.shade700,
  'orange' => Colors.orange.shade800,
  'yellow' => Colors.amber.shade800,
  'green' => Colors.green.shade700,
  'blue' => Colors.blue.shade700,
  'purple' => Colors.purple.shade700,
  'pink' => Colors.pink.shade600,
  'red' => Colors.red.shade700,
  _ => null,
};

Color? _notionBackgroundColor(String? color) => switch (color) {
  'gray_background' => Colors.grey.withValues(alpha: 0.16),
  'brown_background' => Colors.brown.withValues(alpha: 0.14),
  'orange_background' => Colors.orange.withValues(alpha: 0.15),
  'yellow_background' => Colors.amber.withValues(alpha: 0.18),
  'green_background' => Colors.green.withValues(alpha: 0.14),
  'blue_background' => Colors.blue.withValues(alpha: 0.14),
  'purple_background' => Colors.purple.withValues(alpha: 0.14),
  'pink_background' => Colors.pink.withValues(alpha: 0.14),
  'red_background' => Colors.red.withValues(alpha: 0.14),
  _ => null,
};

class _LibraryError extends StatelessWidget {
  const _LibraryError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => EmptyState(
    icon: Icons.cloud_off_rounded,
    title: context.l10n.libraryLoadError,
    message: message,
    action: FilledButton.icon(
      onPressed: onRetry,
      icon: const Icon(Icons.refresh_rounded, size: 18),
      label: Text(context.l10n.tryAgain),
    ),
  );
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({
    this.message = 'No summaries match these filters.',
    this.onClear,
  });
  final String message;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => EmptyState(
    icon: Icons.menu_book_outlined,
    title: 'Nothing to show',
    message: message,
    action: onClear == null
        ? null
        : OutlinedButton(
            onPressed: onClear,
            child: const Text('Clear filters'),
          ),
  );
}
