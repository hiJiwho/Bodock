import 'dart:convert' show jsonEncode;

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../utils/responsive.dart';

/// TRACK93 / BDK-R64-01: compact read-only telemetry card for the R58/R59
/// `.sys.BDM` fallback diagnostics table.
///
/// It exposes [BodockSyscalls.sysBdmFallbackDiagnosticsSnapshot] inside the
/// Bodock settings sheet so a release build on a real device (`Yb`/`Ip`) can
/// read `total` / `dropped` / per-`reason` counts without a debugger.
///
/// Privacy contract (unchanged from BDK-R58-01):
/// - reads only the in-memory diagnostics snapshot (`total`, `dropped`, `rows`
///   of `moduleId` / `method` / `reason` / `count` / UTC timestamps);
/// - never reads IPC payloads, response bodies, tokens, or user data;
/// - re-sanitizes every string through [BodockErrorSanitizer.sanitize] before
///   rendering or copying it to the clipboard.
class SysFallbackDiagCard extends StatefulWidget {
  const SysFallbackDiagCard({
    super.key,
    required this.syscalls,
  });

  final BodockSyscalls syscalls;

  /// Shown when the diagnostics table is empty (`total == 0`).
  static const String emptyLabel = '폴백 없음 (0건)';

  /// BDK-R64-01: PII-free clipboard / display copy of the kernel snapshot.
  ///
  /// Keeps the exact `{total, dropped, rows}` snapshot contract but only keeps
  /// the six documented row fields, truncated to 64 chars and scrubbed with
  /// [BodockErrorSanitizer.sanitize] (tokens, API keys, emails → redacted).
  @visibleForTesting
  static Map<String, dynamic> buildSanitizedSnapshot(BodockSyscalls syscalls) {
    final raw = syscalls.sysBdmFallbackDiagnosticsSnapshot();
    final totalRaw = raw['total'];
    final droppedRaw = raw['dropped'];
    final rowsRaw = raw['rows'];
    final rows = <Map<String, dynamic>>[];
    if (rowsRaw is List) {
      for (final entry in rowsRaw) {
        if (entry is! Map) continue;
        final countRaw = entry['count'];
        final count = countRaw is int ? countRaw : int.tryParse('$countRaw') ?? 0;
        rows.add(<String, dynamic>{
          'moduleId': sanitizeToken(entry['moduleId']),
          'method': sanitizeToken(entry['method']),
          'reason': sanitizeToken(entry['reason']),
          'count': count,
          'firstSeenUtc': sanitizeToken(entry['firstSeenUtc'], maxLength: 40),
          'lastSeenUtc': sanitizeToken(entry['lastSeenUtc'], maxLength: 40),
        });
      }
    }
    return <String, dynamic>{
      'total': totalRaw is int ? totalRaw : 0,
      'dropped': droppedRaw is int ? droppedRaw : 0,
      'rows': rows,
    };
  }

  /// Scrubs token/email-shaped text and caps the token length like the kernel
  /// `_diagToken` helper.
  @visibleForTesting
  static String sanitizeToken(Object? raw, {int maxLength = 64}) {
    final cleaned = BodockErrorSanitizer.sanitize(raw ?? '').trim();
    if (cleaned.isEmpty) return 'unknown';
    return cleaned.length <= maxLength
        ? cleaned
        : cleaned.substring(0, maxLength);
  }

  /// BDK-R64-01: aggregates row counts per `reason` code (descending count,
  /// then alphabetical code) for the compact reason count table.
  @visibleForTesting
  static List<MapEntry<String, int>> reasonTotals(
    Map<String, dynamic> snapshot,
  ) {
    final totals = <String, int>{};
    final rows = snapshot['rows'];
    if (rows is List) {
      for (final entry in rows) {
        if (entry is! Map) continue;
        final reason = '${entry['reason'] ?? 'unknown'}';
        final countRaw = entry['count'];
        final count = countRaw is int ? countRaw : int.tryParse('$countRaw') ?? 0;
        totals[reason] = (totals[reason] ?? 0) + count;
      }
    }
    final list = totals.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        if (byCount != 0) return byCount;
        return a.key.compareTo(b.key);
      });
    return list;
  }

  @override
  State<SysFallbackDiagCard> createState() => _SysFallbackDiagCardState();
}

