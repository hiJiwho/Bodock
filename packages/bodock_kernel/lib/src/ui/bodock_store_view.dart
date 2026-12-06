import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

/// Bo-dock Module Store & Central Update Manager — shared by Bo-dock Class and Bo-dock Tools.
/// Manages System (Layer 1A), First-Party (Layer 1B), and Second-Party (Layer 2) modules:
/// role-based filtering, one-tap install (including 2nd-party URL-only modules),
/// semantic-version update detection, batch "Update All", and launch.
class BodockStoreView extends StatefulWidget {
  const BodockStoreView({
    super.key,
    required this.manager,
    this.onOpenModule,
    this.onModuleInstalled,
  });

  final BodockModuleManager manager;
  final void Function(BodockModuleManifest module)? onOpenModule;
  final Future<void> Function(BodockModuleManifest module)? onModuleInstalled;

  @override
  State<BodockStoreView> createState() => _BodockStoreViewState();
}

class _BodockStoreViewState extends State<BodockStoreView> {
  String _filter = 'all';
  bool _showAllRoles = false;
  final Set<String> _busyIds = {};
  bool _loading = false;
  bool _updatingAll = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.manager.checkAllUpdates();
    } catch (e) {
      _error = '레지스트리를 불러오지 못했습니다: $e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openModule(BodockModuleManifest installed) async {
    if (installed.layer == BodockLayer.secondmod &&
        installed.url != null &&
        installed.url!.isNotEmpty) {
      await widget.manager.syscalls.openModule('second-layer', {
        'url': installed.url!,
        'title': installed.name,
        'moduleId': installed.id,
      });
      return;
    }
    if (widget.onOpenModule != null) {
      widget.onOpenModule!(installed);
    }
  }

  Future<void> _installOrUpdate(
    BodockModuleManifest module, {
    required bool isUpdate,
  }) async {
    setState(() => _busyIds.add(module.id));
    try {
      if (isUpdate) {
        await widget.manager.updateModule(module);
        final updated = widget.manager.getInstalled(module.id) ?? module;
        if (widget.onModuleInstalled != null) {
          await widget.onModuleInstalled!(updated);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${module.name} v${module.version} 업데이트 완료!'),
            ),
          );
        }
      } else {
        final installed = await widget.manager.installModule(module);
        if (widget.onModuleInstalled != null) {
          await widget.onModuleInstalled!(installed);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${module.name} v${module.version} 설치 완료!'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${isUpdate ? '업데이트' : '설치'} 실패: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(module.id));
    }
  }

  Future<void> _updateAll() async {
    final pending = List<BodockModuleManifest>.from(
      widget.manager.availableUpdates,
    );
    if (pending.isEmpty) return;

    setState(() => _updatingAll = true);
    final updated = <BodockModuleManifest>[];
    final failed = <String>[];
    try {
      for (final mod in pending) {
        try {
          await widget.manager.updateModule(mod);
          final installed = widget.manager.getInstalled(mod.id) ?? mod;
          updated.add(installed);
          if (widget.onModuleInstalled != null) {
            await widget.onModuleInstalled!(installed);
          }
        } catch (_) {
          failed.add(bodockDisplayName(mod.id, fallback: mod.name));
        }
      }
      if (!mounted) return;
      final String message;
      final Color? bgColor;
      if (updated.isNotEmpty && failed.isEmpty) {
        message = '모듈 ${updated.length}개 업데이트 완료!';
        bgColor = null;
      } else if (updated.isNotEmpty && failed.isNotEmpty) {
        message =
            '${updated.length}개 업데이트 완료, ${failed.length}개 실패 (${failed.join(', ')})';
        bgColor = BodockColors.warning;
      } else {
        message = '모듈 업데이트 실패 (${failed.join(', ')})';
        bgColor = BodockColors.danger;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: bgColor,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('일괄 업데이트 중 오류: $e'),
            backgroundColor: BodockColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updatingAll = false);
    }
  }

  Future<void> _confirmAndUninstall(BodockModuleManifest mod) async {
    final displayName = bodockDisplayName(mod.id, fallback: mod.name);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: BodockColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: BodockColors.border),
        ),
        title: const Text(
          '모듈 제거',
          style: TextStyle(
            color: BodockColors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          '$displayName 모듈을 제거하시겠습니까?\n스토어에서 언제든 다시 설치할 수 있습니다.',
          style: const TextStyle(color: BodockColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BodockColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('제거'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busyIds.add(mod.id));
    try {
      await widget.manager.uninstallModule(mod.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$displayName 모듈이 제거되었습니다.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$displayName 제거 실패: $e'),
            backgroundColor: BodockColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(mod.id));
    }
  }

  Widget _wrapMaterialHost(BuildContext context, Widget child) {
    final themed = Theme(
      data: bodockThemeData(),
      child: Material(
        color: BodockColors.background,
        child: child,
      ),
    );
    if (Localizations.of<MaterialLocalizations>(
            context, MaterialLocalizations) !=
        null) {
      return themed;
    }
    return Localizations(
      locale: const Locale('en', 'US'),
      delegates: const <LocalizationsDelegate<dynamic>>[
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      child: themed,
    );
  }

  @override
  Widget build(BuildContext context) {
    return _wrapMaterialHost(
      context,
      AnimatedBuilder(
        animation: widget.manager,
        builder: (context, _) {
          final updates = widget.manager.availableUpdates;
          final allCatalog = widget.manager.allCatalogModules.isNotEmpty
              ? widget.manager.allCatalogModules
              : widget.manager.installedModules;
          final roleAudience =
              BodockModuleManager.roleAudienceLabel(widget.manager.userRole);

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: BodockModuleHeader(
                  moduleId: 'sys-store',
                  title: 'Bo-dock Store',
                  subtitle: '모듈 설치 · 플러그인 관리 · 실시간 업데이트 ($roleAudience)',
                  trailing: [
                    IconButton(
                      tooltip: '스토어 및 업데이트 새로고침',
                      icon: const Icon(
                        Icons.refresh_rounded,
                        color: BodockColors.cyan,
                      ),
                      onPressed: _loading || _updatingAll ? null : _refresh,
                    ),
                  ],
                ),
              ),
              if (updates.isNotEmpty) _buildUpdateBanner(updates),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ChoiceChip(
                              label: const Text('전체'),
                              selected: _filter == 'all',
                              onSelected: (_) =>
                                  setState(() => _filter = 'all'),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: const Text('퍼스트파티'),
                              selected: _filter == 'firstmod',
                              onSelected: (_) =>
                                  setState(() => _filter = 'firstmod'),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: const Text('세컨드파티'),
                              selected: _filter == 'secondmod',
                              onSelected: (_) =>
                                  setState(() => _filter = 'secondmod'),
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: Text(
                                updates.isNotEmpty
                                    ? '업데이트 · 시스템 모듈 (${updates.length})'
                                    : '업데이트 · 시스템 모듈',
                              ),
                              selected: _filter == 'updates_sysmod',
                              onSelected: (_) =>
                                  setState(() => _filter = 'updates_sysmod'),
                            ),
                          ],
                        ),
                      ),
                    ),

                  ],
                ),
              ),
              if (_filter != 'updates_sysmod')
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(
                    children: [
                      Chip(
                        avatar: const Icon(
                          Icons.verified_user_outlined,
                          size: 16,
                          color: Color(0xFF00F5D4),
                        ),
                        label: Text(
                          roleAudience,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF00F5D4),
                          ),
                        ),
                        backgroundColor: BodockColors.surface,
                        side: BorderSide(
                          color: BodockColors.cyan.withAlpha(90),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        label: const Text(
                          '전체 역할 보기',
                          style: TextStyle(fontSize: 12),
                        ),
                        selected: _showAllRoles,
                        onSelected: (selected) =>
                            setState(() => _showAllRoles = selected),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
              if (_error != null)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.amber),
                  ),
                ),
              if (_loading && allCatalog.isEmpty)
                const Expanded(
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_filter == 'updates_sysmod')
                Expanded(child: _buildUpdatesAndSysmodTab(updates, allCatalog))
              else
                Expanded(child: _buildCatalogList(allCatalog)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildUpdateBanner(List<BodockModuleManifest> updates) {
    final namesPreview = updates.take(3).map((m) => m.name).join(', ');
    final extra = updates.length > 3 ? ' 외 ${updates.length - 3}개' : '';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockColors.cyan.withAlpha(120)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.system_update_alt_rounded,
            color: Color(0xFF00F5D4),
            size: 28,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '업데이트 가능 (${updates.length}개)',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$namesPreview$extra',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BodockColors.cyan,
              foregroundColor: BodockColors.background,
            ),
            onPressed: _updatingAll ? null : _updateAll,
            child: _updatingAll
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF090D16),
                    ),
                  )
                : const Text(
                    '모두 업데이트',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildCatalogList(List<BodockModuleManifest> allCatalog) {
    final currentRole = widget.manager.userRole;
    final filtered = allCatalog.where((m) {
      if (BodockModuleManager.hiddenStudentModuleIds.contains(m.id)) {
        return false;
      }
      if (_filter != 'all' && m.layer.name != _filter) {
        return false;
      }
      if (!_showAllRoles &&
          (m.layer == BodockLayer.firstmod ||
              m.layer == BodockLayer.secondmod)) {
        return m.supportsRole(currentRole);
      }
      return true;
    }).toList();

    if (filtered.isEmpty) {
      return const Center(
        child: Text(
          '표시할 모듈이 없습니다.',
          style: TextStyle(color: Color(0xFF94A3B8)),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) => _buildModuleCard(filtered[index]),
    );
  }

  Widget _buildUpdatesAndSysmodTab(
    List<BodockModuleManifest> updates,
    List<BodockModuleManifest> allCatalog,
  ) {
    // Combine installed system modules with remote sysmod catalog entries.
    final sysMap = <String, BodockModuleManifest>{};
    for (final m in widget.manager.installedServices) {
      sysMap[m.id] = m;
    }
    for (final m in allCatalog.where((m) => m.isService)) {
      sysMap[m.id] = m;
    }
    final systemModules = sysMap.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (updates.isNotEmpty) ...[
          Text(
            '업데이트 대기 중 (${updates.length}개)',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          for (final mod in updates) ...[
            _buildModuleCard(mod),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 16),
        ],
        Row(
          children: [
            const Icon(
              Icons.shield_outlined,
              size: 18,
              color: Colors.indigoAccent,
            ),
            const SizedBox(width: 6),
            Text(
              '설치된 시스템 모듈 (${widget.manager.installedServices.length}개)',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Layer 1A 시스템 모듈은 삭제할 수 없으며, Bo-dock 스토어를 통해서만 최신 버전으로 업데이트됩니다.',
          style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
        ),
        const SizedBox(height: 10),
        if (systemModules.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                '설치된 시스템 모듈이 없습니다.',
                style: TextStyle(color: Color(0xFF94A3B8)),
              ),
            ),
          )
        else
          for (final mod in systemModules) ...[
            _buildModuleCard(mod, forceSystemStatus: true),
            const SizedBox(height: 8),
          ],
      ],
    );
  }

  Widget _buildModuleCard(
    BodockModuleManifest mod, {
    bool forceSystemStatus = false,
  }) {
    final installed = widget.manager.getInstalled(mod.id);
    final isInstalled = installed != null;
    final pendingUpdate = widget.manager.getAvailableUpdate(mod.id);
    final targetRemote = pendingUpdate ?? mod;
    final hasUpdate = isInstalled &&
        (pendingUpdate != null ||
            BodockModuleManager.isNewerVersion(
              targetRemote.version,
              installed.version,
            ));
    final busy = _busyIds.contains(mod.id) || _updatingAll;

    final versionLabel = isInstalled
        ? (hasUpdate
            ? 'v${installed.version} → v${targetRemote.version}'
            : 'v${installed.version}')
        : 'v${mod.version}';

    final displayName = bodockDisplayName(mod.id, fallback: mod.name);
    return Card(
      color: BodockColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: BodockColors.border),
      ),
      child: ListTile(
        leading: BodockPluginLogo(moduleId: mod.id, size: 42),
        title: Text(
          '$displayName  ($versionLabel)',
          style: const TextStyle(
            color: BodockColors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          forceSystemStatus && isInstalled && !hasUpdate
              ? '최신 버전 유지 중 · ${mod.description}'
              : mod.description,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: busy
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : _buildTrailingActions(
                mod: targetRemote,
                installed: installed,
                hasUpdate: hasUpdate,
              ),
      ),
    );
  }

  Widget _buildTrailingActions({
    required BodockModuleManifest mod,
    required BodockModuleManifest? installed,
    required bool hasUpdate,
  }) {
    final isInstalled = installed != null;

    if (hasUpdate && isInstalled) {
      return FilledButton(
        onPressed: () => _installOrUpdate(mod, isUpdate: true),
        child: Text('업데이트 (v${installed.version} → v${mod.version})'),
      );
    }

    if (!isInstalled) {
      return FilledButton(
        onPressed: () => _installOrUpdate(mod, isUpdate: false),
        child: const Text('설치'),
      );
    }

    // Installed & up-to-date:
    if (mod.isService) {
      return const Chip(
        avatar: Icon(Icons.verified_user, size: 16, color: Colors.teal),
        label: Text('최신 · 시스템', style: TextStyle(fontSize: 12)),
        visualDensity: VisualDensity.compact,
      );
    }

    final isSecondPartyUrl = installed.layer == BodockLayer.secondmod &&
        installed.url != null &&
        installed.url!.isNotEmpty;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onOpenModule != null || isSecondPartyUrl)
          TextButton(
            onPressed: () => _openModule(installed),
            child: const Text('열기'),
          ),
        IconButton(
          tooltip: '제거',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => _confirmAndUninstall(mod),
        ),
      ],
    );
  }
}
