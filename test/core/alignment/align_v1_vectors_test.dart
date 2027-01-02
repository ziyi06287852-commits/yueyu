import 'dart:convert';

import 'package:test/test.dart';
import 'package:yueyu/core/alignment/alignment.dart';

import 'support.dart';

void main() {
  test('V1 基础一对一：高/中置信', () {
    final fixture = v1();
    final result = alignOk(source: fixture.source, target: fixture.target);

    expect(result.status, 'aligned');
    expect(result.warnings, isEmpty);
    expect(result.chapterPairs, hasLength(1));
    expect(result.chapterPairs.single.sourceChapterId, 'c1');
    expect(result.chapterPairs.single.targetChapterId, 't1');
    expect(result.chapterPairs.single.origin, 'auto');
    expect(result.chapterPairs.single.score, 90);
    expect(result.chapterPairs.single.confidence, 'high');

    expect(result.scopes, hasLength(1));
    expect(result.scopes.single.mode, 'chapter');
    expect(result.scopes.single.sourceChapterIds, ['c1']);
    expect(result.scopes.single.targetChapterIds, ['t1']);

    final blocks = result.scopes.single.blocks;
    expect(blocks, hasLength(2));
    _expectBlock(
      blocks[0],
      source: ['e1'],
      target: ['z1'],
      kind: 'one_to_one',
      origin: 'auto',
      score: 85,
      confidence: 'high',
    );
    _expectBlock(
      blocks[1],
      source: ['e2'],
      target: ['z2'],
      kind: 'one_to_one',
      origin: 'auto',
      score: 70,
      confidence: 'medium',
    );
    expectCoverage(result, fixture.source, fixture.target);
  });

  test('V2 章节阿拉伯数字 vs 中文数字 + 数字/Latin 双锚点', () {
    final fixture = v2();
    final result = alignOk(source: fixture.source, target: fixture.target);

    expect(result.status, 'aligned');
    expect(result.warnings, isEmpty);
    expect(result.chapterPairs.single.origin, 'auto');
    expect(result.chapterPairs.single.score, 83);
    expect(result.chapterPairs.single.confidence, 'high');
    _expectBlock(
      result.scopes.single.blocks.single,
      source: ['e1'],
      target: ['z1'],
      kind: 'one_to_one',
      origin: 'auto',
      score: 90,
      confidence: 'high',
    );
    expect(extractTitleFeatures('第十二章 漫漫长夜').ordinal, 12);
    expectCoverage(result, fixture.source, fixture.target);
  });

  test('V3 中间多出一段：保持两侧顺序，不硬配', () {
    final fixture = v3();
    final result = alignOk(source: fixture.source, target: fixture.target);

    expect(result.status, 'partial');
    expect(result.warnings, ['UNPAIRED_PARAGRAPHS']);
    expect(result.chapterPairs.single.score, 66);
    expect(result.chapterPairs.single.confidence, 'medium');
    expect(result.chapterPairs.single.origin, 'auto');

    final blocks = result.scopes.single.blocks;
    expect(blocks, hasLength(3));
    _expectBlock(
      blocks[0],
      source: ['e1'],
      target: ['z1'],
      kind: 'one_to_one',
      origin: 'auto',
      score: 85,
      confidence: 'high',
    );
    _expectBlock(
      blocks[1],
      source: ['e2'],
      target: const [],
      kind: 'source_only',
      origin: 'auto',
      score: null,
      confidence: 'none',
    );
    _expectBlock(
      blocks[2],
      source: ['e3'],
      target: ['z2'],
      kind: 'one_to_one',
      origin: 'auto',
      score: 85,
      confidence: 'high',
    );
    expectCoverage(result, fixture.source, fixture.target);
  });

  test('V4 1 段英 ↔ 2 段中：自动不合并，手动合并', () {
    final fixture = v4();
    final auto = alignOk(source: fixture.source, target: fixture.target);

    expect(auto.status, 'no_pairs');
    expect(auto.warnings, ['UNPAIRED_PARAGRAPHS']);
    expect(auto.chapterPairs.single.score, 80);
    expect(auto.chapterPairs.single.confidence, 'high');
    expect(auto.scopes.single.blocks, hasLength(3));
    _expectBlock(
      auto.scopes.single.blocks[0],
      source: ['e1'],
      target: const [],
      kind: 'source_only',
      origin: 'auto',
      score: null,
      confidence: 'none',
    );
    _expectBlock(
      auto.scopes.single.blocks[1],
      source: const [],
      target: ['z1'],
      kind: 'target_only',
      origin: 'auto',
      score: null,
      confidence: 'none',
    );
    _expectBlock(
      auto.scopes.single.blocks[2],
      source: const [],
      target: ['z2'],
      kind: 'target_only',
      origin: 'auto',
      score: null,
      confidence: 'none',
    );

    final merged = mergeBlocks(
      blocks: auto.scopes.single.blocks,
      firstIndex: 0,
      count: 3,
      sourceIds: ['e1'],
      targetIds: ['z1', 'z2'],
    );
    expect(merged.isSuccess, isTrue);
    _expectBlock(
      merged.blocks!.single,
      source: ['e1'],
      target: ['z1', 'z2'],
      kind: 'one_to_many',
      origin: 'manual',
      score: null,
      confidence: 'manual',
    );

    final manual = alignOk(
      source: fixture.source,
      target: fixture.target,
      manualLayouts: [
        ManualLayout(
          scopeKey: auto.scopes.single.key,
          blocks: [
            ManualBlock(
              sourceParagraphIds: merged.blocks!.single.sourceParagraphIds,
              targetParagraphIds: merged.blocks!.single.targetParagraphIds,
            ),
          ],
        ),
      ],
    );
    expect(manual.status, 'aligned');
    expect(manual.warnings, ['MANUAL_OVERRIDE_USED']);
    expectCoverage(manual, fixture.source, fixture.target);
  });

  test('V5 2 段英 ↔ 1 段中：手动合并成 N:1', () {
    final fixture = v5();
    final auto = alignOk(source: fixture.source, target: fixture.target);

    expect(auto.status, 'no_pairs');
    expect(auto.warnings, ['UNPAIRED_PARAGRAPHS']);
    expect(auto.chapterPairs.single.score, 80);
    expect(auto.scopes.single.blocks, hasLength(3));
    expect(auto.scopes.single.blocks.map((block) => block.kind), [
      'source_only',
      'source_only',
      'target_only',
    ]);

    final merged = mergeBlocks(
      blocks: auto.scopes.single.blocks,
      firstIndex: 0,
      count: 3,
      sourceIds: ['e1', 'e2'],
      targetIds: ['z1'],
    );
    expect(merged.isSuccess, isTrue);
    _expectBlock(
      merged.blocks!.single,
      source: ['e1', 'e2'],
      target: ['z1'],
      kind: 'many_to_one',
      origin: 'manual',
      score: null,
      confidence: 'manual',
    );

    final manual = alignOk(
      source: fixture.source,
      target: fixture.target,
      manualLayouts: [
        ManualLayout(
          scopeKey: auto.scopes.single.key,
          blocks: [
            const ManualBlock(
              sourceParagraphIds: ['e1', 'e2'],
              targetParagraphIds: ['z1'],
            ),
          ],
        ),
      ],
    );
    expect(manual.status, 'aligned');
    expect(manual.warnings, ['MANUAL_OVERRIDE_USED']);
  });

  test('V6 先合并再拆分；非法切分后布局保持原样', () {
    final fixture = v6();
    final auto = alignOk(source: fixture.source, target: fixture.target);

    expect(auto.status, 'partial');
    expect(auto.warnings, ['UNPAIRED_PARAGRAPHS']);
    expect(auto.chapterPairs.single.score, 61);
    expect(auto.chapterPairs.single.confidence, 'medium');
    _expectBlock(
      auto.scopes.single.blocks[0],
      source: ['e1'],
      target: ['z1'],
      kind: 'one_to_one',
      origin: 'auto',
      score: 70,
      confidence: 'medium',
    );
    _expectBlock(
      auto.scopes.single.blocks[1],
      source: ['e2'],
      target: const [],
      kind: 'source_only',
      origin: 'auto',
      score: null,
      confidence: 'none',
    );

    final merged = mergeBlocks(
      blocks: auto.scopes.single.blocks,
      firstIndex: 0,
      count: 2,
      sourceIds: ['e1', 'e2'],
      targetIds: ['z1'],
    );
    expect(merged.isSuccess, isTrue);
    _expectBlock(
      merged.blocks!.single,
      source: ['e1', 'e2'],
      target: ['z1'],
      kind: 'many_to_one',
      origin: 'manual',
      score: null,
      confidence: 'manual',
    );

    final split = splitBlock(
      blocks: merged.blocks!,
      blockIndex: 0,
      sourceCut: 1,
      targetCut: 0,
      sourceIds: ['e1', 'e2'],
      targetIds: ['z1'],
    );
    expect(split.isSuccess, isTrue);
    expect(split.blocks, hasLength(2));
    _expectBlock(
      split.blocks![0],
      source: ['e1'],
      target: const [],
      kind: 'source_only',
      origin: 'manual',
      score: null,
      confidence: 'none',
    );
    _expectBlock(
      split.blocks![1],
      source: ['e2'],
      target: ['z1'],
      kind: 'one_to_one',
      origin: 'manual',
      score: null,
      confidence: 'manual',
    );

    final manual = alignOk(
      source: fixture.source,
      target: fixture.target,
      manualLayouts: [
        ManualLayout(
          scopeKey: auto.scopes.single.key,
          blocks: [
            for (final block in split.blocks!)
              ManualBlock(
                sourceParagraphIds: block.sourceParagraphIds,
                targetParagraphIds: block.targetParagraphIds,
              ),
          ],
        ),
      ],
    );
    expect(manual.status, 'partial');
    expect(manual.warnings, ['MANUAL_OVERRIDE_USED', 'UNPAIRED_PARAGRAPHS']);

    final emptySplit = splitBlock(
      blocks: merged.blocks!,
      blockIndex: 0,
      sourceCut: 2,
      targetCut: 1,
      sourceIds: ['e1', 'e2'],
      targetIds: ['z1'],
    );
    expect(emptySplit.error, 'EMPTY_SPLIT_PART');
    expect(emptySplit.blocks, isNull);
    expect(merged.blocks!.single.sourceParagraphIds, ['e1', 'e2']);
    expect(merged.blocks!.single.targetParagraphIds, ['z1']);

    final invalidCut = splitBlock(
      blocks: merged.blocks!,
      blockIndex: 0,
      sourceCut: 3,
      targetCut: 0,
      sourceIds: ['e1', 'e2'],
      targetIds: ['z1'],
    );
    expect(invalidCut.error, 'INVALID_CUT');
  });

  test('V7 章节数对不上：跨章段落对齐', () {
    final fixture = v7();
    final result = alignOk(source: fixture.source, target: fixture.target);

    expect(result.chapterPairs, isEmpty);
    expect(result.status, 'aligned');
    expect(result.warnings, ['CHAPTER_FLAT_FALLBACK', 'NO_CHAPTER_PAIRS']);
    expect(result.scopes, hasLength(1));
    expect(result.scopes.single.mode, 'flat');
    expect(result.scopes.single.sourceChapterIds, ['c1', 'c2']);
    expect(result.scopes.single.targetChapterIds, ['t1']);
    _expectBlock(
      result.scopes.single.blocks[0],
      source: ['e1'],
      target: ['z1'],
      kind: 'one_to_one',
      origin: 'auto',
      score: 85,
      confidence: 'high',
    );
    _expectBlock(
      result.scopes.single.blocks[1],
      source: ['e2'],
      target: ['z2'],
      kind: 'one_to_one',
      origin: 'auto',
      score: 85,
      confidence: 'high',
    );
    expectCoverage(result, fixture.source, fixture.target);
  });

  test('V8 无标题的等量章节：两级顺序退化，均标 low', () {
    final fixture = v8();
    final result = alignOk(source: fixture.source, target: fixture.target);

    expect(result.status, 'aligned');
    expect(result.warnings, [
      'CHAPTER_ORDER_FALLBACK',
      'PARAGRAPH_ORDER_FALLBACK',
    ]);
    expect(result.chapterPairs.single.origin, 'fallback_order');
    expect(result.chapterPairs.single.score, 15);
    expect(result.chapterPairs.single.confidence, 'low');
    expect(result.scopes.single.mode, 'chapter');
    _expectBlock(
      result.scopes.single.blocks.single,
      source: ['e1'],
      target: ['z1'],
      kind: 'one_to_one',
      origin: 'fallback_order',
      score: 30,
      confidence: 'low',
    );
  });

  test('V9 主匹配不够 64，Relaxed 到 60 接住', () {
    final fixture = v9();
    final result = alignOk(source: fixture.source, target: fixture.target);

    expect(result.status, 'aligned');
    expect(result.warnings, ['PARAGRAPH_RELAXED_FALLBACK']);
    expect(result.chapterPairs.single.score, 83);
    expect(result.chapterPairs.single.confidence, 'high');
    _expectBlock(
      result.scopes.single.blocks.single,
      source: ['e1'],
      target: ['z1'],
      kind: 'one_to_one',
      origin: 'fallback_relaxed',
      score: 60,
      confidence: 'low',
    );
  });

  test('V10 章节序号冲突 + 剩余不等长：没有跨边配对', () {
    final fixture = v10();
    final result = alignOk(source: fixture.source, target: fixture.target);

    expect(result.chapterPairs, isEmpty);
    expect(result.status, 'no_pairs');
    expect(result.warnings, [
      'CHAPTER_FLAT_FALLBACK',
      'CHAPTER_ORDINAL_CONFLICT',
      'NO_CHAPTER_PAIRS',
      'UNPAIRED_PARAGRAPHS',
    ]);
    expect(result.scopes.single.mode, 'flat');
    expect(result.scopes.single.blocks, hasLength(3));
    _expectBlock(
      result.scopes.single.blocks[0],
      source: ['e1'],
      target: const [],
      kind: 'source_only',
      origin: 'auto',
      score: null,
      confidence: 'none',
    );
    _expectBlock(
      result.scopes.single.blocks[1],
      source: ['e2'],
      target: const [],
      kind: 'source_only',
      origin: 'auto',
      score: null,
      confidence: 'none',
    );
    _expectBlock(
      result.scopes.single.blocks[2],
      source: const [],
      target: ['z1'],
      kind: 'target_only',
      origin: 'auto',
      score: null,
      confidence: 'none',
    );
  });

  test('同一输入连跑两次，序列化结果完全相同', () {
    for (final fixture in allVectors()) {
      final first = alignOk(source: fixture.source, target: fixture.target);
      final second = alignOk(source: fixture.source, target: fixture.target);
      expect(jsonEncode(first.toJson()), jsonEncode(second.toJson()));
      expectCoverage(first, fixture.source, fixture.target);
    }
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

    final emptyId = book(
      title: 'EN',
      chapters: [
        chapter('c1', 'Chapter 1', [para('', 'Hello world.')]),
      ],
    );
    expect(
      alignDocuments(
        AlignmentRequest(
          source: emptyId,
          target: fixture.target,
          sourceLanguage: 'en',
          targetLanguage: 'zh',
        ),
      ).failure?.code,
      'EMPTY_ID',
    );

    final duplicate = book(
      title: 'EN',
      chapters: [
        chapter('c1', 'Chapter 1', [
          para('e1', 'Hello world.'),
          para('e1', 'Again.'),
        ]),
      ],
    );
    expect(
      alignDocuments(
        AlignmentRequest(
          source: duplicate,
          target: fixture.target,
          sourceLanguage: 'en',
          targetLanguage: 'zh',
        ),
      ).failure?.code,
      'DUPLICATE_ID',
    );
  });
}

void _expectBlock(
  AlignmentBlock block, {
  required List<String> source,
  required List<String> target,
  required String kind,
  required String origin,
  required int? score,
  required String confidence,
}) {
  expect(block.sourceParagraphIds, source);
  expect(block.targetParagraphIds, target);
  expect(block.kind, kind);
  expect(block.origin, origin);
  expect(block.score, score);
  expect(block.confidence, confidence);
}
