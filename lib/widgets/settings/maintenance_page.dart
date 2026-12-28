import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import '../settings_sheet.dart';
import 'settings_page.dart';
import '../disk_space_page.dart';

// Frame: settings_maintenance
class MaintenancePage extends StatelessWidget {
  const MaintenancePage({super.key, required this.settings});
  final SettingsSheet settings;
  @override
  Widget build(BuildContext context) {
    return SettingsPage(
      title: 'Maintenance',
      children: [
        // Bringing notes in (persona audit F-014: grouped by what they do).
        AppSection(
          title: 'Import',
          divider: false,
          children: [
            AppTile(
              icon: Icons.drive_folder_upload_outlined,
              title: Surface.maintenanceImport.label,
              subtitle: 'Convert a whole vault folder into Anthorum pages',
              onTap: () => unawaited(settings.onImportVault()),
            ),
          ],
        ),
        // Tools most people never need: only with Developer on (FZ.6).
        if (settings.workspace?.shows(Surface.maintenanceIndex) ?? false)
          AppSection(
            title: 'Developer',
            children: [
              AppTile(
                icon: Icons.donut_large_outlined,
                title: Surface.maintenanceDisk.label,
                subtitle:
                    'What fills a folder, with trash and caches highlighted',
                onTap: settings.storage == null
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          settings: const RouteSettings(
                            name: '$kSettingsRoute/disk',
                          ),
                          builder: (_) =>
                              DiskSpacePage(storage: settings.storage!),
                        ),
                      ),
              ),
              AppTile(
                icon: Icons.refresh,
                title: Surface.maintenanceIndex.label,
                subtitle: 'Read every page again when search misses one',
                onTap: settings.onRebuildIndex,
              ),
              AppTile(
                icon: Icons.auto_fix_high,
                title: Surface.maintenanceRelink.label,
                subtitle: 'Repair links after files were moved',
                onTap: settings.onRelinkVault,
              ),
              AppTile(
                icon: Icons.build_outlined,
                title: Surface.maintenanceKinds.label,
                subtitle: 'Update older pages to the current format',
                onTap: () => unawaited(settings.onMigrateEntityTypes()),
              ),
              AppTile(
                icon: Icons.account_tree_outlined,
                title: Surface.maintenanceTitles.label,
                subtitle: '"A/B" becomes page B, a part of page A',
                onTap: settings.onMigrateNamespaces == null
                    ? null
                    : () => unawaited(settings.onMigrateNamespaces!()),
              ),
            ],
          ),
      ],
    );
  }
}
