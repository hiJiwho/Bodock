import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:bodock_kernel/src/ui/bodock_integrated_module_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControlledRoomNoticeSyscalls extends BodockSyscalls {
  final List<Completer<dynamic>> roomNoticeGets = <Completer<dynamic>>[];
  String? lastRoomNoticeKey;

  @override
  Future<dynamic> kvGet(String namespace, String key) {
    if (namespace == 'sys-school' && key.contains('room_notices')) {
      lastRoomNoticeKey = key;
      final c = Completer<dynamic>();
      roomNoticeGets.add(c);
      return c.future;
    }
    return Future<dynamic>.value(null);
  }
}

void main() {
  testWidgets(
    'BodockIntegratedModuleView ignores stale out-of-order room notice KV load',
    (tester) async {
      final syscalls = _ControlledRoomNoticeSyscalls();
      final manager = BodockModuleManager(syscalls: syscalls);
      addTearDown(manager.dispose);

      const module = BodockModuleManifest(
        id: 'teacher-hub',
        name: '교사 허브',
        version: '1.0.0',
        description: '교사 허브',
        icon: 'dashboard',
        category: 'class',
        layer: BodockLayer.firstmod,
        entry: '',
        tier: BodockTier.first,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1100,
              height: 800,
              child: BodockIntegratedModuleView(
                manager: manager,
                module: module,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(syscalls.roomNoticeGets.length, greaterThanOrEqualTo(1));
      final firstGet = syscalls.roomNoticeGets.first;
      final kvKey = syscalls.lastRoomNoticeKey!;

      // Trigger a second room-notice KV reload before the first finishes.
      syscalls.notifyKvExternalChange('sys-school', kvKey);
      await tester.pump();
      expect(syscalls.roomNoticeGets.length, greaterThanOrEqualTo(2));
      final latestGet = syscalls.roomNoticeGets.last;

      // Newer load completes first with 2 notices.
      latestGet.complete([
        const BodockRoomNotice(
          id: 'n-new-1',
          title: '최신 공지 1',
          content: '내용 1',
          createdAt: '2026-12-23T12:00:00.000Z',
        ).toJson(),
        const BodockRoomNotice(
          id: 'n-new-2',
          title: '최신 공지 2',
          content: '내용 2',
          createdAt: '2026-12-23T12:01:00.000Z',
        ).toJson(),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.widget<Text>(find.byKey(const Key('bodock_teacher_stat_notices'))).data,
        '2건',
      );

      // Older load completes late with empty/stale notice list — must be ignored.
      firstGet.complete(<dynamic>[]);
      await tester.pump();

      expect(
        tester.widget<Text>(find.byKey(const Key('bodock_teacher_stat_notices'))).data,
        '2건',
      );
    },
  );
}
