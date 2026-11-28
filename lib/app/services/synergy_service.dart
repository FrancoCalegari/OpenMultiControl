import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:uni_control_hub/app/data/app_data.dart';
import 'package:uni_control_hub/app/data/capabilities.dart';
import 'package:uni_control_hub/app/data/logger.dart';
import 'package:uni_control_hub/app/models/client_alias.dart';
import 'package:uni_control_hub/app/models/screen_config.dart';
import 'package:uni_control_hub/app/models/screen_link.dart';
import 'package:uni_control_hub/app/models/screen_options.dart';
import 'package:uni_control_hub/app/services/communication_service.dart';
import 'package:uni_control_hub/app/services/native_communication.dart';
import 'package:uni_control_hub/app/services/storage_service.dart';
import 'package:uni_control_hub/app/synergy/synergy_config.dart';
import 'package:uni_control_hub/app/services/file_service.dart';
import 'package:uni_control_hub/app/synergy/synergy_server.dart';
import 'package:uni_control_hub/app/data/dialog_handler.dart';

class SynergyService {
  static SynergyService get to => GetIt.instance<SynergyService>();

  late final storageService = StorageService.to;
  late final nativeChannelService = NativeChannelService.to;
  late final fileService = FileService.to;

  String serverName = AppData.appName;
  Signal<bool> isSynergyServerRunning = Signal(false);
  Signal<String?> toggleKeyStroke = Signal(null);
  Signal<bool> cursorLocked = Signal(false);
  Signal<Size?> hostScreenSize = Signal(null);
  Signal<List<String>> activeEdgeNames = Signal([]);
  final List<Rect> _inputCaptureZones = [];
  Set<String> _configuredAliasNames = {};
  bool _restartingForLinks = false;

  List<ClientAlias> clientAliases = <ClientAlias>[
    ClientAlias.left(),
    ClientAlias.right(),
    ClientAlias.up(),
    ClientAlias.down(),
  ];

  Future<void> init() async {
    closeServerIfRunning();
    toggleKeyStroke.value = storageService.toggleKeyStroke;
    await refreshHostScreenSize();

    effect(() {
      String? keyStroke = toggleKeyStroke.value;
      storageService.toggleKeyStroke = keyStroke;
    });
  }

  Future<void> refreshHostScreenSize() async {
    try {
      final displays = await ScreenRetriever.instance.getAllDisplays();
      if (displays.isNotEmpty) {
        double minX = double.infinity;
        double minY = double.infinity;
        double maxX = double.negativeInfinity;
        double maxY = double.negativeInfinity;
        for (final display in displays) {
          final pos = display.visiblePosition ?? Offset.zero;
          final size = display.size;
          minX = min(minX, pos.dx);
          minY = min(minY, pos.dy);
          maxX = max(maxX, pos.dx + size.width);
          maxY = max(maxY, pos.dy + size.height);
        }
        final width = maxX - minX;
        final height = maxY - minY;
        if (width > 0 && height > 0) {
          hostScreenSize.value = Size(width, height);
          logInfo('Detected host screen size: ${width.toInt()}x${height.toInt()}');
          return;
        }
      }
      final primary = await ScreenRetriever.instance.getPrimaryDisplay();
      if (primary.size.width > 0 && primary.size.height > 0) {
        hostScreenSize.value = primary.size;
        logInfo(
          'Detected primary host screen size: ${primary.size.width.toInt()}x${primary.size.height.toInt()}',
        );
      }
    } catch (e) {
      logDebug('Failed to detect host screen size: $e');
    }
  }

  Future<void> toggleServer(BuildContext context) async {
    if (isSynergyServerRunning.value) {
      await stopServer();
    } else {
      await startServer(context);
    }
  }

  void closeServerIfRunning() {
    int? perviousPid = storageService.synergyProcessId;
    if (perviousPid != null) {
      logInfo("Killing previous process $perviousPid");
      logInfo("$perviousPid Kill status: ${Process.killPid(perviousPid)}");
      storageService.synergyProcessId = null;
    }
  }

