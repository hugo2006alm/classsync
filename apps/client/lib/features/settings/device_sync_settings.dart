import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/integrations/relay/account_sync_client.dart';
import '../../core/providers.dart';
import '../../core/security/secure_credential_store.dart';
import '../../domain/settings/app_settings.dart';
import '../../l10n/classsync_localization.dart';

class DeviceSyncSettings extends ConsumerStatefulWidget {
  const DeviceSyncSettings({required this.settings, super.key});
  final AppSettings settings;

  @override
  ConsumerState<DeviceSyncSettings> createState() => _DeviceSyncSettingsState();
}

class _DeviceSyncSettingsState extends ConsumerState<DeviceSyncSettings> {
  bool _busy = false;
  String? _message;
  String? _partialDisconnectOwner;

  @override
  Widget build(BuildContext context) {
    final accountValue = ref.watch(syncAccountProvider);
    return accountValue.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => Text(error.toString()),
      data: (account) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: account == null
                  ? _disconnected(context)
                  : _connected(context, account),
            ),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!, style: Theme.of(context).textTheme.bodyMedium),
          ],
          const SizedBox(height: 18),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.l10n.recoveryScopeFollowingTitle),
                  const SizedBox(height: 8),
                  Text(context.l10n.recoveryScopeSynced),
                  const SizedBox(height: 14),
                  Text(context.l10n.recoveryScopeLocalTitle),
                  const SizedBox(height: 8),
                  Text(context.l10n.recoveryScopeLocal),
                  const SizedBox(height: 14),
                  Text(context.l10n.recoveryScopeDataActionsTitle),
                  const SizedBox(height: 8),
                  Text(context.l10n.recoveryScopeDisconnect),
                  const SizedBox(height: 8),
                  Text(context.l10n.recoveryPurgeTitle),
                  Text(context.l10n.recoveryPurgeHelp),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _disconnected(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        context.l10n.recoveryAccountNoAccount,
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      Text(context.l10n.recoveryAccountJoinHelp),
      const SizedBox(height: 8),
      Text(context.l10n.recoveryScopeWarning),
      const SizedBox(height: 18),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          FilledButton.icon(
            onPressed: _busy ? null : _create,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Create my account'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _join,
            icon: const Icon(Icons.devices_rounded),
            label: Text(context.l10n.recoveryJoinWithCode),
          ),
          if (_partialDisconnectOwner != null)
            OutlinedButton(
              onPressed: _busy ? null : () => _disconnect(),
              child: Text(context.l10n.recoveryDisconnectRetry),
            ),
        ],
      ),
    ],
  );

  Widget _connected(BuildContext context, SyncAccount account) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const CircleAvatar(child: Icon(Icons.lock_rounded)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.settings.displayName.trim().isEmpty
                      ? 'Private device account'
                      : widget.settings.displayName,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text('ClassSync account · ${account.id.substring(0, 8)}'),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Text(context.l10n.recoveryAccountConnectedHelp),
      const SizedBox(height: 8),
      Text(context.l10n.recoveryScopeWarning),
      const SizedBox(height: 16),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          FilledButton.icon(
            onPressed: _busy ? null : _sync,
            icon: const Icon(Icons.sync_rounded),
            label: const Text('Sync devices now'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _editName,
            icon: const Icon(Icons.badge_outlined),
            label: const Text('Edit name'),
          ),
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () => _copy(account.recoveryCode, 'Recovery code copied.'),
            icon: const Icon(Icons.key_rounded),
            label: Text(context.l10n.setupCopyRecoveryCode),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => _disconnect(displayedAccount: account),
            child: Text(context.l10n.recoveryDisconnectDevice),
          ),
        ],
      ),
    ],
  );

  Future<void> _create() async {
    final name = await _requestName();
    if (name == null) return;
    final setupToken = await _requestBootstrapToken();
    if (setupToken == null) return;
    await _run(() async {
      final store = ref.read(credentialStoreProvider);
      final account = await ref
          .read(accountSyncClientProvider)
          .createAccount(
            baseUrl:
                widget.settings.relayBaseUrl ??
                AppSettings.productionRelayBaseUrl,
            setupToken: setupToken,
            store: store,
          );
      _partialDisconnectOwner = null;
      ref.invalidate(syncAccountProvider);
      await ref
          .read(settingsControllerProvider)
          .save(widget.settings.copyWith(displayName: name));
      await ref
          .read(deviceSyncServiceProvider)
          .synchronize(pushConfiguration: true);
      await _copy(
        account.recoveryCode,
        'Account created and recovery code copied. Save it securely.',
      );
    });
  }

  Future<void> _join() async {
    final code = await showDialog<String>(
      context: context,
      builder: (context) => const _RecoveryJoinDialog(),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    await _run(() async {
      await ref
          .read(accountSyncClientProvider)
          .joinAccount(
            baseUrl:
                widget.settings.relayBaseUrl ??
                AppSettings.productionRelayBaseUrl,
            recoveryCode: code,
            store: ref.read(credentialStoreProvider),
          );
      _partialDisconnectOwner = null;
      ref.invalidate(syncAccountProvider);
      try {
        await ref.read(deviceSyncServiceProvider).synchronize();
      } catch (error) {
        for (final key in CredentialKey.values) {
          ref.invalidate(credentialConfiguredProvider(key));
        }
        ref.invalidate(firefliesConnectionsProvider);
        setState(
          () => _message =
              'Account joined. Private settings will retry syncing: $error',
        );
        return;
      }
      for (final key in CredentialKey.values) {
        ref.invalidate(credentialConfiguredProvider(key));
      }
      ref.invalidate(firefliesConnectionsProvider);
      setState(() => _message = 'Device joined and private settings restored.');
    });
  }

  Future<void> _sync() => _run(() async {
    await ref.read(deviceSyncServiceProvider).synchronize();
    ref.invalidate(syncAccountProvider);
    for (final key in CredentialKey.values) {
      ref.invalidate(credentialConfiguredProvider(key));
    }
    ref.invalidate(firefliesConnectionsProvider);
    setState(() => _message = 'Devices are up to date.');
  });

  Future<void> _disconnect({SyncAccount? displayedAccount}) async {
    final owner = displayedAccount?.id ?? _partialDisconnectOwner;
    if (_busy || owner == null) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final client = ref.read(accountSyncClientProvider);
    final store = ref.read(credentialStoreProvider);
    var attempted = false;
    var refreshAccount = false;
    setState(() => _busy = true);
    try {
      final approval = await client.prepareLocalDisconnect(
        store,
        displayedAccount: displayedAccount,
        expectedUnpairedOwner: displayedAccount == null ? owner : null,
      );
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.recoveryDisconnectTitle),
          content: SingleChildScrollView(
            child: Text(
              '${displayedAccount == null ? context.l10n.recoveryDisconnectFinish : context.l10n.recoveryDisconnectStart} '
              '${context.l10n.recoveryDisconnectDetails}',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancelAction),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.recoveryDisconnectAction),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      attempted = true;
      refreshAccount = true;
      await client.disconnect(store, approval: approval);
      if (mounted) {
        setState(() {
          _partialDisconnectOwner = null;
          _message = context.l10n.recoveryDisconnectDone;
        });
      }
    } on LocalDisconnectChanged {
      refreshAccount = true;
      if (mounted) {
        setState(() {
          _partialDisconnectOwner = null;
          _message = context.l10n.recoveryDisconnectChanged;
        });
      }
    } catch (_) {
      refreshAccount = true;
      if (mounted) {
        setState(() {
          if (attempted) _partialDisconnectOwner = owner;
          _message = context.l10n.recoveryDisconnectFailed;
        });
      }
    } finally {
      // The active marker may have been removed even when native storage
      // fails to delete later keys; never keep showing the cached account.
      if (refreshAccount) {
        container.invalidate(syncAccountProvider);
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editName() async {
    final name = await _requestName(current: widget.settings.displayName);
    if (name == null) return;
    await _run(() async {
      await ref
          .read(settingsControllerProvider)
          .save(widget.settings.copyWith(displayName: name));
      setState(() => _message = 'Account name updated.');
    });
  }

  Future<String?> _requestName({String current = ''}) async {
    final controller = TextEditingController(text: current);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Account name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          maxLength: 80,
          decoration: const InputDecoration(
            labelText: 'Your name',
            hintText: 'Shown on Overview and your devices',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return null;
    if (value.isEmpty) {
      setState(() => _message = 'Account name cannot be empty.');
      return null;
    }
    return value;
  }

  Future<String?> _requestBootstrapToken() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create ClassSync account'),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Device API token',
            helperText:
                'Bootstrap credential used once for account creation. It is not saved.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final token = controller.text.trim();
              if (token.length >= 32) Navigator.pop(context, token);
            },
            child: const Text('Create account'),
          ),
        ],
      ),
    );
    controller.dispose();
    return value;
  }

  Future<void> _copy(String value, String message) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) setState(() => _message = message);
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _message = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

/// The input controller belongs to the dialog, not the Future returned by
/// showDialog: that Future completes before the route finishes animating out.
class _RecoveryJoinDialog extends StatefulWidget {
  const _RecoveryJoinDialog();

  @override
  State<_RecoveryJoinDialog> createState() => _RecoveryJoinDialogState();
}

class _RecoveryJoinDialogState extends State<_RecoveryJoinDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.recoveryJoinTitle),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.l10n.recoveryScopeWarning),
        const SizedBox(height: 12),
        TextField(
          controller: _controller,
          autofocus: true,
          obscureText: true,
          decoration: InputDecoration(
            labelText: context.l10n.recoveryCodeLabel,
            hintText: 'CS1.…',
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancelAction),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text),
        child: Text(context.l10n.recoveryJoinAction),
      ),
    ],
  );
}
