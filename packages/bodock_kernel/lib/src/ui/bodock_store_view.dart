import 'package:flutter/material.dart';

import '../models/bodock_module.dart';
import '../runtime/bodock_module_manager.dart';

/// Bo-dock Module Store UI — shared by Bo-dock Class and Bo-dock Tools.
/// Supports one-tap hot-swap installation, silent update, removal, and launch.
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
  final Set<String> _busyIds = {};
  bool _loading = false;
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
      await widget.manager.fetchRegistry(force: true);
    } catch (e) {
      _error = '레지스트리를 불러오지 못했습니다: $e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _install(BodockModuleManifest module) async {
    setState(() => _busyIds.add(module.id));
    try {
      final installed = await widget.manager.installModule(module);
      if (widget.onModuleInstalled != null) {
        await widget.onModuleInstalled!(installed);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${module.name} v${module.version} 설치 완료!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('설치 실패: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(module.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.manager,
      builder: (context, _) {
        final reg = widget.manager.registry;
        final all = reg?.modules ?? widget.manager.installedModules;
        final filtered = _filter == 'all'
            ? all
            : all.where((m) => m.layer.name == _filter).toList();

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('전체'),
                    selected: _filter == 'all',
                    onSelected: (_) => setState(() => _filter = 'all'),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('퍼스트파티'),
                    selected: _filter == 'firstmod',
                    onSelected: (_) => setState(() => _filter = 'firstmod'),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('시스템 서비스'),
                    selected: _filter == 'sysmod',
                    onSelected: (_) => setState(() => _filter = 'sysmod'),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '스토어 새로고침',
                    icon: const Icon(Icons.refresh),
                    onPressed: _loading ? null : _refresh,
                  ),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_error!, style: const TextStyle(color: Colors.amber)),
              ),
            if (_loading && filtered.isEmpty)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final mod = filtered[index];
                    final installed = widget.manager.getInstalled(mod.id);
                    final isInstalled = installed != null;
                    final hasUpdate =
                        isInstalled && installed.version != mod.version;
                    final busy = _busyIds.contains(mod.id);

                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: mod.isService
                              ? Colors.indigo
                              : const Color(0xFF00C2A8),
                          child: Icon(
                            mod.isService ? Icons.settings_suggest : Icons.extension,
                            color: Colors.white,
                          ),
                        ),
                        title: Text('${mod.name}  (v${mod.version})'),
                        subtitle: Text(
                          mod.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: busy
                            ? const SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (isInstalled &&
                                      !mod.isService &&
                                      widget.onOpenModule != null)
                                    TextButton(
                                      onPressed: () =>
                                          widget.onOpenModule!(installed),
                                      child: const Text('열기'),
                                    ),
                                  if (!isInstalled || hasUpdate)
                                    FilledButton(
                                      onPressed: () => _install(mod),
                                      child: Text(hasUpdate ? '업데이트' : '설치'),
                                    )
                                  else
                                    IconButton(
                                      tooltip: '제거',
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () =>
                                          widget.manager.uninstallModule(mod.id),
                                    ),
                                ],
                              ),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
