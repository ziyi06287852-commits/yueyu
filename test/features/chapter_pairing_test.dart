import 'package:test/test.dart';
import 'package:yueyu/core/core.dart';
import 'package:yueyu/features/reader/chapter_pairing.dart';

Chapter _chapter(String id, List<String> texts) {
  return Chapter(
    id: id,
    title: '章节 $id',
    paragraphs: [
      for (var index = 0; index < texts.length; index++)
        Paragraph(id: 'p$index', text: texts[index]),
    ],
  );
}

void main() {
  group('pairChapterParagraphs（外壳阶段临时顺序配对）', () {
    test('两边段数相同，按顺序一一配对', () {
      final pairs = pairChapterParagraphs(
        _chapter('a', ['Hello', 'World']),
        _chapter('b', ['你好', '世界']),
      );

      expect(pairs, hasLength(2));
      expect(pairs[0].source, 'Hello');
      expect(pairs[0].target, '你好');
      expect(pairs[1].source, 'World');
      expect(pairs[1].target, '世界');
    });

    test('段数不同时，多出的一侧为 null，不丢段', () {
      final pairs = pairChapterParagraphs(
        _chapter('a', ['One', 'Two', 'Three']),
        _chapter('b', ['一']),
      );

      expect(pairs, hasLength(3));
      expect(pairs[0].target, '一');
      expect(pairs[1].target, isNull);
      expect(pairs[1].source, 'Two');
      expect(pairs[2].source, 'Three');
    });

    test('译文缺章节时，所有段只有原文', () {
      final pairs = pairChapterParagraphs(_chapter('a', ['A', 'B']), null);

      expect(pairs, hasLength(2));
      expect(pairs.every((pair) => pair.target == null), isTrue);
      expect(pairs.map((pair) => pair.source), ['A', 'B']);
    });

    test('两侧都为空时返回空列表', () {
      expect(
        pairChapterParagraphs(_chapter('a', const []), _chapter('b', const [])),
        isEmpty,
      );
    });
  });
}
