import 'package:flutter/material.dart';

import '../../../core/geometry/page_coordinate_transform.dart';
import '../../../core/models/page_elements.dart';
import '../../../core/storage/backup_archive_service.dart';
import '../../../core/theme/app_theme.dart';
import '../models/library_models.dart';

const double _kMinTouchTarget = 44.0;
const Duration _kDialogAnimDuration = Duration(milliseconds: 160);

/// Approved minimal vector notebook cover palette (`MASTER.md` §1).
const List<String> notebookCoverPalette = <String>[
  '#0D9488',
  '#C2410C',
  '#4D7C0F',
  '#475569',
  '#0F766E',
  '#6366F1',
];

/// Light-tone paper templates available in Milestone 2.
const List<PaperTemplate> supportedPaperTemplates = <PaperTemplate>[
  PaperTemplate.blank,
  PaperTemplate.ruled,
  PaperTemplate.grid,
  PaperTemplate.dotted,
];

/// Supported standard paper size presets in Portrait and Landscape.
enum PaperSizePreset {
  a4Portrait('A4 Portrait', PageSizePt.a4Portrait),
  a4Landscape('A4 Landscape', PageSizePt.a4Landscape),
  letterPortrait('Letter Portrait', PageSizePt.letterPortrait),
  letterLandscape('Letter Landscape', PageSizePt.letterLandscape),
  a5Portrait('A5 Portrait', PageSizePt.a5Portrait),
  a5Landscape('A5 Landscape', PageSizePt.a5Landscape);

  const PaperSizePreset(this.label, this.sizePt);

  final String label;
  final PageSizePt sizePt;
}

/// Parses a `#RRGGBB` or `#AARRGGBB` hex string outside widget `build()` logic.
Color parseCoverColorHex(String hex, {required Color fallback}) {
  final normalized = hex.trim().replaceFirst('#', '');
  final argb = switch (normalized.length) {
    6 => int.tryParse('FF$normalized', radix: 16),
    8 => int.tryParse(normalized, radix: 16),
    _ => null,
  };
  return argb == null ? fallback : Color(argb);
}

/// Returns a human-readable label for a [PaperTemplate].
String paperTemplateLabel(PaperTemplate template) {
  return switch (template) {
    PaperTemplate.blank => 'Blank',
    PaperTemplate.ruled => 'Ruled',
    PaperTemplate.grid => 'Grid',
    PaperTemplate.dotted => 'Dotted',
  };
}

/// Computes the set of folder IDs equal to [folderId] or nested beneath it.
Set<String> collectFolderSubtreeIds(
  List<FolderModel> folders,
  String folderId,
) {
  final childrenByParent = <String?, List<String>>{};
  for (final folder in folders) {
    childrenByParent
        .putIfAbsent(folder.parentFolderId, () => <String>[])
        .add(folder.id);
  }
  final excluded = <String>{};
  final stack = <String>[folderId];
  while (stack.isNotEmpty) {
    final current = stack.removeLast();
    if (!excluded.add(current)) continue;
    final children = childrenByParent[current];
    if (children != null) {
      stack.addAll(children);
    }
  }
  return excluded;
}

/// Flattens folders into depth-first order while safely breaking any cycle.
List<({FolderModel folder, int depth})> buildFolderTreeEntries(
  List<FolderModel> folders,
) {
  final byId = <String, FolderModel>{
    for (final folder in folders) folder.id: folder,
  };
  final childrenByParent = <String?, List<FolderModel>>{};
  for (final folder in folders) {
    final parentKey = byId.containsKey(folder.parentFolderId)
        ? folder.parentFolderId
        : null;
    childrenByParent.putIfAbsent(parentKey, () => <FolderModel>[]).add(folder);
  }

  final entries = <({FolderModel folder, int depth})>[];
  final visited = <String>{};

  void visit(String? parentId, int depth) {
    final children = childrenByParent[parentId];
    if (children == null) return;
    for (final folder in children) {
      if (!visited.add(folder.id)) continue;
      entries.add((folder: folder, depth: depth));
      visit(folder.id, depth + 1);
    }
  }

  visit(null, 0);
  // Ensure any orphaned cyclic nodes remain visible.
  for (final folder in folders) {
    if (visited.add(folder.id)) {
      entries.add((folder: folder, depth: 0));
      visit(folder.id, 1);
    }
  }
  return entries;
}

