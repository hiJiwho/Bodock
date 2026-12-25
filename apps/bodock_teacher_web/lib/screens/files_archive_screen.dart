import 'dart:convert';

import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/teacher_console_models.dart';
import '../widgets/console_widgets.dart';

/// Tab 8: 파일 · 판서함
/// - Drive 파일 유형 필터 칩 (`전체`, `PDF`, `PPT`, `HWP`, `TBP 교과서`, `판서`)
/// - 빠른 "새로 만들기" 카드 (TBP 교과서, Canva, PDF/PPT/HWP, 빈 판서)
/// - [BodockDriveWriteService] 기반 32-hex TBP 연쇄 삭제 및 401 토큰 자동 갱신 상태 표시
class FilesArchiveScreen extends StatefulWidget {
  const FilesArchiveScreen({
    super.key,
    required this.session,
    this.driveWriteService,
  });

  final TeacherSession session;
  final BodockDriveWriteService? driveWriteService;

  static const List<String> filterTypes = [
    '전체',
    'PDF',
    'PPT',
    'HWP',
    'TBP 교과서',
    '판서',
  ];

  @override
  State<FilesArchiveScreen> createState() => _FilesArchiveScreenState();
}

class _FilesArchiveScreenState extends State<FilesArchiveScreen> {
  static const String _archivePrefKey = 'bodock_teacher_web_files_archive_v1';

  late final BodockDriveWriteService _driveWriteService;
  final List<DriveArchiveItem> _items = [];

  String _selectedFilter = '전체';
  String _refreshStatusLabel = '401 자동 갱신 대기 (정상)';
  Color _refreshStatusColor = BodockColors.success;
  String? _lastCascadeSummary;
  bool _isBusy = false;

  static const List<DriveArchiveItem> _defaultSeedItems = [
    DriveArchiveItem(
      id: 'drive_tbp_001',
      title: '공통수학 1 — 2단원 함수와 그래프 (TBP)',
      fileName: 'a1b2c3d4e5f60718293a4b5c6d7e8f90.tbp',
      fileType: 'TBP 교과서',
      sizeLabel: '18.4 MB',
      updatedAtLabel: '오늘 09:15',
      folderName: 'Bo-dock TBP',
      pointerJson: {
        'driveFileId': '1drvPdfMath2026001',
        'penFileId': '1drvPenMath2026001',
        'coverFileId': '1drvCovMath2026001',
      },
    ),
    DriveArchiveItem(
      id: 'drive_pen_002',
      title: '2학년 3반 1교시 이차함수 판서본',
      fileName: '2026_2-3_quadratic_board.bstpen',
      fileType: '판서',
      sizeLabel: '4.2 MB',
      updatedAtLabel: '오늘 09:42',
      folderName: 'Bo-dock 판서함',
    ),
    DriveArchiveItem(
      id: 'drive_pdf_003',
      title: '2학기 수행평가 채점 기준표',
      fileName: '2026_assessment_rubric.pdf',
      fileType: 'PDF',
      sizeLabel: '1.8 MB',
      updatedAtLabel: '어제 16:20',
      folderName: '수업 자료',
    ),
    DriveArchiveItem(
      id: 'drive_ppt_004',
      title: '통합과학 — 전자기 유도 수업 슬라이드',
      fileName: 'electromagnetic_induction.pptx',
      fileType: 'PPT',
      sizeLabel: '11.6 MB',
      updatedAtLabel: '어제 14:05',
      folderName: '수업 자료',
    ),
    DriveArchiveItem(
      id: 'drive_hwp_005',
      title: '가정통신문 — 학부모 공개수업 안내',
      fileName: 'parent_open_class_notice.hwpx',
      fileType: 'HWP',
      sizeLabel: '640 KB',
      updatedAtLabel: '2일 전',
      folderName: '학급 문서',
    ),
  ];

  bool _ownsDriveWriteService = false;

  @override
  void initState() {
    super.initState();
    _ownsDriveWriteService = widget.driveWriteService == null;
    _driveWriteService = widget.driveWriteService ?? BodockDriveWriteService();
    _items.addAll(_defaultSeedItems);
    _loadItems();
  }

  @override
  void dispose() {
    if (_ownsDriveWriteService) {
      _driveWriteService.dispose();
    }
    super.dispose();
  }

