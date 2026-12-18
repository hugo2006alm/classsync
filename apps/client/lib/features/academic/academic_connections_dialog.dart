import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../domain/academic/academic_hub_actions.dart';

Future<void> showAcademicConnectionsDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final connections = await ref.read(academicConnectionStateProvider.future);
  final username = await ref
      .read(academicHubActionsProvider)
      .readPortalUsername();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _AcademicConnectionsDialog(
      initialUsername: username,
      portalConfigured: connections.portalConfigured,
      moodleConfigured: connections.moodleConfigured,
    ),
  );
}

class _AcademicConnectionsDialog extends ConsumerStatefulWidget {
  const _AcademicConnectionsDialog({
    required this.initialUsername,
    required this.portalConfigured,
    required this.moodleConfigured,
  });

  final String initialUsername;
  final bool portalConfigured;
  final bool moodleConfigured;

  @override
  ConsumerState<_AcademicConnectionsDialog> createState() =>
      _AcademicConnectionsDialogState();
}

class _AcademicConnectionsDialogState
    extends ConsumerState<_AcademicConnectionsDialog> {
  late final _username = TextEditingController(text: widget.initialUsername);
  final _password = TextEditingController();
  final _otherUsername = TextEditingController();
  final _otherPassword = TextEditingController();
  late bool _portalConfigured = widget.portalConfigured;
  late bool _moodleConfigured = widget.moodleConfigured;
  late bool _editing = !widget.portalConfigured && !widget.moodleConfigured;
  late bool _includeMoodle = widget.moodleConfigured;
  bool _busy = false;
  String? _portalError;
  String? _moodleError;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _otherUsername.dispose();
    _otherPassword.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_busy, child: _dialog());

  Widget _dialog() => AlertDialog(
    title: const Text('ISEP connection'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Use your ISEP login. Portal and Moodle are read-only.'),
            const SizedBox(height: 20),
            if (_editing) ...[
              TextField(
                controller: _username,
                enabled: !_busy,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'ISEP username or email',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Password',
                  helperText: _portalConfigured
                      ? 'Leave blank only for the same Portal account.'
                      : 'Portal password and Moodle token stay in OS secure storage.',
                ),
              ),
              const SizedBox(height: 20),
            ],
            _ConnectionPanel(
              icon: Icons.account_balance_outlined,
              title: 'Portal',
              configured: _portalConfigured,
              error: _portalError,
              children: const [],
            ),
            const SizedBox(height: 8),
            _ConnectionPanel(
              icon: Icons.school_outlined,
              title: 'Moodle',
              configured: _moodleConfigured,
              error: _moodleError,
              children: const [],
            ),
            const SizedBox(height: 12),
            if (_editing)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Also connect Moodle'),
                subtitle: const Text('Optional · include assignments'),
                value: _includeMoodle,
                onChanged: _busy
                    ? null
                    : (v) => setState(() => _includeMoodle = v),
              ),
            if (_editing && _includeMoodle)
              ExpansionTile(
                title: const Text('Different Moodle account'),
                subtitle: const Text(
                  'For external accounts or a separate Moodle identity',
                ),
                children: [
                  TextField(
                    controller: _otherUsername,
                    enabled: !_busy,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Moodle username',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _otherPassword,
                    enabled: !_busy,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Moodle password',
                    ),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _connect(separate: true),
                    child: const Text('Connect this Moodle account'),
                  ),
                ],
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      if (!_editing)
        OutlinedButton.icon(
          onPressed: () => setState(() => _editing = true),
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Manage sources'),
        ),
      if (_editing)
        FilledButton.icon(
          onPressed: _busy ? null : () => _connect(),
          icon: _busy
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.link),
          label: Text(
            _busy
                ? 'Connecting…'
                : _includeMoodle
                ? 'Connect Portal and Moodle'
                : 'Connect Portal',
          ),
        ),
    ],
  );

  Future<void> _connect({bool separate = false}) async {
    setState(() {
      _busy = true;
      _portalError = null;
      _moodleError = null;
    });
    final actions = ref.read(academicHubActionsProvider);
    final login = _username.text;
    final password = _password.text;
    final otherLogin = _otherUsername.text;
    final otherPassword = _otherPassword.text;
    final withMoodle = separate || _includeMoodle;
    var connected = false;
    try {
      if (!separate) {
        try {
          await actions.connectPortal(
            username: login,
            password: password.isEmpty ? null : password,
          );
          connected = true;
          if (mounted) setState(() => _portalConfigured = true);
        } on AcademicActionFailure catch (error) {
          if (mounted) setState(() => _portalError = error.message);
        }
      }
      if (!mounted) return;
      if (withMoodle) {
        try {
          if (separate && otherPassword.isEmpty) {
            throw const AcademicActionFailure(
              'Enter the separate Moodle password.',
            );
          }
          await actions.connectMoodle(
            username: separate ? otherLogin : login,
            password: separate ? otherPassword : password,
          );
          connected = true;
          if (mounted) setState(() => _moodleConfigured = true);
        } on AcademicActionFailure catch (error) {
          if (mounted) setState(() => _moodleError = error.message);
        }
      }
      if (!mounted) return;
      // Successful source changes invalidate status in the service, even when
      // this presentation has been removed during the connection attempt.
      if (connected) {
        // Do not block or refetch the whole Portal after checking credentials.
        final service = ref.read(academicSyncServiceProvider);
        unawaited(service.recoverVisible().catchError((Object _) {}));
      }
    } finally {
      if (mounted) {
        _password.clear();
        _otherPassword.clear();
        setState(() {
          _busy = false;
          if ((_portalConfigured || _moodleConfigured) &&
              _portalError == null &&
              _moodleError == null) {
            _editing = false;
          }
        });
      }
    }
  }
}

class _ConnectionPanel extends StatelessWidget {
  const _ConnectionPanel({
    required this.icon,
    required this.title,
    required this.configured,
    required this.children,
    this.error,
  });

  final IconData icon;
  final String title;
  final bool configured;
  final String? error;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(child: Icon(icon)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  configured ? 'Connected' : 'Not configured',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: configured
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (children.isNotEmpty) const SizedBox(height: 12),
            ...children,
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(error!, style: TextStyle(color: scheme.error)),
            ],
          ],
        ),
      ),
    );
  }
}
