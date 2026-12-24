import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (File('${dir.path}/hosting/bdm/index.html').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

void main() {
  final repoRoot = _findRepoRoot();
  final bdmHtml =
      File('${repoRoot.path}/hosting/bdm/index.html').readAsStringSync();

  group('hosting/bdm assessment Map & tombstones preservation (BDK-R3-02)', () {
    test('extractList supports both Array and Object/Map data.items', () {
      expect(bdmHtml, contains('function extractList(data)'));
      expect(bdmHtml, contains('Array.isArray(data.items)'));
      expect(bdmHtml, contains("typeof data.items === 'object' ? Object.entries(data.items)"));
    });

    test('saveList serializes assessment items as Map and preserves tombstones', () {
      expect(bdmHtml, contains('function buildItemsMap(list)'));
      expect(bdmHtml, contains('function extractTombstones(data)'));
      expect(bdmHtml, contains('items: buildItemsMap(nextList)'));
      expect(bdmHtml, contains('tombstones: cleanTombstones'));
    });

    test('adding and deleting assessment tasks preserves existing tombstones and records deletion tombstones', () {
      expect(bdmHtml, contains('const curTombstones = extractTombstones(curData);'));
      expect(bdmHtml, contains('await saveList(next, curTombstones);'));
      expect(bdmHtml, contains('nextTombstones[sanitizeTaskKey(removed.id)] = Date.now();'));
      expect(bdmHtml, contains('await saveList(nextList, nextTombstones);'));
    });
  });
}
