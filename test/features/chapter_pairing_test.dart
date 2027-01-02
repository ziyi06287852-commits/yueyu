import 'package:test/test.dart';
import 'package:yueyu/core/core.dart';
import 'package:yueyu/features/reader/chapter_pairing.dart';

Chapter _chapter(String id, String title, List<String> texts) {
  return Chapter(
    id: id,
    title: title,
    paragraphs: [
      for (var index = 0; index < texts.length; index++)
        Paragraph(id: '$id-p$index', text: texts[index]),
    ],
  );
}

void main() {
  group('pairChapterParagraphs（align-v1）', () {
    test('证据足够时按内容配对，而不是只按顺序硬配', () {
      final pairs = pairChapterParagraphs(
        _chapter('c1', 'Chapter 1: The Harbor', [
          'The harbor opened in 2024. Forty-two ships waited outside the bay.',
          'A signal lamp blinked three times. Then the gate swung open.',
        ]),
        _chapter('t1', '第一章 港湾', [
          '2024年，港口开放。四十二艘船在湾外等候。',
          '信号灯闪了三次。接着，闸门打开了。',
        ]),
      );

      expect(pairs, hasLength(2));
      expect(pairs[0].source, contains('harbor opened'));
      expect(pairs[0].target, contains('港口开放'));
      expect(pairs[0].unpaired, isFalse);
      expect(pairs[1].source, contains('signal lamp'));
      expect(pairs[1].target, contains('信号灯'));
    });

    test('英文多出一段时标成未配对，后面的段落不错位', () {
      final pairs = pairChapterParagraphs(
        _chapter('c1', 'Chapter 5: Field Notes', [
          'We counted 28 birds at the lake.',
          'Afterward, the committee appended a very long and deliberately boring appendix listing every minor correction, footnote, and unresolved objection.',
          'A second group arrived after lunch at 14:00.',
        ]),
        _chapter('t1', '第五章 田野笔记', ['我们在湖边数到28只鸟。', '第二组在14:00午饭后到达。']),
      );

      expect(pairs, hasLength(3));
      expect(pairs[0].target, contains('28只鸟'));
      expect(pairs[1].unpaired, isTrue);
      expect(pairs[1].kind, 'source_only');
      expect(pairs[1].target, isNull);
      expect(pairs[2].source, contains('14:00'));
      expect(pairs[2].target, contains('14:00'));
    });

    test('译文缺章节时，所有段只有原文', () {
      final pairs = pairChapterParagraphs(
        _chapter('c1', 'Chapter 1', ['A', 'B']),
        null,
      );

      expect(pairs, hasLength(2));
      expect(pairs.every((pair) => pair.target == null), isTrue);
      expect(pairs.map((pair) => pair.source), ['A', 'B']);
    });

    test('两侧都为空时返回空列表', () {
      expect(
        pairChapterParagraphs(
          _chapter('c1', 'Chapter 1', const []),
          _chapter('t1', '第一章', const []),
        ),
        isEmpty,
      );
    });
  });
}
