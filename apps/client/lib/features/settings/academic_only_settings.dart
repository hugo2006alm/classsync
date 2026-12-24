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
      subtitle: 'Local academic workspace',
      child: current.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Text('Academic preferences are unavailable.'),
        data: (settings) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Your records stay on this device. Lecture automation and account sync are not configured.',
            ),
            const SizedBox(height: 18),
            Card(
              child: ListTile(
                leading: const Icon(Icons.school_outlined),
                title: const Text('ISEP Portal and Moodle'),
                subtitle: const Text('Read-only academic sources · optional'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showAcademicConnectionsDialog(context, ref),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  SwitchListTile.adaptive(
                    title: const Text('Refresh academic sources automatically'),
                    subtitle: const Text('Keep connected sources up to date.'),
                    value: settings.automaticSync,
                    onChanged: (value) => _save(
                      context,
                      ref,
                      settings.copyWith(automaticSync: value),
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile.adaptive(
                    title: const Text('Academic reminders'),
                    subtitle: const Text('Optional local notifications.'),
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
                title: const Text('Check for updates'),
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

  void _showError(BuildContext context) =>
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save this preference.')),
      );
}
