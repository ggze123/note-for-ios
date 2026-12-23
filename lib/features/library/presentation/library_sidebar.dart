import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../models/library_models.dart';
import 'notebook_dialogs.dart';

const double _kSidebarWidth = 232.0;
const double _kMinTouchTarget = 44.0;
const Duration _kAnimDuration = Duration(milliseconds: 140);

/// Actions exposed by each folder row's overflow menu.
enum FolderMenuAction { addSubfolder, rename, move, delete }

/// Split-workspace left sidebar (`232 pt` wide) containing branding,
/// `All Notes`, hierarchical folder navigation, and the `.noteeiei.zip` backup card.
class LibrarySidebar extends StatelessWidget {
  const LibrarySidebar({
    super.key,
    required this.folders,
    required this.selectedFolderId,
    required this.isStorageReady,
    required this.isBusy,
    required this.onSelectFolder,
    required this.onAddFolder,
    required this.onFolderAction,
    required this.onExportAll,
    required this.onRestoreBackup,
    this.showBorderRight = true,
  });

  final List<FolderModel> folders;
  final String? selectedFolderId;
  final bool isStorageReady;
  final bool isBusy;
  final ValueChanged<String?> onSelectFolder;
  final VoidCallback onAddFolder;
  final void Function(FolderModel folder, FolderMenuAction action)
      onFolderAction;
  final VoidCallback onExportAll;
  final VoidCallback onRestoreBackup;
  final bool showBorderRight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations ? Duration.zero : _kAnimDuration;
    final treeEntries = buildFolderTreeEntries(folders);
    final actionsEnabled = isStorageReady && !isBusy;

    return SizedBox(
      width: _kSidebarWidth,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceAlt,
          border: showBorderRight
              ? Border(right: BorderSide(color: colors.border, width: 1))
              : null,
        ),
        child: SafeArea(
          right: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.edit_note_rounded,
                      size: 26,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'NoteEiei',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium?.copyWith(
                          color: colors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: _SidebarNavItem(
                  label: 'All Notes',
                  icon: Icons.library_books_outlined,
                  selectedIcon: Icons.library_books_rounded,
                  isSelected: selectedFolderId == null,
                  depth: 0,
                  accentColor: colors.primary,
                  duration: duration,
                  colors: colors,
                  onTap: actionsEnabled ? () => onSelectFolder(null) : null,
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 6, 4),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Folders',
                        style: textTheme.labelMedium?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                    Tooltip(
                      message: 'New Folder',
                      child: Semantics(
                        button: true,
                        enabled: actionsEnabled,
                        label: 'New Folder',
                        child: IconButton(
                          constraints: const BoxConstraints(
                            minWidth: _kMinTouchTarget,
                            minHeight: _kMinTouchTarget,
                          ),
                          icon: Icon(
                            Icons.create_new_folder_outlined,
                            size: 20,
                            color: actionsEnabled
                                ? colors.textPrimary
                                : colors.textMuted,
                          ),
                          onPressed: actionsEnabled ? onAddFolder : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: treeEntries.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Text(
                          'No folders yet',
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        itemCount: treeEntries.length,
                        itemBuilder: (context, index) {
                          final entry = treeEntries[index];
                          final folder = entry.folder;
                          final isSelected = selectedFolderId == folder.id;
                          final folderColor = parseCoverColorHex(
                            folder.colorHex,
                            fallback: colors.primary,
                          );
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: _SidebarNavItem(
                              label: folder.name,
                              icon: Icons.folder_outlined,
                              selectedIcon: Icons.folder_rounded,
                              isSelected: isSelected,
                              depth: entry.depth,
                              accentColor: folderColor,
                              duration: duration,
                              colors: colors,
                              onTap: actionsEnabled
                                  ? () => onSelectFolder(folder.id)
                                  : null,
                              trailing: PopupMenuButton<FolderMenuAction>(
                                tooltip: 'Folder actions: ${folder.name}',
                                enabled: actionsEnabled,
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(
                                    _kMinTouchTarget,
                                    _kMinTouchTarget,
                                  ),
                                ),
                                color: colors.surface,
                                constraints: const BoxConstraints(minWidth: 164),
                                icon: Icon(
                                  Icons.more_horiz_rounded,
                                  size: 18,
                                  color: colors.textMuted,
                                ),
                                onSelected: (action) =>
                                    onFolderAction(folder, action),
                                itemBuilder: (context) =>
                                    <PopupMenuEntry<FolderMenuAction>>[
                                  const PopupMenuItem<FolderMenuAction>(
                                    value: FolderMenuAction.addSubfolder,
                                    child: Text('Add Subfolder'),
                                  ),
                                  const PopupMenuItem<FolderMenuAction>(
                                    value: FolderMenuAction.rename,
                                    child: Text('Rename'),
                                  ),
                                  const PopupMenuItem<FolderMenuAction>(
                                    value: FolderMenuAction.move,
                                    child: Text('Move'),
                                  ),
                                  const PopupMenuDivider(),
                                  PopupMenuItem<FolderMenuAction>(
                                    value: FolderMenuAction.delete,
                                    child: Text(
                                      'Delete',
                                      style: textTheme.bodyMedium?.copyWith(
                                        color: colors.destructive,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: _BackupCard(
                  colors: colors,
                  enabled: actionsEnabled,
                  onExportAll: onExportAll,
                  onRestoreBackup: onRestoreBackup,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarNavItem extends StatelessWidget {
  const _SidebarNavItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.isSelected,
    required this.depth,
    required this.accentColor,
    required this.duration,
    required this.colors,
    required this.onTap,
    this.trailing,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool isSelected;
  final int depth;
  final Color accentColor;
  final Duration duration;
  final NoteEieiColors colors;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final clampedDepth = depth.clamp(0, 4);

    return AnimatedContainer(
      duration: duration,
      decoration: BoxDecoration(
        color: isSelected ? colors.primarySoft : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Material(
        color: Colors.transparent,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Semantics(
                button: true,
                enabled: onTap != null,
                selected: isSelected,
                label: label,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: _kMinTouchTarget,
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        10 + clampedDepth * 12.0,
                        8,
                        trailing == null ? 10 : 2,
                        8,
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            isSelected ? selectedIcon : icon,
                            size: 19,
                            color: isSelected ? colors.primary : accentColor,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodyMedium?.copyWith(
                                color: isSelected
                                    ? colors.primary
                                    : colors.textPrimary,
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (trailing != null)
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: _kMinTouchTarget,
                  minHeight: _kMinTouchTarget,
                ),
                child: Center(child: trailing),
              ),
          ],
        ),
      ),
    );
  }
}

class _BackupCard extends StatelessWidget {
  const _BackupCard({
    required this.colors,
    required this.enabled,
    required this.onExportAll,
    required this.onRestoreBackup,
  });

  final NoteEieiColors colors;
  final bool enabled;
  final VoidCallback onExportAll;
  final VoidCallback onRestoreBackup;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.archive_outlined,
                  size: 18,
                  color: colors.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '.noteeiei.zip Backup',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Save backups before the 7-day Sideloadly expiry.',
              style: textTheme.bodySmall?.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: 10),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
                backgroundColor: colors.primary,
                foregroundColor: colors.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: enabled ? onExportAll : null,
              child: const Text('Export All'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
                foregroundColor: colors.textPrimary,
                side: BorderSide(color: colors.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              onPressed: enabled ? onRestoreBackup : null,
              child: const Text('Restore'),
            ),
          ],
        ),
      ),
    );
  }
}
