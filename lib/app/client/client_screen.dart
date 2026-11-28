import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:synergy_client_dart/synergy_client_dart.dart';
import 'package:uni_control_hub/app/client/report_handler.dart';
import 'package:uni_control_hub/app/data/logger.dart';
import 'package:uni_control_hub/app/models/screen_link.dart';
import 'package:uni_control_hub/app/services/storage_service.dart';

class ClientScreen extends ScreenInterface {
  late final StorageService _storageService = StorageService.to;
  Function(int x, int y)? onMouseMove;
  final VoidCallback onConnectCallback;
  final VoidCallback onDisconnectCallback;
  final Function(String error) onErrorCallback;
  final Function(List<int>) inputReportCallback;
  final Size Function()? getShapeCallback;
  final Direction Function()? getDirectionCallback;
  final Direction direction;

  ClientScreen({
    required this.direction,
    required this.inputReportCallback,
    required this.onConnectCallback,
    required this.onDisconnectCallback,
    required this.onErrorCallback,
    this.getShapeCallback,
    this.getDirectionCallback,
  });

  List<int> lastSent = List.filled(4, 0);
  int relativeX = 0;
  int relativeY = 0;
  int? buttonPressed;
  int _pendingDx = 0;
  int _pendingDy = 0;
  bool _isFlushingMouse = false;

  @override
  void mouseDown(int buttonID) {
    _flushImmediateMouseDeltas();
    var reportData = Uint8List(5);
    reportData[0] = 0x02; // Report ID
    reportData[1] = buttonID; // Button state
    reportData[2] = 0; // X movement
    reportData[3] = 0; // Y movement
    reportData[4] = 0; // Wheel movement
    _addInputReport(reportData);
    buttonPressed = buttonID;
  }

  @override
  void mouseUp(int buttonID) {
    _flushImmediateMouseDeltas();
    var reportData = Uint8List(5);
    reportData[0] = 0x02; // Report ID
    reportData[1] = 0; // Button state
    reportData[2] = 0; // X movement
    reportData[3] = 0; // Y movement
    reportData[4] = 0; // Wheel movement
    _addInputReport(reportData);
    if (buttonPressed == buttonID) {
      buttonPressed = null;
    } else {
      buttonPressed = buttonPressed;
    }
  }

  @override
  void mouseMove(int x, int y) {
    final dx = x - relativeX;
    final dy = y - relativeY;
    relativeX = x;
    relativeY = y;
    _queueMouseMove(dx, dy);
    onMouseMove?.call(x, y);
  }

  @override
  void mouseRelativeMove(int x, int y) {
    _queueMouseMove(x, y);
  }

  @override
  void mouseWheel(int x, int y) {
    _flushImmediateMouseDeltas();
    int wheel = x != 0 ? x : y;
    // convert wheel in +1 or -1
    if (_storageService.invertMouseScroll) {
      wheel = -wheel;
    }

    if (wheel > 0) {
      wheel = -1;
    } else if (wheel < 0) {
      wheel = 1;
    }

    var reportData = Uint8List(5);
    reportData[0] = 0x02; // Report ID
    reportData[1] = 0; // Button state
    reportData[2] = 0; // X movement
    reportData[3] = 0; // Y movement
    reportData[4] = wheel; // Wheel movement
    _addInputReport(reportData);
  }

  @override
  CursorPosition getCursorPos() => CursorPosition(0, 0);

  @override
  RectObj getShape() {
    Size size = getShapeCallback?.call() ?? _storageService.clientDefaultSize;
    return RectObj(width: size.width, height: size.height);
  }

  @override
  void keyDown(int keyEventID, int mask, int button) async {
    // Handle Media Keys
    int? mediaKey = mediaKeyToByte(keyEventID);
    if (mediaKey != null) {
      _addInputReport([0x03, mediaKey, 0x00]);
      return;
    }

    // Handle Keyboard Keys
    int? code = keyCodeToByte(keyEventID);

    if (isPasteCommand(mask, code)) {
      String? clipboard = await getClipBoardData();
      if (clipboard != null) {
        await _sendText(clipboard);
        return;
      }
    }

    if (code == null) return;
    final List<int> report = List<int>.filled(9, 0);
    report[0] = 0x01; // Report ID
    report[1] = maskToByte(mask);
    report[3] = code;
    _addInputReport(report);
  }

