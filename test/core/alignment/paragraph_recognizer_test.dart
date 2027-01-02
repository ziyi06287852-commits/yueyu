import 'package:test/test.dart';
import 'package:yueyu/core/alignment/paragraph_recognizer.dart';
import 'package:yueyu/core/models/document.dart';

Chapter _chapter(List<Paragraph> paragraphs) {
  return Chapter(id: 'c1', title: 'Chapter 1', paragraphs: paragraphs);
}

void main() {
  test('合并没有段末标点的 TXT 硬折行，并保留原始 ID 映射', () {
    final recognized = recognizeChapterParagraphs(
      _chapter(const [
        Paragraph(id: 'p0', text: 'The harbor opened in 2024. Forty-two ships'),
        Paragraph(id: 'p1', text: 'waited outside the bay.'),
        Paragraph(id: 'p2', text: 'A signal lamp blinked three times.'),
      ]),
    );

    expect(recognized.paragraphs, hasLength(2));
    expect(
      recognized.paragraphs[0].text,
      'The harbor opened in 2024. Forty-two ships waited outside the bay.',
    );
    expect(recognized.paragraphs[0].sourceParagraphIds, ['p0', 'p1']);
    expect(recognized.paragraphs[0].id, 'c1/r0');
    expect(recognized.paragraphs[1].sourceParagraphIds, ['p2']);
    expect(recognized.originalIdsFor(['c1/r0', 'c1/r1']), ['p0', 'p1', 'p2']);
  });

  test('段末标点、对话起头、标题和列表项保持真正的段落边界', () {
    final recognized = recognizeChapterParagraphs(
      _chapter(const [
        Paragraph(id: 'p0', text: 'He stopped.'),
        Paragraph(id: 'p1', text: '"Who is there?"'),
        Paragraph(id: 'p2', text: 'Chapter 2 The Gate'),
        Paragraph(id: 'p3', text: '1. Count the ships'),
        Paragraph(id: 'p4', text: 'The gate stayed closed'),
      ]),
    );

    expect(recognized.paragraphs.map((item) => item.sourceParagraphIds), [
      ['p0'],
      ['p1'],
      ['p2'],
      ['p3'],
      ['p4'],
    ]);
  });

  test('中文硬折行在没有句号时合并，有句号时切开', () {
    final recognized = recognizeChapterParagraphs(
      _chapter(const [
        Paragraph(id: 'z0', text: '港口在湾口慢慢打开'),
        Paragraph(id: 'z1', text: '四十艘船在外面等候。'),
        Paragraph(id: 'z2', text: '信号灯闪了三次。'),
      ]),
    );

    expect(recognized.paragraphs, hasLength(2));
    expect(recognized.paragraphs[0].text, '港口在湾口慢慢打开四十艘船在外面等候。');
    expect(recognized.paragraphs[0].sourceParagraphIds, ['z0', 'z1']);
    expect(recognized.paragraphs[1].text, '信号灯闪了三次。');
  });

  test('图片段落不会和正文焊在一起', () {
    final recognized = recognizeChapterParagraphs(
      _chapter(const [
        Paragraph(id: 'p0', text: 'Look at the map'),
        Paragraph(
          id: 'p1',
          text: '[图片]',
          image: ParagraphImage(href: 'images/map.png'),
        ),
        Paragraph(id: 'p2', text: 'Then continue.'),
      ]),
    );

    expect(recognized.paragraphs, hasLength(3));
    expect(recognized.paragraphs[1].isImage, isTrue);
  });
}
