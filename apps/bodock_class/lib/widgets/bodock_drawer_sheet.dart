import 'package:flutter/services.dart';
import 'dart:io';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../services/bodock_customization_service.dart';
import '../services/windows_desktop_shell_service.dart';
import '../utils/responsive.dart';

/// Bodock Class App Drawer with explicit separation between
/// [Bodock 모듈] and [시스템 앱], plus per-item photo/label customization.
class BodockDrawerSheet extends StatefulWidget {
  const BodockDrawerSheet({
    super.key,
    required this.manager,
    required this.customization,
    required this.onOpenModule,
    required this.onOpenStore,
    this.systemApps = const [],
  });

  final BodockModuleManager manager;
  final BodockCustomizationService customization;
  final void Function(BodockModuleManifest module) onOpenModule;
  final VoidCallback onOpenStore;
  final List<WindowsSystemAppEntry> systemApps;

  @override
  State<BodockDrawerSheet> createState() => _BodockDrawerSheetState();
}

class _BodockDrawerSheetState extends State<BodockDrawerSheet> {
  int _tabIndex = 0; // 0 = Bodock 모듈, 1 = 시스템 앱
  String _query = '';

  Future<void> _showCustomizeDialog(String targetId, String defaultLabel) async {
    final existing = widget.customization.getFor(targetId);
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _DrawerCustomizeDialog(
        initialLabel: existing?.customLabel ?? defaultLabel,
        initialPhotoPath: existing?.photoPath ?? '',
      ),
    );

