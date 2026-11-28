import 'package:flutter/material.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:uni_control_hub/app/data/extensions.dart';
import 'package:uni_control_hub/app/models/client_alias.dart';
import 'package:uni_control_hub/app/client/client.dart';
import 'package:uni_control_hub/app/modules/dashboard/widgets/client_mouse_widget.dart';
import 'package:uni_control_hub/app/services/synergy_service.dart';

class ClientWidget extends StatelessWidget {
  final Client client;
  const ClientWidget({super.key, required this.client});

  String get _transportLabel {
    switch (client.type) {
      case ClientType.ble:
        return "BLE";
      case ClientType.usb:
        return "USB AOA";
      case ClientType.uhid:
        return client.id.contains(':') ? "ADB Wi-Fi" : "ADB USB";
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Watch((_) {
      final isConnected = client.isConnected.value;
      final size = client.screenSize.value;
      return Card(
        color: colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: isConnected
                ? colorScheme.primary.withValues(alpha: 0.35)
                : colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: Column(
          children: [
            ListTile(
              leading: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isConnected
                      ? colorScheme.primaryContainer
                      : colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  client.type == ClientType.ble
                      ? Icons.bluetooth
                      : client.type == ClientType.usb
                          ? Icons.usb
                          : Icons.adb,
                  color: isConnected
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              title: Text(
                client.id,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _transportLabel,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
              trailing: Switch.adaptive(
                value: isConnected,
                onChanged: (value) {
                  client.toggleConnection();
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Row(
                children: [
                  _DirectionWidget(client: client),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      "${size.width.toInt()}×${size.height.toInt()}",
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Screen dimensions & cursor preview',
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ClientMouseWidget(client: client),
                        ),
                      );
                    },
                    icon: const Icon(Icons.fit_screen),
                  ),
                ],
              ),
            ),
            _ErrorWidget(client.error.value),
          ],
        ),
      );
    });
  }
}

class _DirectionWidget extends StatelessWidget {
  final Client client;
  const _DirectionWidget({required this.client});

  @override
  Widget build(BuildContext context) {
    return DropdownButton<ClientAlias>(
      value: client.clientAlias.value,
      elevation: 0,
      underline: const SizedBox(),
      enableFeedback: false,
      focusColor: Colors.transparent,
      items: SynergyService.to.clientAliases
          .map((e) => DropdownMenuItem<ClientAlias>(
                value: e,
                child: Text(
                  "Direction: ${e.name.capitalizeFirst}",
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ))
          .toList(),
      onChanged: client.changeAlias,
    );
  }
}

class _ErrorWidget extends StatelessWidget {
  final String? error;
  const _ErrorWidget(this.error);

  @override
  Widget build(BuildContext context) {
    return error != null
        ? Padding(
            padding: const EdgeInsets.only(bottom: 8.0, left: 16.0),
            child: Text(
              error!,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
            ),
          )
        : const SizedBox.shrink();
  }
}
