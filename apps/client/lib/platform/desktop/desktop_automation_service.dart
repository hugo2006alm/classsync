import 'dart:async';
import 'dart:io';

import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as path;
import 'package:tray_manager/tray_manager.dart';
// Compatibility bridge for window_manager 0.6+: migrate to nativeapi separately.
import 'package:window_manager/legacy.dart';

import '../../core/database/classsync_database.dart';
import '../../core/providers.dart';
import '../../domain/settings/app_settings.dart';
import '../../domain/sync/sync_models.dart';
import 'desktop_automation_menu_action.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

// ignore: deprecated_member_use
class DesktopAutomationService with WindowListener {
  DesktopAutomationService({
    required ProviderContainer container,
    required ClassSyncDatabase database,
  }) : _container = container,
       _database = database;

  final ProviderContainer _container;
  final ClassSyncDatabase _database;
  StreamSubscription<List<SyncJob>>? _jobsSubscription;
  StreamSubscription<AppSettings>? _settingsSubscription;
  Timer? _timer;
  List<SyncJob> _jobs = const [];
  int _menuUpdate = 0;
  TrayIcon? _trayIcon;
  Image? _trayIconImage;
  ListenerId? _trayListenerId;
  // Keep menu referenced so its native handle stays alive while attached.
  // ignore: unused_field
  Menu? _menu;

  Future<void> initialize() async {
    // ignore: deprecated_member_use
    windowManager.addListener(this);
    final executableDirectory = path.dirname(Platform.resolvedExecutable);
    final iconPath = path.join(
      executableDirectory,
      'data',
      'flutter_assets',
      'assets',
      'app_icon.ico',
    );
    final trayIcon = TrayIcon.create();
    if (trayIcon != null) {
      final image =
          ImageAsset.fromAsset('assets/app_icon.ico') ??
          Image.fromFile(iconPath);
      if (image != null) {
        trayIcon.icon = image;
        _trayIconImage = image;
      }
      trayIcon.setTooltip('ClassSync');
      trayIcon.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
      _trayListenerId = trayIcon.addListener((event) {
        if (event is TrayIconClickedEvent) {
          _showWindow();
        }
      });
      trayIcon.setVisible(true);
      _trayIcon = trayIcon;
    }
    _jobsSubscription = _database.watchJobs().listen((jobs) {
      _jobs = jobs;
      _updateMenu();
    });
    _settingsSubscription = _database.watchSettings().listen((settings) {
      _configureAutostart(settings);
      _configureTimer(settings);
      _updateMenu();
    });
    // ignore: deprecated_member_use
    await windowManager.setPreventClose(true);
    await _updateMenu();
  }

  Future<void> dispose() async {
    _timer?.cancel();
    await _jobsSubscription?.cancel();
    await _settingsSubscription?.cancel();
    final trayIcon = _trayIcon;
    final listenerId = _trayListenerId;
    if (trayIcon != null && listenerId != null) {
      trayIcon.removeListener(listenerId);
    }
    _trayListenerId = null;
    _menu = null;
    _trayIconImage?.dispose();
    _trayIconImage = null;
    _trayIcon?.dispose();
    _trayIcon = null;
    // ignore: deprecated_member_use
    windowManager.removeListener(this);
  }

  Future<void> _updateMenu() async {
    final trayIcon = _trayIcon;
    if (trayIcon == null) return;
    final update = ++_menuUpdate;
    final pending = _jobs.where((job) => !job.status.isTerminal).length;
    final lastSync = await _database.readCursor('sync_run_completed');
    final lastLabel = lastSync == null
        ? 'Last sync: never'
        : 'Last sync: ${lastSync.toLocal().hour.toString().padLeft(2, '0')}:${lastSync.toLocal().minute.toString().padLeft(2, '0')}';
    final automation = await DesktopAutomationMenuAction.load(
      _database,
      _updateMenu,
    );
    // A slower, older rebuild must not replace the menu after a newer one,
    // or attach a menu to a tray that has been disposed.
    if (update != _menuUpdate || !identical(trayIcon, _trayIcon)) return;
    final menu = Menu.create();
    if (menu == null) return;

    void addItem(
      String label, {
      void Function()? onClick,
      bool enabled = true,
    }) {
      final item = MenuItem.createWithLabelAndType(label, MenuItemType.normal);
      if (item == null) return;
      item.isEnabled = enabled;
      if (onClick != null) {
        item.addListener((event) {
          if (event is MenuItemClickedEvent) {
            onClick();
          }
        });
      }
      menu.addItem(item);
    }

    addItem('Open ClassSync', onClick: _showWindow);
    addItem(
      'Sync now',
      onClick: () {
        _container.read(syncControllerProvider.notifier).run(SyncReason.manual);
      },
    );
    addItem(
      automation.label,
      enabled: automation.enabled,
      onClick: automation.enabled ? () => unawaited(automation.invoke()) : null,
    );
    menu.addSeparator();
    addItem(lastLabel, enabled: false);
    addItem('Pending: $pending', enabled: false);
    menu.addSeparator();
    addItem('Quit', onClick: _quit);
    trayIcon.setContextMenu(menu);
    _menu = menu;
  }

  Future<void> _configureAutostart(AppSettings settings) async {
    if (!LaunchAtLogin.isSupported()) return;
    final info = await PackageInfo.fromPlatform();
    final launchAtLogin = LaunchAtLogin.createWithIdAndDisplayName(
      info.packageName,
      'ClassSync',
    );
    if (launchAtLogin == null) return;
    try {
      launchAtLogin.setProgram(Platform.resolvedExecutable, const [
        '--startup',
      ]);
      if (settings.launchWithWindows) {
        launchAtLogin.enable();
      } else if (launchAtLogin.isEnabled) {
        launchAtLogin.disable();
      }
    } finally {
      launchAtLogin.dispose();
    }
  }

  void _configureTimer(AppSettings settings) {
    _timer?.cancel();
    if (!settings.automaticSync) return;
    _timer = Timer.periodic(Duration(minutes: settings.pollingMinutes), (_) {
      _container
          .read(syncControllerProvider.notifier)
          .run(SyncReason.periodicPoll);
    });
  }

  Future<void> _showWindow() async {
    // ignore: deprecated_member_use
    await windowManager.show();
    // ignore: deprecated_member_use
    await windowManager.setSkipTaskbar(false);
    // ignore: deprecated_member_use
    await windowManager.restore();
    // ignore: deprecated_member_use
    await windowManager.focus();
  }

  Future<void> _quit() async {
    await dispose();
    // ignore: deprecated_member_use
    await windowManager.setPreventClose(false);
    // ignore: deprecated_member_use
    await windowManager.destroy();
  }

  @override
  void onWindowClose() async {
    // ignore: deprecated_member_use
    await windowManager.hide();
    // ignore: deprecated_member_use
    await windowManager.setSkipTaskbar(true);
  }
}
