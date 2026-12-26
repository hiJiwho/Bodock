import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import '../models/classroom_routine_preset.dart';
import '../utils/responsive.dart';

/// Responsive bottom sheet for one-click classroom routine preset switching,
/// undo restore, and custom preset save/rename/delete management.
class RoutinePresetSheet extends StatelessWidget {
  const RoutinePresetSheet({
    super.key,
    required this.builtInPresets,
    required this.customPresets,
    required this.installedModuleIds,
    required this.isTeacherMode,
    required this.canUndo,
    required this.onApplyPreset,
    required this.onSaveCurrentAsPreset,
    required this.onRenameCustomPreset,
    required this.onDeleteCustomPreset,
    required this.onUndoLastApply,
    this.activePresetId,
  });

  final List<ClassroomRoutinePreset> builtInPresets;
  final List<ClassroomRoutinePreset> customPresets;
  final Set<String>? installedModuleIds;
  final bool isTeacherMode;
  final bool canUndo;
  final String? activePresetId;
  final Future<void> Function(ClassroomRoutinePreset preset) onApplyPreset;
  final Future<void> Function(String name) onSaveCurrentAsPreset;
  final Future<void> Function(ClassroomRoutinePreset preset, String newName)
      onRenameCustomPreset;
  final Future<void> Function(ClassroomRoutinePreset preset) onDeleteCustomPreset;
  final Future<void> Function() onUndoLastApply;

  static IconData _iconFor(String? iconName) => switch (iconName) {
        'wb_sunny' => Icons.wb_sunny_rounded,
        'menu_book' => Icons.menu_book_rounded,
        'groups' => Icons.groups_rounded,
        'coffee' => Icons.coffee_rounded,
        'checklist' => Icons.checklist_rounded,
        _ => Icons.dashboard_customize_rounded,
      };

