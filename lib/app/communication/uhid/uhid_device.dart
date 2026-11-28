import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:uni_control_hub/app/client/report_handler.dart';
import 'package:uni_control_hub/app/data/logger.dart';

class UhidDevice {
  String? deviceId;
  Socket? socket;
  Function(String? deviceId)? onDeviceClosed;
  StreamSubscription? _clientServiceSubscription;
  bool _hidRegistered = false;

  UhidDevice({
    required this.socket,
    this.onDeviceClosed,
  });

  Future<String> init() async {
    try {
      socket?.setOption(SocketOption.tcpNoDelay, true);
    } catch (e) {
      logDebug('Failed to set tcpNoDelay on UHID socket: $e');
    }
    Completer<String> deviceIdCompleter = Completer();
    _clientServiceSubscription = socket?.listen((data) {
      String response = utf8.decode(data, allowMalformed: true).trim();
      logInfo('Data from client: $response');
      for (final line in response.split('\n')) {
        final trimmed = line.trim();
        if (trimmed.startsWith('device_id:') && !deviceIdCompleter.isCompleted) {
          deviceId = trimmed.replaceFirst('device_id:', '').trim();
          deviceIdCompleter.complete(deviceId);
        }
      }
    }, onDone: () {
      logError('Client disconnected');
      onDeviceClosed?.call(deviceId);
      dispose();
    });
    return deviceIdCompleter.future;
  }

  void dispose() {
    _clientServiceSubscription?.cancel();
    socket?.close();
    socket = null;
    _hidRegistered = false;
  }

  void registerHid() {
    final message = _UhidServerMessage(
      command: _UhidServerMessage.open,
      data: combinedReport,
    );
    socket?.add(message.bytes);
    _hidRegistered = true;
  }

  void closeDevice() {
    if (!_hidRegistered) return;
    _hidRegistered = false;
    final message = _UhidServerMessage(
      command: _UhidServerMessage.close,
    );
    socket?.add(message.bytes);
  }

  Future<void> sendHidReport(String deviceId, List<int> inputReport) async {
    final message = _UhidServerMessage(
      command: _UhidServerMessage.write,
      data: inputReport,
    );
    socket?.add(message.bytes);
  }
}

class _UhidServerMessage {
  static const int open = 1;
  static const int write = 2;
  static const int close = 3;

  late List<int> bytes;

  _UhidServerMessage({
    required int command,
    int deviceId = 1,
    List<int> data = const [0],
  }) {
    final int payloadLength = 2 + data.length;
    bytes = [
      (payloadLength >> 8) & 0xFF,
      payloadLength & 0xFF,
      command,
      deviceId,
      ...data,
    ];
  }
}
