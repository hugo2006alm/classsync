import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/academic/academic_account_guard.dart';
import '../../core/integrations/notion/notion_client.dart';
import '../../core/integrations/fireflies/fireflies_client.dart';
import '../../core/integrations/relay/account_sync_client.dart';
import '../../core/providers.dart';
import '../../core/security/trusted_url_launcher.dart';
import '../../core/security/secure_credential_store.dart';
import '../../domain/settings/app_settings.dart';
import '../../domain/settings/fireflies_connection.dart';
import '../../domain/sync/sync_models.dart';
import '../../l10n/classsync_localization.dart';
import '../../platform/mobile/background_sync.dart';

class SetupWizard extends ConsumerStatefulWidget {
  const SetupWizard({super.key});

  @override
  ConsumerState<SetupWizard> createState() => _SetupWizardState();
}

class _SetupWizardState extends ConsumerState<SetupWizard> {
  final _pageController = PageController();
  final _setupErrorKey = GlobalKey();
  final _firefliesController = TextEditingController();
  final _firefliesNameController = TextEditingController(text: 'My Fireflies');
  final _geminiController = TextEditingController();
  final _notionController = TextEditingController();
  final _portalUsernameController = TextEditingController();
  final _portalPasswordController = TextEditingController();
  final _moodleUsernameController = TextEditingController();
  final _moodlePasswordController = TextEditingController();
  final _relayUrlController = TextEditingController(
    text: AppSettings.productionRelayBaseUrl,
  );
  final _relayTokenController = TextEditingController();
  final _modelController = TextEditingController(
    text: AppSettings.defaults.summaryModel,
  );
  final _accountCodeController = TextEditingController();
  final _accountNameController = TextEditingController();
  final _primaryFirefliesId = const Uuid().v4();

  var _page = 0;
  var _busy = false;
  String? _error;
  List<NotionDataSource> _dataSources = const [];
  String? _subjectsId;
  String? _summariesId;
  var _addMetadata = true;
  var _notifications = true;
  var _launchWithWindows = true;
  var _startMinimized = true;
  var _backgroundMobile = true;
  var _academicIntegrationsEnabled = false;
  var _joinAccount = false;
  var _joinedExistingAccount = false;
  var _recoveryEntry = false;
  var _localAcademicOnly = false;
  List<int> get _flow => _recoveryEntry
      ? const [0, 6, 7, 8]
      : _localAcademicOnly
      ? const [0, 4, 8]
      : const [0, 5, 6, 1, 2, 3, 4, 7, 8];
  SyncAccount? _syncAccount;
  AccountWebhookConfig? _webhookConfig;
  AccountRegistrationPolicy? _registrationPolicy;
  FirefliesIdentity? _primaryFirefliesIdentity;
  List<String> _recoveryMissingConnections = const [];

  List<_StepDefinition> _stepsFor(BuildContext context) => <_StepDefinition>[
    _StepDefinition(context.l10n.setupStepWelcome, Icons.waving_hand_outlined),
    const _StepDefinition('Fireflies', Icons.mic_none_rounded),
    const _StepDefinition('Gemini', Icons.auto_awesome_outlined),
    const _StepDefinition('Notion', Icons.account_tree_outlined),
    _StepDefinition(context.l10n.setupStepAcademic, Icons.school_outlined),
    _StepDefinition(context.l10n.setupStepRelay, Icons.cloud_queue_outlined),
    _StepDefinition(context.l10n.setupStepAccount, Icons.devices_rounded),
    _StepDefinition(context.l10n.setupStepAutomation, Icons.tune_rounded),
    _StepDefinition(
      context.l10n.setupStepReady,
      Icons.check_circle_outline_rounded,
    ),
  ];

