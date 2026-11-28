import 'package:flutter_test/flutter_test.dart';
import 'package:markdeck/core/ids.dart';
import 'package:markdeck/core/tags.dart';
import 'package:markdeck/core/urls.dart';

void main() {
  group('tags core helpers', () {
    test('tagsFromJson round-trips through tagsToJson', () {
      final tags = ['work', '文档 2'];
      expect(tagsFromJson(tagsToJson(tags)), tags);
    });

    test('tagsFromJson tolerates corrupted column', () {
      expect(tagsFromJson('not json'), const <String>[]);
      expect(tagsFromJson(''), const <String>[]);
    });

    test('normalizeTag parity with server normalizeTag', () {
      expect(normalizeTag('  Foo   Bar  '), 'foo bar');
      expect(normalizeTag('A\t\nB'), 'a b');
      expect(normalizeTag('  '), '');
    });

    test('parseTagInput dedupes after normalization, keeps first order', () {
      expect(parseTagInput('Work, work,  WORK , 文档'), ['work', '文档']);
      expect(parseTagInput(' ,, '), const <String>[]);
    });

    test('mergeTags unions without duplicates (web batch-tag semantics)', () {
      expect(mergeTags(['a', 'b'], ['b', 'c']), ['a', 'b', 'c']);
      expect(mergeTags(const [], ['x']), ['x']);
      expect(mergeTags(['keep'], const []), ['keep']);
    });
  });

  group('urls core helpers', () {
    test('urlHost extracts host', () {
      expect(urlHost('https://doc1.example/path'), 'doc1.example');
      expect(urlHost('http://10.0.2.2:8991'), '10.0.2.2');
    });

    test('urlHost returns null for empty/unparseable', () {
      expect(urlHost(null), isNull);
      expect(urlHost(''), isNull);
      expect(urlHost('not a url'), isNull);
    });
  });

  group('ids core helpers', () {
    test('mintLocalId is unique across rapid successive calls', () {
      final ids = {for (var i = 0; i < 1000; i++) mintLocalId()};
      expect(ids.length, 1000);
    });

    test('mintLocalId shape: base36 clock + suffix', () {
      final id = mintLocalId();
      expect(id, matches(RegExp(r'^[0-9a-z]+-[0-9a-z]+$')));
    });
  });
}
