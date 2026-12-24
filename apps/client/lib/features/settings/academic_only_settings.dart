import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/updates/update_prompt.dart';
import '../../domain/settings/app_settings.dart';
import '../../l10n/classsync_localization.dart';
import '../academic/academic_connections_dialog.dart';
import '../shared/page_frame.dart';

/// Settings available before a user has configured any lecture or relay
/// account. The academic connection dialog remains the existing read-only
/// source workflow.
class AcademicOnlySettingsScreen extends ConsumerWidget {
  const AcademicOnlySettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(settingsProvider);
    return PageFrame(
      folio: AtlasFolio.settings,
      title: context.l10n.navSettings,
      subtitle: context.l10n.localAcademicWorkspace,
      child: current.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Text(context.l10n.localAcademicPreferencesUnavailable),
        data: (settings) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.l10n.localAcademicScope),
            const SizedBox(height: 18),
            Card(
              child: ListTile(
                leading: const Icon(Icons.school_outlined),
                title: Text(context.l10n.localAcademicConnections),
                subtitle: Text(context.l10n.localAcademicOptionalSources),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showAcademicConnectionsDialog(context, ref),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  SwitchListTile.adaptive(
                    title: Text(context.l10n.localAcademicAutoRefresh),
                    subtitle: Text(context.l10n.localAcademicAutoRefreshHelp),
                    value: settings.automaticSync,
                    onChanged: (value) => _save(
                      context,
                      ref,
                      settings.copyWith(automaticSync: value),
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile.adaptive(
                    title: Text(context.l10n.localAcademicReminders),
                    subtitle: Text(context.l10n.localAcademicRemindersHelp),
                    value: settings.notificationsEnabled,
                    onChanged: (value) async {
                      if (value) {
                        try {
                          await ref
                              .read(notificationServiceProvider)
                              .requestPermissions();
                        } catch (_) {
                          if (context.mounted) {
                            _showError(context);
                          }
                          return;
                        }
                      }
                      if (!context.mounted) return;
                      await _save(
                        context,
                        ref,
                        settings.copyWith(notificationsEnabled: value),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.system_update_outlined),
                title: Text(context.l10n.checkForUpdates),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => checkForUpdates(
                  context,
                  credentials: ref.read(credentialStoreProvider),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    AppSettings settings,
  ) async {
    try {
      await ref.read(settingsControllerProvider).save(settings);
    } catch (_) {
      if (context.mounted) _showError(context);
    }
  }

  void _showError(BuildContext context) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(context.l10n.preferenceSaveFailed)));
}
