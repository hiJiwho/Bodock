import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/launcher_item.dart';
import '../theme/aosp_theme.dart';
import '../utils/responsive.dart';
import 'package:bodock_kernel/bodock_kernel.dart';
import 'launcher_icon.dart';

/// Authentic AOSP user_folder_icon_normalized.xml open folder surface:
/// Top FolderPagedView grid + bottom 56dp folder_footer with centered inline
/// FolderNameEditText ("Edit Name") and optional PageIndicatorDots.
class FolderDialog extends StatefulWidget {
  const FolderDialog({
    super.key,
    required this.folder,
    required this.settings,
    required this.onLaunchItem,
    required this.onRemoveChild,
    required this.onRenameFolder,
    this.onDeleteFolder,
    this.showNotificationDots = true,
  });

  final LauncherItem folder;
  final LauncherVisualSettings settings;
  final ValueChanged<LauncherItem> onLaunchItem;
  final ValueChanged<LauncherItem> onRemoveChild;
  final ValueChanged<String> onRenameFolder;
  final VoidCallback? onDeleteFolder;
  final bool showNotificationDots;

  @override
  State<FolderDialog> createState() => _FolderDialogState();
}

class _FolderDialogState extends State<FolderDialog> {
  static const int _maxNameLength = 40;

  late final TextEditingController _nameController;
  late final PageController _pageController;
  int _pageIndex = 0;
  bool _submitted = false;
  bool _nameIsEmpty = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.folder.title);
    _nameController.addListener(_handleNameChanged);
    _pageController = PageController();
  }

  @override
  void dispose() {
    _nameController.removeListener(_handleNameChanged);
    _nameController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _handleNameChanged() {
    final isEmpty = _nameController.text.trim().isEmpty;
    if (isEmpty != _nameIsEmpty) {
      setState(() => _nameIsEmpty = isEmpty);
    }
  }

  void _commitNameIfChanged() {
    if (_submitted) return;
    _submitted = true;
    final next = _nameController.text.trim();
    // Empty names never rename the folder (the original title is kept);
    // repeated whitespace is collapsed and the length is capped to the field's
    // max length so the stored title always fits the folder caption.
    if (next.isEmpty) return;
    final collapsed = next.replaceAll(RegExp(r'\s+'), ' ');
    final bounded = collapsed.length > _maxNameLength
        ? collapsed.substring(0, _maxNameLength).trim()
        : collapsed;
    if (bounded.isNotEmpty && bounded != widget.folder.title) {
      widget.onRenameFolder(bounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final children = widget.folder.folderItems;
    final viewportSize = MediaQuery.sizeOf(context);
    final isNarrowPhone = viewportSize.width < 420.0;
    final textScale = clampedTextScale(context, maxScale: 1.5);
    // Respect exact AOSP FolderGridOrganizer dimensions (e.g. 4 items -> 2x2).
    final int columns;
    final int rows;
    if (children.length <= 4) {
      columns = widget.folder.folderCountX.clamp(2, 2);
      rows = widget.folder.folderCountY.clamp(2, 2);
    } else {
      columns = widget.folder.folderCountX.clamp(2, isNarrowPhone ? 3 : 4);
      rows = widget.folder.folderCountY.clamp(2, 4);
    }
    final itemsPerPage = columns * rows;
    final pageCount = children.isEmpty
        ? 1
        : ((children.length + itemsPerPage - 1) ~/ itemsPerPage);

    final bg = widget.settings.folderBackground;
    final fg = widget.settings.folderText;
    final hint = widget.settings.folderHint;
    final s = widget.settings.displayScale;
    final folderTextSize = widget.settings.scaledIconTextSize * 1.14;

    final cellWidth = 84.0 * s;
    final cellHeight = (80.0 + 16.0 * textScale) * s;
    final borderSpace = (isNarrowPhone ? 12.0 : 16.0) * s;

    final visibleRows = children.isEmpty
        ? 1
        : ((children.length.clamp(1, itemsPerPage) + columns - 1) ~/ columns)
            .clamp(1, rows);
    final gridWidth =
        columns * cellWidth + (columns - 1) * borderSpace + 32 * s;
    final gridHeight =
        visibleRows * cellHeight + (visibleRows - 1) * borderSpace + 12 * s;

    final highContrast = bodockHighContrastOf(context);
    final boldText = bodockBoldTextOf(context);

    return PopScope(
      onPopInvokedWithResult: (_, _) => _commitNameIfChanged(),
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.escape): () {
              _commitNameIfChanged();
              Navigator.of(context).maybePop();
            },
          },
          child: Focus(
            autofocus: true,
            child: Dialog(
        backgroundColor: bg,
        insetPadding: isNarrowPhone
            ? EdgeInsets.symmetric(horizontal: 14 * s, vertical: 16 * s)
            : EdgeInsets.symmetric(horizontal: 24 * s, vertical: 32 * s),
        shape: RoundedRectangleBorder(
          borderRadius:
              BorderRadius.circular(AospThemeTokens.folderCornerRadius * s),
          side: highContrast
              ? BorderSide(color: fg, width: 2.0)
              : BorderSide.none,
        ),
        elevation: 8,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: gridWidth.clamp(248.0 * s, 400.0 * s),
            maxHeight: 460.0 * s,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(12 * s, 6 * s, 6 * s, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IconButton(
                      key: const Key('folder_dialog_close_button'),
                      tooltip: '폴더 닫기',
                      icon: Icon(Icons.close_rounded, color: fg, size: 20 * s),
                      onPressed: () {
                        _commitNameIfChanged();
                        Navigator.of(context).maybePop();
                      },
                    ),
                  ],
                ),
              ),
              Flexible(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(8 * s, 20 * s, 8 * s, 4 * s),
                  child: children.isEmpty
                      ? SizedBox(
                          height: 112 * s,
                          child: Center(
                            child: Text(
                              '폴더',
                              style: TextStyle(color: hint, fontSize: 14 * s),
                            ),
                          ),
                        )
                      : SizedBox(
                          height: gridHeight.clamp(100.0 * s, 340.0 * s),
                        child: PageView.builder(
                          controller: _pageController,
                          itemCount: pageCount,
                          onPageChanged: (index) =>
                              setState(() => _pageIndex = index),
                          itemBuilder: (context, pageIdx) {
                            final start = pageIdx * itemsPerPage;
                            final end = (start + itemsPerPage)
                                .clamp(0, children.length);
                            final pageItems = children.sublist(start, end);
                            return GridView.builder(
                              physics: const NeverScrollableScrollPhysics(),
                              padding: EdgeInsets.symmetric(
                                horizontal: 8 * s,
                                vertical: 4 * s,
                              ),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisSpacing: borderSpace,
                                crossAxisSpacing: borderSpace,
                                mainAxisExtent: cellHeight,
                              ),
                              itemCount: pageItems.length,
                              itemBuilder: (context, index) {
                                final child = pageItems[index];
                                return LauncherIcon(
                                  item: child,
                                  iconSize: 52 * s,
                                  labelFontSize: 12 * s,
                                  drawablePadding: 6 * s,
                                  labelColor: fg,
                                  showNotificationDots:
                                      widget.showNotificationDots,
                                  isDarkSurface: widget.settings.isDarkSurface,
                                  onTap: () {
                                    _commitNameIfChanged();
                                    Navigator.of(context).pop();
                                    widget.onLaunchItem(child);
                                  },
                                  onLongPress: () {
                                    _commitNameIfChanged();
                                    Navigator.of(context).pop();
                                    widget.onRemoveChild(child);
                                  },
                                );
                              },
                            );
                          },
                        ),
                      ),
                ),
              ),
              if (pageCount > 1)
                Padding(
                  padding: EdgeInsets.only(top: 4 * s),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < pageCount; i++)
                        Container(
                          width: (i == _pageIndex ? 8 : 6) * s,
                          height: 6 * s,
                          margin: EdgeInsets.symmetric(horizontal: 4 * s),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3 * s),
                            color: i == _pageIndex
                                ? fg
                                : hint.withValues(alpha: 0.45),
                          ),
                        ),
                    ],
                  ),
                ),
              // Exact AOSP folder_footer (minHeight 56dp, horizontal padding 20dp)
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: 56 * s),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20 * s),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          label: '폴더 이름 편집',
                          textField: true,
                          child: TextField(
                            key: const Key('folder_name_edit_field'),
                            controller: _nameController,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            maxLength: _maxNameLength,
                            inputFormatters: <TextInputFormatter>[
                              LengthLimitingTextInputFormatter(_maxNameLength),
                            ],
                            textInputAction: TextInputAction.done,
                            style: TextStyle(
                              color: fg,
                              fontSize: folderTextSize,
                              fontWeight: boldText
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              counterText: '',
                              hintText: '폴더 이름 편집',
                              hintStyle: TextStyle(color: hint),
                              isDense: true,
                              contentPadding:
                                  EdgeInsets.symmetric(vertical: 8 * s),
                            ),
                            onSubmitted: (_) => _commitNameIfChanged(),
                          ),
                        ),
                        if (_nameIsEmpty)
                          Padding(
                            padding: EdgeInsets.only(bottom: 6 * s),
                            child: Text(
                              '폴더 이름은 비워 둘 수 없어요. 닫으면 원래 이름이 유지됩니다.',
                              key: const Key('folder_name_empty_hint'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: hint,
                                fontSize: 11.5 * s,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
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
    );
  }
}
