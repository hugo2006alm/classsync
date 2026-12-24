import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/classsync_localization.dart';

class AdaptiveAppShell extends StatelessWidget {
  const AdaptiveAppShell({
    required this.location,
    required this.child,
    this.onNavigate,
    this.localAcademicOnly = false,
    super.key,
  });

  final String location;
  final Widget child;
  final ValueChanged<String>? onNavigate;
  final bool localAcademicOnly;

  static const _destinations = <_Destination>[
    _Destination(Icons.home_outlined, Icons.home_rounded, '/overview'),
    _Destination(Icons.school_outlined, Icons.school_rounded, '/classes'),
    _Destination(Icons.menu_book_outlined, Icons.menu_book_rounded, '/library'),
    _Destination(
      Icons.calendar_today_outlined,
      Icons.calendar_month_rounded,
      '/academic',
    ),
    _Destination(Icons.sync_rounded, Icons.sync_rounded, '/sync'),
    _Destination(Icons.tune_rounded, Icons.tune_rounded, '/settings'),
  ];

  List<_Destination> get _visibleDestinations => localAcademicOnly
      ? _destinations
            .where(
              (destination) =>
                  destination.path == '/academic' ||
                  destination.path == '/settings',
            )
            .toList()
      : _destinations;

  int get _selectedIndex {
    final index = _visibleDestinations.indexWhere(
      (destination) => location.startsWith(destination.path),
    );
    return index < 0 ? 0 : index;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scheme = Theme.of(context).colorScheme;
      final desktop = constraints.maxWidth >= 760;
      if (!desktop) {
        final visible = _visibleDestinations;
        final hasMore = visible.length > 4;
        final primaryCount = hasMore ? 4 : visible.length;
        return Scaffold(
          body: SafeArea(bottom: false, child: child),
          bottomNavigationBar: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: scheme.outlineVariant)),
            ),
            child: NavigationBar(
              selectedIndex: !hasMore || _selectedIndex < primaryCount
                  ? _selectedIndex
                  : primaryCount,
              onDestinationSelected: (index) {
                if (index < primaryCount) {
                  _navigate(context, visible[index].path);
                } else {
                  _showTools(context);
                }
              },
              destinations: [
                for (final destination in visible.take(primaryCount))
                  NavigationDestination(
                    icon: Icon(destination.icon),
                    selectedIcon: Icon(destination.selectedIcon),
                    label: destination.label(context.l10n),
                  ),
                if (hasMore)
                  NavigationDestination(
                    key: const ValueKey('navigation-more'),
                    icon: const Icon(Icons.more_horiz),
                    selectedIcon: Icon(
                      _selectedIndex >= primaryCount
                          ? visible[_selectedIndex].selectedIcon
                          : Icons.more_horiz,
                    ),
                    label: _selectedIndex >= primaryCount
                        ? visible[_selectedIndex].label(context.l10n)
                        : context.l10n.more,
                    tooltip: context.l10n.moreDestinations,
                  ),
              ],
            ),
          ),
        );
      }
      final extended = constraints.maxWidth >= 1040;
      return CallbackShortcuts(
        bindings: {
          for (var index = 0; index < _visibleDestinations.length; index++)
            SingleActivator(
              LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + index),
              control: true,
            ): () =>
                _navigate(context, _visibleDestinations[index].path),
        },
        child: Scaffold(
          body: Row(
            children: [
              ColoredBox(
                color: scheme.surfaceContainerLow,
                child: SafeArea(
                  right: false,
                  child: NavigationRail(
                    backgroundColor: Colors.transparent,
                    extended: extended,
                    minWidth: 72,
                    minExtendedWidth: 204,
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: (index) =>
                        _navigate(context, _visibleDestinations[index].path),
                    leading: Padding(
                      padding: EdgeInsets.fromLTRB(
                        extended ? 16 : 12,
                        20,
                        extended ? 16 : 12,
                        28,
                      ),
                      child: _BrandMark(showName: extended),
                    ),
                    destinations: _visibleDestinations
                        .map(
                          (destination) => NavigationRailDestination(
                            icon: Icon(destination.icon),
                            selectedIcon: Icon(destination.selectedIcon),
                            label: Text(destination.label(context.l10n)),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
              VerticalDivider(
                width: 1,
                thickness: 1,
                color: scheme.outlineVariant,
              ),
              Expanded(child: SafeArea(left: false, child: child)),
            ],
          ),
        ),
      );
    },
  );

  Future<void> _showTools(BuildContext context) async {
    final path = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Semantics(
                header: true,
                child: Text(
                  context.l10n.workspaceTools,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
            ),
            for (final item in _visibleDestinations.skip(4))
              ListTile(
                selected:
                    item.path == _visibleDestinations[_selectedIndex].path,
                leading: Icon(item.icon),
                title: Text(item.label(context.l10n)),
                subtitle: Text(
                  item.path == '/sync'
                      ? context.l10n.workspaceSyncSubtitle
                      : context.l10n.workspaceSettingsSubtitle,
                ),
                trailing: const Icon(Icons.arrow_forward_rounded),
                onTap: () => Navigator.pop(context, item.path),
              ),
          ],
        ),
      ),
    );
    if (path != null && context.mounted) _navigate(context, path);
  }

  void _navigate(BuildContext context, String path) {
    final callback = onNavigate;
    if (callback != null) {
      callback(path);
    } else {
      context.go(path);
    }
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark({required this.showName});
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(
              Icons.auto_stories_rounded,
              size: 18,
              color: scheme.onPrimary,
            ),
          ),
        ),
        if (showName) ...[
          const SizedBox(width: 12),
          Text(
            'ClassSync',
            style: text.titleLarge?.copyWith(
              fontFamily: 'Fraunces',
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ],
    );
  }
}

class _Destination {
  const _Destination(this.icon, this.selectedIcon, this.path);
  final IconData icon;
  final IconData selectedIcon;
  final String path;

  String label(AppLocalizations strings) => switch (path) {
    '/overview' => strings.navOverview,
    '/classes' => strings.navClasses,
    '/library' => strings.navLibrary,
    '/academic' => strings.navAcademic,
    '/sync' => strings.navSync,
    '/settings' => strings.navSettings,
    _ => throw StateError('Unknown workspace destination: $path'),
  };
}
