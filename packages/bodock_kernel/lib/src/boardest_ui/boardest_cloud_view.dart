import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../runtime/bodock_module_manager.dart';
import '../services/drive_write_service.dart';
import '../theme/bodock_design_system.dart';
import '../ui/bodock_local_qr_view.dart';

/// Reactive CloudDock View synced in real time with `BodockModuleManager`
/// (and the `bodock_cloud_storage` Home Widget) via `AnimatedBuilder`.
class BoardestCloudView extends StatefulWidget {
  const BoardestCloudView({
    super.key,
    required this.manager,
    this.mode = 'class',
  });

  final BodockModuleManager manager;
  final String mode;

  @override
  State<BoardestCloudView> createState() => _BoardestCloudViewState();
}

class _BoardestCloudViewState extends State<BoardestCloudView> {
  static const Color _bgDark = BodockColors.background;
  static const Color _surfaceDark = BodockColors.surface;
  static const Color _cardDark = BodockColors.card;
  static const Color _cyan = BodockColors.cyan;
  static const Color _primary = BodockColors.primary;
  static const Color _indigo = BodockColors.indigo;
  static const Color _orange = BodockColors.warning;
  static const Color _green = BodockColors.success;

  final TextEditingController _otpController = TextEditingController();
  bool _submittingOtp = false;
  String? _otpError;
  String? _driveError;
  bool _driveSessionExpired = false;
  String? _openingFileId;
  String? _deletingFileId;
  int _tokenExpiresAtMs = 0;
  bool _refreshingToken = false;
  String? _tokenStatusNote;
  late bool _isTeacherRole;

