import 'package:test/test.dart';
import 'package:yueyu/core/core.dart';
import 'package:yueyu/features/reader/chapter_pairing.dart';

void main() {
  BookDocument illustratedBook({
    required String title,
    required String language,
    required List<String> chapter1,
    required List<String> chapter2,
    required String image1,
    required String image2,
  }) {
    Paragraph paragraph(String id, String text, {String? href, String? alt}) {
      return Paragraph(
        id: id,
        text: text,
        image: href == null ? null : ParagraphImage(href: href, alt: alt),
      );
    }

    return BookDocument(
      title: title,
      language: language,
      sourceFormat: SourceFormat.epub,
      chapters: [
        Chapter(
          id: 'c0',
          title: chapter1[0],
          paragraphs: [
            paragraph('p0', chapter1[1]),
            paragraph('p1', '[图片]', href: image1, alt: chapter1[2]),
            paragraph('p2', chapter1[3]),
          ],
        ),
        Chapter(
          id: 'c1',
          title: chapter2[0],
          paragraphs: [
            paragraph('p0', chapter2[1]),
            if (chapter2.length > 4) paragraph('p1', chapter2[4]),
            paragraph(
              chapter2.length > 4 ? 'p2' : 'p1',
              '[图片]',
              href: image2,
              alt: chapter2[2],
            ),
            paragraph(chapter2.length > 4 ? 'p3' : 'p2', chapter2[3]),
          ],
        ),
      ],
    );
  }

  test('qualifyDocumentIds 改写重复段落 ID 时保留图片字段', () {
    final document = illustratedBook(
      title: 'English',
      language: 'en',
      chapter1: [
        'Chapter 1 Harbor',
        'The harbor opened in 2024.',
        'harbor map',
        'A signal lamp blinked three times.',
      ],
      chapter2: [
        'Chapter 2 Notes',
        'We counted 28 birds at the lake.',
        'field notes',
        'A second group arrived after lunch at 14:00.',
      ],
      image1: 'images/harbor.png',
      image2: 'images/notes.png',
    );

    final qualified = qualifyDocumentIds(document);
    expect(qualified.chapters[0].paragraphs[1].id, 'c0/p1');
    expect(
      qualified.chapters[0].paragraphs[1].image?.href,
      'images/harbor.png',
    );
    expect(qualified.chapters[0].paragraphs[1].image?.alt, 'harbor map');
    expect(qualified.chapters[1].paragraphs[1].id, 'c1/p1');
    expect(qualified.chapters[1].paragraphs[1].image?.href, 'images/notes.png');
    expect(qualified.chapters[1].paragraphs[1].isImage, isTrue);
  });

  test('多章双语对齐后图片仍挂在对应段落上，额外段落保持未配对', () {
    final source = illustratedBook(
      title: 'English',
      language: 'en',
      chapter1: [
        'Chapter 1 Harbor',
        'The harbor opened in 2024. Forty-two ships waited outside the bay.',
        'harbor map',
        'A signal lamp blinked three times. Then the gate swung open.',
      ],
      chapter2: [
        'Chapter 2 Notes',
        'We counted 28 birds at the lake.',
        'field notes',
        'A second group arrived after lunch at 14:00.',
        'This extra English line was inserted by the editor and has no Chinese counterpart.',
      ],
      image1: 'images/harbor.png',
      image2: 'images/notes.png',
    );
    final target = illustratedBook(
      title: '中文',
      language: 'zh-Hans',
      chapter1: [
        '第一章 港湾',
        '2024年，港口开放。四十二艘船在湾外等候。',
        '港口地图',
        '信号灯闪了三次。接着，闸门打开了。',
      ],
      chapter2: ['第二章 笔记', '我们在湖边数到28只鸟。', '田野笔记', '第二组在14:00午饭后到达。'],
      image1: 'images/harbor-zh.png',
      image2: 'images/notes-zh.png',
    );

    final reading = alignBilingualDocuments(source: source, target: target);
    expect(reading.errorCode, isNull);

    final chapter1 = reading.pairsForSourceChapter(0);
    expect(
      chapter1.any(
        (pair) =>
            pair.sourceParagraphs.any(
              (paragraph) => paragraph.image?.href == 'images/harbor.png',
            ) &&
            pair.targetParagraphs.any(
              (paragraph) => paragraph.image?.href == 'images/harbor-zh.png',
            ),
      ),
      isTrue,
    );

    final chapter2 = reading.pairsForSourceChapter(1);
    expect(chapter2.any((pair) => pair.unpaired), isTrue);
    expect(
      chapter2.any(
        (pair) =>
            pair.unpaired &&
            (pair.source ?? '').contains('extra English line') &&
            pair.target == null,
      ),
      isTrue,
    );
    expect(
      chapter2.any(
        (pair) =>
            pair.sourceParagraphs.any(
              (paragraph) => paragraph.image?.href == 'images/notes.png',
            ) &&
            pair.targetParagraphs.any(
              (paragraph) => paragraph.image?.href == 'images/notes-zh.png',
            ),
      ),
      isTrue,
    );
    expect(
      chapter2.any(
        (pair) =>
            (pair.source ?? '').contains('14:00') &&
            (pair.target ?? '').contains('14:00') &&
            pair.unpaired == false,
      ),
      isTrue,
    );
  });
}
