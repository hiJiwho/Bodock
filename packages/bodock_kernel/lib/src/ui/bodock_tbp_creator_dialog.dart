import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../services/bodock_tbp_link_service.dart';
import '../services/bodock_tbp_storage_service.dart';
import 'bodock_tbp_viewer_dialog.dart' show BodockTbpViewerDialog;

/// Desktop-only `.tbp` / `.bsttbp` smart textbook package creation dialog
/// (port of Boardest `TbpCreatorDialog`).
///
/// Creates a `.tbp` package folder (`manifest.json`, `meta.bstsave`,
/// `info.json`) with auto-detected or manually chosen `pageTurnMode`
/// (`'arrow'` vs `'pageUpDown'`), and optionally packages a Store Level 0
/// uncompressed `.bsttbp` ZIP archive.
///
/// On Web (`kIsWeb == true`), renders a desktop-only notice without attempting
/// local filesystem operations.
class BodockTbpCreatorDialog extends StatefulWidget {
  const BodockTbpCreatorDialog({
    super.key,
    this.initialTitle,
    this.initialUrl,
    this.initialPageTurnMode,
    this.initialTargetDir,
    this.initialGrade = 3,
    this.initialPackageAsBstTbp = false,
    this.onPickDirectory,
    this.storageService,
  });

  final String? initialTitle;
  final String? initialUrl;
  final String? initialPageTurnMode;
  final String? initialTargetDir;
  final int initialGrade;
  final bool initialPackageAsBstTbp;
  final Future<String?> Function()? onPickDirectory;
  final BodockTbpStorageService? storageService;

  @override
  State<BodockTbpCreatorDialog> createState() => _BodockTbpCreatorDialogState();
}

