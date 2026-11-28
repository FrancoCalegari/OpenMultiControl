import 'package:flutter/material.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:synergy_client_dart/synergy_client_dart.dart';
import 'package:uni_control_hub/app/client/client_screen.dart';
import 'package:uni_control_hub/app/client/low_latency_socket_server.dart';
import 'package:uni_control_hub/app/data/dialog_handler.dart';
import 'package:uni_control_hub/app/data/logger.dart';
import 'package:uni_control_hub/app/models/client_alias.dart';
import 'package:uni_control_hub/app/models/synergy_client.dart';
import 'package:uni_control_hub/app/services/adb_service.dart';
import 'package:uni_control_hub/app/services/storage_service.dart';
import 'package:uni_control_hub/app/services/synergy_service.dart';
import 'package:uni_control_hub/app/synergy/synergy_server.dart';

typedef InputReportHandler = Future<void> Function(
  String deviceId,
  List<int> inputReport,
);

enum ClientType { ble, usb, uhid }

class Client {
  String id;
  Function(bool)? onConnectionUpdate;
  late final ClientScreen screen;
  late final StorageService _storageService = StorageService.to;
  final ClientType type;

  /// Signals
  Signal<bool> isConnected = Signal(false, autoDispose: true);
  Signal<String?> error = Signal<String?>(null, autoDispose: true);
  Signal<ClientAlias> clientAlias = Signal(
    SynergyService.to.clientAliases.first,
    autoDispose: true,
  );
  late final Signal<Size> screenSize = Signal(
    _storageService.getClientSize(id) ?? _storageService.clientDefaultSize,
    autoDispose: true,
  );

  bool _lastConnectedValue = false;
  bool wantConnected = true;
  bool _hasDetectedScreenSize = false;
  SynergyClientDart? _synergyClient;

  Client({
    required this.id,
    required this.type,
    required InputReportHandler inputReportHandler,
    this.onConnectionUpdate,
  }) {
    // Try to load alias from cache before initializing ClientScreen
    String? clientAliasCache = _storageService.getClientAlias(id);
    clientAlias.value = SynergyService.to.clientAliases.firstWhere(
      (element) => element.name == clientAliasCache,
      orElse: () => SynergyService.to.clientAliases.first,
    );

    screen = ClientScreen(
      direction: clientAlias.value.direction.value,
      getDirectionCallback: () => clientAlias.value.direction.value,
      getShapeCallback: () => screenSize.value,
      inputReportCallback: (report) => inputReportHandler(id, report),
      onConnectCallback: () => _setConnected(true),
      onDisconnectCallback: () => _setConnected(false),
      onErrorCallback: (error) {
        logError("$id: $error");
        _setConnected(false);
        DialogHandler.showError("Error connecting to Synergy Server: $error");
      },
    );
  }

  Future<Size?> detectScreenSize({bool syncWithServer = true}) async {
    if (type == ClientType.ble) return null;
    final detected = await AdbService.to.getDeviceScreenSize(id);
    if (detected == null) return null;
    _hasDetectedScreenSize = true;
    logInfo(
      "Detected screen size for $id: ${detected.width.toInt()}x${detected.height.toInt()}",
    );
    await updateScreenSize(detected, syncWithServer: syncWithServer);
    return detected;
  }

  Future<void> updateScreenSize(
    Size size, {
    bool syncWithServer = true,
  }) async {
    final changed = screenSize.value != size;
    screenSize.value = size;
    await _storageService.setClientSize(id, size);
    if (syncWithServer && changed && isConnected.value) {
      screen.updateClientInfo?.call();
    }
  }

  void _setConnected(bool connected) {
    if (_lastConnectedValue == connected) return;
    _lastConnectedValue = connected;
    logInfo("Client $id is connected: $connected");
    isConnected.value = connected;
    onConnectionUpdate?.call(isConnected.value);
  }

  Future<void> changeAlias(ClientAlias? alias) async {
    if (alias == null) return;
    bool isSameDirection = alias.name == clientAlias.value.name;
    if (isSameDirection) {
      logInfo("Client $id is already in the same direction");
      return;
    }
    clientAlias.value = alias;
    _storageService.setClientAlias(id, alias.name);
    if (!wantConnected) return;
    final restarted = await SynergyService.to.syncActiveLinks();
    if (!restarted) {
      await reConnectClient();
    }
  }

  Future<void> toggleConnection() async {
    final targetState = !isConnected.value;
    wantConnected = targetState;
    isConnected.value = targetState;
    _setConnected(targetState);
    if (targetState) {
      final restarted = await SynergyService.to.syncActiveLinks();
      if (!restarted) {
        await connectSynergySever();
      }
    } else {
      disconnectSynergyServer();
      await SynergyService.to.syncActiveLinks();
    }
  }

  Future<void> reConnectClient() async {
    // Disconnect and reconnect to server, to change direction
    disconnectSynergyServer(notifyConnectionState: false);
    await connectSynergySever();
  }

  Future<void> connectSynergySever() async {
    error.value = null;
    try {
      if (!_hasDetectedScreenSize) {
        await detectScreenSize(syncWithServer: false);
      }
      SynergyClient? synergyCl = await _getAddress();
      logInfo("Synergy Client: $synergyCl");
      if (synergyCl == null) return;
      _synergyClient = SynergyClientDart();
      await _synergyClient?.connect(
        screen: screen,
        synergyServer: LowLatencySocketServer(
          synergyCl.serverAddress,
          synergyCl.serverPort,
        ),
        clientName: synergyCl.clientName,
      );
    } catch (e) {
      logError(e);
      error.value = "Error connecting to Synergy Server";
    }
  }

  Future<SynergyClient?> _getAddress() async {
    // check if synergy serer is ready
    if (StorageService.to.useInternalServer) {
      if (!SynergyService.to.isSynergyServerRunning.value) {
        logInfo("Synergy Server is not running");
        error.value = "Server is not running, please start the server.";
        _setConnected(false);
        return null;
      }
    }

    // Connect to external server
    else {
      SynergyClient? synergyClient = StorageService.to.synergyClient;
      if (synergyClient == null) {
        error.value = "Please add a Synergy Server";
        _setConnected(false);
        return null;
      }
      return synergyClient;
    }

    return SynergyClient(
      clientName: clientAlias.value.name,
      serverAddress: await SynergyServer.address ?? "127.0.0.1",
      serverPort: SynergyServer.defaultPort,
    );
  }

  void disconnectSynergyServer({
    bool notifyConnectionState = true,
  }) {
    _synergyClient?.disconnect();
    _synergyClient = null;
    if (notifyConnectionState) _setConnected(false);
  }
}
