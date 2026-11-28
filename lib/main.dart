import 'package:flutter/material.dart';

import 'package:get_it/get_it.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:uni_control_hub/app/data/app_data.dart';
import 'package:uni_control_hub/app/services/file_service.dart';
import 'package:uni_control_hub/app/services/communication_service.dart';
import 'package:uni_control_hub/app/modules/dashboard/dashboard_view.dart';
import 'package:uni_control_hub/app/services/adb_service.dart';
import 'package:uni_control_hub/app/services/app_service.dart';
import 'package:uni_control_hub/app/services/client_service.dart';
import 'package:uni_control_hub/app/services/native_communication.dart';
import 'package:uni_control_hub/app/services/storage_service.dart';
import 'package:uni_control_hub/app/services/synergy_service.dart';
import 'package:window_manager/window_manager.dart';

Future<void> _initialize() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Disable Signal logs
  SignalsObserver.instance = null;

  // Set default window size
  await windowManager.ensureInitialized();
  WindowOptions windowOptions = const WindowOptions(
    size: Size(540, 820),
    minimumSize: Size(360, 620),
    title: AppData.appName,
  );

  windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  // Initialize services
  var getIt = GetIt.instance;
  await getIt.registerSingleton(FileService()).init();
  await getIt.registerSingleton(StorageService()).init();
  await getIt.registerSingleton(NativeChannelService()).init();
  await getIt.registerSingleton(AppService()).init();
  await getIt.registerSingleton(SynergyService()).init();
  await getIt.registerSingleton(AdbService()).init();
  await getIt.registerSingleton(CommunicationService()).init();
  await getIt.registerSingleton(ClientService()).init();
}

void main() async {
  await _initialize();

  const seedColor = Color(0xFF2563EB);
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: AppService.to.navigatorKey,
      title: AppData.appName,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.light,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.dark,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      themeMode: ThemeMode.system,
      home: const DashboardView(),
    ),
  );
}
