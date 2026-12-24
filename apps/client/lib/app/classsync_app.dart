import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../l10n/classsync_localization.dart';
import '../core/updates/update_prompt.dart';
import '../domain/settings/app_settings.dart';
import '../domain/sync/sync_models.dart';
import '../features/setup/setup_wizard.dart';
import '../features/sync/lecture_connectivity.dart';
import 'router/app_router.dart';
import 'theme/appearance.dart';
import 'theme/classsync_theme.dart';

class ClassSyncApp extends ConsumerStatefulWidget {
  const ClassSyncApp({super.key});

  @override
  ConsumerState<ClassSyncApp> createState() => _ClassSyncAppState();
}

class _ClassSyncAppState extends ConsumerState<ClassSyncApp>
    with WidgetsBindingObserver {
  DateTime? _lastResumeSync;
  DateTime? _lastUpdateCheck;
  bool _modelPromptOpen = false;
  bool? _wasOnline;
  bool _networkReturned = false;

  void _recoverAcademic({bool resumed = false}) {
    final s = ref.read(settingsProvider).valueOrNull;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (s == null ||
        !s.setupComplete ||
        !s.automaticSync ||
        !s.academicIntegrationsEnabled ||
        _wasOnline == false ||
        (!resumed &&
            lifecycle != null &&
            lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    final reconnected = _networkReturned;
    _networkReturned = false;
    unawaited(
      ref
          .read(academicSyncServiceProvider)
          .recoverVisible(reconnected: reconnected)
          .catchError((Object _) {
            /* A later foreground event can retry. */
          }),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _scheduleUpdateCheck();
    _recoverAcademic(resumed: true);
    final now = DateTime.now();
    if (_lastResumeSync != null &&
        now.difference(_lastResumeSync!) < const Duration(seconds: 30)) {
      return;
    }
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null ||
        !settings.setupComplete ||
        !settings.automaticSync) {
      return;
    }
    _lastResumeSync = now;
    unawaited(
      ref.read(syncControllerProvider.notifier).run(SyncReason.appResume),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<bool>>(lectureOfflineProvider, (_, next) {
      final offline = next.valueOrNull;
      if (offline == null) return;
      final previous = _wasOnline;
      _wasOnline = !offline;
      if (previous == false && !offline) {
        _networkReturned = true;
        _recoverAcademic();
      }
    });
    ref.listen<ModelRetryPrompt?>(modelRetryPromptProvider, (previous, next) {
      if (next == null || _modelPromptOpen) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_handleModelRetryPrompt(next));
      });
    });
    final settings = ref.watch(settingsProvider);
    return settings.when(
      loading: () => _materialApp(const _LaunchScreen()),
      error: (error, stack) => _materialApp(_BootstrapError(error: error)),
      data: (value) {
        if (!value.setupComplete) return _materialApp(const SetupWizard());
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _scheduleUpdateCheck(),
        );
        return MaterialApp.router(
          debugShowCheckedModeBanner: false,
          title: 'ClassSync',
          localizationsDelegates: classSyncLocalizationDelegates,
          supportedLocales: classSyncSupportedLocales,
          theme: ClassSyncTheme.light(),
          darkTheme: ClassSyncTheme.dark(),
          themeMode: ref.watch(appearanceProvider).value ?? ThemeMode.system,
          routerConfig: ref.watch(routerProvider),
        );
      },
    );
  }

  void _scheduleUpdateCheck() {
    if (!mounted) return;
    final now = DateTime.now();
    if (_lastUpdateCheck != null &&
        now.difference(_lastUpdateCheck!) < const Duration(hours: 24)) {
      return;
    }
    final context = rootNavigatorKey.currentContext;
    if (context == null) return;
    _lastUpdateCheck = now;
    unawaited(
      checkForUpdates(
        context,
        credentials: ref.read(credentialStoreProvider),
        silent: true,
      ),
    );
  }

  Future<void> _handleModelRetryPrompt(ModelRetryPrompt prompt) async {
    if (!mounted ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      _clearModelPrompt(prompt);
      return;
    }
    final dialogContext = rootNavigatorKey.currentContext;
    if (dialogContext == null) {
      _clearModelPrompt(prompt);
      return;
    }
    _modelPromptOpen = true;
    try {
      final selectedModel = await _showModelRetryDialog(dialogContext, prompt);
      _clearModelPrompt(prompt);
      if (selectedModel == null || !mounted) return;
      final settings = await ref.read(settingsProvider.future);
      final updated = prompt.operation == GeminiOperation.classification
          ? settings.copyWith(classificationModel: selectedModel)
          : settings.copyWith(summaryModel: selectedModel);
      await ref.read(settingsControllerProvider).save(updated);
      await ref.read(syncCoordinatorProvider).retryJob(prompt.jobId);
      if (mounted) {
        ref.read(routerProvider).go('/sync/${prompt.jobId}');
      }
    } catch (error) {
      final currentContext = rootNavigatorKey.currentContext;
      if (currentContext != null && currentContext.mounted) {
        ScaffoldMessenger.of(currentContext).showSnackBar(
          SnackBar(
            content: Text(currentContext.l10n.retryFailed(error.toString())),
          ),
        );
      }
    } finally {
      _modelPromptOpen = false;
    }
  }

  void _clearModelPrompt(ModelRetryPrompt prompt) {
    if (ref.read(modelRetryPromptProvider) == prompt) {
      ref.read(modelRetryPromptProvider.notifier).state = null;
    }
  }

  MaterialApp _materialApp(Widget home) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'ClassSync',
    localizationsDelegates: classSyncLocalizationDelegates,
    supportedLocales: classSyncSupportedLocales,
    theme: ClassSyncTheme.light(),
    darkTheme: ClassSyncTheme.dark(),
    themeMode: ref.watch(appearanceProvider).value ?? ThemeMode.system,
    home: home,
  );
}

