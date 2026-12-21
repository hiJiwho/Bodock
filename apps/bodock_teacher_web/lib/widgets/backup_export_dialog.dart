import 'package:bodock_teacher_web/kernel_exports.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'backup_export_helper_stub.dart'
    if (dart.library.html) 'backup_export_helper_web.dart'
    as web_download;
import 'console_widgets.dart';

/// Modal dialog for previewing, copying, and downloading local teacher/classroom
/// data backups in JSON or CSV format (O-4).
class BackupExportDialog extends StatefulWidget {
  const BackupExportDialog({super.key});

  @override
  State<BackupExportDialog> createState() => _BackupExportDialogState();
}

class _BackupExportDialogState extends State<BackupExportDialog> {
  BodockBackupSnapshot? _snapshot;
  bool _loading = true;
  String _format = 'json';
  String? _feedback;
  bool _feedbackIsError = false;

  @override
  void initState() {
    super.initState();
    _loadSnapshot();
  }

  Future<void> _loadSnapshot() async {
    setState(() => _loading = true);
    try {
      final snap = await BodockBackupExportService.buildSnapshot(
        appLabel: 'Bo-dock Teacher Web',
      );
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        _loading = false;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _feedbackIsError = true;
        _feedback =
            '백업 데이터를 불러오지 못했습니다: ${BodockErrorSanitizer.sanitize(err)}';
      });
    }
  }

  String get _activeContent {
    final snap = _snapshot;
    if (snap == null) return '';
    return _format == 'csv' ? snap.csvText : snap.jsonText;
  }

  Future<void> _copyToClipboard() async {
    final content = _activeContent;
    if (content.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    setState(() {
      _feedback = '${_format.toUpperCase()} 백업 데이터를 클립보드에 복사했습니다.';
    });
  }

  Future<void> _downloadFile() async {
    final content = _activeContent;
    if (content.isEmpty) return;
    final filename = BodockBackupExportService.buildFilename(
      extension: _format,
    );
    final mime = _format == 'csv' ? 'text/csv' : 'application/json';
    final ok = await web_download.triggerBrowserDownload(
      filename: filename,
      content: content,
      mimeType: mime,
    );
    if (!mounted) return;
    if (ok) {
      setState(() {
        _feedback = '파일 다운로드를 시작했습니다: $filename';
      });
    } else {
      await Clipboard.setData(ClipboardData(text: content));
      if (!mounted) return;
      setState(() {
        _feedback = '브라우저 다운로드를 지원하지 않아 클립보드에 복사했습니다.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snapshot;
    return Dialog(
      backgroundColor: BodockColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: BodockColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.download_for_offline_rounded,
                    color: BodockColors.cyan,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      '데이터 백업 · 내보내기 (JSON / CSV)',
                      style: TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '닫기',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: BodockColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                '학급 설정·수행평가·공지·쪽지·시간표 보강·특별실 예약·루틴 프리셋을 내보냅니다. (인증 토큰과 비밀번호는 자동 제외)',
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  ChoiceChip(
                    key: const Key('backup_format_json'),
                    label: const Text('JSON'),
                    selected: _format == 'json',
                    onSelected: (_) => setState(() => _format = 'json'),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    key: const Key('backup_format_csv'),
                    label: const Text('CSV (엑셀 호환)'),
                    selected: _format == 'csv',
                    onSelected: (_) => setState(() => _format = 'csv'),
                  ),
                  const Spacer(),
                  if (snap != null)
                    ConsoleBadge(
                      label: '총 ${snap.totalItems}건',
                      color: BodockColors.primary,
                    ),
                ],
              ),
              if (_feedback != null) ...[
                const SizedBox(height: 10),
                Text(
                  _feedback!,
                  style: TextStyle(
                    color: _feedbackIsError
                        ? BodockColors.danger
                        : BodockColors.success,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: BodockColors.card,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: BodockColors.border),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            _activeContent,
                            key: const Key('backup_preview_text'),
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontFamily: 'monospace',
                              fontSize: 12,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('닫기'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('backup_copy_button'),
                    onPressed: _loading ? null : _copyToClipboard,
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('클립보드 복사'),
                  ),
                  FilledButton.icon(
                    key: const Key('backup_download_button'),
                    onPressed: _loading ? null : _downloadFile,
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: Text('${_format.toUpperCase()} 파일 다운로드'),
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
