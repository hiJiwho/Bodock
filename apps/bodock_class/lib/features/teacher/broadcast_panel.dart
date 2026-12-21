import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/boardest_theme.dart';
import '../../utils/responsive.dart';
import '../common/rtdb_payloads.dart';

/// 학급 방송 (급식 호출 / 쪽지) — ported from bodock_tools broadcast section.
class BroadcastPanel extends StatefulWidget {
  const BroadcastPanel({super.key, required this.manager});
  final BodockModuleManager manager;

  @override
  State<BroadcastPanel> createState() => _BroadcastPanelState();
}

class _BroadcastPanelState extends State<BroadcastPanel> {
  final _text = TextEditingController();
  late int _grade = widget.manager.grade > 0 ? widget.manager.grade : 1;
  late int _class = widget.manager.classNo > 0 ? widget.manager.classNo : 1;
  bool _urgent = false;
  bool _sending = false;
  final List<String> _log = [];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(String label, Future<void> Function() job) async {
    if (_sending) return;
    setState(() => _sending = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await job().timeout(const Duration(seconds: 10));
      if (!mounted) return;
      setState(() => _log.insert(0, '$_grade-$_class $label'));
      messenger.showSnackBar(SnackBar(content: Text('$label 전송 완료')));
    } catch (e) {
      if (mounted) {
        final safeErr = BodockErrorSanitizer.sanitize(e);
        messenger.showSnackBar(SnackBar(content: Text('$label 전송 실패: $safeErr')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.all(16),
      children: [
        BoardestCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('대상 학급',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    initialValue: _grade,
                    decoration: const InputDecoration(labelText: '학년'),
                    items: [
                      for (var i = 1; i <= 6; i++)
                        DropdownMenuItem(value: i, child: Text('$i학년')),
                    ],
                    onChanged: (v) => setState(() => _grade = v ?? _grade),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    initialValue: _class,
                    decoration: const InputDecoration(labelText: '반'),
                    items: [
                      for (var i = 1; i <= 20; i++)
                        DropdownMenuItem(value: i, child: Text('$i반')),
                    ],
                    onChanged: (v) => setState(() => _class = v ?? _class),
                  ),
                ),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 12),
        BoardestCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('급식 호출',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, kMinTouchTarget),
                ),
                onPressed: _sending
                    ? null
                    : () => _run(
                          '급식 호출',
                          () => RtdbPayloads.sendEatCall(
                              m, _grade, _class, '급식실로 이동해 주세요!'),
                        ),
                icon: const Icon(Icons.restaurant_rounded),
                label: const Text('급식 호출 보내기'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        BoardestCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('학급 쪽지',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                maxLines: 3,
                scrollPadding: const EdgeInsets.only(bottom: 120),
                decoration: const InputDecoration(
                    border: OutlineInputBorder(), hintText: '전달할 내용을 입력하세요'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('긴급'),
                value: _urgent,
                onChanged: (v) => setState(() => _urgent = v),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, kMinTouchTarget),
                ),
                onPressed: _sending
                    ? null
                    : () {
                        final raw = _text.text.trim();
                        if (raw.isEmpty) return;
                        _run(
                          _urgent ? '긴급 쪽지' : '학급 쪽지',
                          () async {
                            await RtdbPayloads.sendMessage(
                              m,
                              _grade,
                              _class,
                              _urgent ? '[긴급] $raw' : raw,
                              sender: m.teacherName.isNotEmpty
                                  ? m.teacherName
                                  : '교사',
                              urgent: _urgent,
                            );
                            if (mounted) _text.clear();
                          },
                        );
                      },
                icon: const Icon(Icons.send_rounded),
                label: const Text('쪽지 전송'),
              ),
            ],
          ),
        ),
        if (_log.isNotEmpty) ...[
          const SizedBox(height: 12),
          BoardestCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('최근 전송',
                    style:
                        TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                for (final l in _log.take(5)) Text(l),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