class _BodockTbpCreatorDialogState extends State<BodockTbpCreatorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _urlController;
  late final TextEditingController _dirController;

  late String _pageTurnMode;
  bool _manualModeOverride = false;
  late int _grade;
  late bool _packageAsBstTbp;
  bool _isCreating = false;
  String? _errorMessage;

  BodockTbpStorageService get _storage =>
      widget.storageService ?? BodockTbpStorageService.instance;

  bool get _isWebBlocked =>
      kIsWeb || BodockTbpViewerDialog.debugForceWebTbpBlock == true;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle ?? '');
    _urlController = TextEditingController(text: widget.initialUrl ?? '');
    _dirController = TextEditingController(text: widget.initialTargetDir ?? '');
    _grade = widget.initialGrade.clamp(1, 6);
    _packageAsBstTbp = widget.initialPackageAsBstTbp;

    final explicit = BodockTbpPageTurnMode.normalize(widget.initialPageTurnMode);
    if (explicit != null) {
      _pageTurnMode = explicit;
      _manualModeOverride = true;
    } else {
      _pageTurnMode = BodockTbpPageTurnMode.detectForUrl(widget.initialUrl);
      _manualModeOverride = false;
    }

    _urlController.addListener(_onUrlChanged);
    if (!_isWebBlocked && _dirController.text.trim().isEmpty) {
      unawaited(_initDefaultDir());
    }
  }

  Future<void> _initDefaultDir() async {
    final dir = await _storage.resolveDefaultTargetDir();
    if (!mounted || dir == null || dir.isEmpty) return;
    if (_dirController.text.trim().isEmpty) {
      setState(() {
        _dirController.text = dir;
      });
    }
  }

  void _onUrlChanged() {
    if (_manualModeOverride) return;
    final detected = BodockTbpPageTurnMode.detectForUrl(_urlController.text);
    if (detected != _pageTurnMode && mounted) {
      setState(() {
        _pageTurnMode = detected;
      });
    }
  }

  @override
  void dispose() {
    _urlController.removeListener(_onUrlChanged);
    _titleController.dispose();
    _urlController.dispose();
    _dirController.dispose();
    super.dispose();
  }

  Future<void> _handlePickDirectory() async {
    if (widget.onPickDirectory == null || _isCreating) return;
    try {
      final picked = await widget.onPickDirectory!();
      if (picked != null && picked.trim().isNotEmpty && mounted) {
        setState(() {
          _dirController.text = picked.trim();
          _errorMessage = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = '저장 폴더 선택 중 오류 발생: $e';
      });
    }
  }

  Future<void> _handleSubmit() async {
    if (_isCreating) return;
    final formState = _formKey.currentState;
    if (formState == null || !formState.validate()) return;
    final rawTitle = _titleController.text.trim();
    var rawUrl = _urlController.text.trim();
    final lowerUrl = rawUrl.toLowerCase();
    final hasExplicitScheme =
        RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(rawUrl);
    if (rawUrl.isNotEmpty && !hasExplicitScheme) {
      rawUrl = 'https://$rawUrl';
    } else if (lowerUrl.startsWith('http://')) {
      rawUrl = 'http://${rawUrl.substring(7)}';
    } else if (lowerUrl.startsWith('https://')) {
      rawUrl = 'https://${rawUrl.substring(8)}';
    }
    if (!BodockTbpLink.isValidTbpUrl(rawUrl)) {
      setState(() {
        _errorMessage = '유효한 http(s) 전자저작물 웹 주소를 입력해 주세요.';
      });
      return;
    }
    final targetDir = _dirController.text.trim();
    if (targetDir.isEmpty) {
      setState(() {
        _errorMessage = '패키지 저장 폴더 위치를 지정해 주세요.';
      });
      return;
    }

    setState(() {
      _isCreating = true;
      _errorMessage = null;
    });

    try {
      final result = await _storage.createTbpPackage(
        title: rawTitle,
        webUrl: rawUrl,
        targetDir: targetDir,
        pageTurnMode: _pageTurnMode,
        grade: _grade,
        packageAsBstTbp: _packageAsBstTbp,
      );
      if (!mounted) return;
      if (result == null) {
        setState(() {
          _isCreating = false;
          _errorMessage = 'TBP 패키지를 생성하지 못했습니다.';
        });
        return;
      }
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isCreating = false;
        _errorMessage = '패키지 생성 중 오류 발생: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isWebBlocked) {
      return AlertDialog(
        key: const Key('bodock_tbp_creator_web_blocked_dialog'),
        title: const Row(
          children: [
            Icon(Icons.desktop_windows_rounded, size: 20),
            SizedBox(width: 8),
            Expanded(child: Text('TBP 패키지 생성 (데스크탑 전용)')),
          ],
        ),
        content: const Text(
          '로컬 .tbp / .bsttbp 교과서 패키지 생성은 데스크탑 앱(Windows / macOS) 전용 기능입니다. 웹에서는 "TBP 링크 추가"를 사용해 주세요.',
          style: TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('닫기'),
          ),
        ],
      );
    }

    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      key: const Key('bodock_tbp_creator_dialog'),
      title: const Row(
        children: [
          Icon(Icons.auto_stories_rounded, size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              '새 TBP 교과서 패키지 생성',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_errorMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(
                        color: scheme.onErrorContainer,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextFormField(
                  key: const Key('bodock_tbp_creator_title_input'),
                  controller: _titleController,
                  decoration: const InputDecoration(
                    labelText: '교과서 제목',
                    hintText: '예: 중2 국어 2-1 (지학사)',
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? '교과서 제목을 입력해 주세요.'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('bodock_tbp_creator_url_input'),
                  controller: _urlController,
                  decoration: const InputDecoration(
                    labelText: '전자저작물 웹 주소 (Web URL)',
                    hintText: 'https://tsol.jihak.co.kr/... 또는 https://www.canva.com/...',
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? '웹 주소를 입력해 주세요.'
                      : null,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text(
                      '페이지 넘김 방식',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      key: const Key('bodock_tbp_creator_mode_auto_badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        _manualModeOverride ? '수동 지정' : 'URL 자동 선택',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        key: const Key('bodock_tbp_creator_mode_arrow'),
                        label: const Text('←/→ 화살표 (Canva·슬라이드)'),
                        selected: _pageTurnMode == BodockTbpPageTurnMode.arrow,
                        onSelected: (_) => setState(() {
                          _pageTurnMode = BodockTbpPageTurnMode.arrow;
                          _manualModeOverride = true;
                        }),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ChoiceChip(
                        key: const Key('bodock_tbp_creator_mode_pageupdown'),
                        label: const Text('PgUp/Dn (전자저작물·교과서)'),
                        selected:
                            _pageTurnMode == BodockTbpPageTurnMode.pageUpDown,
                        onSelected: (_) => setState(() {
                          _pageTurnMode = BodockTbpPageTurnMode.pageUpDown;
                          _manualModeOverride = true;
                        }),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  key: const Key('bodock_tbp_creator_grade_dropdown'),
                  initialValue: _grade,
                  decoration: const InputDecoration(labelText: '대상 학년'),
                  items: [1, 2, 3, 4, 5, 6]
                      .map(
                        (g) => DropdownMenuItem<int>(
                          value: g,
                          child: Text('$g학년'),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (v) {
                    if (v != null) setState(() => _grade = v);
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: const Key('bodock_tbp_creator_dir_input'),
                        controller: _dirController,
                        decoration: const InputDecoration(
                          labelText: '패키지 저장 폴더',
                          hintText: '예: /path/to/Bodock/TBP',
                        ),
                      ),
                    ),
                    if (widget.onPickDirectory != null) ...[
                      const SizedBox(width: 6),
                      IconButton(
                        key: const Key('bodock_tbp_creator_pick_dir_button'),
                        tooltip: '폴더 선택',
                        onPressed: _handlePickDirectory,
                        icon: const Icon(Icons.folder_open_rounded),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const Key('bodock_tbp_creator_zip_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    '.bsttbp 무압축 ZIP 패키지 함께 생성',
                    style: TextStyle(fontSize: 13),
                  ),
                  subtitle: const Text(
                    'Store Level 0 무압축 아카이브로 Boardest와 호환됩니다.',
                    style: TextStyle(fontSize: 11),
                  ),
                  value: _packageAsBstTbp,
                  onChanged: (v) => setState(() => _packageAsBstTbp = v),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isCreating ? null : () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton.icon(
          key: const Key('bodock_tbp_creator_submit_button'),
          onPressed: _isCreating ? null : _handleSubmit,
          icon: _isCreating
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check_rounded, size: 17),
          label: Text(_isCreating ? '생성 중...' : '.tbp 패키지 생성'),
        ),
      ],
    );
  }
}