  @override
  void keyRepeat(int keyEventID, int mask, int count, int button) {}

  @override
  void keyUp(int keyEventID, int mask, int button) {
    int? mediaKey = mediaKeyToByte(keyEventID);
    if (mediaKey != null) {
      _addInputReport([0x03, 0x00, 0x00]);
      return;
    }
    List<int> report = List<int>.filled(9, 0);
    report[0] = 0x01; // Report ID
    _addInputReport(report);
  }

  @override
  void enter(int x, int y, int sequenceNumber, int toggleMask) {
    // reset relative mouse position
    relativeX = x;
    relativeY = y;
  }

  @override
  bool leave() {
    logInfo("ClientScreen: leave");
    final shape = getShape();
    final int horizontalSpan = shape.width.toInt().clamp(400, 4000);
    final int verticalSpan = shape.height.toInt().clamp(400, 4000);
    final activeDirection = getDirectionCallback?.call() ?? direction;
    switch (activeDirection) {
      case Direction.left:
        _sendRelativeMouseMove(horizontalSpan, 0);
        break;
      case Direction.right:
        _sendRelativeMouseMove(-horizontalSpan, 0);
        break;
      case Direction.up:
        _sendRelativeMouseMove(0, verticalSpan);
        break;
      case Direction.down:
        _sendRelativeMouseMove(0, -verticalSpan);
        break;
    }
    return true;
  }

  @override
  void onConnect() => onConnectCallback();

  @override
  void onDisconnect() => onDisconnectCallback();

  @override
  void onError(String error) => onErrorCallback(error);

  Future<void> _sendText(String text) async {
    final List<int> report = List<int>.filled(9, 0);
    report[0] = 0x01;
    for (int i = 0; i < text.length; i++) {
      String char = text[i];
      int? byte = textToByte(char);
      if (byte == null) continue;
      report[1] = textToMask(char);
      report[3] = byte;
      await _addInputReport(report);
    }
  }

  void _queueMouseMove(int dx, int dy) {
    if (dx == 0 && dy == 0) return;
    _pendingDx += dx;
    _pendingDy += dy;
    if (!_isFlushingMouse) {
      _flushMouseLoop();
    }
  }

  void _flushImmediateMouseDeltas() {
    if (_pendingDx == 0 && _pendingDy == 0) return;
    final dx = _pendingDx;
    final dy = _pendingDy;
    _pendingDx = 0;
    _pendingDy = 0;
    _sendRelativeMouseMove(dx, dy);
  }

  Future<void> _flushMouseLoop() async {
    _isFlushingMouse = true;
    try {
      while (_pendingDx != 0 || _pendingDy != 0) {
        final dx = _pendingDx;
        final dy = _pendingDy;
        _pendingDx = 0;
        _pendingDy = 0;
        int remX = dx;
        int remY = dy;
        while (remX != 0 || remY != 0) {
          final int stepX = remX.clamp(-127, 127);
          final int stepY = remY.clamp(-127, 127);
          final reportData = Uint8List(5);
          reportData[0] = 0x02; // Report ID
          reportData[1] = buttonPressed ?? 0; // Button state
          reportData[2] = stepX & 0xFF; // X movement (int8)
          reportData[3] = stepY & 0xFF; // Y movement (int8)
          reportData[4] = 0; // Wheel movement
          await _addInputReport(reportData);
          remX -= stepX;
          remY -= stepY;
        }
      }
    } finally {
      _isFlushingMouse = false;
    }
  }

  void _sendRelativeMouseMove(int dx, int dy) {
    while (dx != 0 || dy != 0) {
      final int stepX = dx.clamp(-127, 127);
      final int stepY = dy.clamp(-127, 127);
      final reportData = Uint8List(5);
      reportData[0] = 0x02; // Report ID
      reportData[1] = buttonPressed ?? 0; // Button state
      reportData[2] = stepX & 0xFF; // X movement (int8)
      reportData[3] = stepY & 0xFF; // Y movement (int8)
      reportData[4] = 0; // Wheel movement
      _addInputReport(reportData);
      dx -= stepX;
      dy -= stepY;
    }
  }

  Future<void> _addInputReport(List<int> inputReport) async {
    final result = inputReportCallback(inputReport);
    if (result is Future) {
      await result;
    }
  }
}
