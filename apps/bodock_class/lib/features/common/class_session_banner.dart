import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

/// 교실 화면용 학생 참여 세션 배너 (Track 87 SPEC §4.3).
///
/// 공개 노드(`meta` · `active_question`)만 **무인증**으로 읽어
/// (`BodockClassSessionService.fetchPublicSession`) 활성 세션이 있을 때만
/// 6자리 입장 코드 · QR · 현재 질문을 표시한다. 활성 세션이 없으면
/// [SizedBox.shrink] 로 자리를 차지하지 않는다. 탭하면 전자칠판용 확대
/// 다이얼로그(큰 코드 · 큰 QR · 참여 URL)를 연다.
class ClassSessionBanner extends StatefulWidget {
  const ClassSessionBanner({
    super.key,
    required this.manager,
    this.service,
    this.pollInterval = const Duration(seconds: 6),
    this.onOpen,
  });

  final BodockModuleManager manager;

  /// 테스트/스테이징 주입용 서비스 (없으면 내부 생성·dispose).
  final BodockClassSessionService? service;
  final Duration pollInterval;
  final VoidCallback? onOpen;

  @override
  State<ClassSessionBanner> createState() => _ClassSessionBannerState();
}

class _ClassSessionBannerState extends State<ClassSessionBanner> {
  late final BodockClassSessionService _service;
  Timer? _poll;
  bool _refreshing = false;
  BodockClassSessionSnapshot? _session;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? BodockClassSessionService();
    unawaited(_refresh());
    _poll = Timer.periodic(widget.pollInterval, (_) => _refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _poll = null;
    _service.dispose();
    super.dispose();
  }

  String get _schoolCode {
    final m = widget.manager;
    final raw = m.schoolCode.trim().isNotEmpty
        ? m.schoolCode.trim()
        : m.schoolId.trim();
    return raw.toLowerCase();
  }

  String get _classKey => BodockClassSessionService.buildClassKey(
        widget.manager.grade,
        widget.manager.classNo,
      );

  Future<void> _refresh() async {
    if (!mounted || _refreshing) return;
    final school = _schoolCode;
    if (school.isEmpty) return;
    _refreshing = true;
    try {
      final next = await _service.fetchPublicSession(school, _classKey);
      if (!mounted) return;
      final active = next != null && next.isActive && !next.isExpiredAt();
      if (!active) {
        if (_session != null) {
          setState(() => _session = null);
        }
        return;
      }
      final current = _session;
      final changed = current == null ||
          current.joinCode != next.joinCode ||
          current.title != next.title ||
          current.prompt.question != next.prompt.question ||
          current.prompt.type != next.prompt.type;
      if (changed) {
        setState(() => _session = next);
      }
    } catch (e) {
      // Transient network errors keep the last visible code; the next 6s poll
      // retries. Never surface raw exception text.
      debugPrint(
        '[ClassSessionBanner] public session poll failed: '
        '${BodockErrorSanitizer.sanitize(e)}',
      );
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _showExpandedDialog(BodockClassSessionSnapshot session) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0E1726),
        title: Text(session.title.isNotEmpty ? session.title : '학생 참여 세션'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                '학생 참여 코드',
                style: TextStyle(color: Colors.white70),
              ),
              SelectableText(
                session.joinCode,
                style: const TextStyle(
                  fontSize: 56,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 6,
                ),
              ),
              const SizedBox(height: 12),
              BodockLocalQrView(data: session.joinUrl, size: 240),
              const SizedBox(height: 8),
              SelectableText(
                session.joinUrl,
                style: const TextStyle(fontSize: 12),
              ),
              if (session.prompt.question.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(session.prompt.question, textAlign: TextAlign.center),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('닫기'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session == null) return const SizedBox.shrink();
    return Padding(
      key: const Key('class_session_banner'),
      padding: const EdgeInsets.only(top: 8, left: 16, right: 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Material(
            color: const Color(0xFF0A0F1A).withValues(alpha: 0.92),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: BodockColors.cyan, width: 1.4),
            ),
            elevation: 10,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onOpen ?? () => _showExpandedDialog(session),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.qr_code_2_rounded,
                      color: BodockColors.cyan,
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              const Text(
                                '학생 참여 코드',
                                style: TextStyle(
                                  color: BodockColors.cyan,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                session.joinCode,
                                key: const Key('class_session_banner_code'),
                                style: const TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 2,
                                ),
                              ),
                            ],
                          ),
                          if (session.prompt.question.isNotEmpty)
                            Text(
                              session.prompt.question,
                              key: const Key('class_session_banner_question'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 13,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Semantics(
                      label: '학생 참여 QR 코드',
                      child: BodockLocalQrView(
                        key: const Key('class_session_banner_qr'),
                        data: session.joinUrl,
                        size: 72,
                        padding: 4,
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
