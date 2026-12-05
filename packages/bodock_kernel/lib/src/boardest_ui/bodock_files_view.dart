import 'package:flutter/material.dart';

import '../runtime/bodock_module_manager.dart';
import '../theme/bodock_design_system.dart';

/// FilesDock (`mod-filesdock`) — Bo-dock unified document hub for PDF, TBP, PPT, and HWP files.
/// Invokes Layer 1A system viewer plugins (`sys-pdf`, `sys-tbp`, `sys-ppt-overlay`, `sys-hwp`)
/// and integrates CloudDock (`sys-drive`) files with built-in sample documents.
class BodockFilesView extends StatefulWidget {
  const BodockFilesView({
    super.key,
    required this.manager,
    this.initialFilter = 'all',
  });

  final BodockModuleManager manager;
  final String initialFilter;

  @override
  State<BodockFilesView> createState() => _BodockFilesViewState();
}

class _BodockFilesViewState extends State<BodockFilesView> {
  final TextEditingController _customPathCtrl = TextEditingController();
  late String _filter;
  bool _loading = false;
  bool _pptOverlayActive = false;
  List<Map<String, dynamic>> _documents = [];

  static const List<Map<String, dynamic>> _builtInDocuments = [
    {
      'id': 'tbp_kr_math_1',
      'name': '중학 수학 1 · 문자와 식 (스마트 교과서).tbp',
      'type': 'tbp',
      'folder': 'bst-textbookpro',
      'subtitle': '2022 개정 교육과정 · 인터랙티브 판서 교과서',
      'url': 'https://bdo.web.app/textbookpro/?book=math1',
    },
    {
      'id': 'tbp_kr_science_1',
      'name': '통합과학 · 물질의 규칙성과 결합.tbp',
      'type': 'tbp',
      'folder': 'bst-textbookpro',
      'subtitle': '실험 시뮬레이션 & 단원 평가 포함',
      'url': 'https://bdo.web.app/textbookpro/?book=science1',
    },
    {
      'id': 'pdf_lesson_algo',
      'name': '정보 알고리즘과 순서도 수업 유인물.pdf',
      'type': 'pdf',
      'folder': 'bst-save',
      'subtitle': 'PDFDock 실시간 판서 뷰어 지원',
      'url': 'https://bdo.web.app/pdf-pen/',
    },
    {
      'id': 'ppt_class_orientation',
      'name': '2학기 학급 오리엔테이션 및 수행평가 안내.pptx',
      'type': 'ppt',
      'folder': 'bst-save',
      'subtitle': 'PPT Overlay 슬라이드 위 판서 모드 지원',
      'url': 'https://bdo.web.app/overlay/?type=ppt',
    },
    {
      'id': 'hwp_notice_letter',
      'name': '가정통신문 · 현장체험학습 참가 신청서.hwpx',
      'type': 'hwp',
      'folder': 'bst-save',
      'subtitle': 'HWPDock 한글 문서 뷰어 플러그인',
      'url': 'https://bdo.web.app/hwp-viewer/',
    },
    {
      'id': 'hwp_exam_plan',
      'name': '정기고사 시험범위 및 평가 계획표.hwp',
      'type': 'hwp',
      'folder': 'bst-save',
      'subtitle': 'HWPDock 한글 문서 뷰어 플러그인',
      'url': 'https://bdo.web.app/hwp-viewer/?doc=exam_plan',
    },
  ];

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter;
    _loadDocuments();
  }

  @override
  void dispose() {
    _customPathCtrl.dispose();
    super.dispose();
  }

  String _detectType(String name, String mimeType) {
    final lower = name.toLowerCase();
    final mime = mimeType.toLowerCase();
    if (lower.endsWith('.tbp') ||
        lower.endsWith('.tbs') ||
        mime.contains('tbp')) {
      return 'tbp';
    }
    if (lower.endsWith('.ppt') ||
        lower.endsWith('.pptx') ||
        mime.contains('presentation') ||
        mime.contains('powerpoint')) {
      return 'ppt';
    }
    if (lower.endsWith('.hwp') ||
        lower.endsWith('.hwpx') ||
        mime.contains('hwp') ||
        mime.contains('hancom')) {
      return 'hwp';
    }
    if (lower.endsWith('.pdf') || mime.contains('pdf')) {
      return 'pdf';
    }
    return 'pdf';
  }

  Future<void> _loadDocuments() async {
    setState(() => _loading = true);
    final merged = <String, Map<String, dynamic>>{};

    try {
      for (final folder in const ['bst-save', 'bst-textbookpro']) {
        final res = await widget.manager.syscalls
            .ipcCall('sys-drive', 'listFiles', {'folder': folder});
        if (res is Map && res['files'] is List) {
          for (final raw in res['files'] as List) {
            if (raw is Map) {
              final map = raw.map((k, v) => MapEntry(k.toString(), v));
              final name = map['name']?.toString() ?? '';
              final id = map['id']?.toString() ?? name;
              final mime = map['mimeType']?.toString() ?? '';
              if (name.isEmpty) continue;
              final type = _detectType(name, mime);
              merged[id] = {
                ...map,
                'id': id,
                'name': name,
                'type': type,
                'folder': folder,
                'subtitle': 'CloudDock ($folder)',
              };
            }
          }
        }
      }
    } catch (_) {}

    for (final builtIn in _builtInDocuments) {
      merged.putIfAbsent(builtIn['id'].toString(), () => builtIn);
    }

    if (!mounted) return;
    setState(() {
      _documents = merged.values.toList();
      _loading = false;
    });
  }

  Future<void> _openPlugin(String pluginId, {Map<String, dynamic>? doc}) async {
    final title = doc?['name']?.toString();
    final id = doc?['id']?.toString();
    final explicitUrl = doc?['url']?.toString();
    final driveUrl = (id != null &&
            id.isNotEmpty &&
            !id.startsWith('tbp_') &&
            !id.startsWith('pdf_') &&
            !id.startsWith('ppt_') &&
            !id.startsWith('hwp_') &&
            !id.startsWith('sample_'))
        ? 'https://drive.google.com/file/d/$id/view'
        : null;

    switch (pluginId) {
      case 'sys-pdf':
        await widget.manager.syscalls.ipcCall('sys-pdf', 'openPdf', {
          'title': title ?? 'PDFDock 판서 뷰어',
          'url': explicitUrl ?? driveUrl ?? 'https://bdo.web.app/pdf-pen/',
          if (id != null && id.isNotEmpty) 'fileId': id,
        });
        _toast('${title ?? 'PDFDock'} 열기 완료', BodockColors.danger);
        break;
      case 'sys-tbp':
        await widget.manager.syscalls.ipcCall('sys-tbp', 'openTextbook', {
          'id': id ?? 'tbp_kr_math_1',
          'title': title ?? 'TextBookDock 스마트 교과서',
          if (explicitUrl != null || driveUrl != null)
            'url': explicitUrl ?? driveUrl,
        });
        _toast('${title ?? 'TextBookDock'} 열기 완료', BodockColors.primary);
        break;
      case 'sys-ppt-overlay':
        final res = await widget.manager.syscalls.ipcCall(
          'sys-ppt-overlay',
          'startOverlay',
          {
            'type': 'ppt',
            'title': title ?? 'PPT 판서 오버레이',
            if (explicitUrl != null || driveUrl != null)
              'url': explicitUrl ?? driveUrl,
          },
        );
        if (mounted && res is Map) {
          setState(() => _pptOverlayActive = res['overlayActive'] == true);
        }
        await widget.manager.syscalls.openModule('second-layer', {
          'url': explicitUrl ?? driveUrl ?? 'https://bdo.web.app/overlay/',
          'title': title ?? 'PPT Overlay 뷰어',
          'moduleId': 'sys-ppt-overlay',
        });
        _toast('${title ?? 'PPT Overlay'} 실행됨', BodockColors.orange);
        break;
      case 'sys-hwp':
        await widget.manager.syscalls.ipcCall('sys-hwp', 'openHwp', {
          'title': title ?? 'HWPDock 한글 뷰어',
          'url': explicitUrl ?? driveUrl ?? 'https://bdo.web.app/hwp-viewer/',
          if (id != null && id.isNotEmpty) 'fileId': id,
        });
        _toast('${title ?? 'HWPDock'} 열기 완료', BodockColors.cyan);
        break;
    }
  }

  Future<void> _openCustomDocument() async {
    final input = _customPathCtrl.text.trim();
    if (input.isEmpty) return;
    final lower = input.toLowerCase();
    final pluginId = lower.contains('.tbp') || lower.contains('.tbs')
        ? 'sys-tbp'
        : lower.contains('.ppt')
            ? 'sys-ppt-overlay'
            : lower.contains('.hwp')
                ? 'sys-hwp'
                : 'sys-pdf';
    final isUrl = input.startsWith('http://') || input.startsWith('https://');
    await _openPlugin(
      pluginId,
      doc: {
        'name': input,
        if (isUrl) 'url': input,
      },
    );
    _customPathCtrl.clear();
  }

  String _pluginIdForType(String type) {
    switch (type) {
      case 'tbp':
        return 'sys-tbp';
      case 'ppt':
        return 'sys-ppt-overlay';
      case 'hwp':
        return 'sys-hwp';
      case 'pdf':
      default:
        return 'sys-pdf';
    }
  }

  void _toast(String msg, Color accent) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor: accent,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visibleDocs = _filter == 'all'
        ? _documents
        : _documents.where((d) => d['type'] == _filter).toList();

    return Container(
      color: BodockColors.background,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BodockModuleHeader(
              moduleId: 'mod-filesdock',
              title: 'FilesDock',
              subtitle: 'PDF · TBP 교과서 · PPT 오버레이 · HWP 통합 문서 허브',
              trailing: [
                IconButton(
                  tooltip: '문서 목록 새로고침',
                  onPressed: _loading ? null : _loadDocuments,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: BodockColors.cyan,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _buildPluginLauncherRow(),
            const SizedBox(height: 16),
            _buildQuickOpenBar(),
            const SizedBox(height: 16),
            _buildFilterBar(),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: CircularProgressIndicator(color: BodockColors.cyan),
                ),
              )
            else if (visibleDocs.isEmpty)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: BodockColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: BodockColors.border),
                ),
                child: const Text(
                  '선택한 형식의 문서가 없습니다.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: BodockColors.textSecondary),
                ),
              )
            else
              ...visibleDocs.map(_buildDocumentTile),
          ],
        ),
      ),
    );
  }

  Widget _buildPluginLauncherRow() {
    final plugins = [
      (
        id: 'sys-pdf',
        title: 'PDF 뷰어',
        desc: 'PDF · 실시간 판서',
        status: 'sys-pdf',
      ),
      (
        id: 'sys-tbp',
        title: 'TBP 교과서',
        desc: '스마트 전자교과서',
        status: 'sys-tbp',
      ),
      (
        id: 'sys-ppt-overlay',
        title: 'PPT 오버레이',
        desc: _pptOverlayActive ? '오버레이 활성' : '슬라이드 판서',
        status: 'sys-ppt-overlay',
      ),
      (
        id: 'sys-hwp',
        title: 'HWP 뷰어',
        desc: '한글 HWP / HWPX',
        status: 'sys-hwp',
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final crossCount = constraints.maxWidth >= 760 ? 4 : 2;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: plugins.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossCount,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: crossCount == 4 ? 1.55 : 1.75,
          ),
          itemBuilder: (context, index) {
            final p = plugins[index];
            final brand = BodockPluginBrand.of(p.id);
            return InkWell(
              onTap: () => _openPlugin(p.id),
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: BodockColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: brand.gradientStart.withValues(alpha: 0.36),
                  ),
                ),
                child: Row(
                  children: [
                    BodockPluginLogo(moduleId: p.id, size: 44),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            p.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            p.desc,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildQuickOpenBar() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BodockColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: BodockColors.border),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.link_rounded,
            color: BodockColors.cyan,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _customPathCtrl,
              style: const TextStyle(
                color: BodockColors.textPrimary,
                fontSize: 13.5,
              ),
              decoration: const InputDecoration(
                hintText: '문서 URL 또는 파일명 입력 (.pdf / .tbp / .pptx / .hwp)...',
                hintStyle: TextStyle(color: BodockColors.textSecondary),
                isDense: true,
                border: InputBorder.none,
              ),
              onSubmitted: (_) => _openCustomDocument(),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: _openCustomDocument,
            style: FilledButton.styleFrom(
              backgroundColor: BodockColors.primary,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text(
              '열기',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    const filters = [
      (id: 'all', label: '전체 문서'),
      (id: 'pdf', label: 'PDF'),
      (id: 'tbp', label: 'TBP 교과서'),
      (id: 'ppt', label: 'PPT 슬라이드'),
      (id: 'hwp', label: 'HWP 한글'),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: filters.map((f) {
        final selected = _filter == f.id;
        return ChoiceChip(
          selected: selected,
          onSelected: (_) => setState(() => _filter = f.id),
          backgroundColor: BodockColors.surface,
          selectedColor: BodockColors.primary.withValues(alpha: 0.24),
          side: BorderSide(
            color: selected ? BodockColors.cyan : BodockColors.border,
          ),
          label: Text(
            f.label,
            style: TextStyle(
              color:
                  selected ? BodockColors.cyan : BodockColors.textSecondary,
              fontWeight: FontWeight.w700,
              fontSize: 12.5,
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildDocumentTile(Map<String, dynamic> doc) {
    final name = doc['name']?.toString() ?? '문서';
    final type = doc['type']?.toString() ?? 'pdf';
    final subtitle = doc['subtitle']?.toString() ?? 'FilesDock 문서';
    final pluginId = _pluginIdForType(type);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: BodockColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: BodockColors.border),
      ),
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading: BodockPluginLogo(moduleId: pluginId, size: 42),
        title: Text(
          name,
          style: const TextStyle(
            color: BodockColors.textPrimary,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          '$subtitle · $pluginId',
          style: const TextStyle(
            color: BodockColors.textSecondary,
            fontSize: 12,
          ),
        ),
        trailing: FilledButton.tonalIcon(
          onPressed: () => _openPlugin(pluginId, doc: doc),
          style: FilledButton.styleFrom(
            backgroundColor: BodockColors.primary.withValues(alpha: 0.18),
            foregroundColor: BodockColors.cyan,
          ),
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: const Text(
            '뷰어로 열기',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
          ),
        ),
      ),
    );
  }
}