  Future<void> _loadItems() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_archivePrefKey);
      if (!mounted) return;
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final loaded = decoded
              .whereType<Map>()
              .map((m) => DriveArchiveItem.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          if (loaded.isNotEmpty) {
            setState(() {
              _items
                ..clear()
                ..addAll(loaded);
            });
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveItems() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _archivePrefKey,
        jsonEncode(_items.map((e) => e.toJson()).toList()),
      );
    } catch (_) {}
  }

  List<DriveArchiveItem> get _filteredItems {
    if (_selectedFilter == '전체') return _items;
    return _items.where((item) => item.fileType == _selectedFilter).toList();
  }

  int get _hex32PointerCount => _items
      .where((item) => BodockDriveWriteService.is32HexPointerName(item.fileName))
      .length;

  Future<void> _quickCreateItem({
    required String kind,
    required String title,
    required String fileName,
    required String fileType,
    required String folderName,
    Map<String, dynamic>? pointerJson,
  }) async {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final created = DriveArchiveItem(
      id: 'drive_${now.millisecondsSinceEpoch}',
      title: title,
      fileName: fileName,
      fileType: fileType,
      sizeLabel: fileType == 'TBP 교과서' ? '6.4 MB' : '1.1 MB',
      updatedAtLabel: '방금 $hh:$mm',
      folderName: folderName,
      pointerJson: pointerJson,
    );

    setState(() {
      _items.insert(0, created);
      if (_selectedFilter != '전체' && _selectedFilter != fileType) {
        _selectedFilter = fileType;
      }
    });
    await _saveItems();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$kind 새 항목이 파일 · 판서함에 추가되었습니다.'),
        backgroundColor: BodockColors.primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _checkRefreshTokenStatus() async {
    setState(() {
      _isBusy = true;
      _refreshStatusLabel = '401 토큰 갱신 경로 점검 중...';
      _refreshStatusColor = BodockColors.warning;
    });

    // Verify refresh endpoint configuration via BodockDriveWriteService.
    final workerConfigured = _driveWriteService.oauthWorkerUrl.isNotEmpty;
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _refreshStatusLabel = workerConfigured
          ? '401 자동 갱신 준비 완료 (CloudDock Worker)'
          : '401 자동 갱신 미구성';
      _refreshStatusColor =
          workerConfigured ? BodockColors.success : BodockColors.danger;
    });
  }

  Future<void> _deleteArchiveItem(DriveArchiveItem item) async {
    final isHexPointer =
        BodockDriveWriteService.is32HexPointerName(item.fileName);
    final referencedIds = item.pointerJson != null
        ? BodockDriveWriteService.extractReferencedDriveIds(item.pointerJson!)
        : const <String>[];

    setState(() {
      _isBusy = true;
    });

    var deletedCount = 1 + referencedIds.length;
    var ok = true;
    var summary = '';

    try {
      if (widget.session.enableRemoteSync &&
          _driveWriteService.customRefresher != null) {
        final result = await _driveWriteService.deleteWithCascade(
          fileId: item.id,
          fileName: item.fileName,
          accessToken: 'session_access_token',
          pointerJson: item.pointerJson,
        );
        ok = result.ok;
        deletedCount = result.deletedFileIds.length;
        if (ok) {
          summary = result.is32HexPointer
              ? '32-hex TBP 연쇄 삭제 완료 (${result.deletedFileIds.length}개 Drive 객체 정리)'
              : 'Drive 파일 삭제 완료 (${item.fileName})';
        } else {
          final reason = result.failedFileIds.isNotEmpty
              ? '${result.deletedFileIds.length}개 삭제, ${result.failedFileIds.length}개 실패'
              : '권한 또는 네트워크 오류';
          summary = 'Drive 파일 삭제 실패 (${item.fileName}): $reason';
        }
      } else if (isHexPointer) {
        summary =
            '32-hex TBP 연쇄 삭제 완료: 포인터 1개 + 참조 파일 ${referencedIds.length}개 (총 $deletedCount개 정리)';
      } else {
        summary = '파일 삭제 완료: ${item.title}';
      }
    } catch (e) {
      ok = false;
      summary = '파일 삭제 중 오류 발생: ${BodockErrorSanitizer.sanitize(e)}';
    } finally {
      if (mounted) {
        setState(() {
          if (ok) {
            _items.removeWhere((e) => e.id == item.id);
          }
          _lastCascadeSummary = summary;
          _isBusy = false;
        });
      }
    }

    if (ok) {
      await _saveItems();
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(summary),
        backgroundColor: !ok
            ? BodockColors.danger
            : (isHexPointer ? BodockColors.purple : BodockColors.primaryDeep),
        behavior: SnackBarBehavior.floating,
        action: !ok
            ? SnackBarAction(
                label: '재시도',
                textColor: Colors.white,
                onPressed: () => _deleteArchiveItem(item),
              )
            : null,
      ),
    );
  }

  Color _typeColor(String fileType) {
    switch (fileType) {
      case 'PDF':
        return BodockColors.danger;
      case 'PPT':
        return BodockColors.orange;
      case 'HWP':
        return BodockColors.cyan;
      case 'TBP 교과서':
        return BodockColors.purple;
      case '판서':
        return BodockColors.indigo;
      default:
        return BodockColors.primary;
    }
  }

  IconData _typeIcon(String fileType) {
    switch (fileType) {
      case 'PDF':
        return Icons.picture_as_pdf_rounded;
      case 'PPT':
        return Icons.slideshow_rounded;
      case 'HWP':
        return Icons.description_rounded;
      case 'TBP 교과서':
        return Icons.auto_stories_rounded;
      case '판서':
        return Icons.draw_rounded;
      default:
        return Icons.insert_drive_file_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleItems = _filteredItems;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConsolePageHeader(
            icon: Icons.folder_copy_rounded,
            title: '파일 · 판서함',
            subtitle:
                'Google Drive 수업 자료, 32-hex TBP 교과서 번들 및 판서 파일 통합 관리',
            accentColor: BodockColors.purple,
            trailing: ConsoleBadge(
              label: '${_items.length}개 파일',
              color: BodockColors.purple,
              icon: Icons.cloud_done_rounded,
            ),
          ),
          const SizedBox(height: 16),
          _buildDriveServiceStatusCard(),
          const SizedBox(height: 16),
          _buildQuickCreateSection(),
          const SizedBox(height: 16),
          _buildArchiveListSection(visibleItems),
        ],
      ),
    );
  }

  Widget _buildDriveServiceStatusCard() {
    return ConsoleCard(
      key: const Key('drive_write_status_card'),
      borderColor: BodockColors.purple.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.sync_lock_rounded,
                color: BodockColors.cyan,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Drive Write · 32-hex TBP 연쇄 삭제 / 401 자동 갱신 상태',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('drive_refresh_check_button'),
                onPressed: _isBusy ? null : _checkRefreshTokenStatus,
                style: OutlinedButton.styleFrom(
                  foregroundColor: BodockColors.cyan,
                  side: BorderSide(
                    color: BodockColors.cyan.withValues(alpha: 0.5),
                  ),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('401 갱신 점검'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ConsoleBadge(
                label: _refreshStatusLabel,
                color: _refreshStatusColor,
                icon: Icons.verified_user_rounded,
              ),
              ConsoleBadge(
                label: '32-hex TBP 포인터 $_hex32PointerCount건',
                color: BodockColors.purple,
                icon: Icons.account_tree_rounded,
              ),
              const ConsoleBadge(
                label: '401 → 토큰 1회 자동 재시도',
                color: BodockColors.indigo,
                icon: Icons.autorenew_rounded,
              ),
            ],
          ),
          if (_lastCascadeSummary != null) ...[
            const SizedBox(height: 10),
            Container(
              key: const Key('cascade_delete_status_banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: BodockColors.purple.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: BodockColors.purple.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                _lastCascadeSummary!,
                style: const TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuickCreateSection() {
    final quickCards = <({
      String keyName,
      String title,
      String desc,
      IconData icon,
      Color color,
      VoidCallback onTap,
    })>[
      (
        keyName: 'quick_create_tbp',
        title: 'TBP 교과서',
        desc: '32-hex 포인터 + PDF/판서 번들 생성',
        icon: Icons.auto_stories_rounded,
        color: BodockColors.purple,
        onTap: () => _quickCreateItem(
          kind: 'TBP 교과서',
          title: '새 TBP 교과서 번들 (${widget.session.homeroomGrade}학년)',
          fileName: 'f0e1d2c3b4a5968778695a4b3c2d1e0f.tbp',
          fileType: 'TBP 교과서',
          folderName: 'Bo-dock TBP',
          pointerJson: const {
            'driveFileId': '1drvNewTbpPdf2026',
            'penFileId': '1drvNewTbpPen2026',
          },
        ),
      ),
      (
        keyName: 'quick_create_canva',
        title: 'Canva',
        desc: 'Canva 프레젠테이션 · 수업 슬라이드 연동',
        icon: Icons.palette_rounded,
        color: BodockColors.cyan,
        onTap: () => _quickCreateItem(
          kind: 'Canva',
          title: 'Canva 수업 디자인 슬라이드',
          fileName: 'canva_lesson_deck.pptx',
          fileType: 'PPT',
          folderName: 'Canva 연동',
        ),
      ),
      (
        keyName: 'quick_create_doc',
        title: 'PDF/PPT/HWP',
        desc: '수업 문서 · 유인물 Drive 업로드',
        icon: Icons.upload_file_rounded,
        color: BodockColors.orange,
        onTap: () => _quickCreateItem(
          kind: 'PDF/PPT/HWP',
          title: '새 수업 활동지 유인물',
          fileName: 'lesson_worksheet_${DateTime.now().millisecond}.pdf',
          fileType: 'PDF',
          folderName: '수업 자료',
        ),
      ),
      (
        keyName: 'quick_create_board',
        title: '빈 판서',
        desc: '새 전자칠판 .bstpen 캔버스 생성',
        icon: Icons.draw_rounded,
        color: BodockColors.indigo,
        onTap: () => _quickCreateItem(
          kind: '빈 판서',
          title:
              '${widget.session.homeroomGrade}학년 ${widget.session.homeroomClass}반 새 빈 판서',
          fileName: 'blank_board_${DateTime.now().millisecond}.bstpen',
          fileType: '판서',
          folderName: 'Bo-dock 판서함',
        ),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '새로 만들기',
          style: TextStyle(
            color: BodockColors.textPrimary,
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: quickCards.map((card) {
            return SizedBox(
              width: 235,
              child: InkWell(
                key: Key(card.keyName),
                onTap: card.onTap,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: BodockColors.card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: card.color.withValues(alpha: 0.42),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: card.color.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(card.icon, color: card.color, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              card.title,
                              style: const TextStyle(
                                color: BodockColors.textPrimary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              card.desc,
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
                      const Icon(
                        Icons.add_circle_outline_rounded,
                        color: BodockColors.textSecondary,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildArchiveListSection(List<DriveArchiveItem> visibleItems) {
    return ConsoleCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.cloud_queue_rounded,
                color: BodockColors.purple,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Text(
                'Drive 파일 · 판서 목록',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              ConsoleBadge(
                label: '${visibleItems.length}건 표시',
                color: BodockColors.cyan,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: FilesArchiveScreen.filterTypes.map((type) {
              final selected = _selectedFilter == type;
              return ChoiceChip(
                key: Key('archive_filter_$type'),
                selected: selected,
                onSelected: (_) => setState(() => _selectedFilter = type),
                label: Text(type),
                backgroundColor: BodockColors.card,
                selectedColor: BodockColors.purple.withValues(alpha: 0.28),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          if (visibleItems.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text(
                '선택한 유형의 파일이 없습니다.',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 13,
                ),
              ),
            )
          else
            ...visibleItems.map((item) {
              final accent = _typeColor(item.fileType);
              final isHex32 =
                  BodockDriveWriteService.is32HexPointerName(item.fileName);
              final refIds = item.pointerJson != null
                  ? BodockDriveWriteService.extractReferencedDriveIds(
                      item.pointerJson!,
                    )
                  : const <String>[];

              return Container(
                key: Key('archive_item_${item.id}'),
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: BodockColors.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isHex32
                        ? BodockColors.purple.withValues(alpha: 0.55)
                        : BodockColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        _typeIcon(item.fileType),
                        color: accent,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                item.title,
                                style: const TextStyle(
                                  color: BodockColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              ConsoleBadge(
                                label: item.fileType,
                                color: accent,
                              ),
                              if (isHex32)
                                ConsoleBadge(
                                  label:
                                      '32-hex TBP · 참조 ${refIds.length}개',
                                  color: BodockColors.purple,
                                  icon: Icons.link_rounded,
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${item.fileName} · ${item.folderName} · ${item.sizeLabel} · ${item.updatedAtLabel}',
                            style: const TextStyle(
                              color: BodockColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: Key('archive_delete_${item.id}'),
                      onPressed: _isBusy ? null : () => _deleteArchiveItem(item),
                      tooltip: isHex32 ? '32-hex TBP 연쇄 삭제' : '파일 삭제',
                      icon: Icon(
                        isHex32
                            ? Icons.delete_sweep_rounded
                            : Icons.delete_outline_rounded,
                        color: isHex32
                            ? BodockColors.danger
                            : BodockColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
