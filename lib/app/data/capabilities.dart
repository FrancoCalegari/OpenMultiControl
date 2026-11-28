import 'dart:io';

class Capabilities {
  static bool supportsBleConnection = Platform.isMacOS || Platform.isWindows;
  static bool canStopUsbTracking = !Platform.isWindows;

  static bool get isLinuxWayland {
    if (!Platform.isLinux) return false;
    final sessionType =
        Platform.environment['XDG_SESSION_TYPE']?.toLowerCase();
    final waylandDisplay = Platform.environment['WAYLAND_DISPLAY'];
    return sessionType == 'wayland' ||
        (waylandDisplay != null && waylandDisplay.isNotEmpty);
  }
}
