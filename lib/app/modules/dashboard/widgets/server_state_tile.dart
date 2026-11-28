import 'package:flutter/material.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:uni_control_hub/app/data/capabilities.dart';
import 'package:uni_control_hub/app/data/info_data.dart';
import 'package:uni_control_hub/app/data/dialog_handler.dart';
import 'package:uni_control_hub/app/services/synergy_service.dart';

class ServerStateTile extends StatelessWidget {
  const ServerStateTile({super.key});

  @override
  Widget build(BuildContext context) {
    final synergyService = SynergyService.to;
    final colorScheme = Theme.of(context).colorScheme;
    return Watch((_) {
      final isRunning = synergyService.isSynergyServerRunning.value;
      final hostSize = synergyService.hostScreenSize.value;
      final edges = synergyService.activeEdgeNames.value;
      final backendLabel = Capabilities.isLinuxWayland
          ? "Wayland · Deskflow"
          : "Desktop Server";
      final sizeLabel = hostSize != null
          ? "${hostSize.width.toInt()}×${hostSize.height.toInt()}"
          : "Detecting...";
      final edgeLabel = edges.isEmpty ? "No edges linked" : edges.join(", ");

      return Card(
        color: colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: isRunning
                ? colorScheme.primary.withValues(alpha: 0.45)
                : colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: ListTile(
            leading: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: isRunning
                    ? colorScheme.primaryContainer
                    : colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                isRunning ? Icons.hub : Icons.hub_outlined,
                color: isRunning
                    ? colorScheme.onPrimaryContainer
                    : colorScheme.onSurfaceVariant,
              ),
            ),
            title: Row(
              children: [
                const Text(
                  "Input Server",
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: isRunning
                        ? Colors.green.withValues(alpha: 0.16)
                        : colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    isRunning ? "Active" : "Stopped",
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: isRunning
                              ? Colors.green.shade600
                              : colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () {
                    DialogHandler.showInfoDialog(
                      context: context,
                      title: "Server",
                      text: serverInfoText,
                    );
                  },
                  child: const Icon(
                    Icons.info_outline,
                    size: 18,
                  ),
                )
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                "$backendLabel · Host $sizeLabel · Edges: $edgeLabel",
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
              ),
            ),
            trailing: Switch.adaptive(
              value: isRunning,
              onChanged: (_) {
                synergyService.toggleServer(context);
              },
            ),
          ),
        ),
      );
    });
  }
}