  Future<void> startServer(
    BuildContext? context, {
    bool reconnectClients = true,
  }) async {
    if (!await validatePermission(context)) {
      return;
    }

    closeServerIfRunning();
    _inputCaptureZones.clear();
    await refreshHostScreenSize();
    logInfo("Trying to Start");

    final bool useDeskflow = Capabilities.isLinuxWayland;
    String? serverPath = useDeskflow
        ? await fileService.deskflowCorePath
        : await fileService.synergyServerPath;
    if (serverPath == null) throw Exception("Synergy Server not found");

    // First Ask permission on MacOS to execute this file
    if (!useDeskflow && (Platform.isMacOS || Platform.isLinux)) {
      await Process.run("chmod", ["+x", serverPath], runInShell: true);
      logInfo("Asked for permission");
    }

    final activeAliases = activeClientAliases;
    _configuredAliasNames = activeAliases.map((e) => e.name).toSet();
    activeEdgeNames.value = activeAliases.map((e) => e.name).toList();

    String configPath = await fileService.configPath(
      buildConfig(
        serverName: serverName,
        activeAliases: activeAliases,
        protocol: useDeskflow ? 'synergy' : null,
        toggleKeyStroke: toggleKeyStroke.value,
      ),
    );
    logInfo('Synergy Config: $configPath');

    String? settingsPath;
    if (useDeskflow) {
      settingsPath = await fileService.deskflowSettingsPath(
        externalConfigPath: configPath,
        screenName: serverName,
        port: SynergyServer.defaultPort,
        interfaceAddress: await SynergyServer.address,
      );
      logInfo('Deskflow Settings: $settingsPath');
    }

    int? pid = await SynergyServer.startServer(
      serverPath: serverPath,
      configPath: configPath,
      backend: useDeskflow
          ? SynergyServerBackend.deskflow
          : SynergyServerBackend.synergy,
      settingsPath: settingsPath,
      screenName: serverName,
      doNotRestartOnFailure: true,
      onLogs: onLogs,
      onErrors: _parseError,
      onStop: _handleServerStopped,
    );

    if (pid != null) {
      isSynergyServerRunning.value = true;
    }

    logInfo("Server started with pid: $pid");
    storageService.synergyProcessId = pid;

    if (pid != null && reconnectClients) {
      await Future.delayed(const Duration(milliseconds: 350));
      await _connectWaitingClients();
    }
  }

  List<ClientAlias> get activeClientAliases {
    if (!GetIt.instance.isRegistered<CommunicationService>()) {
      return const [];
    }
    final seen = <String>{};
    final aliases = <ClientAlias>[];
    for (final client in CommunicationService.to.devices) {
      if (!client.wantConnected) continue;
      final alias = client.clientAlias.value;
      if (seen.add(alias.name)) {
        aliases.add(alias);
      }
    }
    return aliases;
  }

  Future<bool> syncActiveLinks() async {
    if (!isSynergyServerRunning.value || _restartingForLinks) {
      activeEdgeNames.value = activeClientAliases.map((e) => e.name).toList();
      return false;
    }
    final newAliasNames = activeClientAliases.map((e) => e.name).toSet();
    if (setEquals(newAliasNames, _configuredAliasNames)) {
      return false;
    }

    _restartingForLinks = true;
    try {
      logInfo(
        'Updating active screen links: $_configuredAliasNames -> $newAliasNames',
      );
      if (GetIt.instance.isRegistered<CommunicationService>()) {
        for (final client in CommunicationService.to.devices) {
          client.disconnectSynergyServer(notifyConnectionState: false);
        }
      }
      await stopServer();
      await Future.delayed(const Duration(milliseconds: 150));
      await startServer(null, reconnectClients: false);
      await Future.delayed(const Duration(milliseconds: 350));
      await _connectWaitingClients();
      return true;
    } finally {
      _restartingForLinks = false;
    }
  }

  Future<void> _connectWaitingClients() async {
    if (!isSynergyServerRunning.value ||
        !GetIt.instance.isRegistered<CommunicationService>()) {
      return;
    }
    for (final client in CommunicationService.to.devices) {
      if (client.wantConnected && !client.isConnected.value) {
        await client.connectSynergySever();
      }
    }
  }

  void onLogs(String logs) {
    logInfo(logs);
    _updateHostSizeFromLogs(logs);
    String logsLower = logs.toLowerCase();
    if (logsLower.contains('cursor unlocked from current screen') ||
        logsLower.contains('unlocked from')) {
      DialogHandler.showSnackbar('Cursor unlocked from current screen');
      cursorLocked.value = false;
    } else if (logsLower.contains('cursor locked to current screen') ||
        logsLower.contains('locked to screen')) {
      DialogHandler.showSnackbar('Cursor locked to current screen');
      cursorLocked.value = true;
    } else if (logsLower.contains('failed to initialize input capture') ||
        logsLower.contains('failed to connect to eis') ||
        logsLower.contains('portal input capture session was closed')) {
      DialogHandler.showError(
        'Wayland input capture permission was denied or closed by the desktop portal.',
      );
    }
  }