  Future<void> _promptSaveCurrent(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _RoutinePresetNameDialog(
        title: '현재 화면 프리셋 저장',
        confirmLabel: '저장',
        fieldKey: Key('routine_preset_save_name_field'),
        confirmButtonKey: Key('routine_preset_save_confirm_button'),
        hintText: '예: 수학 모둠 수업, 동아리 활동',
      ),
    );
    if (name != null && name.isNotEmpty) {
      await onSaveCurrentAsPreset(name);
    }
  }

  Future<void> _promptRename(
    BuildContext context,
    ClassroomRoutinePreset preset,
  ) async {
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => _RoutinePresetNameDialog(
        title: '프리셋 이름 변경',
        confirmLabel: '변경',
        fieldKey: const Key('routine_preset_rename_field'),
        confirmButtonKey: const Key('routine_preset_rename_confirm_button'),
        initialText: preset.name,
      ),
    );
    if (newName != null && newName.isNotEmpty && newName != preset.name) {
      await onRenameCustomPreset(preset, newName);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final isNarrow = size.width < kCompactMobileBreakpoint;
    final maxWidth = size.width >= kMobileBreakpoint ? 640.0 : size.width;
    final maxHeight = size.height * 0.84;

    // BDK-R48-S6: own the Escape shortcut directly on the sheet so it closes
    // even when the route-level focus scope has not taken keyboard focus yet.
    void dismissSheet() {
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;
      Navigator.of(context).maybePop();
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): dismissSheet,
      },
      child: Focus(
        autofocus: true,
        child: SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.only(bottom: viewInsets.bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: maxHeight,
            ),
            child: Material(
              color: const Color(0xFF161B26),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      isNarrow ? 14 : 20,
                      12,
                      isNarrow ? 14 : 20,
                      8,
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.dashboard_customize_rounded,
                              color: Color(0xFF60A5FA),
                              size: 22,
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              '수업 루틴 프리셋',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (canUndo)
                              OutlinedButton.icon(
                                key: const Key('routine_preset_undo_button'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.amberAccent,
                                  side: const BorderSide(
                                    color: Colors.amberAccent,
                                  ),
                                  minimumSize: const Size(0, kMinTouchTarget),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                ),
                                onPressed: () async {
                                  Navigator.of(context).pop();
                                  await onUndoLastApply();
                                },
                                icon: const Icon(Icons.undo_rounded, size: 16),
                                label: const Text('되돌리기'),
                              ),
                            FilledButton.icon(
                              key: const Key(
                                'routine_preset_save_current_button',
                              ),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, kMinTouchTarget),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                              ),
                              onPressed: () => _promptSaveCurrent(context),
                              icon: const Icon(
                                Icons.bookmark_add_rounded,
                                size: 16,
                              ),
                              label: const Text('현재 화면 저장'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '원클릭으로 수업 단계에 맞는 위젯 묶음을 전환합니다. 적용 전 현재 배치는 자동 백업됩니다.',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.fromLTRB(
                        isNarrow ? 12 : 16,
                        4,
                        isNarrow ? 12 : 16,
                        20,
                      ),
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(left: 4, bottom: 8),
                          child: Text(
                            '기본 수업 루틴',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        for (final preset in builtInPresets)
                          _buildPresetTile(context, preset),
                        if (customPresets.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          const Padding(
                            padding: EdgeInsets.only(left: 4, bottom: 8),
                            child: Text(
                              '내 프리셋',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          for (final preset in customPresets)
                            _buildPresetTile(context, preset),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
      ),
    );
  }

  Widget _buildPresetTile(
    BuildContext context,
    ClassroomRoutinePreset preset,
  ) {
    final missingCount = preset.countMissingModules(
      installedModuleIds,
      isTeacherMode: isTeacherMode,
    );
    final isActive = activePresetId == preset.id;
    final totalWidgets = preset.items.length;

    return Container(
      key: Key('routine_preset_card_${preset.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isActive
            ? const Color(0xFF1E3A5F).withValues(alpha: 0.7)
            : const Color(0xFF1F2737),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isActive ? const Color(0xFF60A5FA) : Colors.white12,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFF3B82F6).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  _iconFor(preset.iconName),
                  color: const Color(0xFF93C5FD),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if ((preset.description ?? '').isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        preset.description!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: Key('routine_preset_apply_${preset.id}'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(64, kMinTouchTarget),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: () async {
                  Navigator.of(context).pop();
                  await onApplyPreset(preset);
                },
                child: const Text('적용'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _badge('위젯 $totalWidgets개', Colors.white12, Colors.white70),
              if (preset.hotseatItems.isNotEmpty)
                _badge(
                  '바로가기 ${preset.hotseatItems.length}개',
                  Colors.white12,
                  Colors.white70,
                ),
              if (missingCount > 0)
                _badge(
                  '미설치 모듈 $missingCount개 제외',
                  Colors.amber.withValues(alpha: 0.18),
                  Colors.amberAccent,
                ),
              if (!preset.isBuiltIn) ...[
                TextButton.icon(
                  key: Key('routine_preset_rename_${preset.id}'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white70,
                    minimumSize: const Size(0, kMinTouchTarget),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => _promptRename(context, preset),
                  icon: const Icon(Icons.edit_rounded, size: 15),
                  label: const Text('이름 변경', style: TextStyle(fontSize: 12)),
                ),
                TextButton.icon(
                  key: Key('routine_preset_delete_${preset.id}'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    minimumSize: const Size(0, kMinTouchTarget),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        insetPadding: responsiveDialogInsetPadding(ctx),
                        title: const Text('프리셋 삭제'),
                        content: Text("'${preset.name}' 프리셋을 삭제할까요?"),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(false),
                            child: const Text('취소'),
                          ),
                          FilledButton(
                            key: const Key('routine_preset_delete_confirm_button'),
                            onPressed: () => Navigator.of(ctx).pop(true),
                            child: const Text('삭제'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true) {
                      await onDeleteCustomPreset(preset);
                    }
                  },
                  icon: const Icon(Icons.delete_outline_rounded, size: 15),
                  label: const Text('삭제', style: TextStyle(fontSize: 12)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _badge(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: fg,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _RoutinePresetNameDialog extends StatefulWidget {
  const _RoutinePresetNameDialog({
    required this.title,
    required this.confirmLabel,
    required this.fieldKey,
    required this.confirmButtonKey,
    this.initialText = '',
    this.hintText,
  });

  final String title;
  final String confirmLabel;
  final Key fieldKey;
  final Key confirmButtonKey;
  final String initialText;
  final String? hintText;

  @override
  State<_RoutinePresetNameDialog> createState() =>
      _RoutinePresetNameDialogState();
}

class _RoutinePresetNameDialogState extends State<_RoutinePresetNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: responsiveDialogInsetPadding(context),
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: TextField(
          key: widget.fieldKey,
          controller: _controller,
          autofocus: true,
          maxLength: 24,
          decoration: InputDecoration(
            hintText: widget.hintText,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: widget.confirmButtonKey,
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
