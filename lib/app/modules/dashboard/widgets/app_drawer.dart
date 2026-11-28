import 'package:flutter/material.dart';
import 'package:uni_control_hub/app/data/app_data.dart';
import 'package:uni_control_hub/app/modules/debug/debug_view.dart';
import 'package:uni_control_hub/app/modules/setting/settings_view.dart';
import 'package:uni_control_hub/app/services/app_service.dart';
import 'package:url_launcher/url_launcher_string.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    return Drawer(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
            child: Column(
              children: [
                Image.asset(
                  AppImages.iconCircle,
                  height: 84,
                ),
                const SizedBox(height: 10),
                Text(
                  AppData.appName,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                Text(
                  "v${AppService.to.appVersion}",
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.settings),
            title: const Text("Settings"),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => SettingsView()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.feedback),
            title: const Text("Send Feedback"),
            onTap: () async {
              launchUrlString(AppData.gitIssueUrl);
            },
          ),
          ListTile(
            leading: const Icon(Icons.bug_report),
            title: const Text("Debug Logs"),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const DebugView()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.info),
            title: const Text("About App"),
            onTap: () {
              showDialog(
                context: context,
                builder: (_) => AboutDialog(
                  applicationIcon: const Image(
                    image: AssetImage(AppImages.iconCircle),
                    height: 50,
                  ),
                  applicationName: AppData.appName,
                  applicationVersion: "v${AppService.to.appVersion}",
                  applicationLegalese: "© 2026 OpenMultiControl",
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