/// Shows a modal dialog honoring `MediaQuery.disableAnimationsOf(context)`.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String barrierLabel = 'Dismiss dialog',
}) {
  final disableAnimations = MediaQuery.disableAnimationsOf(context);
  final barrierColor = Theme.of(context).shadowColor.withValues(alpha: 0.45);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: barrierColor,
    transitionDuration:
        disableAnimations ? Duration.zero : _kDialogAnimDuration,
    pageBuilder: (dialogContext, _, _) => SafeArea(
      child: Center(
        child: builder(dialogContext),
      ),
    ),
    transitionBuilder: (dialogContext, animation, _, child) {
      if (MediaQuery.disableAnimationsOf(dialogContext)) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Result returned by [CreateNotebookDialog] on confirm.
class NotebookCreationSpec {
  const NotebookCreationSpec({
    required this.title,
    this.folderId,
    required this.coverStyle,
    required this.defaultTemplate,
    required this.defaultPageSize,
  });

  final String title;
  final String? folderId;
  final String coverStyle;
  final PaperTemplate defaultTemplate;
  final PageSizePt defaultPageSize;
}

/// Result wrapper returned by [MoveToFolderDialog] so Root (`folderId: null`)
/// is distinguishable from Cancel (`dialogResult == null`).
class FolderMoveSelection {
  const FolderMoveSelection(this.folderId);

  final String? folderId;
}

/// Dialog for creating a new notebook with cover color, paper size, and template.
class CreateNotebookDialog extends StatefulWidget {
  const CreateNotebookDialog({
    super.key,
    required this.folders,
    this.initialFolderId,
  });

  final List<FolderModel> folders;
  final String? initialFolderId;

  @override
  State<CreateNotebookDialog> createState() => _CreateNotebookDialogState();
}

class _CreateNotebookDialogState extends State<CreateNotebookDialog> {
  final TextEditingController _titleController = TextEditingController();
  late String? _selectedFolderId;
  String _selectedCoverHex = notebookCoverPalette.first;
  PaperSizePreset _selectedPageSize = PaperSizePreset.a4Portrait;
  PaperTemplate _selectedTemplate = PaperTemplate.ruled;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final hasInitialFolder = widget.initialFolderId != null &&
        widget.folders.any((f) => f.id == widget.initialFolderId);
    _selectedFolderId = hasInitialFolder ? widget.initialFolderId : null;
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _titleController.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _validationError = 'Please enter a notebook title.');
      return;
    }
    Navigator.of(context).pop(
      NotebookCreationSpec(
        title: trimmed,
        folderId: _selectedFolderId,
        coverStyle: _selectedCoverHex,
        defaultTemplate: _selectedTemplate,
        defaultPageSize: _selectedPageSize.sizePt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;
    final folderEntries = buildFolderTreeEntries(widget.folders);

    return Dialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'New Notebook',
                style: textTheme.titleLarge?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _titleController,
                autofocus: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                onChanged: (_) {
                  if (_validationError != null) {
                    setState(() => _validationError = null);
                  }
                },
                decoration: InputDecoration(
                  labelText: 'Notebook Title',
                  hintText: 'e.g. Calculus Lecture Notes',
                  errorText: _validationError,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String?>(
                initialValue: _selectedFolderId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Folder',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                dropdownColor: colors.surface,
                items: <DropdownMenuItem<String?>>[
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(
                      'All Notes (Root)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  for (final entry in folderEntries)
                    DropdownMenuItem<String?>(
                      value: entry.folder.id,
                      child: Padding(
                        padding: EdgeInsets.only(
                          left: entry.depth.clamp(0, 4) * 12.0,
                        ),
                        child: Text(
                          entry.folder.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                ],
                onChanged: (value) => setState(() => _selectedFolderId = value),
              ),
              const SizedBox(height: 16),
              Text(
                'Cover Color',
                style: textTheme.labelMedium?.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final hex in notebookCoverPalette)
                    _CoverSwatchButton(
                      hex: hex,
                      isSelected: _selectedCoverHex == hex,
                      colors: colors,
                      onTap: () => setState(() => _selectedCoverHex = hex),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Paper Size',
                style: textTheme.labelMedium?.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final preset in PaperSizePreset.values)
                    _OptionChipButton(
                      label: preset.label,
                      isSelected: _selectedPageSize == preset,
                      colors: colors,
                      onTap: () => setState(() => _selectedPageSize = preset),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Paper Template',
                style: textTheme.labelMedium?.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final template in supportedPaperTemplates)
                    _OptionChipButton(
                      label: paperTemplateLabel(template),
                      isSelected: _selectedTemplate == template,
                      colors: colors,
                      onTap: () => setState(() => _selectedTemplate = template),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
                      foregroundColor: colors.textMuted,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(88, _kMinTouchTarget),
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                    ),
                    onPressed: _submit,
                    child: const Text('Create'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CoverSwatchButton extends StatelessWidget {
  const _CoverSwatchButton({
    required this.hex,
    required this.isSelected,
    required this.colors,
    required this.onTap,
  });

  final String hex;
  final bool isSelected;
  final NoteEieiColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final swatchColor = parseCoverColorHex(hex, fallback: colors.primary);
    final checkColor = ThemeData.estimateBrightnessForColor(swatchColor) ==
            Brightness.dark
        ? colors.paperBase
        : colors.textPrimary;

    return Tooltip(
      message: 'Cover color $hex',
      child: Semantics(
        button: true,
        selected: isSelected,
        label: 'Cover color $hex',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: _kMinTouchTarget,
              height: _kMinTouchTarget,
              child: Center(
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: swatchColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected ? colors.textPrimary : colors.border,
                      width: isSelected ? 2.5 : 1,
                    ),
                  ),
                  child: isSelected
                      ? Icon(Icons.check_rounded, size: 18, color: checkColor)
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OptionChipButton extends StatelessWidget {
  const _OptionChipButton({
    required this.label,
    required this.isSelected,
    required this.colors,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final NoteEieiColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: Material(
        color: isSelected ? colors.primarySoft : colors.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: isSelected ? colors.primary : colors.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: _kMinTouchTarget,
              minHeight: _kMinTouchTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                widthFactor: 1.0,
                heightFactor: 1.0,
                child: Text(
                  label,
                  style: textTheme.labelMedium?.copyWith(
                    color: isSelected ? colors.primary : colors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Dialog for creating or renaming a folder (or notebook via custom labels).
class FolderDialog extends StatefulWidget {
  const FolderDialog({
    super.key,
    required this.title,
    required this.confirmLabel,
    this.initialName = '',
    this.fieldLabel = 'Folder Name',
    this.helperText,
  });

  final String title;
  final String confirmLabel;
  final String initialName;
  final String fieldLabel;
  final String? helperText;

  @override
  State<FolderDialog> createState() => _FolderDialogState();
}

class _FolderDialogState extends State<FolderDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = 'Name cannot be empty.');
      return;
    }
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;

    return Dialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                widget.title,
                style: textTheme.titleMedium?.copyWith(
                  color: colors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (widget.helperText != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  widget.helperText!,
                  style: textTheme.bodySmall?.copyWith(color: colors.textMuted),
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                controller: _controller,
                autofocus: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: InputDecoration(
                  labelText: widget.fieldLabel,
                  errorText: _error,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
                      foregroundColor: colors.textMuted,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(88, _kMinTouchTarget),
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                    ),
                    onPressed: _submit,
                    child: Text(widget.confirmLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dialog for moving a folder or notebook to Root (`All Notes`) or another folder.
class MoveToFolderDialog extends StatefulWidget {
  const MoveToFolderDialog({
    super.key,
    required this.title,
    required this.folders,
    this.currentFolderId,
    this.excludedFolderIds = const <String>{},
  });

  final String title;
  final List<FolderModel> folders;
  final String? currentFolderId;
  final Set<String> excludedFolderIds;

  @override
  State<MoveToFolderDialog> createState() => _MoveToFolderDialogState();
}

class _MoveToFolderDialogState extends State<MoveToFolderDialog> {
  late String? _selectedFolderId;

  @override
  void initState() {
    super.initState();
    _selectedFolderId =
        widget.excludedFolderIds.contains(widget.currentFolderId)
            ? null
            : widget.currentFolderId;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;
    final options = buildFolderTreeEntries(widget.folders)
        .where((entry) => !widget.excludedFolderIds.contains(entry.folder.id))
        .toList(growable: false);

    return Dialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                widget.title,
                style: textTheme.titleMedium?.copyWith(
                  color: colors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: <Widget>[
                    _FolderDestinationTile(
                      label: 'All Notes (Root)',
                      icon: Icons.library_books_outlined,
                      depth: 0,
                      isSelected: _selectedFolderId == null,
                      colors: colors,
                      onTap: () => setState(() => _selectedFolderId = null),
                    ),
                    for (final entry in options)
                      _FolderDestinationTile(
                        label: entry.folder.name,
                        icon: Icons.folder_outlined,
                        depth: entry.depth + 1,
                        isSelected: _selectedFolderId == entry.folder.id,
                        colors: colors,
                        onTap: () =>
                            setState(() => _selectedFolderId = entry.folder.id),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
                      foregroundColor: colors.textMuted,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(88, _kMinTouchTarget),
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                    ),
                    onPressed: () => Navigator.of(context)
                        .pop(FolderMoveSelection(_selectedFolderId)),
                    child: const Text('Move'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderDestinationTile extends StatelessWidget {
  const _FolderDestinationTile({
    required this.label,
    required this.icon,
    required this.depth,
    required this.isSelected,
    required this.colors,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final int depth;
  final bool isSelected;
  final NoteEieiColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final clampedDepth = depth.clamp(0, 4);
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: Material(
        color: isSelected ? colors.primarySoft : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: _kMinTouchTarget),
            child: Padding(
              padding: EdgeInsets.fromLTRB(12 + clampedDepth * 14.0, 8, 12, 8),
              child: Row(
                children: <Widget>[
                  Icon(
                    icon,
                    size: 18,
                    color: isSelected ? colors.primary : colors.textMuted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        color: isSelected ? colors.primary : colors.textPrimary,
                        fontWeight:
                            isSelected ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (isSelected)
                    Icon(Icons.check_rounded, size: 18, color: colors.primary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Destructive confirmation dialog styled with `NoteEieiColors.destructive`.
class ConfirmDeleteDialog extends StatelessWidget {
  const ConfirmDeleteDialog({
    super.key,
    required this.title,
    required this.message,
    this.confirmLabel = 'Delete',
  });

  final String title;
  final String message;
  final String confirmLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;

    return Dialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                title,
                style: textTheme.titleMedium?.copyWith(
                  color: colors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                message,
                style: textTheme.bodyMedium?.copyWith(color: colors.textMuted),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
                      foregroundColor: colors.textMuted,
                    ),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(88, _kMinTouchTarget),
                      backgroundColor: colors.destructive,
                      foregroundColor: colors.onPrimary,
                    ),
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(confirmLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dialog presenting `.noteeiei.zip` inspection counts and safe conflict choices.
///
/// Defaults strictly to [BackupConflictStrategy.cloneWithNewIds].
class RestoreConflictDialog extends StatefulWidget {
  const RestoreConflictDialog({
    super.key,
    required this.inspection,
  });

  final BackupInspection inspection;

  @override
  State<RestoreConflictDialog> createState() => _RestoreConflictDialogState();
}

class _RestoreConflictDialogState extends State<RestoreConflictDialog> {
  BackupConflictStrategy _selected = BackupConflictStrategy.cloneWithNewIds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.extension<NoteEieiColors>()!;
    final textTheme = theme.textTheme;
    final info = widget.inspection;

    final folderLabel = info.folderCount == 1 ? '1 folder' : '${info.folderCount} folders';
    final notebookLabel =
        info.notebookCount == 1 ? '1 notebook' : '${info.notebookCount} notebooks';
    final pageLabel = info.pageCount == 1 ? '1 page' : '${info.pageCount} pages';
    final conflictCount =
        info.conflictingFolderIds.length + info.conflictingNotebookIds.length;
    final isOverwriteSelected = _selected == BackupConflictStrategy.overwrite;

    return Dialog(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'Restore Backup (.noteeiei.zip)',
                style: textTheme.titleMedium?.copyWith(
                  color: colors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Archive contains $folderLabel, $notebookLabel, and $pageLabel.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
              if (info.hasConflicts) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  'Detected $conflictCount matching item(s) already in your library '
                  '(${info.conflictingFolderIds.length} folder(s), '
                  '${info.conflictingNotebookIds.length} notebook(s)).',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _StrategyOptionCard(
                title: 'Clone as Copy',
                subtitle: 'Recommended. Assigns new IDs and keeps all existing notes safe.',
                isSelected: _selected == BackupConflictStrategy.cloneWithNewIds,
                isWarning: false,
                colors: colors,
                onTap: () => setState(
                  () => _selected = BackupConflictStrategy.cloneWithNewIds,
                ),
              ),
              const SizedBox(height: 10),
              _StrategyOptionCard(
                title: 'Overwrite Existing',
                subtitle:
                    'Replaces matching folders and notebooks and removes stale pages.',
                isSelected: isOverwriteSelected,
                isWarning: true,
                colors: colors,
                onTap: () => setState(
                  () => _selected = BackupConflictStrategy.overwrite,
                ),
              ),
              if (isOverwriteSelected) ...<Widget>[
                const SizedBox(height: 10),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceAlt,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.destructive),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: colors.destructive,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Existing pages with matching IDs will be replaced permanently.',
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.destructive,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(_kMinTouchTarget, _kMinTouchTarget),
                      foregroundColor: colors.textMuted,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(88, _kMinTouchTarget),
                      backgroundColor: isOverwriteSelected
                          ? colors.destructive
                          : colors.primary,
                      foregroundColor: colors.onPrimary,
                    ),
                    onPressed: () => Navigator.of(context).pop(_selected),
                    child: const Text('Restore'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StrategyOptionCard extends StatelessWidget {
  const _StrategyOptionCard({
    required this.title,
    required this.subtitle,
    required this.isSelected,
    required this.isWarning,
    required this.colors,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool isSelected;
  final bool isWarning;
  final NoteEieiColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final activeBorder = isWarning ? colors.destructive : colors.primary;
    return Semantics(
      button: true,
      selected: isSelected,
      inMutuallyExclusiveGroup: true,
      label: title,
      child: Material(
        color: isSelected
            ? (isWarning ? colors.surfaceAlt : colors.primarySoft)
            : colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: isSelected ? activeBorder : colors.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: _kMinTouchTarget),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    isSelected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    size: 20,
                    color: isSelected ? activeBorder : colors.textMuted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