    if (result != null && mounted) {
      await widget.customization.saveCustomization(
        BodockItemCustomization(
          targetId: targetId,
          customLabel: result.$1,
          photoPath: result.$2,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    return AnimatedBuilder(
      animation: Listenable.merge([widget.manager, widget.customization]),
      builder: (context, _) {
        final modules = widget.manager.installedAppsForCurrentRole.where((m) {
          if (q.isEmpty) return true;
          return m.name.toLowerCase().contains(q) ||
              m.id.toLowerCase().contains(q);
        }).toList();

        final sysApps = widget.systemApps.where((a) {
          if (q.isEmpty) return true;
          return a.name.toLowerCase().contains(q);
        }).toList();

        final viewportWidth = MediaQuery.sizeOf(context).width;
        final isCompact = viewportWidth < 400.0;
        final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
        return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            Navigator.of(context).maybePop();
          },
        },
        child: AnimatedPadding(
          duration: bodockMotionDuration(context, const Duration(milliseconds: 120)),
          padding: EdgeInsets.only(bottom: bottomInset),
          child: Container(
          height: MediaQuery.sizeOf(context).height * 0.82,
          decoration: const BoxDecoration(
            color: Color(0xFF0F172A),
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<int>(
                        showSelectedIcon: !isCompact,
                        segments: [
                          ButtonSegment(
                            value: 0,
                            icon: isCompact ? null : const Icon(Icons.extension),
                            label: Text(
                              'Bodock 모듈 (${modules.length})',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          ButtonSegment(
                            value: 1,
                            icon: isCompact ? null : const Icon(Icons.apps),
                            label: Text(
                              '시스템 앱 (${sysApps.length})',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        selected: {_tabIndex},
                        onSelectionChanged: (s) =>
                            setState(() => _tabIndex = s.first),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Bodock 스토어',
                      icon: const Icon(Icons.storefront),
                      onPressed: () {
                        Navigator.pop(context);
                        widget.onOpenStore();
                      },
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: TextField(
                  decoration: InputDecoration(
                    hintText: _tabIndex == 0 ? 'Bodock 모듈 검색...' : '시스템 앱 검색...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: const Color(0xFF1E293B),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              Expanded(
                child: _tabIndex == 0
                    ? _buildModuleGrid(modules)
                    : _buildSystemAppGrid(sysApps),
              ),
            ],
          ),
        ),
        ),
        ),
        );
      },
    );
  }

  Widget _buildModuleGrid(List<BodockModuleManifest> modules) {
    if (modules.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '설치된 Bodock 모듈이 없습니다.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, kMinTouchTarget),
                ),
                onPressed: () {
                  Navigator.pop(context);
                  widget.onOpenStore();
                },
                icon: const Icon(Icons.storefront),
                label: const Text('Bodock 스토어에서 설치'),
              ),
            ],
          ),
        ),
      );
    }
    final textScale = clampedTextScale(context, maxScale: 2.0);
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 120,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        mainAxisExtent: 76.0 + (34.0 * textScale),
      ),
      itemCount: modules.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              Navigator.pop(context);
              widget.onOpenStore();
            },
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    gradient: const LinearGradient(
                      colors: [Color(0xFF00F5D4), Color(0xFF7F5AF0)],
                    ),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(Icons.storefront, color: Color(0xFF090D16), size: 28),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Bodock 스토어',
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          );
        }
        final mod = modules[index - 1];
        final custom = widget.customization.getFor(mod.id);
        final customLabel = custom?.customLabel?.trim() ?? '';
        final label = customLabel.isNotEmpty ? customLabel : mod.name;
        final photoPath = custom?.photoPath;
        final hasPhoto = photoPath != null &&
            photoPath.isNotEmpty &&
            widget.customization.fileExists(photoPath);

        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            Navigator.pop(context);
            widget.onOpenModule(mod);
          },
          onLongPress: () => _showCustomizeDialog(mod.id, mod.name),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: hasPhoto
                    ? Image.file(
                        File(photoPath),
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                      )
                    : Container(
                        width: 56,
                        height: 56,
                        color: const Color(0xFF00C2A8),
                        alignment: Alignment.center,
                        child: const Icon(Icons.extension,
                            color: Colors.white, size: 28),
                      ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSystemAppGrid(List<WindowsSystemAppEntry> apps) {
    if (apps.isEmpty) {
      return const Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(24),
          child: Text(
            'Android에서는 기본 AOSP 앱 서랍(위로 스와이프)에서 모든 설치된 시스템 앱이 표시되며,\nWindows에서는 시작 메뉴에 설치된 시스템 앱이 자동 스캔됩니다.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70),
          ),
        ),
      );
    }
    final textScale = clampedTextScale(context, maxScale: 2.0);
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 120,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        mainAxisExtent: 76.0 + (34.0 * textScale),
      ),
      itemCount: apps.length,
      itemBuilder: (context, index) {
        final app = apps[index];
        final key = 'sysapp_${app.name}';
        final custom = widget.customization.getFor(key);
        final customLabel = custom?.customLabel?.trim() ?? '';
        final label = customLabel.isNotEmpty ? customLabel : app.name;
        final photoPath = custom?.photoPath;
        final hasPhoto = photoPath != null &&
            photoPath.isNotEmpty &&
            widget.customization.fileExists(photoPath);

        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => WindowsDesktopShellService.launchWindowsApp(app.launchPath),
          onLongPress: () => _showCustomizeDialog(key, app.name),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: hasPhoto
                    ? Image.file(
                        File(photoPath),
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                      )
                    : Container(
                        width: 56,
                        height: 56,
                        color: const Color(0xFF334155),
                        alignment: Alignment.center,
                        child: const Icon(Icons.desktop_windows,
                            color: Colors.white, size: 26),
                      ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white),
              ),
            ],
          ),
        );
      },
    );
  }
}
class _DrawerCustomizeDialog extends StatefulWidget {
  const _DrawerCustomizeDialog({
    required this.initialLabel,
    required this.initialPhotoPath,
  });

  final String initialLabel;
  final String initialPhotoPath;

  @override
  State<_DrawerCustomizeDialog> createState() => _DrawerCustomizeDialogState();
}

class _DrawerCustomizeDialogState extends State<_DrawerCustomizeDialog> {
  late final TextEditingController _labelCtrl;
  late final TextEditingController _photoCtrl;

  @override
  void initState() {
    super.initState();
    _labelCtrl = TextEditingController(text: widget.initialLabel);
    _photoCtrl = TextEditingController(text: widget.initialPhotoPath);
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _photoCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('아이콘 · 사진 커스텀'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _labelCtrl,
              decoration: const InputDecoration(labelText: '표시 이름'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _photoCtrl,
              decoration: const InputDecoration(
                labelText: '커스텀 사진 파일 경로 (PNG/JPG)',
                hintText: '예: C:\\Users\\...\\photo.png 또는 /sdcard/...',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            (_labelCtrl.text.trim(), _photoCtrl.text.trim()),
          ),
          child: const Text('저장'),
        ),
      ],
    );
  }
}
