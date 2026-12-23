import 'dart:async';

import 'package:bodock_kernel/bodock_kernel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControlledKvSyscalls extends BodockSyscalls {
  final List<Completer<dynamic>> pendingGets = <Completer<dynamic>>[];

  @override
  Future<dynamic> kvGet(String namespace, String key) {
    final completer = Completer<dynamic>();
    pendingGets.add(completer);
    return completer.future;
  }
}

void main() {
  testWidgets(
    'BodockMemoHomeWidget ignores stale kvGet completion that resolves out of order',
    (tester) async {
      final syscalls = _ControlledKvSyscalls();
      final manager = BodockModuleManager(syscalls: syscalls);
      addTearDown(manager.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 220,
              child: BodockMemoHomeWidget(manager: manager),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(syscalls.pendingGets.length, 1);

      // Trigger a second load before the first one resolves.
      syscalls.notifyKvExternalChange('mod-memo', 'notes_v1');
      await tester.pump();
      expect(syscalls.pendingGets.length, 2);

      // Newer (second) load resolves first with newer memo content.
      syscalls.pendingGets[1].complete([
        {
          'id': 'new-1',
          'title': '최신 메모',
          'body': '새 내용',
          'pinned': false,
          'colorKey': 'amber',
          'updatedAt': '2026-12-23T12:00:00.000Z',
        },
      ]);
      await tester.pump();
      expect(find.textContaining('최신 메모'), findsOneWidget);

      // Older (first) load resolves late with stale memo content — must be ignored.
      syscalls.pendingGets[0].complete([
        {
          'id': 'old-1',
          'title': '오래된 메모',
          'body': '옛 내용',
          'pinned': false,
          'colorKey': 'amber',
          'updatedAt': '2026-12-23T11:00:00.000Z',
        },
      ]);
      await tester.pump();

      expect(find.textContaining('최신 메모'), findsOneWidget);
      expect(find.textContaining('오래된 메모'), findsNothing);
    },
  );
}