  @override
  void dispose() {
    _pageController.dispose();
    _firefliesController.dispose();
    _firefliesNameController.dispose();
    _geminiController.dispose();
    _notionController.dispose();
    _portalUsernameController.dispose();
    _portalPasswordController.dispose();
    _moodleUsernameController.dispose();
    _moodlePasswordController.dispose();
    _relayUrlController.dispose();
    _relayTokenController.dispose();
    _modelController.dispose();
    _accountCodeController.dispose();
    _accountNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final steps = _stepsFor(context);
    return Scaffold(
      body: ColoredBox(
        color: scheme.surface,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 920;
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1180),
                  child: Padding(
                    padding: EdgeInsets.all(wide ? 24 : 12),
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: wide
                          ? Row(
                              children: [
                                SizedBox(
                                  width: 300,
                                  child: _SetupRail(
                                    current: _flow.indexOf(_page),
                                    steps: _flow.map((i) => steps[i]).toList(),
                                  ),
                                ),
                                Expanded(child: _setupPanel(compact: false)),
                              ],
                            )
                          : _setupPanel(compact: true),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _setupPanel({required bool compact}) => Padding(
    padding: EdgeInsets.fromLTRB(
      compact ? 18 : 48,
      compact ? 18 : 32,
      compact ? 18 : 48,
      compact ? 16 : 28,
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        // With the keyboard open, reserve space for the actual step and both
        // actions rather than decorative header/arrow chrome at large text.
        final condensed = constraints.maxHeight < 360;
        return Column(
          children: [
            _SetupHeader(
              current: _flow.indexOf(_page),
              total: _flow.length,
              compact: compact,
              condensed: condensed,
            ),
            SizedBox(height: condensed ? 6 : 18),
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _welcome(),
                  _fireflies(),
                  _gemini(),
                  _notion(),
                  _academicConnections(),
                  _relay(),
                  _account(),
                  _automation(),
                  _ready(),
                ],
              ),
            ),
            SizedBox(height: condensed ? 6 : 16),
            _SetupFooter(
              page: _page,
              busy: _busy,
              onBack: _back,
              onNext: _next,
              condensed: condensed,
            ),
          ],
        );
      },
    ),
  );

  Widget? _errorFor(int page) => _page == page && _error != null
      ? KeyedSubtree(
          key: _setupErrorKey,
          child: _InlineError(message: _error!),
        )
      : null;

  void _showSetupError(String message) {
    if (!mounted) return;
    setState(() => _error = message);
    // Keep the error in the current scrollable step, not outside the
    // limited keyboard viewport. Back/continue remain visible.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final errorContext = _setupErrorKey.currentContext;
      if (errorContext != null) {
        unawaited(Scrollable.ensureVisible(errorContext, alignment: 0));
      }
    });
  }

  Widget _welcome() => _StepBody(
    error: _errorFor(0),
    eyebrow: context.l10n.setupWelcomeEyebrow,
    icon: Icons.auto_stories_rounded,
    title: context.l10n.setupWelcomeTitle,
    description: context.l10n.setupWelcomeDescription,
    child: Column(
      children: [
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.school_outlined),
            label: Text(context.l10n.setupLocalOnly),
            onPressed: _busy ? null : _selectLocalAcademicWorkspace,
          ),
        ),
        Text(context.l10n.setupLocalOnlyHelp),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.devices_rounded),
            label: Text(context.l10n.setupRecovery),
            onPressed: _busy
                ? null
                : () {
                    setState(() {
                      _recoveryEntry = true;
                      _localAcademicOnly = false;
                      _joinAccount = true;
                      _page = 6;
                      _error = null;
                    });
                    _pageController.jumpToPage(6);
                  },
          ),
        ),
        Text(context.l10n.setupRecoveryHelp),
        const SizedBox(height: 14),
        _GuideCard(
          title: context.l10n.setupLectureGuide,
          items: [
            context.l10n.setupGuideFireflies,
            context.l10n.setupGuideGemini,
            context.l10n.setupGuideNotion,
          ],
        ),
        const SizedBox(height: 14),
        _InfoStrip(
          icon: Icons.info_outline_rounded,
          message: context.l10n.setupLectureDataNotice,
        ),
        const SizedBox(height: 10),
        _InfoStrip(
          icon: Icons.check_circle_outline_rounded,
          message: context.l10n.setupRelayRegistration,
        ),
        const SizedBox(height: 10),
        _InfoStrip(
          icon: Icons.lock_outline_rounded,
          message: context.l10n.setupPrivacyDisclosure,
        ),
      ],
    ),
  );

  Future<AppSettings> _requireFreshLocalAcademicProfile(
    AppLocalizations l10n,
  ) async {
    final database = ref.read(databaseProvider);
    final settings = await database.readSettings();
    final store = ref.read(credentialStoreProvider);
    final incompatible = FormatException(l10n.setupLocalIncompatible);
    if (settings.setupComplete ||
        settings.notionSubjectsDataSourceId != null ||
        settings.notionSummariesDataSourceId != null ||
        (settings.relayBaseUrl != null &&
            settings.relayBaseUrl != AppSettings.productionRelayBaseUrl)) {
      throw incompatible;
    }
    // A removed pairing can still have a durable causal checkpoint. Never
    // reinterpret it as a new local profile, even without secure material.
    try {
      await database.guardLegacyManualAcademicWrite();
    } on FormatException {
      throw incompatible;
    }
    // Never overwrite or detach an existing/partial lecture or recovery
    // profile merely because the user chose a local workspace.
    for (final key in const [
      CredentialKey.syncLocalOwnerId,
      CredentialKey.syncAccountId,
      CredentialKey.syncAccountAuthSecret,
      CredentialKey.syncEncryptionKey,
      CredentialKey.syncDeviceId,
      CredentialKey.syncConfigRevision,
      CredentialKey.syncJobsRevision,
      CredentialKey.relayDeviceToken,
      CredentialKey.relayDeviceCredential,
      CredentialKey.firefliesApiKey,
      CredentialKey.firefliesConnections,
      CredentialKey.geminiApiKey,
      CredentialKey.notionToken,
    ]) {
      if ((await store.read(key))?.isNotEmpty == true) throw incompatible;
    }
    final row = await database
        .customSelect('SELECT EXISTS(SELECT 1 FROM sync_jobs) AS has_jobs')
        .getSingle();
    if (row.read<int>('has_jobs') != 0) throw incompatible;
    return settings;
  }

  Future<void> _selectLocalAcademicWorkspace() async {
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AcademicAccountGuard.exclusive(
        () => _requireFreshLocalAcademicProfile(l10n),
      );
      if (!mounted) return;
      setState(() {
        _localAcademicOnly = true;
        _academicIntegrationsEnabled = true;
        _page = 4;
      });
      _pageController.jumpToPage(4);
    } catch (error) {
      _showSetupError(
        error is FormatException
            ? error.message
            : l10n.setupLocalOwnershipFailed,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _fireflies() => _StepBody(
    error: _errorFor(1),
    eyebrow: 'FIREFLIES SOURCE',
    icon: Icons.mic_none_rounded,
    title: 'Bring in your lectures.',
    description:
        'ClassSync uses your API key to find completed meetings and fetch speaker-aware transcripts.',
    child: Column(
      children: [
        const _GuideCard(
          title: 'In Fireflies',
          items: [
            'Open Settings → Personal → Developer settings.',
            'Copy your API key.',
            'Keep this page open for Webhooks V2 values shown below.',
          ],
        ),
        const SizedBox(height: 16),
        _SecretField(
          controller: _firefliesController,
          label: 'Fireflies API key',
          hint: 'Paste the key from Developer settings',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _firefliesNameController,
          maxLength: FirefliesConnection.maxNameLength,
          decoration: const InputDecoration(
            labelText: 'Connection name',
            hintText: 'My Fireflies',
            helperText:
                'Use a person or account name so transcript ownership is clear.',
          ),
        ),
        const SizedBox(height: 12),
        const _InfoStrip(
          icon: Icons.sync_rounded,
          message:
              'Polling is always enabled. Realtime webhook improves latency but is not required.',
        ),
        if (_webhookConfig != null) ...[
          const SizedBox(height: 12),
          _firefliesWebhookSetup(),
        ],
      ],
    ),
  );

  Widget _firefliesWebhookSetup() => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Realtime webhook · manual setup'),
          const SizedBox(height: 8),
          const Text(
            'In Fireflies Webhooks V2, use these values, subscribe only to meeting.transcribed, save, then run Test Webhook.',
          ),
          const SizedBox(height: 14),
          SelectableText('URL\n${_webhookConfig!.webhookUrl}'),
          const SizedBox(height: 10),
          const Text('Signing secret\n••••••••••••'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => Clipboard.setData(
                  ClipboardData(text: _webhookConfig!.webhookUrl),
                ),
                icon: const Icon(Icons.link_rounded),
                label: const Text('Copy URL'),
              ),
              OutlinedButton.icon(
                onPressed: () => Clipboard.setData(
                  ClipboardData(text: _webhookConfig!.signingSecret),
                ),
                icon: const Icon(Icons.key_rounded),
                label: const Text('Copy secret'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _gemini() => _StepBody(
    error: _errorFor(2),
    eyebrow: 'AI',
    icon: Icons.auto_awesome_rounded,
    title: 'Shape raw speech into notes.',
    description:
        'Gemini matches each lecture to an active subject and produces structured study notes in Portuguese.',
    child: Column(
      children: [
        const _GuideCard(
          title: 'In Google AI Studio',
          items: [
            'Open the API keys page.',
            'Create or copy a Gemini API key.',
            'Paste it below. ClassSync checks available models without generating content.',
            'If the preferred model is unavailable, the next supported model is selected automatically.',
          ],
        ),
        const SizedBox(height: 16),
        _SecretField(
          controller: _geminiController,
          label: 'Gemini API key',
          hint: 'Usually starts with AIza',
        ),
        const SizedBox(height: 12),
        Card(
          child: ExpansionTile(
            leading: const Icon(Icons.tune_rounded),
            title: const Text('Advanced model setting'),
            subtitle: const Text(
              'The recommended default is already selected.',
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              DropdownButtonFormField<String>(
                key: const ValueKey('setup-gemini-model'),
                initialValue: _modelController.text,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Summary model',
                  helperText:
                      'ClassSync uses a faster Flash-Lite model for class identification.',
                ),
                items: _setupGeminiModels(_modelController.text)
                    .map(
                      (option) => DropdownMenuItem(
                        value: option.id,
                        child: Text(
                          option.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (value) {
                  if (value != null) _modelController.text = value;
                },
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _notion() => _StepBody(
    error: _errorFor(3),
    eyebrow: 'DESTINATION',
    icon: Icons.account_tree_outlined,
    title: 'Point to your study workspace.',
    description:
        'ClassSync discovers the databases that your integration can access. It will never recreate or rename your existing workspace.',
    child: Column(
      children: [
        SizedBox(
          width: double.infinity,
          child: FilledButton.tonalIcon(
            onPressed: _busy
                ? null
                : () => launchTrustedUrl(
                    'https://checker-dryer-7e3.notion.site/ClassSync-Template-3d387b0ef0908153a466c7aa2f8f7332',
                    allowedHosts: const {'notion.site'},
                  ),
            icon: const Icon(Icons.content_copy_rounded),
            label: const Text('Duplicate the ClassSync Notion template'),
          ),
        ),
        const SizedBox(height: 14),
        const _GuideCard(
          title: 'In Notion',
          items: [
            'Open the template above and choose Duplicate into your own workspace.',
            'Create an internal integration at notion.so/my-integrations.',
            'Copy its internal integration secret.',
            'Open your ClassSync Template page, choose ••• → Connections, and add the integration.',
          ],
        ),
        const SizedBox(height: 16),
        _SecretField(
          controller: _notionController,
          label: 'Notion integration token',
          hint: 'Paste the internal integration secret',
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _discoverNotion,
            icon: const Icon(Icons.search_rounded),
            label: const Text('Discover shared databases'),
          ),
        ),
        if (_dataSources.isNotEmpty) ...[
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            key: ValueKey('subjects-$_subjectsId'),
            initialValue: _subjectsId,
            decoration: const InputDecoration(labelText: 'Lista de Cadeiras'),
            items: _dataSources
                .map(
                  (source) => DropdownMenuItem(
                    value: source.id,
                    child: Text(source.name),
                  ),
                )
                .toList(),
            onChanged: (value) => setState(() => _subjectsId = value),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey('summaries-$_summariesId'),
            initialValue: _summariesId,
            decoration: const InputDecoration(
              labelText: 'Histórico de Resumos',
            ),
            items: _dataSources
                .map(
                  (source) => DropdownMenuItem(
                    value: source.id,
                    child: Text(source.name),
                  ),
                )
                .toList(),
            onChanged: (value) => setState(() => _summariesId = value),
          ),
          const SizedBox(height: 12),
          CheckboxListTile(
            value: _addMetadata,
            onChanged: (value) => setState(() => _addMetadata = value ?? false),
            contentPadding: EdgeInsets.zero,
            title: const Text('Add “Fireflies ID” for safer duplicate checks'),
            subtitle: const Text(
              'Recommended. This only adds one text property; no existing property is renamed or removed.',
            ),
          ),
          const SizedBox(height: 8),
          const _InfoStrip(
            icon: Icons.rule_rounded,
            message:
                'Required: Lista de Cadeiras needs Nome, Ano, Semestre and Status. Histórico de Resumos needs Nome, Data and Cadeira.',
          ),
        ],
      ],
    ),
  );

  Widget _relay() => _StepBody(
    error: _errorFor(5),
    eyebrow: 'CLASSSYNC INFRASTRUCTURE',
    icon: Icons.cloud_queue_rounded,
    title: 'Choose your relay.',
    description: context.l10n.setupRelayRegistration,
    child: Column(
      children: [
        Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.verified_user_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hosted ClassSync relay',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      const SelectableText(AppSettings.productionRelayBaseUrl),
                      const SizedBox(height: 6),
                      Text(context.l10n.setupRelayPolicyCheck),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _SecretField(
          controller: _relayTokenController,
          label: 'Invite / registration token (optional)',
          hint: 'Leave blank unless your relay requires one',
        ),
        const SizedBox(height: 10),
        const _InfoStrip(
          icon: Icons.info_outline_rounded,
          message:
              'ClassSync detects whether the selected relay is open, invite-only, or token-protected before creating your account.',
        ),
        const SizedBox(height: 12),
        Card(
          child: ExpansionTile(
            leading: const Icon(Icons.dns_outlined),
            title: const Text('Use a different relay'),
            subtitle: const Text('Self-hosting or staging.'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              TextField(
                controller: _relayUrlController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Custom relay URL',
                  prefixIcon: Icon(Icons.link_rounded),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _academicConnections() => _StepBody(
    error: _errorFor(4),
    eyebrow: context.l10n.setupAcademicEyebrow,
    icon: Icons.school_outlined,
    title: context.l10n.setupAcademicTitle,
    description: _localAcademicOnly
        ? context.l10n.setupAcademicLocalDescription
        : context.l10n.setupAcademicFullDescription,
    child: Column(
      children: [
        if (!_localAcademicOnly)
          SwitchListTile(
            title: Text(context.l10n.setupAcademicToggle),
            subtitle: Text(context.l10n.setupAcademicToggleHelp),
            value: _academicIntegrationsEnabled,
            onChanged: (value) =>
                setState(() => _academicIntegrationsEnabled = value),
          ),
        if (_academicIntegrationsEnabled) ...[
          _InfoStrip(
            icon: Icons.lock_outline_rounded,
            message: _localAcademicOnly
                ? context.l10n.setupAcademicLocalPrivacy
                : context.l10n.setupAcademicPairedPrivacy,
          ),
          const SizedBox(height: 14),
          Card(
            child: ExpansionTile(
              initiallyExpanded: true,
              leading: const Icon(Icons.account_balance_outlined),
              title: const Text('ISEP Portal'),
              subtitle: Text(context.l10n.setupPortalSubtitle),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                TextField(
                  controller: _portalUsernameController,
                  autofillHints: const [AutofillHints.username],
                  decoration: InputDecoration(
                    labelText: context.l10n.setupPortalUsername,
                    helperText: context.l10n.setupPortalUsernameHelp,
                  ),
                ),
                const SizedBox(height: 12),
                _SecretField(
                  controller: _portalPasswordController,
                  label: context.l10n.setupPortalPassword,
                  hint: context.l10n.setupPortalPasswordHint,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ExpansionTile(
              leading: const Icon(Icons.hub_outlined),
              title: const Text('Moodle ISEP'),
              subtitle: Text(context.l10n.setupMoodleSubtitle),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() {
                      _moodleUsernameController.text =
                          _portalUsernameController.text;
                      _moodlePasswordController.text =
                          _portalPasswordController.text;
                    }),
                    icon: const Icon(Icons.copy_all_outlined),
                    label: Text(context.l10n.setupUsePortalCredentials),
                  ),
                ),
                TextField(
                  controller: _moodleUsernameController,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: context.l10n.setupMoodleUsername,
                    hintText: context.l10n.setupMoodleUsernameHint,
                    prefixIcon: Icon(Icons.person_outline_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                _SecretField(
                  controller: _moodlePasswordController,
                  label: context.l10n.setupMoodlePassword,
                  hint: context.l10n.setupMoodlePasswordHint,
                ),
                const SizedBox(height: 10),
                Text(context.l10n.setupMoodleTokenHelp),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(context.l10n.setupConnectLater),
        ],
      ],
    ),
  );

  Widget _account() => _StepBody(
    error: _errorFor(6),
    eyebrow: context.l10n.setupAccountEyebrow,
    icon: Icons.devices_rounded,
    title: _recoveryEntry
        ? context.l10n.setupAccountRestoreTitle
        : context.l10n.setupAccountNewTitle,
    description: context.l10n.setupAccountDescription,
    child: Column(
      children: [
        if (!_joinAccount && _syncAccount == null) ...[
          TextField(
            controller: _accountNameController,
            textCapitalization: TextCapitalization.words,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: context.l10n.setupAccountName,
              hintText: context.l10n.setupAccountNameHint,
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (!_recoveryEntry)
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(
                value: false,
                icon: Icon(Icons.add_rounded),
                label: Text(context.l10n.setupAccountNew),
              ),
              ButtonSegment(
                value: true,
                icon: Icon(Icons.devices_rounded),
                label: Text(context.l10n.setupAccountJoin),
              ),
            ],
            selected: {_joinAccount},
            onSelectionChanged: _syncAccount == null
                ? (values) => setState(() => _joinAccount = values.first)
                : null,
          ),
        if (_joinAccount && _syncAccount == null) ...[
          Text(context.l10n.setupAccountRecoveryHelp),
          const SizedBox(height: 14),
          TextField(
            controller: _accountCodeController,
            obscureText: true,
            decoration: InputDecoration(
              labelText: context.l10n.setupAccountCode,
              hintText: 'CS1.…',
            ),
          ),
          ExpansionTile(
            title: Text(context.l10n.setupCustomRelay),
            children: [
              TextField(
                controller: _relayUrlController,
                decoration: InputDecoration(
                  labelText: context.l10n.setupRelayUrl,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy || _syncAccount != null ? null : _prepareAccount,
            icon: Icon(_joinAccount ? Icons.login_rounded : Icons.lock_rounded),
            label: Text(
              _joinAccount
                  ? context.l10n.setupJoinAccount
                  : context.l10n.setupCreateAccount,
            ),
          ),
        ),
        if (_syncAccount != null && !_joinAccount) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.l10n.setupAccountRecoveryTitle),
                  const SizedBox(height: 8),
                  Text(context.l10n.setupAccountSaveCodeHelp),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => Clipboard.setData(
                          ClipboardData(text: _syncAccount!.recoveryCode),
                        ),
                        icon: const Icon(Icons.save_alt_rounded),
                        label: Text(context.l10n.setupCopyRecoveryCode),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          _InfoStrip(
            icon: Icons.security_rounded,
            message: context.l10n.setupRecoveryCodeSecurity,
          ),
        ],
      ],
    ),
  );

  Future<void> _prepareAccount() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_joinAccount &&
          (_accountNameController.text.trim().isEmpty ||
              _accountNameController.text.trim().length > 80)) {
        throw const FormatException(
          'Enter an account name of 80 characters or fewer.',
        );
      }
      final client = ref.read(accountSyncClientProvider);
      final store = ref.read(credentialStoreProvider);
      final baseUrl = _relayUrlController.text.trim();
      final policy = _joinAccount
          ? null
          : (_registrationPolicy ??
                await client.registrationPolicy(baseUrl: baseUrl));
      final account = _joinAccount
          ? await client.joinAccount(
              baseUrl: baseUrl,
              recoveryCode: _accountCodeController.text,
              store: store,
            )
          : await client.createAccount(
              baseUrl: baseUrl,
              registrationCredential: policy!.needsCredential
                  ? _relayTokenController.text.trim()
                  : null,
              store: store,
            );
      ref.invalidate(syncAccountProvider);
      if (_joinAccount) {
        await ref
            .read(deviceSyncServiceProvider)
            .restoreConfiguration(baseUrl: baseUrl);
        final restoredCredentials = ref.read(credentialStoreProvider);
        final restoredStates = await Future.wait([
          restoredCredentials.isConfigured(CredentialKey.moodleToken),
          restoredCredentials.isConfigured(CredentialKey.portalUsername),
          restoredCredentials.isConfigured(CredentialKey.portalPassword),
        ]);
        _recoveryMissingConnections = [
          if (!restoredStates[0]) 'Moodle',
          if (!(restoredStates[1] && restoredStates[2])) 'ISEP Portal',
        ];
      }
      final webhook = _joinAccount
          ? null
          : await client.webhookConfig(baseUrl: baseUrl, account: account);
      if (!mounted) return;
      setState(() {
        _syncAccount = account;
        _joinedExistingAccount = _joinAccount;
        _webhookConfig = webhook;
        if (_joinAccount) _page = 7;
      });
      if (_joinAccount) _pageController.jumpToPage(7);
    } catch (error) {
      _showSetupError(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _automation() => _StepBody(
    error: _errorFor(7),
    eyebrow: 'PREFERENCES',
    icon: Icons.settings_suggest_rounded,
    title: 'Choose how quietly it works.',
    description:
        'Successful automation stays out of your way. Reviews and failures remain visible and actionable.',
    child: Card(
      child: Column(
        children: [
          SwitchListTile.adaptive(
            value: _notifications,
            onChanged: (value) => setState(() => _notifications = value),
            title: const Text('Problem and review notifications'),
            subtitle: const Text('Successful syncs remain silent.'),
          ),
          if (Platform.isWindows) ...[
            const Divider(),
            SwitchListTile.adaptive(
              value: _launchWithWindows,
              onChanged: (value) => setState(() => _launchWithWindows = value),
              title: const Text('Launch with Windows'),
              subtitle: const Text(
                'Open ClassSync after signing in to this PC.',
              ),
            ),
            SwitchListTile.adaptive(
              value: _startMinimized,
              onChanged: (value) => setState(() => _startMinimized = value),
              title: const Text('Start minimized'),
              subtitle: const Text(
                'Stay in the system tray at Windows sign-in.',
              ),
            ),
          ],
          if (Platform.isAndroid) ...[
            const Divider(),
            SwitchListTile.adaptive(
              value: _backgroundMobile,
              onChanged: (value) => setState(() => _backgroundMobile = value),
              title: const Text('Background mobile sync'),
              subtitle: const Text(
                'Android may defer work to protect battery.',
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _ready() => _localAcademicOnly
      ? _StepBody(
          error: _errorFor(8),
          eyebrow: context.l10n.setupReadyEyebrow,
          icon: Icons.check_circle_outline_rounded,
          title: context.l10n.setupLocalReadyTitle,
          description: context.l10n.setupLocalReadyDescription,
          child: _InfoStrip(
            icon: Icons.lock_outline_rounded,
            message: context.l10n.setupLocalReadyPrivacy,
          ),
        )
      : _StepBody(
          error: _errorFor(8),
          eyebrow: 'READY',
          icon: Icons.check_circle_outline_rounded,
          title: 'Your study desk is ready.',
          description:
              'Finish setup and ClassSync will perform its first sync. Healthy runs stay quiet; anything uncertain waits for your review.',
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  _ReadyRow(
                    Icons.mic_none_rounded,
                    _joinedExistingAccount
                        ? 'Fireflies sources restored'
                        : 'Fireflies source verified',
                  ),
                  const SizedBox(height: 12),
                  _ReadyRow(
                    Icons.auto_awesome_rounded,
                    _joinedExistingAccount
                        ? 'Gemini configuration restored'
                        : 'Gemini model verified',
                  ),
                  const SizedBox(height: 12),
                  const _ReadyRow(
                    Icons.account_tree_outlined,
                    'Notion databases mapped',
                  ),
                  const SizedBox(height: 12),
                  const _ReadyRow(
                    Icons.webhook_rounded,
                    'This device can reach the relay',
                  ),
                  if (_joinedExistingAccount &&
                      (ref
                              .watch(settingsProvider)
                              .valueOrNull
                              ?.academicIntegrationsEnabled ??
                          false)) ...[
                    const SizedBox(height: 12),
                    _ReadyRow(
                      Icons.school_outlined,
                      _recoveryMissingConnections.isEmpty
                          ? 'Moodle and Portal credentials restored'
                          : 'Recovery complete · reconnect ${_recoveryMissingConnections.join(' and ')}',
                    ),
                  ],
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Divider(),
                  ),
                  _ReadyRow(
                    Icons.notifications_none_rounded,
                    _notifications
                        ? 'Review and failure notifications enabled'
                        : 'Notifications disabled',
                  ),
                  const SizedBox(height: 12),
                  const _ReadyRow(
                    Icons.history_rounded,
                    '48-hour recovery polling enabled',
                  ),
                ],
              ),
            ),
          ),
        );

  Future<void> _next() async {
    final l10n = context.l10n;
    setState(() => _error = null);
    try {
      setState(() => _busy = true);
      switch (_page) {
        case 1:
          if (_firefliesController.text.trim().isEmpty ||
              _firefliesController.text.trim().length >
                  FirefliesConnection.maxApiKeyLength ||
              _firefliesNameController.text.trim().isEmpty ||
              _firefliesNameController.text.trim().length >
                  FirefliesConnection.maxNameLength) {
            throw const FormatException(
              'Enter a Fireflies API key and connection name.',
            );
          }
          _primaryFirefliesIdentity = await ref
              .read(firefliesClientProvider)
              .testConnection(_firefliesController.text.trim());
        case 2:
          if (_geminiController.text.trim().isEmpty ||
              _modelController.text.trim().isEmpty) {
            throw const FormatException('Enter Gemini API key and model.');
          }
          final selectedModel = await ref
              .read(geminiClientProvider)
              .testConnection(
                apiKey: _geminiController.text.trim(),
                model: _modelController.text.trim(),
              );
          _modelController.text = selectedModel;
        case 3:
          if (_dataSources.isEmpty) await _discoverNotion();
          if (_subjectsId == null || _summariesId == null) {
            throw const FormatException('Select both Notion databases.');
          }
          await ref
              .read(notionClientProvider)
              .validateDataSources(
                token: _notionController.text.trim(),
                subjectsDataSourceId: _subjectsId!,
                summariesDataSourceId: _summariesId!,
                metadataEnabled: _addMetadata,
              );
        case 4:
          if (_localAcademicOnly) {
            await AcademicAccountGuard.exclusive(
              () => _requireFreshLocalAcademicProfile(l10n),
            );
          }
          if (!_academicIntegrationsEnabled) break;
          final portalUser = _portalUsernameController.text.trim();
          final portalPassword = _portalPasswordController.text;
          if (portalUser.isNotEmpty || portalPassword.isNotEmpty) {
            if (portalUser.isEmpty || portalPassword.isEmpty) {
              throw FormatException(l10n.setupPortalBothFields);
            }
            await ref
                .read(academicHubActionsProvider)
                .connectPortal(username: portalUser, password: portalPassword);
          }
          final moodleUser = _moodleUsernameController.text.trim();
          final moodlePassword = _moodlePasswordController.text;
          if (moodleUser.isNotEmpty || moodlePassword.isNotEmpty) {
            if (moodleUser.isEmpty || moodlePassword.isEmpty) {
              throw FormatException(l10n.setupMoodleBothFields);
            }
            try {
              await ref
                  .read(academicHubActionsProvider)
                  .connectMoodle(
                    username: moodleUser,
                    password: moodlePassword,
                  );
            } finally {
              _moodlePasswordController.clear();
            }
          }
        case 5:
          final relayUrl = _relayUrlController.text.trim();
          if (relayUrl.isEmpty) {
            throw const FormatException('Enter a ClassSync relay URL.');
          }
          final policy = await ref
              .read(accountSyncClientProvider)
              .registrationPolicy(baseUrl: relayUrl);
          if (policy.needsCredential &&
              _relayTokenController.text.trim().isEmpty) {
            throw FormatException(
              policy.mode == AccountRegistrationMode.invite
                  ? 'This relay requires an invite code.'
                  : 'This relay requires a registration token.',
            );
          }
          _registrationPolicy = policy;
        case 6:
          if (_syncAccount == null ||
              (!_joinedExistingAccount && _webhookConfig == null)) {
            throw const FormatException(
              'Create or join your private ClassSync account first.',
            );
          }
        case 8:
          if (_localAcademicOnly) {
            await _finishLocalAcademicWorkspace(l10n);
          } else {
            await _finish();
          }
          return;
      }
      final currentIndex = _flow.indexOf(_page);
      if (currentIndex < _flow.length - 1) {
        setState(() => _page = _flow[currentIndex + 1]);
        _pageController.jumpToPage(_page);
      }
    } catch (error) {
      _showSetupError(
        error is FormatException ? error.message : error.toString(),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _discoverNotion() async {
    final token = _notionController.text.trim();
    if (token.isEmpty) {
      throw const FormatException('Enter a Notion integration token.');
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final notion = ref.read(notionClientProvider);
      await notion.testConnection(token);
      final sources = await notion.searchDataSources(token: token);
      if (!mounted) return;
      setState(() {
        _dataSources = sources;
        _subjectsId = sources
            .where((source) => source.name == 'Lista de Cadeiras')
            .firstOrNull
            ?.id;
        _summariesId = sources
            .where((source) => source.name == 'Histórico de Resumos')
            .firstOrNull
            ?.id;
      });
      if (sources.isEmpty) {
        throw const FormatException(
          'No Notion databases found. Share the ISEP page with the integration, then try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finishLocalAcademicWorkspace(AppLocalizations l10n) async {
    final database = ref.read(databaseProvider);
    final completed = await AcademicAccountGuard.exclusive(() async {
      final current = await _requireFreshLocalAcademicProfile(l10n);
      final settings = current.copyWith(
        setupComplete: true,
        academicIntegrationsEnabled: true,
        relayBaseUrl: null,
        notionSubjectsDataSourceId: null,
        notionSummariesDataSourceId: null,
        notionMetadataEnabled: false,
        useAiClassification: false,
        backgroundMobileSync: false,
        notificationsEnabled: false,
        launchWithWindows: false,
        startMinimized: false,
      );
      // Save locally; no relay/account sync, Notion writes, or lecture
      // credentials are necessary for the explicit local mode.
      await database.transaction(() async {
        await database.guardLegacyManualAcademicWrite();
        await database.saveSettings(settings);
      });
      return settings;
    });
    try {
      await configureMobileBackgroundSync(completed);
    } catch (_) {
      // The persisted admission guard is authoritative if native work
      // cancellation is temporarily unavailable.
    }
  }

  Future<void> _finish() async {
    final credentialStore = ref.read(credentialStoreProvider);
    final settingsController = ref.read(settingsControllerProvider);
    final notificationService = ref.read(notificationServiceProvider);
    final syncController = ref.read(syncControllerProvider.notifier);
    final notionToken = _notionController.text.trim();
    if (_addMetadata && !_joinedExistingAccount) {
      await ref
          .read(notionClientProvider)
          .addFirefliesIdProperty(
            token: notionToken,
            summariesDataSourceId: _summariesId!,
          );
    }
    if (!_joinedExistingAccount) {
      await credentialStore.writeAll({
        CredentialKey.geminiApiKey: _geminiController.text.trim(),
        CredentialKey.notionToken: notionToken,
      });
      await credentialStore.writeFirefliesConnections([
        FirefliesConnection(
          id: _primaryFirefliesId,
          name: _firefliesNameController.text.trim(),
          apiKey: _firefliesController.text.trim(),
          firefliesUserId: _primaryFirefliesIdentity?.userId,
          accountEmail: _primaryFirefliesIdentity?.email,
          validatedAt: DateTime.now().toUtc(),
        ),
      ]);
    }
    final restored = _joinedExistingAccount
        ? await ref.read(databaseProvider).readSettings()
        : AppSettings.defaults;
    final settings = restored.copyWith(
      displayName: _joinedExistingAccount
          ? restored.displayName
          : _accountNameController.text.trim(),
      setupComplete: true,
      launchWithWindows: _launchWithWindows,
      startMinimized: _startMinimized,
      backgroundMobileSync: _backgroundMobile,
      notificationsEnabled: _notifications,
      academicIntegrationsEnabled: _joinedExistingAccount
          ? restored.academicIntegrationsEnabled
          : _academicIntegrationsEnabled,
      classificationModel: _joinedExistingAccount
          ? restored.classificationModel
          : AppSettings.defaults.classificationModel,
      summaryModel: _joinedExistingAccount
          ? restored.summaryModel
          : _modelController.text.trim(),
      notionMetadataEnabled: _joinedExistingAccount
          ? restored.notionMetadataEnabled
          : _addMetadata,
      notionSubjectsDataSourceId: _joinedExistingAccount
          ? restored.notionSubjectsDataSourceId
          : _subjectsId,
      notionSummariesDataSourceId: _joinedExistingAccount
          ? restored.notionSummariesDataSourceId
          : _summariesId,
      relayBaseUrl: _relayUrlController.text.trim(),
    );
    if (_notifications || _backgroundMobile) {
      await notificationService.requestPermissions();
    }
    await configureMobileBackgroundSync(settings);
    await settingsController.save(settings);
    ref.invalidate(syncAccountProvider);
    ref.invalidate(firefliesConnectionsProvider);
    ref.invalidate(academicConnectionStateProvider);
    for (final key in CredentialKey.values) {
      ref.invalidate(credentialConfiguredProvider(key));
    }
    unawaited(syncController.run(SyncReason.manual));
  }

  void _back() {
    if (_page == 0) return;
    setState(() {
      _error = null;
      if (_recoveryEntry && _page == 6) {
        _page = 0;
        _recoveryEntry = false;
        _joinAccount = false;
      } else {
        _page = _flow[_flow.indexOf(_page) - 1];
        if (_page == 0) _localAcademicOnly = false;
      }
    });
    _pageController.jumpToPage(_page);
  }
}

class _StepDefinition {
  const _StepDefinition(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _SetupRail extends StatelessWidget {
  const _SetupRail({required this.current, required this.steps});
  final int current;
  final List<_StepDefinition> steps;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.primary,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 30, 24, 26),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: scheme.onPrimary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Icon(
                              Icons.auto_stories_rounded,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'ClassSync',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(color: scheme.onPrimary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 36),
                    Text(
                      context.l10n.setupRailTitle,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.onPrimary.withValues(alpha: 0.78),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 14),
                    for (var index = 0; index < steps.length; index++)
                      _RailStep(
                        step: steps[index],
                        index: index,
                        current: current,
                        last: index == steps.length - 1,
                      ),
                    const Spacer(),
                    Icon(Icons.lock_outline_rounded, color: scheme.onPrimary),
                    const SizedBox(height: 10),
                    Text(
                      context.l10n.setupRailPrivacyTitle,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: scheme.onPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.l10n.setupRailPrivacy,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onPrimary.withValues(alpha: 0.78),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RailStep extends StatelessWidget {
  const _RailStep({
    required this.step,
    required this.index,
    required this.current,
    required this.last,
  });
  final _StepDefinition step;
  final int index;
  final int current;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = index == current;
    final complete = index < current;
    final foreground = scheme.onPrimary;
    return Semantics(
      label: context.l10n.setupStepSemantics(
        index + 1,
        step.label,
        complete
            ? context.l10n.setupStepCompleted
            : selected
            ? context.l10n.setupStepCurrent
            : context.l10n.setupStepUpcoming,
      ),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            SizedBox(
              width: 30,
              height: 48,
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  if (!last)
                    Positioned(
                      top: 24,
                      bottom: 0,
                      child: Container(
                        width: 2,
                        color: foreground.withValues(alpha: 0.24),
                      ),
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: selected
                          ? scheme.secondary
                          : complete
                          ? foreground
                          : scheme.primary,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: foreground.withValues(
                          alpha: complete ? 1 : 0.55,
                        ),
                        width: 2,
                      ),
                    ),
                    child: SizedBox.square(
                      dimension: 26,
                      child: Icon(
                        complete ? Icons.check_rounded : step.icon,
                        size: 14,
                        color: complete
                            ? scheme.primary
                            : selected
                            ? scheme.onSecondary
                            : foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                step.label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: foreground.withValues(alpha: selected ? 1 : 0.72),
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SetupHeader extends StatelessWidget {
  const _SetupHeader({
    required this.current,
    required this.total,
    required this.compact,
    this.condensed = false,
  });
  final int current;
  final int total;
  final bool compact;
  final bool condensed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (condensed) {
      return Row(
        children: [
          Expanded(
            child: LinearProgressIndicator(
              semanticsLabel: context.l10n.setupProgress,
              value: (current + 1) / total,
              minHeight: 5,
              backgroundColor: scheme.surfaceContainer,
              color: scheme.secondary,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${current + 1} / $total',
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ],
      );
    }
    return Column(
      children: [
        Row(
          children: [
            if (compact) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    Icons.auto_stories_rounded,
                    size: 20,
                    color: scheme.onPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'ClassSync',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ] else
              Expanded(
                child: Text(
                  context.l10n.setupProgress,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(width: 8),
            Text(
              '${current + 1} / $total',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: (current + 1) / total,
            minHeight: 5,
            backgroundColor: scheme.surfaceContainer,
            color: scheme.secondary,
          ),
        ),
      ],
    );
  }
}

class _SetupFooter extends StatelessWidget {
  const _SetupFooter({
    required this.page,
    required this.busy,
    required this.onBack,
    required this.onNext,
    this.condensed = false,
  });
  final int page;
  final bool busy;
  final VoidCallback onBack;
  final VoidCallback onNext;
  final bool condensed;

  @override
  Widget build(BuildContext context) {
    final label = switch (page) {
      0 => context.l10n.setupStart,
      >= 1 && <= 3 => context.l10n.setupTestContinue,
      4 => context.l10n.setupSaveSkip,
      5 => context.l10n.setupCheckRelayContinue,
      6 => context.l10n.setupContinue,
      7 => context.l10n.setupContinue,
      _ => context.l10n.setupFinish,
    };
    if (condensed) {
      // Text-only controls retain their full accessible names and stop the
      // decorative icons from squeezing translated labels into many lines.
      return Row(
        children: [
          if (page > 0) ...[
            Flexible(
              flex: 2,
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 8,
                  ),
                ),
                onPressed: busy ? null : onBack,
                child: Text(
                  context.l10n.setupBack,
                  style: TextStyle(
                    fontSize: Theme.of(context).textTheme.labelMedium?.fontSize,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            flex: 3,
            child: FilledButton(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 10,
                ),
              ),
              onPressed: busy ? null : onNext,
              child: busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      label,
                      style: TextStyle(
                        fontSize: Theme.of(
                          context,
                        ).textTheme.labelMedium?.fontSize,
                      ),
                      textAlign: TextAlign.center,
                    ),
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        if (page > 0)
          Flexible(
            child: TextButton.icon(
              onPressed: busy ? null : onBack,
              icon: const Icon(Icons.arrow_back_rounded),
              label: Text(context.l10n.setupBack),
            ),
          ),
        const SizedBox(width: 8),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: busy ? null : onNext,
              icon: busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      page == 8
                          ? Icons.check_rounded
                          : Icons.arrow_forward_rounded,
                    ),
              label: Text(label),
            ),
          ),
        ),
      ],
    );
  }
}

class _StepBody extends StatelessWidget {
  const _StepBody({
    required this.eyebrow,
    required this.icon,
    required this.title,
    required this.description,
    required this.child,
    this.error,
  });
  final String eyebrow;
  final IconData icon;
  final String title;
  final String description;
  final Widget child;
  final Widget? error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 650),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (error != null) ...[error!, const SizedBox(height: 12)],
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(icon, size: 18, color: scheme.primary),
                    Text(
                      eyebrow,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.displaySmall,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  description,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                child,
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard({required this.title, required this.items});
  final String title;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            for (var index = 0; index < items.length; index++) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 22,
                    child: Text(
                      '${index + 1}.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(items[index])),
                ],
              ),
              if (index < items.length - 1) const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }
}

class _InfoStrip extends StatelessWidget {
  const _InfoStrip({required this.icon, required this.message});
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SecretField extends StatefulWidget {
  const _SecretField({
    required this.controller,
    required this.label,
    required this.hint,
  });
  final TextEditingController controller;
  final String label;
  final String hint;

  @override
  State<_SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<_SecretField> {
  var _obscure = true;

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    obscureText: _obscure,
    enableSuggestions: false,
    autocorrect: false,
    decoration: InputDecoration(
      labelText: widget.label,
      hintText: widget.hint,
      prefixIcon: const Icon(Icons.key_rounded),
      suffixIcon: IconButton(
        onPressed: () => setState(() => _obscure = !_obscure),
        tooltip: _obscure ? 'Show credential' : 'Hide credential',
        icon: Icon(
          _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        ),
      ),
    ),
  );
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(Icons.error_outline_rounded, color: scheme.onErrorContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onErrorContainer,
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

class _ReadyRow extends StatelessWidget {
  const _ReadyRow(this.icon, this.label);
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, color: Theme.of(context).colorScheme.primary),
      const SizedBox(width: 12),
      Expanded(child: Text(label)),
      Icon(
        Icons.check_rounded,
        size: 18,
        color: Theme.of(context).colorScheme.primary,
      ),
    ],
  );
}

List<GeminiModelOption> _setupGeminiModels(String currentModel) {
  if (geminiTextModels.any((option) => option.id == currentModel)) {
    return geminiTextModels;
  }
  return [
    GeminiModelOption(
      id: currentModel,
      label: '$currentModel (restored)',
      description: 'Model restored from this account.',
    ),
    ...geminiTextModels,
  ];
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
