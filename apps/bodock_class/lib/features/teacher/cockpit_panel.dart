import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/boardest_theme.dart';

/// 교사 콕핏 — clock, identity, school/class summary, and Google OAuth action.
class CockpitPanel extends StatefulWidget {
  const CockpitPanel({super.key, required this.manager});
  final BodockModuleManager manager;

  @override
  State<CockpitPanel> createState() => _CockpitPanelState();
}

class _CockpitPanelState extends State<CockpitPanel> {
  late final Timer _t;
  DateTime _now = DateTime.now();
  bool _signingIn = false;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1),
        (_) => mounted ? setState(() => _now = DateTime.now()) : null);
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  String _two(int v) => v.toString().padLeft(2, '0');

  Future<void> _handleTeacherGoogleLogin() async {
    if (_signingIn) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _signingIn = true);
    try {
      final result = await widget.manager.startTeacherGoogleLogin(
        loginPortalBaseUrl: BodockDomains.loginPortalBaseUrl,
      );
      if (!mounted) return;
      final ok = result.success || widget.manager.isTeacherSignedIn;
      final msg = ok
          ? '교사 Google 계정이 연결되었습니다.'
          : (result.error?.trim().isNotEmpty == true
              ? BodockErrorSanitizer.sanitize(result.error!.trim())
              : 'Google 로그인이 취소되었거나 완료되지 않았습니다.');
      messenger?.showSnackBar(
        SnackBar(
          content: Text(msg),
          action: ok
              ? null
              : SnackBarAction(
                  label: '열기',
                  onPressed: () {
                    bodockWebOpenExternalUrl(BodockDomains.loginPortalBaseUrl);
                  },
                ),
        ),
      );
      setState(() {});
    } catch (e) {
      if (!mounted) return;
      messenger?.showSnackBar(
        SnackBar(content: Text('Google 로그인 오류: ${BodockErrorSanitizer.sanitize(e)}')),
      );
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF16233B), Color(0xFF0E1726)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white10),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '${_two(_now.hour)}:${_two(_now.minute)}:${_two(_now.second)}',
              maxLines: 1,
              style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 4),
          Text(
              '${m.teacherName.isNotEmpty ? m.teacherName : '교사'} · ${m.schoolName}',
              style: const TextStyle(color: Colors.white70)),
        ]),
      ),
      const SizedBox(height: 12),
      BoardestCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('학교 정보',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text('학교 코드: ${m.schoolCode.isNotEmpty ? m.schoolCode : m.schoolId}'),
          if (m.grade > 0) Text('기본 학급: ${m.grade}학년 ${m.classNo}반'),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Google 계정: ${m.isTeacherSignedIn ? '연결됨' : '미연결'}',
                ),
              ),
              TextButton.icon(
                onPressed: _signingIn ? null : _handleTeacherGoogleLogin,
                icon: Icon(
                  m.isTeacherSignedIn
                      ? Icons.refresh_rounded
                      : Icons.login_rounded,
                  size: 18,
                ),
                label: Text(
                  _signingIn
                      ? '연결 중...'
                      : (m.isTeacherSignedIn ? '재인증' : 'Google 로그인'),
                ),
              ),
            ],
          ),
        ]),
      ),
    ]);
  }
}
