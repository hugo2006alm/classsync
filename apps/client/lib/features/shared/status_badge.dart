import 'package:material_ui/material_ui.dart';

import '../../domain/sync/sync_models.dart';

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key});
  final SyncJobStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, color, icon) = switch (status) {
      SyncJobStatus.success || SyncJobStatus.duplicate => (
        'Completed',
        scheme.primary,
        Icons.check_circle_rounded,
      ),
      SyncJobStatus.needsReview => (
        'Needs review',
        scheme.tertiary,
        Icons.help_rounded,
      ),
      SyncJobStatus.failedRetryable || SyncJobStatus.failedTerminal => (
        'Failed',
        scheme.error,
        Icons.error_rounded,
      ),
      SyncJobStatus.corrupt => (
        'Invalid status',
        scheme.error,
        Icons.error_outline_rounded,
      ),
      SyncJobStatus.ignored => ('Ignored', scheme.outline, Icons.block_rounded),
      _ when status.isProcessing => (
        'Processing',
        scheme.primary,
        Icons.autorenew_rounded,
      ),
      _ => ('Pending', scheme.secondary, Icons.schedule_rounded),
    };
    return Semantics(
      label: 'Status: $label',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
