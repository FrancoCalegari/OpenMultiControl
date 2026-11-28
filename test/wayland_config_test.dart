import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:synergy_client_dart/synergy_client_dart.dart';
import 'package:uni_control_hub/app/client/client_screen.dart';
import 'package:uni_control_hub/app/client/low_latency_socket_server.dart';
import 'package:uni_control_hub/app/models/client_alias.dart';
import 'package:uni_control_hub/app/models/screen_config.dart';
import 'package:uni_control_hub/app/models/screen_link.dart';
import 'package:uni_control_hub/app/models/screen_options.dart';
import 'package:uni_control_hub/app/services/adb_service.dart';
import 'package:uni_control_hub/app/services/synergy_service.dart';
import 'package:uni_control_hub/app/synergy/synergy_config.dart';

void main() {
  group('SynergyConfig Wayland Deskflow compatibility', () {
    test('includes protocol = synergy when specified', () {
      final config = SynergyConfig(
        screens: [
          ScreenConfig('OpenMultiControl'),
          ScreenConfig('Left'),
        ],
        links: [
          ScreenLink('OpenMultiControl', [Connection(Direction.left, 'Left')]),
          ScreenLink('Left', [Connection(Direction.right, 'OpenMultiControl')]),
        ],
        options: ScreenOptions(
          protocol: 'synergy',
          clipboardSharing: false,
          relativeMouseMoves: false,
        ),
      );

      final text = config.getConfigText();
      expect(text, contains('protocol = synergy'));
      expect(text, contains('clipboardSharing = false'));
      expect(text, contains('relativeMouseMoves = false'));
      expect(text, contains('left = Left'));
      expect(text, contains('right = OpenMultiControl'));
    });

    test('omits protocol when null for default Synergy 1.x', () {
      final options = ScreenOptions(clipboardSharing: false);
      expect(options.toJson().containsKey('protocol'), isFalse);
    });

    test('links only active client edges so unused edges like Bottom stay free',
        () {
      final emptyConfig = SynergyService.buildConfig(
        serverName: 'OpenMultiControl',
        activeAliases: const [],
        protocol: 'synergy',
      ).getConfigText();
      expect(emptyConfig, isNot(contains('section: links')));
      expect(emptyConfig, isNot(contains('Bottom')));

      final rightOnlyConfig = SynergyService.buildConfig(
        serverName: 'OpenMultiControl',
        activeAliases: [ClientAlias.right()],
        protocol: 'synergy',
      ).getConfigText();
      expect(rightOnlyConfig, contains('right = Right'));
      expect(rightOnlyConfig, isNot(contains('bottom = Bottom')));
      expect(rightOnlyConfig, isNot(contains('left = Left')));
      expect(rightOnlyConfig, isNot(contains('top = Top')));
    });
  });

  group('Dimension detection and HID mouse delta chunking', () {
    test('parses Android rotated display size from dumpsys and wm size', () {
      const dumpsys =
          'init=1200x2000 320dpi base=1200x2000 301dpi cur=2000x1200 app=2000x1155';
      expect(
        AdbService.parseAndroidDisplaySize(dumpsys),
        const Size(2000, 1200),
      );

      const wmSize = 'Physical size: 1200x2000\nOverride size: 1080x1920';
      expect(
        AdbService.parseAndroidDisplaySize(wmSize),
        const Size(1080, 1920),
      );
    });

    test('parses Ubuntu host screen dimensions from Deskflow logs', () {
      expect(
        SynergyService.parseHostScreenSizeFromLog(
          'DEBUG: input capture zone, 1366x768@0,0',
        ),
        const Size(1366, 768),
      );
      expect(
        SynergyService.parseHostScreenSizeFromLog(
          'DEBUG: screen shape: 0,0 1920x1080 on Wayland',
        ),
        const Size(1920, 1080),
      );
    });

    test('splits mouse deltas larger than 127 into signed 8-bit chunks',
        () async {
      final reports = <List<int>>[];
      final screen = ClientScreen(
        direction: Direction.left,
        getShapeCallback: () => const Size(2000, 1200),
        inputReportCallback: (r) async {
          reports.add(r);
        },
        onConnectCallback: () {},
        onDisconnectCallback: () {},
        onErrorCallback: (_) {},
      );

      screen.enter(0, 0, 1, 0);
      screen.mouseMove(300, -150);
      await Future<void>.delayed(Duration.zero);

      expect(reports.length, 3);
      int totalDx = 0;
      int totalDy = 0;
      for (final report in reports) {
        final dx = report[2].toSigned(8);
        final dy = report[3].toSigned(8);
        expect(dx.abs(), lessThanOrEqualTo(127));
        expect(dy.abs(), lessThanOrEqualTo(127));
        totalDx += dx;
        totalDy += dy;
      }
      expect(totalDx, 300);
      expect(totalDy, -150);
    });

    test('LowLatencySocketServer parses coalesced Synergy frames including CALV',
        () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final receivedFromClient = BytesBuilder();
      final keepAliveEchoed = Completer<void>();

      server.listen((clientSocket) {
        clientSocket.listen((chunk) {
          receivedFromClient.add(chunk);
          final text = utf8.decode(receivedFromClient.toBytes(), allowMalformed: true);
          if (text.contains('CALV') && !keepAliveEchoed.isCompleted) {
            keepAliveEchoed.complete();
          }
        });

        // Send Hello (Synergy 1.6), followed in the SAME TCP write by CIAK + CALV
        final hello = BytesBuilder()
          ..add([0, 0, 0, 11])
          ..add(utf8.encode('Synergy'))
          ..add([0, 1, 0, 6]);
        final ciak = BytesBuilder()
          ..add([0, 0, 0, 4])
          ..add(utf8.encode('CIAK'));
        final calv = BytesBuilder()
          ..add([0, 0, 0, 4])
          ..add(utf8.encode('CALV'));
        final coalesced = BytesBuilder()
          ..add(hello.takeBytes())
          ..add(ciak.takeBytes())
          ..add(calv.takeBytes());
        clientSocket.add(coalesced.takeBytes());
      });

      final client = SynergyClientDart();
      final screen = ClientScreen(
        direction: Direction.right,
        getShapeCallback: () => const Size(2000, 1200),
        inputReportCallback: (_) async {},
        onConnectCallback: () {},
        onDisconnectCallback: () {},
        onErrorCallback: (_) {},
      );

      await client.connect(
        screen: screen,
        synergyServer: LowLatencySocketServer(
          InternetAddress.loopbackIPv4.address,
          server.port,
        ),
        clientName: 'Right',
      );

      await keepAliveEchoed.future.timeout(const Duration(seconds: 3));
      client.disconnect();
      await server.close();
    });
  });
}
