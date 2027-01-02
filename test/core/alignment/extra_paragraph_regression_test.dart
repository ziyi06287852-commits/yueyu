import 'package:test/test.dart';
import 'package:yueyu/features/reader/chapter_pairing.dart';

import 'support.dart';

void main() {
  test('英文中间多一行时，多出的段落标为 source_only，后续段落不错位', () {
    final source = book(
      title: 'English',
      language: 'en',
      chapters: [
        chapter('c1', 'Chapter 1: Notes', [
          para('e1', 'We counted 28 birds at the lake.'),
          para(
            'e2',
            'This extra English line was inserted by the editor and has no Chinese counterpart.',
          ),
          para('e3', 'A second group arrived after lunch at 14:00.'),
        ]),
      ],
    );
    final target = book(
      title: '中文',
      language: 'zh-Hans',
      chapters: [
        chapter('t1', '第一章 笔记', [
          para('z1', '我们在湖边数到28只鸟。'),
          para('z2', '第二组在14:00午饭后到达。'),
        ]),
      ],
    );

    final result = alignOk(source: source, target: target);
    final blocks = result.scopes.single.blocks;
    expect(blocks[0].sourceParagraphIds, ['e1']);
    expect(blocks[0].targetParagraphIds, ['z1']);
    expect(blocks[1].kind, 'source_only');
    expect(blocks[1].sourceParagraphIds, ['e2']);
    expect(blocks[1].targetParagraphIds, isEmpty);
    expect(blocks[2].sourceParagraphIds, ['e3']);
    expect(blocks[2].targetParagraphIds, ['z2']);
    expect(result.status, 'partial');
    expect(result.warnings, contains('UNPAIRED_PARAGRAPHS'));
  });

  test('英文开头多一行时，后续段落仍按证据配对而不是整体错一位', () {
    final source = book(
      title: 'English',
      chapters: [
        chapter('c1', 'Chapter 2: Harbor', [
          para(
            'e0',
            'Translator note: this preface line exists only in the English file.',
          ),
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
    );
    final target = book(
      title: '中文',
      chapters: [
        chapter('t1', '第二章 港湾', [
          para('z1', '2024年，港口开放。四十二艘船在湾外等候。'),
          para('z2', '信号灯闪了三次。接着，闸门打开了。'),
        ]),
      ],
    );

    final reading = alignBilingualDocuments(source: source, target: target);
    expect(reading.errorCode, isNull);
    final pairs = reading.pairsForSourceChapter(0);
    expect(pairs, hasLength(3));
    expect(pairs[0].unpaired, isTrue);
    expect(pairs[0].source, contains('Translator note'));
    expect(pairs[0].target, isNull);
    expect(pairs[1].source, contains('harbor opened'));
    expect(pairs[1].target, contains('港口开放'));
    expect(pairs[1].unpaired, isFalse);
    expect(pairs[2].source, contains('signal lamp'));
    expect(pairs[2].target, contains('信号灯'));
  });

  test('导入 TXT 常见的按章重复段落 ID 仍能对齐，不返回 DUPLICATE_ID', () {
    final source = book(
      title: 'English',
      chapters: [
        chapter('c0', 'Chapter 1', [
          para(
            'p0',
            'The harbor opened in 2024. Forty-two ships waited outside the bay.',
          ),
        ]),
        chapter('c1', 'Chapter 2', [
          para(
            'p0',
            'A signal lamp blinked three times. Then the gate swung open.',
          ),
        ]),
      ],
    );
    final target = book(
      title: '中文',
      chapters: [
        chapter('c0', '第一章', [para('p0', '2024年，港口开放。四十二艘船在湾外等候。')]),
        chapter('c1', '第二章', [para('p0', '信号灯闪了三次。接着，闸门打开了。')]),
      ],
    );

    final reading = alignBilingualDocuments(source: source, target: target);
    expect(reading.errorCode, isNull);
    expect(reading.result!.status, 'aligned');
    expect(reading.pairsForSourceChapter(0).single.target, contains('港口开放'));
    expect(reading.pairsForSourceChapter(1).single.target, contains('信号灯'));
  });

  test('TXT 无语言元数据时，仍能按正文识别中英并完成对齐', () {
    final source = book(
      title: 'English Book',
      chapters: [
        chapter('c1', 'Chapter 1: The Harbor', [
          para(
            'e1',
            'The harbor opened in 2024. Forty-two ships waited outside the bay.',
          ),
        ]),
      ],
    );
    final target = book(
      title: '中文书',
      chapters: [
        chapter('t1', '第一章 港湾', [para('z1', '2024年，港口开放。四十二艘船在湾外等候。')]),
      ],
    );

    final reading = alignBilingualDocuments(source: source, target: target);
    expect(reading.errorCode, isNull);
    expect(reading.result!.status, 'aligned');
    expect(reading.pairsForSourceChapter(0).single.unpaired, isFalse);
  });
}
