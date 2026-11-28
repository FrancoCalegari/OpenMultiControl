import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:uni_control_hub/app/services/file_service.dart';
import 'package:uni_control_hub/app/data/logger.dart';

class AdbService {
  static AdbService get to => GetIt.instance<AdbService>();
  final String _localAbstract = 'uni';
  Future<void> init() async {}

  Future<List<String>> getDevices() async {
    await _startAdbServerIfNotRunning();
    final result = await Process.run('adb', ['devices'], runInShell: true);

    if (result.exitCode != 0) {
      final stderrStr = result.stderr.toString();
      if (stderrStr.contains('daemon not running; starting now at')) {
        throw 'Adb not running';
      }
      throw Exception(stderrStr.isNotEmpty ? stderrStr : "Something went wrong");
    }

    String stdOut = result.stdout;
    final lines = stdOut.split('\n')
      ..removeAt(0)
      ..removeWhere((element) => element.trim().isEmpty);
    final devices = <String>[];
    for (final line in lines) {
      final parts = line.trim().split('\t');
      if (parts.length < 2 || parts[1].trim() != 'device') continue;
      devices.add(parts.first);
    }
    return devices;
  }

  Future<String?> pushUniHubServerFile(String device) async {
    // adb push UniHubServer.jar /data/local/tmp/
    String filePath = await FileService.to.uniHubAndroidServerPath;
    ProcessResult result = await Process.run(
      'adb',
      ['-s', device, 'push', filePath, '/data/local/tmp/'],
      runInShell: true,
    );
    String? stdout = result.stdout?.toString();
    String? stderr = result.stderr?.toString();
    if (result.exitCode != 0 && stderr != null && stderr.isNotEmpty) {
      return stderr;
    }
    return stdout;
  }

  Future<void> setPortForwarding(int port, String device) async {
    ProcessResult result = await Process.run(
      'adb',
      ['-s', device, 'reverse', 'localabstract:$_localAbstract', 'tcp:$port'],
      runInShell: true,
    );
    if (result.exitCode != 0 && result.stderr.toString().isNotEmpty) {
      throw Exception(result.stderr);
    }
    logInfo('PortForwarding ${result.stdout}');
  }

  Future<void> startUniHubServerFile({
    required String host,
    required int port,
    required String device,
    Function(String error)? onError,
    VoidCallback? onStop,
  }) async {
    // adb shell CLASSPATH=/data/local/tmp/UniHubServer.jar app_process / UniHubServer
    String file = FileService.to.uniHubAndroidServerFile;
    // For socket connection: '-port', port.toString(), '-host', host;
    Process result = await Process.start(
      'adb',
      [
        '-s',
        device,
        'shell',
        'CLASSPATH=/data/local/tmp/$file',
        'app_process',
        '/',
        'UniHubServer',
        '-deviceId',
        device,
        '-localSocket',
        _localAbstract
      ],
      runInShell: true,
    );
    result.stdout.listen((event) {
      String log = utf8.decode(event);
      logDebug("UniHubAndroidServer Stdout: $log");
      if (log.contains("failed to connect")) {
        onError?.call(
          "Failed to Connect, make sure you are connected on same network",
        );
      } else if (log.contains('Error')) {
        onError?.call(log);
      }
    });

    result.stderr.listen((event) {
      String error = utf8.decode(event);
      logDebug("UniHubAndroidServer Stderr: $error");
      onError?.call(error);
    });

    result.exitCode.then((value) {
      logDebug("UniHubAndroidServer ExitCode: $value");
      onStop?.call();
    });
  }

  Future<String?> resolveAdbDevice(String clientId) async {
    try {
      final devices = await getDevices();
      if (devices.contains(clientId)) return clientId;
      if (clientId.contains(':')) {
        final serial = clientId.split(':').last;
        if (devices.contains(serial)) return serial;
      }
    } catch (e) {
      logDebug('resolveAdbDevice failed for $clientId: $e');
    }
    return null;
  }

  Future<Size?> getDeviceScreenSize(String clientId) async {
    final adbDevice = await resolveAdbDevice(clientId);
    if (adbDevice == null) return null;
    try {
      final windowResult = await Process.run(
        'adb',
        ['-s', adbDevice, 'shell', 'dumpsys', 'window', 'displays'],
        runInShell: true,
      );
      if (windowResult.exitCode == 0) {
        final parsed = parseAndroidDisplaySize(windowResult.stdout.toString());
        if (parsed != null) return parsed;
      }

      final wmResult = await Process.run(
        'adb',
        ['-s', adbDevice, 'shell', 'wm', 'size'],
        runInShell: true,
      );
      if (wmResult.exitCode == 0) {
        return parseAndroidDisplaySize(wmResult.stdout.toString());
      }
    } catch (e) {
      logDebug('Failed to detect screen size for $clientId: $e');
    }
    return null;
  }

  static Size? parseAndroidDisplaySize(String output) {
    final curMatch = RegExp(r'\bcur=(\d+)x(\d+)').firstMatch(output);
    if (curMatch != null) {
      final w = double.tryParse(curMatch.group(1)!);
      final h = double.tryParse(curMatch.group(2)!);
      if (w != null && h != null && w > 0 && h > 0) return Size(w, h);
    }

    final layerMatch = RegExp(
      r'mCurrentLayerStackRect=Rect\(0,\s*0\s*-\s*(\d+),\s*(\d+)\)',
    ).firstMatch(output);
    if (layerMatch != null) {
      final w = double.tryParse(layerMatch.group(1)!);
      final h = double.tryParse(layerMatch.group(2)!);
      if (w != null && h != null && w > 0 && h > 0) return Size(w, h);
    }

    final overrideMatch = RegExp(r'Override size:\s*(\d+)x(\d+)').firstMatch(output);
    if (overrideMatch != null) {
      final w = double.tryParse(overrideMatch.group(1)!);
      final h = double.tryParse(overrideMatch.group(2)!);
      if (w != null && h != null && w > 0 && h > 0) return Size(w, h);
    }

    final physicalMatch =
        RegExp(r'Physical size:\s*(\d+)x(\d+)').firstMatch(output);
    if (physicalMatch != null) {
      final w = double.tryParse(physicalMatch.group(1)!);
      final h = double.tryParse(physicalMatch.group(2)!);
      if (w != null && h != null && w > 0 && h > 0) return Size(w, h);
    }
    return null;
  }

  Future<void> killServer() async {
    try {
      logInfo("Killing Adb Server (if any)");
      ProcessResult result = await Process.run('adb', ['kill-server']);
      logInfo('AdbKillServer: ${result.exitCode}');
    } catch (e) {
      log(e.toString());
    }
  }

  /// Starts ADB server if not running already
  ///
  /// Might not work on MacOS release build yet: https://github.com/flutter/flutter/issues/89837
  Future<void> _startAdbServerIfNotRunning() async {
    logInfo("Checking Adb Server");
    try {
      await Process.run('adb', [], runInShell: true);
    } on ProcessException catch (err) {
      throw "Adb Executable not found $err";
    }
    for (int i = 0; i < 5; i++) {
      logInfo('Trying to start adb server');
      final result = await Process.run(
        'adb',
        ['start-server'],
        runInShell: true,
      );
      if (result.stderr.contains('daemon not running; starting now at')) {
        await Future<void>.delayed(const Duration(seconds: 1));
      } else {
        break;
      }
    }
  }
}
