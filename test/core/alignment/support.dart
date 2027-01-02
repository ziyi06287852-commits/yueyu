import 'package:yueyu/core/alignment/alignment.dart';
import 'package:yueyu/core/models/document.dart';

BookDocument book({
  required String title,
  required List<Chapter> chapters,
  String? language,
}) {
  return BookDocument(title: title, language: language, chapters: chapters);
}

Chapter chapter(String id, String title, List<Paragraph> paragraphs) {
  return Chapter(id: id, title: title, paragraphs: paragraphs);
}

Paragraph para(String id, String text) => Paragraph(id: id, text: text);

AlignmentResult alignOk({
  required BookDocument source,
  required BookDocument target,
  String sourceLanguage = 'en',
  String targetLanguage = 'zh-Hans',
  List<ManualLayout> manualLayouts = const [],
}) {
  final outcome = alignDocuments(
    AlignmentRequest(
      source: source,
      target: target,
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
      manualLayouts: manualLayouts,
    ),
  );
  if (outcome.result == null) {
    throw StateError('expected success, got ${outcome.failure?.code}');
  }
  return outcome.result!;
}

void expectCoverage(
  AlignmentResult result,
  BookDocument source,
  BookDocument target,
) {
  for (final scope in result.scopes) {
    final expectedSource = <String>[
      for (final chapterId in scope.sourceChapterIds)
        for (final paragraph in _chapter(source, chapterId).paragraphs)
          if (extractParagraphFeatures(paragraph.text).units > 0) paragraph.id,
    ];
    final expectedTarget = <String>[
      for (final chapterId in scope.targetChapterIds)
        for (final paragraph in _chapter(target, chapterId).paragraphs)
          if (extractParagraphFeatures(paragraph.text).units > 0) paragraph.id,
    ];
    final actualSource = <String>[
      for (final block in scope.blocks) ...block.sourceParagraphIds,
    ];
    final actualTarget = <String>[
      for (final block in scope.blocks) ...block.targetParagraphIds,
    ];
    if (actualSource.join('\u0001') != expectedSource.join('\u0001')) {
      throw StateError(
        'source coverage mismatch in ${scope.mode}: $actualSource vs $expectedSource',
      );
    }
    if (actualTarget.join('\u0001') != expectedTarget.join('\u0001')) {
      throw StateError(
        'target coverage mismatch in ${scope.mode}: $actualTarget vs $expectedTarget',
      );
    }
    for (final block in scope.blocks) {
      if (block.sourceParagraphIds.isEmpty &&
          block.targetParagraphIds.isEmpty) {
        throw StateError('empty block');
      }
    }
  }
}

Chapter _chapter(BookDocument document, String id) {
  return document.chapters.firstWhere((chapter) => chapter.id == id);
}

class VectorFixture {
  const VectorFixture({required this.source, required this.target});

  final BookDocument source;
  final BookDocument target;
}

VectorFixture v1() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', 'Chapter 1: The Harbor', [
        para(
          'e1',
          'The harbor opened in 2024. Forty-two ships waited outside the bay.',
        ),
        para(
          'e2',
          'A signal lamp blinked three times. Then the gate swung open.',
        ),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '第一章 港湾', [
        para('z1', '2024年，港口开放。四十二艘船在湾外等候。'),
        para('z2', '信号灯闪了三次。接着，闸门打开了。'),
      ]),
    ],
  ),
);

VectorFixture v2() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', 'Chapter 12: The Long Night', [
        para(
          'e1',
          'At 03:00 the station lost power, and GitHub showed no new alert.',
        ),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '第十二章 漫漫长夜', [para('z1', '03:00，车站停电，GitHub 没有新的警报。')]),
    ],
  ),
);

VectorFixture v3() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', 'Chapter 5: Field Notes', [
        para('e1', 'We counted 28 birds at the lake.'),
        para(
          'e2',
          'Afterward, the committee appended a very long and deliberately boring appendix listing every minor correction, footnote, and unresolved objection.',
        ),
        para('e3', 'A second group arrived after lunch at 14:00.'),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '第五章 田野笔记', [
        para('z1', '我们在湖边数到28只鸟。'),
        para('z2', '第二组在14:00午饭后到达。'),
      ]),
    ],
  ),
);

VectorFixture v4() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', 'Chapter 4: The Letter', [
        para('e1', 'A letter arrived at noon. It carried no signature.'),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '第四章 信', [para('z1', '中午，一封信送到。'), para('z2', '信上没有署名。')]),
    ],
  ),
);

VectorFixture v5() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', 'Chapter 5: Rain', [
        para('e1', 'Rain fell all morning.'),
        para('e2', 'The road stayed empty.'),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '第五章 雨', [para('z1', '整个上午都在下雨。路上始终空无一人。')]),
    ],
  ),
);

VectorFixture v6() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', 'Chapter 6: Dawn', [
        para('e1', 'Dawn came. Birds sang.'),
        para('e2', 'The bell in the old tower rang only once at noon.'),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '第六章 晨光', [para('z1', '晨光照塔。钟响一声。')]),
    ],
  ),
);

VectorFixture v7() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', 'Chapter 1: Tides', [
        para('e1', 'The tide chart lists 14 stations along the coast.'),
      ]),
      chapter('c2', 'Chapter 2: Signals', [
        para('e2', 'GitHub hosts the Flutter client for the reader.'),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '潮汐与信号', [
        para('z1', '潮汐表列出了沿海14个观测站。'),
        para('z2', 'GitHub 上托管着这款阅读器的 Flutter 客户端。'),
      ]),
    ],
  ),
);

VectorFixture v8() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', '', [
        para(
          'e1',
          'The observatory kept a careful record of every visitor who climbed the hill after sunset.',
        ),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '', [para('z1', '山丘。')]),
    ],
  ),
);

VectorFixture v9() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', 'Chapter 9: The Bridge', [
        para('e1', 'The old bridge stood silent. Nobody crossed it.'),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '第九章 桥', [para('z1', '古桥静立。无人经过。')]),
    ],
  ),
);

VectorFixture v10() => VectorFixture(
  source: book(
    title: 'EN',
    chapters: [
      chapter('c1', 'Chapter 3: Notes', [
        para(
          'e1',
          'A second very long memorandum described every minor correction and unresolved objection in detail.',
        ),
        para('e2', 'The committee appended a very long appendix.'),
      ]),
    ],
  ),
  target: book(
    title: 'ZH',
    chapters: [
      chapter('t1', '第四章 短札', [para('z1', '短。')]),
    ],
  ),
);

List<VectorFixture> allVectors() => [
  v1(),
  v2(),
  v3(),
  v4(),
  v5(),
  v6(),
  v7(),
  v8(),
  v9(),
  v10(),
];