  static const List<({String id, String label, IconData icon, Color color})>
      _folders = [
    (
      id: 'bst-save',
      label: 'bst-save 수업 교안',
      icon: Icons.folder_special_rounded,
      color: _cyan,
    ),
    (
      id: 'bst-pen',
      label: 'bst-pen 학급 판서',
      icon: Icons.draw_rounded,
      color: _indigo,
    ),
    (
      id: 'bst-textbookpro',
      label: 'bst-textbookpro 교과서',
      icon: Icons.menu_book_rounded,
      color: _orange,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _isTeacherRole = widget.mode.toLowerCase() == 'teacher';
    unawaited(widget.manager.ensureCloudSessionStarted());
    unawaited(_hydrateTokenExpiry());
  }

  @override
  void dispose() {
    _otpController.dispose();
    super.dispose();
  }

  String _str(Object? v) => v?.toString().trim() ?? '';

  String _formatOtp(String raw) {
    final clean = raw.replaceAll(RegExp(r'\s+'), '');
    if (clean.length == 6) {
      return '${clean.substring(0, 3)} ${clean.substring(3)}';
    }
    return clean.isEmpty ? '--- ---' : clean;
  }

  int _folderFileCount(Object? cloudDriveFiles, String folderId) {
    if (cloudDriveFiles is Map) {
      final list = cloudDriveFiles[folderId];
      if (list is List) return list.length;
    }
    return 0;
  }

  void _appendDigit(String digit) {
    if (_otpController.text.length >= 6) return;
    setState(() {
      _otpError = null;
      _otpController.text = '${_otpController.text}$digit';
      _otpController.selection = TextSelection.collapsed(
        offset: _otpController.text.length,
      );
    });
  }

  void _backspaceDigit() {
    if (_otpController.text.isEmpty) return;
    setState(() {
      _otpError = null;
      _otpController.text =
          _otpController.text.substring(0, _otpController.text.length - 1);
      _otpController.selection = TextSelection.collapsed(
        offset: _otpController.text.length,
      );
    });
  }

  bool _isAuthExpiredError(String text) {
    final lower = text.toLowerCase();
    return lower.contains('401') ||
        lower.contains('403') ||
        lower.contains('unauthorized') ||
        lower.contains('drive auth') ||
        lower.contains('세션이 만료') ||
        lower.contains('토큰이 만료') ||
        lower.contains('인증이 만료');
  }

  Future<void> _submitOtp() async {
    final code = _otpController.text.replaceAll(RegExp(r'\s+'), '');
    if (code.length != 6 || int.tryParse(code) == null) {
      setState(() => _otpError = '6자리 숫자 Stegano OTP를 입력해 주세요.');
      return;
    }
    setState(() {
      _submittingOtp = true;
      _otpError = null;
    });
    try {
      final dynamic result = await widget.manager.authenticateCloudOtp(code);
      if (!mounted) return;
      final ok = result is bool ? result : widget.manager.cloudConnected;
      if (ok) {
        setState(() {
          _otpError = null;
          _driveError = null;
          _driveSessionExpired = false;
        });
        _otpController.clear();
        _showToast('Stegano OTP 인증 완료! CloudDock이 실시간 동기화되었습니다.', _green);
      } else {
        setState(
          () => _otpError =
              'OTP 인증에 실패했습니다. 6자리 코드를 다시 확인하거나 교사 기기에서 최신 OTP를 확인해 주세요.',
        );
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      setState(() {
        _otpError = _isAuthExpiredError(msg)
            ? '인증 세션이 만료되었거나 권한이 거부되었습니다 (HTTP 401). QR을 새로고침하여 다시 연결해 주세요.'
            : 'OTP 인증 오류: $msg';
      });
    } finally {
      if (mounted) setState(() => _submittingOtp = false);
    }
  }

  Future<void> _handleRefreshFiles(BodockModuleManager m, String folder) async {
    setState(() {
      _driveError = null;
      _driveSessionExpired = false;
    });
    try {
      await m.refreshCloudDriveFiles(folder: folder);
      if (!mounted) return;
      final hasToken = _str(m.cloudDriveToken).isNotEmpty;
      final statusExpired = _isAuthExpiredError(_str(m.cloudQrStatusText));
      if (statusExpired || (hasToken && !m.cloudUsingLiveDrive)) {
        setState(() {
          _driveSessionExpired = true;
          _driveError =
              'Google Drive 세션이 만료되었거나(HTTP 401) 인증에 실패했습니다. 교사 기기에서 QR 또는 OTP로 다시 연결해 주세요.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString();
      final expired = _isAuthExpiredError(msg);
      setState(() {
        _driveSessionExpired = expired;
        _driveError = expired
            ? 'Google Drive 세션이 만료되었습니다 (HTTP 401). 교사 기기에서 QR 또는 OTP로 다시 연결해 주세요.'
            : 'Google Drive 파일 동기화 실패: $msg';
      });
    }
  }

  Future<void> _handleOpenFile(Map<String, dynamic> file) async {
    final fileId = _str(file['id']).isNotEmpty
        ? _str(file['id'])
        : _str(file['name']);
    setState(() => _openingFileId = fileId);
    try {
      await widget.manager.openCloudFile(file);
      if (mounted) {
        _showToast('${_str(file['name'])} 네이티브 앱으로 열기 완료', _cyan);
      }
    } catch (e) {
      if (mounted) {
        final msg = e.toString();
        final expired = _isAuthExpiredError(msg);
        setState(() {
          _driveSessionExpired = expired;
          _driveError = expired
              ? 'Google Drive 세션이 만료되어 파일을 열 수 없습니다 (HTTP 401). 다시 연결해 주세요.'
              : '파일 열기 실패: $msg';
        });
        _showToast(
          expired ? 'Drive 세션 만료 (HTTP 401) — 다시 연결해 주세요.' : '파일 열기 실패: $msg',
          BodockColors.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _openingFileId = null);
    }
  }

  Future<void> _hydrateTokenExpiry() async {
    if (!widget.manager.syscalls.hasService('sys-auth')) return;
    try {
      final res =
          await widget.manager.syscalls.ipcCall('sys-auth', 'getSession', {});
      if (!mounted || res is! Map) return;
      final session = res['session'];
      if (session is Map) {
        final rawExpiry = session['expiresAt'] ?? session['tokenExpiresAt'];
        final parsed = rawExpiry is num
            ? rawExpiry.toInt()
            : int.tryParse(rawExpiry?.toString() ?? '');
        if (parsed != null && parsed > 0) {
          setState(() => _tokenExpiresAtMs = parsed);
        }
      }
    } catch (_) {
      // Optional metadata lookup; ignore if unavailable.
    }
  }

  Future<void> _handleRefreshToken(BodockModuleManager m) async {
    if (_refreshingToken) return;
    setState(() {
      _refreshingToken = true;
      _tokenStatusNote = null;
    });
    try {
      final rt = _str(m.cloudRefreshToken);
      final res = await m.syscalls.ipcCall(
        'sys-drive',
        'refreshToken',
        {if (rt.isNotEmpty) 'refreshToken': rt},
      );
      if (!mounted) return;
      if (res is Map && res['ok'] == true) {
        final expiresInSec = (res['expiresIn'] as num?)?.toInt() ?? 3600;
        final nextExpiryMs =
            DateTime.now().millisecondsSinceEpoch + expiresInSec * 1000;
        setState(() {
          _tokenExpiresAtMs = nextExpiryMs;
          _driveError = null;
          _driveSessionExpired = false;
          _tokenStatusNote =
              '토큰 갱신 완료 (약 ${(expiresInSec / 60).round()}분 유효)';
        });
        _showToast('Google Drive 토큰이 즉시 갱신되었습니다.', _green);
        if (m.cloudConnected) {
          unawaited(_handleRefreshFiles(m, m.cloudSelectedFolder));
        }
      } else {
        final err = res is Map ? _str(res['error']) : '';
        setState(() {
          _tokenStatusNote = err.isNotEmpty
              ? err
              : '리프레시 토큰이 없습니다. 패스키·QR로 다시 연결해 주세요.';
        });
        _showToast(
          err.isNotEmpty ? '토큰 갱신 실패: $err' : '리프레시 토큰이 없어 갱신할 수 없습니다.',
          _orange,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _tokenStatusNote = '토큰 갱신 오류: $e');
      _showToast('토큰 갱신 오류: $e', BodockColors.danger);
    } finally {
      if (mounted) setState(() => _refreshingToken = false);
    }
  }

  Future<void> _handlePasskeyConnect(BodockModuleManager m) async {
    if (!m.cloudCreatingQr && _str(m.cloudQrUrl).isEmpty) {
      await m.refreshCloudQrSession();
    }
    final qrUrl = _str(m.cloudQrUrl);
    final connectUrl = qrUrl.isNotEmpty
        ? qrUrl
        : BodockDriveWriteService.cloudConnectUrl;
    await Clipboard.setData(ClipboardData(text: connectUrl));
    final opened = await m.openExternalUrl(connectUrl);
    _showToast(
      opened
          ? '패스키(WebAuthn) 연결 페이지를 열었습니다.'
          : '패스키(WebAuthn) 연결 링크가 복사되었습니다: $connectUrl',
      _cyan,
    );
  }

  Future<void> _confirmAndDeleteTbpCascade(Map<String, dynamic> file) async {
    final name = _str(file['name']).isNotEmpty ? _str(file['name']) : 'TBP 포인터';
    final fileId = _str(file['id']).isNotEmpty ? _str(file['id']) : name;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _surfaceDark,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: BodockColors.danger.withValues(alpha: 0.45)),
        ),
        title: const Row(
          children: [
            Icon(Icons.delete_sweep_rounded, color: BodockColors.danger),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'TBP 포인터 연쇄 삭제',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          '32자리 HEX TBP 포인터 파일($name)과 연결된 원본 리소스를 Google Drive에서 안전하게 연쇄 삭제합니다. 계속할까요?',
          style: const TextStyle(
            color: BodockColors.textSecondary,
            fontSize: 13,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: BodockColors.danger,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.delete_sweep_rounded, size: 16),
            label: const Text(
              '안전 연쇄 삭제',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deletingFileId = fileId);
    try {
      final res = await widget.manager.syscalls.ipcCall(
        'sys-drive',
        'deleteTbpCascade',
        {
          'fileId': fileId,
          'fileName': name,
          if (file['pointerJson'] is Map) 'pointerJson': file['pointerJson'],
        },
      );
      if (!mounted) return;
      if (res is Map && res['ok'] == true) {
        final deletedCount = res['deletedFileIds'] is List
            ? (res['deletedFileIds'] as List).length
            : 1;
        _showToast(
          'TBP 포인터 연쇄 삭제 완료 ($deletedCount개 리소스 정리)',
          _green,
        );
        await _handleRefreshFiles(
          widget.manager,
          widget.manager.cloudSelectedFolder,
        );
      } else {
        final err = res is Map ? _str(res['error']) : '알 수 없는 오류';
        _showToast('TBP 연쇄 삭제 실패: $err', BodockColors.danger);
      }
    } catch (e) {
      if (mounted) {
        _showToast('TBP 연쇄 삭제 오류: $e', BodockColors.danger);
      }
    } finally {
      if (mounted) setState(() => _deletingFileId = null);
    }
  }

  Widget _buildErrorBanner({
    required String title,
    required String message,
    IconData icon = Icons.error_outline_rounded,
    String? actionLabel,
    VoidCallback? onAction,
    VoidCallback? onDismiss,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: BodockColors.danger.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: BodockColors.danger.withValues(alpha: 0.55),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, color: BodockColors.danger, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: BodockColors.danger,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: onAction,
              style: OutlinedButton.styleFrom(
                foregroundColor: BodockColors.danger,
                side: BorderSide(
                  color: BodockColors.danger.withValues(alpha: 0.7),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: const Size(0, 32),
              ),
              child: Text(
                actionLabel,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
          if (onDismiss != null)
            IconButton(
              tooltip: '닫기',
              onPressed: onDismiss,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              icon: const Icon(
                Icons.close_rounded,
                color: BodockColors.textSecondary,
                size: 16,
              ),
            ),
        ],
      ),
    );
  }

  void _showToast(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          text,
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.w800,
          ),
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.manager,
      builder: (context, _) {
        final m = widget.manager;
        final connected = m.cloudConnected;
        final school = m.schoolName.isNotEmpty ? m.schoolName : 'Bo-dock 스마트 스쿨';

        return Container(
          color: _bgDark,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BodockModuleHeader(
                  moduleId: 'mod-cloud',
                  title: 'CloudDock',
                  subtitle: connected
                      ? '$school · 홈 위젯 실시간 동기화 · ${_str(m.cloudTeacherName).isNotEmpty ? '${_str(m.cloudTeacherName)} 교사' : '클라우드 연결됨'}'
                      : '$school · QR 1초 패스키 & 6자리 Stegano OTP 실시간 연동',
                  trailing: [
                    if (connected)
                      IconButton(
                        tooltip: '파일 목록 새로고침',
                        onPressed: m.cloudLoadingFiles
                            ? null
                            : () => _handleRefreshFiles(
                                  m,
                                  m.cloudSelectedFolder,
                                ),
                        icon: m.cloudLoadingFiles
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: _cyan,
                                ),
                              )
                            : const Icon(Icons.refresh_rounded, color: _cyan),
                      )
                    else
                      IconButton(
                        tooltip: 'QR 세션 새로고침',
                        onPressed: m.cloudCreatingQr
                            ? null
                            : () => m.refreshCloudQrSession(),
                        icon: const Icon(Icons.qr_code_2_rounded, color: _cyan),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _buildRoleModeSwitcher(),
                const SizedBox(height: 14),
                _buildTokenStatusStrip(m),
                const SizedBox(height: 16),
                if (!connected)
                  _buildDisconnectedView(m)
                else
                  _buildConnectedView(m),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTokenStatusStrip(BodockModuleManager m) {
    final hasToken = _str(m.cloudDriveToken).isNotEmpty;
    final hasRefreshToken = _str(m.cloudRefreshToken).isNotEmpty;
    final statusExpired = _isAuthExpiredError(_str(m.cloudQrStatusText));
    final nearExpiry = !hasToken ||
        _driveSessionExpired ||
        statusExpired ||
        BodockDriveWriteService.isTokenNearExpiry(_tokenExpiresAtMs);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final remainingMin = _tokenExpiresAtMs > nowMs
        ? ((_tokenExpiresAtMs - nowMs) / 60000).ceil()
        : 0;

    final Color accent;
    final IconData icon;
    final String badgeLabel;
    final String detailText;

    if (!hasToken) {
      accent = _orange;
      icon = Icons.key_off_rounded;
      badgeLabel = '미연결';
      detailText = _tokenStatusNote ??
          'Drive 액세스 토큰 대기 중 · 패스키·QR·OTP 연결 후 자동 동기화';
    } else if (_driveSessionExpired || statusExpired) {
      accent = BodockColors.danger;
      icon = Icons.gpp_maybe_rounded;
      badgeLabel = '만료됨';
      detailText = _tokenStatusNote ??
          '토큰이 만료되었습니다. 즉시 갱신 버튼으로 세션을 복구하세요.';
    } else if (nearExpiry) {
      accent = _orange;
      icon = Icons.schedule_rounded;
      badgeLabel = '만료 임박';
      detailText = _tokenStatusNote ??
          (remainingMin > 0
              ? '토큰 만료 임박 (약 $remainingMin분 남음) · 원클릭 즉시 갱신 권장'
              : '토큰 유효 시간 확인 필요 · 원클릭 즉시 갱신 가능');
    } else {
      accent = _green;
      icon = Icons.verified_user_rounded;
      badgeLabel = '정상';
      detailText = _tokenStatusNote ??
          'Drive 토큰 정상 활성 (약 $remainingMin분 남음)${hasRefreshToken ? ' · 자동 갱신 대기' : ''}';
    }

    final refreshBtn = OutlinedButton.icon(
      onPressed: _refreshingToken ? null : () => _handleRefreshToken(m),
      style: OutlinedButton.styleFrom(
        foregroundColor: nearExpiry ? accent : _cyan,
        side: BorderSide(
          color: (nearExpiry ? accent : _cyan).withValues(alpha: 0.6),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: const Size(0, 32),
      ),
      icon: _refreshingToken
          ? SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: nearExpiry ? accent : _cyan,
              ),
            )
          : const Icon(Icons.autorenew_rounded, size: 15),
      label: Text(
        _refreshingToken ? '갱신 중...' : '토큰 즉시 갱신',
        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
      ),
    );

    final statusHeader = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(icon, color: accent, size: 18),
        const Text(
          '토큰 상태 & 즉시 갱신',
          style: TextStyle(
            color: BodockColors.textPrimary,
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            badgeLabel,
            style: TextStyle(
              color: accent,
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ],
    );

    final detailWidget = Text(
      detailText,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: BodockColors.textSecondary,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      ),
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 680) {
            return Row(
              children: [
                statusHeader,
                const SizedBox(width: 12),
                Expanded(child: detailWidget),
                const SizedBox(width: 12),
                refreshBtn,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: statusHeader),
                  const SizedBox(width: 8),
                  refreshBtn,
                ],
              ),
              const SizedBox(height: 6),
              detailWidget,
            ],
          );
        },
      ),
    );
  }

  Widget _buildPasskeyConnectCard(BodockModuleManager m) {
    final infoRow = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: _primary.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _primary.withValues(alpha: 0.45)),
          ),
          child: const Icon(
            Icons.fingerprint_rounded,
            color: _cyan,
            size: 22,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '패스키(WebAuthn) 원클릭 연결',
                    style: TextStyle(
                      color: BodockColors.textPrimary,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: _cyan.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'FIDO2 패스키',
                      style: TextStyle(
                        color: _cyan,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                '교사 기기 지문·얼굴 인증으로 비밀번호 없이 즉시 연결 · ${BodockDriveWriteService.cloudConnectUrl}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionChip(
          avatar: const Icon(Icons.copy_rounded, size: 15, color: _cyan),
          label: const Text(
            '연결 URL 복사',
            style: TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          backgroundColor: _cardDark,
          side: BorderSide(color: _cyan.withValues(alpha: 0.4)),
          onPressed: () {
            Clipboard.setData(
              const ClipboardData(
                text: BodockDriveWriteService.cloudConnectUrl,
              ),
            );
            _showToast(
              '패스키 연결 주소(${BodockDriveWriteService.cloudConnectUrl})가 복사되었습니다.',
              _cyan,
            );
          },
        ),
        FilledButton.icon(
          onPressed: () => _handlePasskeyConnect(m),
          style: FilledButton.styleFrom(
            backgroundColor: _primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 10,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          icon: const Icon(Icons.key_rounded, size: 17),
          label: const Text(
            '패스키 원클릭 연결',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _primary.withValues(alpha: 0.45)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 720) {
            return Row(
              children: [
                Expanded(child: infoRow),
                const SizedBox(width: 14),
                actions,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              infoRow,
              const SizedBox(height: 12),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _buildRoleModeSwitcher() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: (_isTeacherRole ? _indigo : _green).withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => _isTeacherRole = true),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _isTeacherRole
                          ? _indigo.withValues(alpha: 0.28)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _isTeacherRole
                            ? _indigo
                            : Colors.white.withValues(alpha: 0.1),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.admin_panel_settings_rounded,
                          size: 18,
                          color: _isTeacherRole ? _cyan : Colors.white54,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '교사 모드 · Teacher (OTP/QR 발급·제어)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _isTeacherRole
                                  ? Colors.white
                                  : Colors.white60,
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => _isTeacherRole = false),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: !_isTeacherRole
                          ? _green.withValues(alpha: 0.24)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: !_isTeacherRole
                            ? _green
                            : Colors.white.withValues(alpha: 0.1),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.groups_rounded,
                          size: 18,
                          color: !_isTeacherRole ? _green : Colors.white54,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '학생·학급 모드 · Student/Class (참여·코드 입력)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: !_isTeacherRole
                                  ? Colors.white
                                  : Colors.white60,
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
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
          const SizedBox(height: 8),
          Text(
            _isTeacherRole
                ? '교사 전용 (Teacher Only): QR/OTP 세션을 발급·관리하고 교실 클라우드 드라이브를 제어합니다.'
                : '학생·학급 전용 (Student/Class Only): 교사가 발급한 6자리 코드를 입력해 참여하고 수업 자료를 수신합니다.',
            style: TextStyle(
              color: _isTeacherRole ? _cyan : _green,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDisconnectedView(BodockModuleManager m) {
    if (_isTeacherRole) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildPasskeyConnectCard(m),
          const SizedBox(height: 16),
          _buildQrCard(m),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildOtpCard(m),
      ],
    );
  }

  Widget _buildQrCard(BodockModuleManager m) {
    final qrUrl = _str(m.cloudQrUrl);
    final sessionId = _str(m.cloudSessionId);
    final statusText = _str(m.cloudQrStatusText).isNotEmpty
        ? _str(m.cloudQrStatusText)
        : 'QR 1초 패스키 세션 대기 중...';
    final statusHasError = _isAuthExpiredError(statusText) ||
        statusText.contains('만료') ||
        statusText.contains('차단') ||
        statusText.contains('거절') ||
        statusText.contains('실패');

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _cyan.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Row(
            children: [
              const Icon(Icons.qr_code_scanner_rounded, color: _cyan, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'QR 1초 패스키 페어링',
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: m.cloudCreatingQr
                    ? null
                    : () => m.refreshCloudQrSession(),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _cyan,
                  side: BorderSide(color: _cyan.withValues(alpha: 0.5)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('QR 새로고침',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            width: 248,
            height: 248,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              boxShadow: [
                BoxShadow(
                  color: _cyan.withValues(alpha: 0.16),
                  blurRadius: 22,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: m.cloudCreatingQr || qrUrl.isEmpty
                ? const Center(
                    child: CircularProgressIndicator(color: _primary),
                  )
                : ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: BodockLocalQrView(
                      data: qrUrl,
                      size: 228,
                      padding: 8,
                    ),
                  ),
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: statusHasError
                  ? BodockColors.danger.withValues(alpha: 0.14)
                  : _cardDark,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: statusHasError
                    ? BodockColors.danger.withValues(alpha: 0.55)
                    : BodockColors.border,
              ),
            ),
            child: Column(
              children: [
                Text(
                  statusText,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: statusHasError ? BodockColors.danger : _cyan,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (sessionId.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '세션 ID: $sessionId',
                    style: const TextStyle(
                      color: BodockColors.textSecondary,
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (qrUrl.isNotEmpty) ...[
            const SizedBox(height: 10),
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: qrUrl));
                _showToast('QR 페어링 링크가 복사되었습니다.', _cyan);
              },
              icon: const Icon(Icons.copy_rounded, size: 15, color: _cyan),
              label: const Text(
                '페어링 링크 복사',
                style: TextStyle(color: _cyan, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOtpCard(BodockModuleManager m) {
    final liveOtp = _str(m.cloudOtp);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _surfaceDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _indigo.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.vpn_key_rounded, color: _indigo, size: 20),
              SizedBox(width: 8),
              Text(
                '6자리 Stegano OTP 연결',
                style: TextStyle(
                  color: BodockColors.textPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Live Stegano OTP display synced from manager
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: _bgDark,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _cyan.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '현재 Stegano OTP (홈 위젯 동기화)',
                        style: TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _formatOtp(liveOtp),
                        style: const TextStyle(
                          color: _cyan,
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          fontFamily: 'monospace',
                          letterSpacing: 4,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'OTP 복사',
                  onPressed: liveOtp.isEmpty
                      ? null
                      : () {
                          Clipboard.setData(ClipboardData(text: liveOtp));
                          _showToast('Stegano OTP ($liveOtp) 복사됨', _cyan);
                        },
                  icon: const Icon(Icons.copy_rounded, color: _cyan, size: 19),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _otpController,
            maxLength: 6,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: BodockColors.textPrimary,
              fontSize: 22,
              fontWeight: FontWeight.w900,
              fontFamily: 'monospace',
              letterSpacing: 8,
            ),
            decoration: InputDecoration(
              counterText: '',
              hintText: '교사 OTP 6자리 입력',
              hintStyle: TextStyle(
                color: BodockColors.textSecondary.withValues(alpha: 0.6),
                fontSize: 14,
                letterSpacing: 1,
              ),
              filled: true,
              fillColor: _bgDark,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: BodockColors.border),
              ),
            ),
            onSubmitted: (_) => _submitOtp(),
          ),
          if (_otpError != null) ...[
            const SizedBox(height: 10),
            _buildErrorBanner(
              title: 'OTP 인증 실패',
              message: _otpError!,
              icon: Icons.gpp_bad_rounded,
              onDismiss: () => setState(() => _otpError = null),
            ),
          ],
          const SizedBox(height: 12),
          // Touch-friendly numeric keypad for interactive whiteboards
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 3,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 2.35,
            children: [
              for (final d in const ['1', '2', '3', '4', '5', '6', '7', '8', '9'])
                _keypadButton(d, onTap: () => _appendDigit(d)),
              _keypadButton(
                '초기화',
                isMuted: true,
                onTap: () => setState(() {
                  _otpController.clear();
                  _otpError = null;
                }),
              ),
              _keypadButton('0', onTap: () => _appendDigit('0')),
              _keypadButton(
                '⌫',
                isMuted: true,
                onTap: _backspaceDigit,
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _submittingOtp ? null : _submitOtp,
            style: FilledButton.styleFrom(
              backgroundColor: _primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: _submittingOtp
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.lock_open_rounded),
            label: const Text(
              'OTP 인증 및 클라우드 연결',
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
  }

  Widget _keypadButton(
    String label, {
    required VoidCallback onTap,
    bool isMuted = false,
  }) {
    return Material(
      color: isMuted ? _bgDark : _cardDark,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: BodockColors.border),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isMuted
                  ? BodockColors.textSecondary
                  : BodockColors.textPrimary,
              fontSize: isMuted ? 13 : 17,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildConnectedView(BodockModuleManager m) {
    final teacherName = _str(m.cloudTeacherName).isNotEmpty
        ? _str(m.cloudTeacherName)
        : '교사';
    final cloudId = _str(m.cloudId);
    final hasToken = _str(m.cloudDriveToken).isNotEmpty;
    final selectedFolder = _str(m.cloudSelectedFolder).isNotEmpty
        ? _str(m.cloudSelectedFolder)
        : 'bst-save';
    final files = m.currentCloudFolderFiles;
    final statusText = _str(m.cloudQrStatusText);
    final statusExpired401 = _isAuthExpiredError(statusText);
    final tokenFallbackExpired =
        hasToken && !m.cloudUsingLiveDrive && !m.cloudLoadingFiles;
    final isExpired401 =
        _driveSessionExpired || statusExpired401 || tokenFallbackExpired;
    final driveBannerMessage = _driveError ??
        (statusExpired401
            ? statusText
            : (tokenFallbackExpired
                ? 'Google Drive 인증 세션이 만료되었거나(HTTP 401) 실시간 동기화에 실패했습니다. 교사 기기에서 QR 또는 OTP로 다시 연결해 주세요.'
                : null));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (driveBannerMessage != null) ...[
          _buildErrorBanner(
            title: isExpired401
                ? 'Google Drive 세션 만료 (HTTP 401)'
                : 'CloudDock 동기화 오류',
            message: driveBannerMessage,
            icon: isExpired401
                ? Icons.lock_clock_rounded
                : Icons.cloud_off_rounded,
            actionLabel: isExpired401 ? '다시 연결' : '재시도',
            onAction: () async {
              if (isExpired401) {
                setState(() {
                  _driveError = null;
                  _driveSessionExpired = false;
                });
                await m.disconnectCloudSession();
                if (mounted) {
                  _showToast('세션을 초기화했습니다. QR 또는 OTP로 다시 연결해 주세요.', _orange);
                }
              } else {
                await _handleRefreshFiles(m, selectedFolder);
              }
            },
            onDismiss: isExpired401
                ? null
                : () => setState(() => _driveError = null),
          ),
          const SizedBox(height: 14),
        ],
        // Connected teacher badge + disconnect
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _green.withValues(alpha: 0.45)),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _green.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _green.withValues(alpha: 0.5)),
                    ),
                    child: const Icon(Icons.cloud_done_rounded,
                        color: _green, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '$teacherName 클라우드 연결됨',
                            style: const TextStyle(
                              color: BodockColors.textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (cloudId.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: _cyan.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'ID #$cloudId',
                                style: const TextStyle(
                                  color: _cyan,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        m.cloudUsingLiveDrive
                            ? 'Google Drive v3 실시간 동기화 활성 · 네이티브 앱 실행 지원'
                            : (hasToken
                                ? 'Drive 토큰 연결됨 · 파일 캐시 동기화'
                                : 'CloudDock 기본 서가 연동 중'),
                        style: const TextStyle(
                          color: BodockColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    onPressed: m.cloudLoadingFiles
                        ? null
                        : () => _handleRefreshFiles(m, selectedFolder),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _cyan,
                      side: BorderSide(color: _cyan.withValues(alpha: 0.5)),
                    ),
                    icon: const Icon(Icons.sync_rounded, size: 16),
                    label: const Text('새로고침',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      setState(() {
                        _driveError = null;
                        _driveSessionExpired = false;
                      });
                      await m.disconnectCloudSession();
                      if (mounted) {
                        _showToast('CloudDock 세션 연결이 해제되었습니다.', _orange);
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BodockColors.danger,
                      side: BorderSide(
                        color: BodockColors.danger.withValues(alpha: 0.5),
                      ),
                    ),
                    icon: const Icon(Icons.link_off_rounded, size: 16),
                    label: const Text('연결 해제',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Folder tabs
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: _surfaceDark,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BodockColors.border),
          ),
          child: Row(
            children: _folders.map((folder) {
              final active = selectedFolder == folder.id;
              final count = _folderFileCount(m.cloudDriveFiles, folder.id);
              return Expanded(
                child: InkWell(
                  onTap: () => m.selectCloudFolder(folder.id),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        vertical: 11, horizontal: 10),
                    decoration: BoxDecoration(
                      color: active
                          ? folder.color.withValues(alpha: 0.18)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: active
                            ? folder.color.withValues(alpha: 0.6)
                            : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          folder.icon,
                          size: 17,
                          color: active
                              ? folder.color
                              : BodockColors.textSecondary,
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            count > 0 ? '${folder.label} ($count)' : folder.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: active
                                  ? BodockColors.textPrimary
                                  : BodockColors.textSecondary,
                              fontSize: 12.5,
                              fontWeight:
                                  active ? FontWeight.w800 : FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 16),
        // File cards
        if (m.cloudLoadingFiles && files.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: CircularProgressIndicator(color: _cyan)),
          )
        else if (files.isEmpty)
          Container(
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(
              color: _surfaceDark,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: BodockColors.border),
            ),
            child: Column(
              children: [
                const Icon(Icons.folder_off_rounded,
                    color: BodockColors.textSecondary, size: 40),
                const SizedBox(height: 10),
                Text(
                  '$selectedFolder 폴더에 표시할 파일이 없습니다.',
                  style: const TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => _handleRefreshFiles(m, selectedFolder),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('다시 불러오기'),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 960
                  ? 3
                  : (constraints.maxWidth >= 600 ? 2 : 1);
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: files.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 108,
                ),
                itemBuilder: (context, index) => _buildFileCard(files[index]),
              );
            },
          ),
      ],
    );
  }

  Widget _buildFileCard(Map<String, dynamic> file) {
    final name = _str(file['name']).isNotEmpty ? _str(file['name']) : '이름 없는 파일';
    final fileId = _str(file['id']).isNotEmpty ? _str(file['id']) : name;
    final lower = name.toLowerCase();
    final mime = _str(file['mimeType']).toLowerCase();
    final isOpening = _openingFileId == fileId;
    final isTbpPointer = BodockDriveWriteService.is32HexPointerName(name);
    final isDeleting = _deletingFileId == fileId;

    final ({IconData icon, Color color, String badge}) meta;
    if (isTbpPointer || lower.endsWith('.tbp') || mime.contains('tbp')) {
      meta = (icon: Icons.menu_book_rounded, color: _orange, badge: 'TBP');
    } else if (lower.endsWith('.pdf') || mime.contains('pdf')) {
      meta = (
        icon: Icons.picture_as_pdf_rounded,
        color: BodockColors.danger,
        badge: 'PDF'
      );
    } else if (lower.endsWith('.ppt') ||
        lower.endsWith('.pptx') ||
        mime.contains('presentation')) {
      meta = (
        icon: Icons.slideshow_rounded,
        color: BodockColors.orange,
        badge: 'PPT'
      );
    } else if (lower.endsWith('.hwp') || lower.endsWith('.hwpx')) {
      meta = (icon: Icons.description_rounded, color: _cyan, badge: 'HWP');
    } else if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        mime.startsWith('image/')) {
      meta = (icon: Icons.image_rounded, color: _green, badge: 'IMG');
    } else {
      meta = (
        icon: Icons.insert_drive_file_rounded,
        color: _indigo,
        badge: 'FILE'
      );
    }

    final modified = _str(file['modifiedTime']);
    final modifiedShort =
        modified.length >= 10 ? modified.substring(0, 10) : modified;

    return Material(
      color: _cardDark,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: isOpening ? null : () => _handleOpenFile(file),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isOpening ? _cyan : BodockColors.border,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: meta.color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(meta.icon, color: meta.color, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: meta.color.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            meta.badge,
                            style: TextStyle(
                              color: meta.color,
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        if (isTbpPointer) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: _indigo.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: _indigo.withValues(alpha: 0.45),
                              ),
                            ),
                            child: const Text(
                              'TBP 포인터',
                              style: TextStyle(
                                color: _cyan,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                        if (modifiedShort.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              modifiedShort,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: BodockColors.textSecondary,
                                fontSize: 10.5,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: BodockColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (isTbpPointer) ...[
                IconButton(
                  tooltip: 'TBP 포인터 연쇄 삭제',
                  onPressed: (isOpening || isDeleting)
                      ? null
                      : () => _confirmAndDeleteTbpCascade(file),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 30, minHeight: 30),
                  icon: isDeleting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: BodockColors.danger,
                          ),
                        )
                      : const Icon(
                          Icons.delete_sweep_rounded,
                          color: BodockColors.danger,
                          size: 18,
                        ),
                ),
                const SizedBox(width: 2),
              ],
              isOpening
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _cyan,
                      ),
                    )
                  : const Icon(Icons.open_in_new_rounded,
                      color: _cyan, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