class _SysFallbackDiagCardState extends State<SysFallbackDiagCard> {
  late Map<String, dynamic> _snapshot;

  @override
  void initState() {
    super.initState();
    _snapshot = SysFallbackDiagCard.buildSanitizedSnapshot(widget.syscalls);
  }

  @override
  void didUpdateWidget(covariant SysFallbackDiagCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.syscalls != widget.syscalls) {
      _snapshot = SysFallbackDiagCard.buildSanitizedSnapshot(widget.syscalls);
    }
  }

  void _refresh() {
    setState(() {
      _snapshot = SysFallbackDiagCard.buildSanitizedSnapshot(widget.syscalls);
    });
  }

  Future<void> _copyJson() async {
    final text = jsonEncode(_snapshot);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('폴백 진단 JSON을 클립보드에 복사했습니다.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _reset() {
    widget.syscalls.resetSysBdmFallbackDiagnostics();
    setState(() {
      _snapshot = SysFallbackDiagCard.buildSanitizedSnapshot(widget.syscalls);
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('폴백 진단 기록을 초기화했습니다.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = _snapshot['total'];
    final dropped = _snapshot['dropped'];
    final totalCount = total is int ? total : 0;
    final droppedCount = dropped is int ? dropped : 0;
    final rowsRaw = _snapshot['rows'];
    final rows = rowsRaw is List ? rowsRaw : const <dynamic>[];
    final totals = SysFallbackDiagCard.reasonTotals(_snapshot);
    final isEmpty = rows.isEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Column(
        key: const Key('sys_fallback_diag_card'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.monitor_heart_outlined,
                size: 17,
                color: BodockColors.cyan,
              ),
              const SizedBox(width: 7),
              const Expanded(
                child: Text(
                  '시스템 모듈 폴백 진단',
                  key: Key('sys_fallback_diag_title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: BodockColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '총 $totalCount건 · 누락 $droppedCount건',
                key: const Key('sys_fallback_diag_counts'),
                style: const TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            '응답 본문·토큰·이메일은 기록·복사하지 않습니다.',
            style: TextStyle(
              color: Color(0xFF94A3B8),
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 8),
          if (isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: Text(
                SysFallbackDiagCard.emptyLabel,
                key: Key('sys_fallback_diag_empty'),
                style: TextStyle(
                  color: BodockColors.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else ...[
            // reason 별 카운트 표
            Container(
              key: const Key('sys_fallback_diag_reason_table'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Row(
                    children: [
                      Expanded(
                        child: Text(
                          '사유 (reason)',
                          style: TextStyle(
                            color: Color(0xFF94A3B8),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      SizedBox(width: 8),
                      Text(
                        '건수',
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  for (final entry in totals)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        key: Key('sys_fallback_diag_reason_${entry.key}'),
                        children: [
                          Expanded(
                            child: Text(
                              entry.key,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: BodockColors.textPrimary,
                                fontSize: 12,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${entry.value}건',
                            style: const TextStyle(
                              color: BodockColors.cyan,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            // 상세 행 (moduleId · method — reason ×count)
            for (final row in rows)
              if (row is Map)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    '${row['moduleId']} · ${row['method']} — ${row['reason']} ×${row['count']}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFFCBD5E1),
                      fontSize: 11.5,
                    ),
                  ),
                ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                key: const Key('sys_fallback_diag_refresh'),
                onPressed: _refresh,
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: const Text('새로고침'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kMinTouchTarget),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  foregroundColor: BodockColors.cyan,
                  side: BorderSide(
                    color: BodockColors.cyan.withValues(alpha: 0.45),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('sys_fallback_diag_copy_json'),
                onPressed: _copyJson,
                icon: const Icon(Icons.copy_rounded, size: 15),
                label: const Text('JSON 복사'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kMinTouchTarget),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  foregroundColor: BodockColors.textPrimary,
                  side: BorderSide(
                    color: Colors.white.withValues(alpha: 0.22),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('sys_fallback_diag_reset'),
                onPressed: _reset,
                icon: const Icon(Icons.restart_alt_rounded, size: 15),
                label: const Text('초기화'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kMinTouchTarget),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  foregroundColor: const Color(0xFFF59E0B),
                  side: BorderSide(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
