import 'package:flutter_test/flutter_test.dart';
import 'package:saber/data/editor/editor_exporter.dart';

void main() {
  group('parsePageRange (saber-notes/saber#1852):', () {
    test('empty and "all" mean all pages', () {
      expect(EditorExporter.parsePageRange('', 10), isNull);
      expect(EditorExporter.parsePageRange('   ', 10), isNull);
      expect(EditorExporter.parsePageRange('all', 10), isNull);
      expect(EditorExporter.parsePageRange('ALL', 10), isNull);
    });

    test('single pages', () {
      expect(EditorExporter.parsePageRange('1', 10), [0]);
      expect(EditorExporter.parsePageRange(' 10 ', 10), [9]);
    });

    test('ranges and lists', () {
      expect(EditorExporter.parsePageRange('1-3', 10), [0, 1, 2]);
      expect(EditorExporter.parsePageRange('1-3,5', 10), [0, 1, 2, 4]);
      expect(EditorExporter.parsePageRange('1, 4-6, 7-9', 10), [
        0,
        3,
        4,
        5,
        6,
        7,
        8,
      ]);
    });

    test('order is preserved and duplicates removed', () {
      expect(EditorExporter.parsePageRange('5,1', 10), [4, 0]);
      expect(EditorExporter.parsePageRange('1,1,2-3,2', 10), [0, 1, 2]);
    });

    test('reversed ranges are normalized', () {
      expect(EditorExporter.parsePageRange('3-1', 10), [0, 1, 2]);
    });

    test('out-of-range pages are skipped', () {
      expect(EditorExporter.parsePageRange('0, 11, 2', 10), [1]);
    });

    test('malformed tokens are ignored', () {
      expect(EditorExporter.parsePageRange('abc', 10), isEmpty);
      expect(EditorExporter.parsePageRange('2-abc, 3', 10), [2]);
    });

    test('semicolons and spaces separate tokens', () {
      expect(EditorExporter.parsePageRange('1;2 3', 10), [0, 1, 2]);
    });

    test('spaces around hyphens are allowed', () {
      expect(EditorExporter.parsePageRange('1 - 3', 10), [0, 1, 2]);
      expect(EditorExporter.parsePageRange('1 - 3, 5', 10), [0, 1, 2, 4]);
    });

    test('huge ranges are clamped to the page count', () {
      expect(EditorExporter.parsePageRange('1-999999999', 10), [
        0,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
        9,
      ]);
    });

    test('nothing valid yields an empty list', () {
      expect(EditorExporter.parsePageRange('0, 99', 10), isEmpty);
    });
  });
}