  void _updateHostSizeFromLogs(String logs) {
    final zoneMatches = RegExp(
      r'input capture zone,\s*(\d+)x(\d+)@(-?\d+),(-?\d+)',
      caseSensitive: false,
    ).allMatches(logs);
    for (final match in zoneMatches) {
      final w = double.tryParse(match.group(1)!);
      final h = double.tryParse(match.group(2)!);
      final x = double.tryParse(match.group(3)!);
      final y = double.tryParse(match.group(4)!);
      if (w != null && h != null && x != null && y != null && w > 0 && h > 0) {
        final rect = Rect.fromLTWH(x, y, w, h);
        if (!_inputCaptureZones.contains(rect)) {
          _inputCaptureZones.add(rect);
        }
      }
    }
    if (_inputCaptureZones.isNotEmpty) {
      double minX = double.infinity;
      double minY = double.infinity;
      double maxX = double.negativeInfinity;
      double maxY = double.negativeInfinity;
      for (final r in _inputCaptureZones) {
        minX = min(minX, r.left);
        minY = min(minY, r.top);
        maxX = max(maxX, r.right);
        maxY = max(maxY, r.bottom);
      }
      hostScreenSize.value = Size(maxX - minX, maxY - minY);
      return;
    }

    final parsedShape = parseHostScreenSizeFromLog(logs);
    if (parsedShape != null) {
      hostScreenSize.value = parsedShape;
    }
  }

  static Size? parseHostScreenSizeFromLog(String logs) {
    final zoneMatch = RegExp(
      r'input capture zone,\s*(\d+)x(\d+)@(-?\d+),(-?\d+)',
      caseSensitive: false,
    ).firstMatch(logs);
    if (zoneMatch != null) {
      final w = double.tryParse(zoneMatch.group(1)!);
      final h = double.tryParse(zoneMatch.group(2)!);
      if (w != null && h != null && w > 0 && h > 0) return Size(w, h);
    }

    final shapeMatch = RegExp(
      r'screen shape:\s*(-?\d+),(-?\d+)\s+(\d+)x(\d+)',
      caseSensitive: false,
    ).firstMatch(logs);
    if (shapeMatch != null) {
      final w = double.tryParse(shapeMatch.group(3)!);
      final h = double.tryParse(shapeMatch.group(4)!);
      if (w != null && h != null && w > 0 && h > 0) return Size(w, h);
    }
    return null;
  }

  void _parseError(Object error) {
    logError(error);
    final errorStr = error.toString();
    if (errorStr.contains("Address already in use")) {
      DialogHandler.showError(
        "Cannot start server, Address already in use. Please stop if any other server is running on port ${SynergyServer.defaultPort}",
      );
    } else if (errorStr.toLowerCase().contains('failed to initialize input capture') ||
        errorStr.toLowerCase().contains('failed to connect to eis')) {
      DialogHandler.showError(
        "Failed to initialize Wayland Input Capture portal. Please allow input capture in the system prompt.",
      );
    }
  }

  void _handleServerStopped() {
    storageService.synergyProcessId = null;
    isSynergyServerRunning.value = false;
    cursorLocked.value = false;
    logInfo("Server stopped");
  }

  Future<void> stopServer() async {
    SynergyServer.stopServer();
    _handleServerStopped();
  }

  Future<bool> validatePermission(BuildContext? context) async {
    if (Capabilities.isLinuxWayland) {
      final deskflowPath = await fileService.deskflowCorePath;
      if (deskflowPath == null) {
        logError("Wayland session detected, but deskflow-core was not found");
        if (context == null || context.mounted) {
          DialogHandler.showError(
            "Wayland session detected. Please install 'deskflow' (sudo apt install deskflow) to capture mouse and keyboard on Wayland.",
          );
        }
        return false;
      }
      return true;
    }
    if (Platform.isMacOS) {
      bool haveAccessibilityPermission =
          await nativeChannelService.haveMacAccessibilityPermission();
      if (!haveAccessibilityPermission) {
        haveAccessibilityPermission =
            await nativeChannelService.requestMacAccessibilityPermission();
      }
      logInfo("HaveAccessibilityPermission: $haveAccessibilityPermission");
      if (!haveAccessibilityPermission) {
        logError("Accessibility Permission not granted");
        if (context == null || context.mounted) {
          DialogHandler.showError(
            "Please grant Accessibility Permission, if already enabled, remove that and enable again",
          );
        }
        return false;
      }
    }
    return true;
  }

  static SynergyConfig buildConfig({
    required String serverName,
    required List<ClientAlias> activeAliases,
    String? protocol,
    String? toggleKeyStroke,
  }) {
    return SynergyConfig(
      screens: [
        ScreenConfig(serverName),
        ...activeAliases.map((e) => ScreenConfig(e.name)),
      ],
      links: activeAliases.isEmpty
          ? const []
          : [
              ScreenLink(
                serverName,
                activeAliases
                    .map((e) => Connection(e.direction.value, e.name))
                    .toList(),
              ),
              ...activeAliases.map((e) => ScreenLink(
                    e.name,
                    [Connection(e.direction.value.opposite(), serverName)],
                  )),
            ],
      options: ScreenOptions(
        protocol: protocol,
        clipboardSharing: false,
        relativeMouseMoves: toggleKeyStroke != null,
        toggleKeyStroke: toggleKeyStroke,
      ),
    );
  }
}