Future<String?> _showModelRetryDialog(
  BuildContext context,
  ModelRetryPrompt prompt,
) {
  var selectedModel = _nextGeminiModel(prompt.currentModel);
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) {
        final selected = geminiTextModels.firstWhere(
          (model) => model.id == selectedModel,
        );
        final operation = prompt.operation == GeminiOperation.classification
            ? context.l10n.classIdentification
            : context.l10n.summaryGeneration;
        return AlertDialog(
          title: Text(context.l10n.retryModelTitle),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.retryModelSummary(
                    operation,
                    prompt.attemptCount,
                    geminiModelLabel(prompt.currentModel),
                  ),
                ),
                const SizedBox(height: 8),
                Text(prompt.message),
                const SizedBox(height: 18),
                DropdownButtonFormField<String>(
                  initialValue: selectedModel,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.l10n.retryModelLabel,
                  ),
                  items: geminiTextModels
                      .map(
                        (model) => DropdownMenuItem(
                          value: model.id,
                          child: Text(model.label),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => selectedModel = value);
                    }
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  selected.description,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                prompt.retryScheduled
                    ? context.l10n.keepScheduledRetry
                    : context.l10n.keepCurrentModel,
              ),
            ),
            FilledButton(
              onPressed: selectedModel == prompt.currentModel
                  ? null
                  : () => Navigator.pop(context, selectedModel),
              child: Text(context.l10n.switchRetryNow),
            ),
          ],
        );
      },
    ),
  );
}

String _nextGeminiModel(String current) {
  final index = geminiTextModels.indexWhere((model) => model.id == current);
  if (index >= 0 && index + 1 < geminiTextModels.length) {
    return geminiTextModels[index + 1].id;
  }
  return geminiTextModels.first.id;
}

class _LaunchScreen extends StatelessWidget {
  const _LaunchScreen();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Semantics(
        label: context.l10n.starting,
        child: const CircularProgressIndicator(),
      ),
    ),
  );
}

class _BootstrapError extends StatelessWidget {
  const _BootstrapError({required this.error});
  final Object error;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 44),
              const SizedBox(height: 16),
              Text(
                context.l10n.localDatabaseOpenFailed,
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(error.toString(), textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    ),
  );
}
