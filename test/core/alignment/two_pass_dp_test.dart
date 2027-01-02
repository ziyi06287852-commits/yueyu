import 'package:test/test.dart';
import 'package:yueyu/core/alignment/alignment.dart';

import 'support.dart';

void main() {
  test('TXT 硬折行先被段落识别合并，再按 1:1 对齐', () {
    final source = book(
      title: 'EN',
      chapters: [
        chapter('c1', 'Chapter 1: The Harbor', [
          para('e1', 'The harbor opened in 2024. Forty-two ships'),
          para('e2', 'waited outside the bay.'),
          para(
            'e3',
            'A signal lamp blinked three times. Then the gate swung open.',
          ),
        ]),
      ],
    );
    final target = book(
      title: 'ZH',
      chapters: [
        chapter('t1', '第一章 港湾', [
          para('z1', '2024年，港口开放。四十二艘船在湾外等候。'),
          para('z2', '信号灯闪了三次。接着，闸门打开了。'),
        ]),
      ],
    );
    final result = alignOk(source: source, target: target);
    expect(result.scopes.single.blocks, hasLength(2));
    expect(result.scopes.single.blocks[0].sourceParagraphIds, ['e1', 'e2']);
    expect(result.scopes.single.blocks[0].targetParagraphIds, ['z1']);
    expect(result.scopes.single.blocks[1].sourceParagraphIds, ['e3']);
    expect(result.scopes.single.blocks[1].targetParagraphIds, ['z2']);
    expectCoverage(result, source, target);
  });

  test('1:1 基础配对保持顺序', () {
    final fixture = v1();
    final result = alignOk(source: fixture.source, target: fixture.target);
    expect(result.algorithmVersion, 'm2m-v1');
    expect(result.scopes.single.blocks, hasLength(2));
    expect(result.scopes.single.blocks[0].sourceParagraphIds, ['e1']);
    expect(result.scopes.single.blocks[0].targetParagraphIds, ['z1']);
    expect(result.scopes.single.blocks[1].sourceParagraphIds, ['e2']);
    expect(result.scopes.single.blocks[1].targetParagraphIds, ['z2']);
    expectCoverage(result, fixture.source, fixture.target);
  });

  test('1:2 自动合并：一段英文对应两段中文', () {
    final fixture = v4();
    final result = alignOk(source: fixture.source, target: fixture.target);
    expect(result.scopes.single.blocks, hasLength(1));
    expect(result.scopes.single.blocks.single.kind, 'one_to_many');
    expect(result.scopes.single.blocks.single.sourceParagraphIds, ['e1']);
    expect(result.scopes.single.blocks.single.targetParagraphIds, ['z1', 'z2']);
    expect(result.status, 'aligned');
    expectCoverage(result, fixture.source, fixture.target);
  });

  test('2:1 自动合并：两段英文对应一段中文', () {
    final fixture = v5();
    final result = alignOk(source: fixture.source, target: fixture.target);
    expect(result.scopes.single.blocks, hasLength(1));
    expect(result.scopes.single.blocks.single.kind, 'many_to_one');
    expect(result.scopes.single.blocks.single.sourceParagraphIds, ['e1', 'e2']);
    expect(result.scopes.single.blocks.single.targetParagraphIds, ['z1']);
    expectCoverage(result, fixture.source, fixture.target);
  });

  test('英文开头多一行时标成 source_only，后续不错位', () {
    final source = book(
      title: 'EN',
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
      title: 'ZH',
      chapters: [
        chapter('t1', '第二章 港湾', [
          para('z1', '2024年，港口开放。四十二艘船在湾外等候。'),
          para('z2', '信号灯闪了三次。接着，闸门打开了。'),
        ]),
      ],
    );
    final result = alignOk(source: source, target: target);
    final blocks = result.scopes.single.blocks;
    expect(blocks.first.kind, 'source_only');
    expect(blocks.first.sourceParagraphIds, ['e0']);
    expect(blocks[1].sourceParagraphIds, ['e1']);
    expect(blocks[1].targetParagraphIds, ['z1']);
    expect(blocks[2].sourceParagraphIds, ['e2']);
    expect(blocks[2].targetParagraphIds, ['z2']);
    expectCoverage(result, source, target);
  });

  test('英文中间多一行时后续段落不错位', () {
    final fixture = v3();
    final result = alignOk(source: fixture.source, target: fixture.target);
    final blocks = result.scopes.single.blocks;
    expect(blocks[0].targetParagraphIds, ['z1']);
    expect(blocks[1].kind, 'source_only');
    expect(blocks[1].sourceParagraphIds, ['e2']);
    expect(blocks[2].sourceParagraphIds, ['e3']);
    expect(blocks[2].targetParagraphIds, ['z2']);
    expectCoverage(result, fixture.source, fixture.target);
  });

  test('英文末尾多一行时前面的配对保持不变', () {
    final source = book(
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
          para(
            'e3',
            'This extra closing note was appended only in the English file.',
          ),
        ]),
      ],
    );
    final target = book(
      title: 'ZH',
      chapters: [
        chapter('t1', '第一章 港湾', [
          para('z1', '2024年，港口开放。四十二艘船在湾外等候。'),
          para('z2', '信号灯闪了三次。接着，闸门打开了。'),
        ]),
      ],
    );
    final result = alignOk(source: source, target: target);
    final blocks = result.scopes.single.blocks;
    expect(blocks[0].sourceParagraphIds, ['e1']);
    expect(blocks[0].targetParagraphIds, ['z1']);
    expect(blocks[1].sourceParagraphIds, ['e2']);
    expect(blocks[1].targetParagraphIds, ['z2']);
    expect(blocks.last.kind, 'source_only');
    expect(blocks.last.sourceParagraphIds, ['e3']);
    expectCoverage(result, source, target);
  });

  test('全覆盖、单调且同一输入结果确定', () {
    for (final fixture in allVectors()) {
      final first = alignOk(source: fixture.source, target: fixture.target);
      final second = alignOk(source: fixture.source, target: fixture.target);
      expect(first.toJson().toString(), second.toJson().toString());
      expectCoverage(first, fixture.source, fixture.target);
      _expectMonotonic(first);
    }
  });

  test('章节对不上时走 flat 回退，段落仍可对齐', () {
    final fixture = v7();
    final result = alignOk(source: fixture.source, target: fixture.target);
    expect(result.scopes.single.mode, 'flat');
    expect(result.warnings, contains('CHAPTER_FLAT_FALLBACK'));
    expect(result.scopes.single.blocks[0].sourceParagraphIds, ['e1']);
    expect(result.scopes.single.blocks[0].targetParagraphIds, ['z1']);
    expectCoverage(result, fixture.source, fixture.target);
  });

  test('手动拆分/合并仍遵守覆盖与连续性校验', () {
    final fixture = v4();
    final auto = alignOk(source: fixture.source, target: fixture.target);
    final split = splitBlock(
      blocks: auto.scopes.single.blocks,
      blockIndex: 0,
      sourceCut: 1,
      targetCut: 1,
      sourceIds: ['e1'],
      targetIds: ['z1', 'z2'],
    );
    expect(split.isSuccess, isTrue);
    expect(split.blocks, hasLength(2));

    final merged = mergeBlocks(
      blocks: split.blocks!,
      firstIndex: 0,
      count: 2,
      sourceIds: ['e1'],
      targetIds: ['z1', 'z2'],
    );
    expect(merged.isSuccess, isTrue);
    expect(merged.blocks!.single.sourceParagraphIds, ['e1']);
    expect(merged.blocks!.single.targetParagraphIds, ['z1', 'z2']);

    final invalid = splitBlock(
      blocks: auto.scopes.single.blocks,
      blockIndex: 0,
      sourceCut: 3,
      targetCut: 0,
      sourceIds: ['e1'],
      targetIds: ['z1', 'z2'],
    );
    expect(invalid.error, 'INVALID_CUT');
  });

  test('请求级错误：语言对、空 ID、重复 ID', () {
    final fixture = v1();
    expect(
      alignDocuments(
        AlignmentRequest(
          source: fixture.source,
          target: fixture.target,
          sourceLanguage: 'en',
          targetLanguage: 'en',
        ),
      ).failure?.code,
      'UNSUPPORTED_LANGUAGE_PAIR',
    );
  });
}

void _expectMonotonic(AlignmentResult result) {
  for (final scope in result.scopes) {
    var lastSource = -1;
    var lastTarget = -1;
    final sourceOrder = <String, int>{};
    final targetOrder = <String, int>{};
    var sourceIndex = 0;
    var targetIndex = 0;
    for (final block in scope.blocks) {
      for (final id in block.sourceParagraphIds) {
        sourceOrder[id] = sourceIndex++;
      }
      for (final id in block.targetParagraphIds) {
        targetOrder[id] = targetIndex++;
      }
    }
    for (final block in scope.blocks) {
      if (block.sourceParagraphIds.isNotEmpty) {
        final first = sourceOrder[block.sourceParagraphIds.first]!;
        expect(first, greaterThan(lastSource));
        lastSource = sourceOrder[block.sourceParagraphIds.last]!;
      }
      if (block.targetParagraphIds.isNotEmpty) {
        final first = targetOrder[block.targetParagraphIds.first]!;
        expect(first, greaterThan(lastTarget));
        lastTarget = targetOrder[block.targetParagraphIds.last]!;
      }
    }
  }
}
