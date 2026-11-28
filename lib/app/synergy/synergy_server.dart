import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:network_info_plus/network_info_plus.dart';

enum SynergyServerBackend { synergy, deskflow }

class SynergyServer {
  static Process? process;
  static const int defaultPort = 25800;
  static final NetworkInfo _networkInfo = NetworkInfo();

  static Future<String?> get address async {
    if (Platform.isLinux) {
      return InternetAddress.loopbackIPv4.address;
    }
    return await _networkInfo.getWifiIP() ??
        InternetAddress.loopbackIPv4.address;
  }

  // https://github.com/symless/synergy-core/wiki/Command-Line#options-for-synergy-core---server
  // use screen-name instead the hostname to identify this screen in the configuration.
  static Future<int?> startServer({
    required String serverPath,
    required String configPath,
    SynergyServerBackend backend = SynergyServerBackend.synergy,
    String? settingsPath,
    String? screenName,
    String? hostname,
    int? port,
    DebugLevel? debugLevel,
    bool foreground = true,
    Function(String)? onLogs,
    Function(String)? onErrors,
    Function()? onStop,
    bool doNotRestartOnFailure = false,
  }) async {
    List<String> arguments = [];

    if (backend == SynergyServerBackend.deskflow) {
      if (settingsPath == null) {
        throw ArgumentError('settingsPath is required for deskflow backend');
      }
      arguments.addAll(['server', '--new-instance', '-s', settingsPath]);
    } else {
      // Add config
      arguments.addAll(['-c', configPath]);

      // Add address
      hostname ??= await address;
      if (hostname != null) {
        String bindAddress = "$hostname:${port ?? defaultPort}";
        onLogs?.call('Address: $bindAddress');
        arguments.addAll(['-a', bindAddress]);
      }

      // add server screen
      if (screenName != null) {
        arguments.addAll(['-n', screenName]);
      }

      // run in the foreground.
      if (foreground) {
        arguments.add('-f');
      }

      // Set debug level
      if (debugLevel != null) {
        arguments.addAll(['--debug', debugLevel.name]);
      }

      if (doNotRestartOnFailure) {
        arguments.add('--no-restart');
      }
    }

    final startedProcess = await Process.start(serverPath, arguments);
    process = startedProcess;

    log('Process id: ${startedProcess.pid}');

    startedProcess.stdout.listen((event) {
      onLogs?.call(utf8.decode(event, allowMalformed: true));
    });

    startedProcess.stderr.listen((event) {
      onErrors?.call(utf8.decode(event, allowMalformed: true));
    });

    startedProcess.exitCode.then((value) {
      if (!identical(process, startedProcess)) return;
      process = null;
      onErrors?.call('exitCode: $value');
      onStop?.call();
    });

    return startedProcess.pid;
  }

  static void stopServer({int? processId}) {
    if (processId != null) Process.killPid(processId);
    process?.kill();
    process = null;
  }

  static int? get processId => process?.pid;

  static bool get isRunning => process != null;
}

// ignore: constant_identifier_names
enum DebugLevel { FATAL, ERROR, WARNING, NOTE, INFO, DEBUG, DEBUG1, DEBUG2 }
