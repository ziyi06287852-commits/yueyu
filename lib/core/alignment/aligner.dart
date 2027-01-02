import '../models/document.dart';
import 'language.dart';
import 'manual.dart';
import 'match_dp.dart';
import 'models.dart';
import 'scoring.dart';
import 'text_features.dart';
import 'title_features.dart';

AlignmentOutcome alignDocuments(AlignmentRequest request) {
  final failure = _validateRequest(request);
  if (failure != null) return AlignmentOutcome.failure(failure);

  final sourceIsEnglish =
      canonicalAlignLanguage(request.sourceLanguage) == 'en';
  final sourceIndex = _indexDocument(request.source);
  final targetIndex = _indexDocument(request.target);

  final chapterPlan = _pairChapters(
    sourceIndex: sourceIndex,
    targetIndex: targetIndex,
    sourceIsEnglish: sourceIsEnglish,
  );

  var scopes = <ScopeResult>[
    for (final scope in chapterPlan.scopes)
      _alignScope(
        draft: scope,
        sourceIndex: sourceIndex,
        targetIndex: targetIndex,
        sourceIsEnglish: sourceIsEnglish,
      ),
  ];

  final warnings = <String>{...chapterPlan.warnings};
  scopes = _applyManualLayouts(
    scopes: scopes,
    manuals: request.manualLayouts,
    sourceIndex: sourceIndex,
    targetIndex: targetIndex,
    warnings: warnings,
  );

  _collectParagraphWarnings(scopes, warnings);
  if (sourceIndex.chapters.isNotEmpty &&
      targetIndex.chapters.isNotEmpty &&
      chapterPlan.chapterPairs.isEmpty) {
    warnings.add('NO_CHAPTER_PAIRS');
  }

  final sortedWarnings = warnings.toList()..sort();
  final status = _statusOf(scopes);
  return AlignmentOutcome.success(
    AlignmentResult(
      schemaVersion: 1,
      algorithmVersion: 'align-v1',
      status: status,
      chapterPairs: chapterPlan.chapterPairs,
      scopes: scopes,
      ignoredSourceParagraphIds: sourceIndex.ignoredIds,
      ignoredTargetParagraphIds: targetIndex.ignoredIds,
      warnings: sortedWarnings,
    ),
  );
}

AlignmentFailure? _validateRequest(AlignmentRequest request) {
  if (!isSupportedLanguagePair(
    request.sourceLanguage,
    request.targetLanguage,
  )) {
    return const AlignmentFailure(AlignmentFailure.unsupportedLanguagePair);
  }
  final idFailure =
      _validateIds(request.source) ?? _validateIds(request.target);
  if (idFailure != null) return idFailure;

  final seen = <ScopeKey>{};
  for (final layout in request.manualLayouts) {
    if (!seen.add(layout.scopeKey)) {
      return const AlignmentFailure(AlignmentFailure.duplicateManualScope);
    }
  }
  return null;
}

AlignmentFailure? _validateIds(BookDocument document) {
  final chapterIds = <String>{};
  final paragraphIds = <String>{};
  for (final chapter in document.chapters) {
    if (chapter.id.isEmpty) {
      return const AlignmentFailure(AlignmentFailure.emptyId);
    }
    if (!chapterIds.add(chapter.id)) {
      return const AlignmentFailure(AlignmentFailure.duplicateId);
    }
    for (final paragraph in chapter.paragraphs) {
      if (paragraph.id.isEmpty) {
        return const AlignmentFailure(AlignmentFailure.emptyId);
      }
      if (!paragraphIds.add(paragraph.id)) {
        return const AlignmentFailure(AlignmentFailure.duplicateId);
      }
    }
  }
  return null;
}

class _DocumentIndex {
  _DocumentIndex({
    required this.chapters,
    required this.chapterProfiles,
    required this.paragraphsById,
    required this.alignableByChapter,
    required this.ignoredIds,
  });

  final List<Chapter> chapters;
  final List<ChapterProfile> chapterProfiles;
  final Map<String, ParagraphProfile> paragraphsById;
  final Map<String, List<ParagraphProfile>> alignableByChapter;
  final List<String> ignoredIds;
}

_DocumentIndex _indexDocument(BookDocument document) {
  final profiles = <ChapterProfile>[];
  final paragraphsById = <String, ParagraphProfile>{};
  final alignableByChapter = <String, List<ParagraphProfile>>{};
  final ignored = <String>[];

  for (final chapter in document.chapters) {
    var bodyUnits = 0;
    final alignable = <ParagraphProfile>[];
    for (final paragraph in chapter.paragraphs) {
      final features = extractParagraphFeatures(paragraph.text);
      final profile = ParagraphProfile(
        paragraph: paragraph,
        features: features,
      );
      paragraphsById[paragraph.id] = profile;
      bodyUnits += features.units;
      if (features.units == 0) {
        ignored.add(paragraph.id);
      } else {
        alignable.add(profile);
      }
    }
    alignableByChapter[chapter.id] = alignable;
    profiles.add(
      ChapterProfile(
        chapter: chapter,
        title: extractTitleFeatures(chapter.title),
        bodyUnits: bodyUnits,
        alignableCount: alignable.length,
      ),
    );
  }

  return _DocumentIndex(
    chapters: document.chapters,
    chapterProfiles: profiles,
    paragraphsById: paragraphsById,
    alignableByChapter: alignableByChapter,
    ignoredIds: ignored,
  );
}

class _ChapterPlan {
  _ChapterPlan({
    required this.chapterPairs,
    required this.scopes,
    required this.warnings,
  });

  final List<ChapterPair> chapterPairs;
  final List<_ScopeDraft> scopes;
  final Set<String> warnings;
}

class _ScopeDraft {
  _ScopeDraft({
    required this.mode,
    required this.sourceChapterIds,
    required this.targetChapterIds,
  });

  final String mode;
  final List<String> sourceChapterIds;
  final List<String> targetChapterIds;
}

_ChapterPlan _pairChapters({
  required _DocumentIndex sourceIndex,
  required _DocumentIndex targetIndex,
  required bool sourceIsEnglish,
}) {
  final sourceCount = sourceIndex.chapterProfiles.length;
  final targetCount = targetIndex.chapterProfiles.length;
  final scores = List<List<int>>.generate(
    sourceCount,
    (i) => List<int>.generate(targetCount, (j) {
      return _chapterScore(
        sourceIndex.chapterProfiles[i],
        targetIndex.chapterProfiles[j],
        sourceIsEnglish,
      );
    }),
  );

  final matches = matchDp(
    sourceCount: sourceCount,
    targetCount: targetCount,
    pairAllowed: (i, j) => scores[i][j] >= 50,
    gain: (i, j) => scores[i][j] - 49,
  );

  final chapterPairs = <ChapterPair>[];
  final scopes = <_ScopeDraft>[];
  final warnings = <String>{};

  var sourceCursor = 0;
  var targetCursor = 0;
  for (final match in matches) {
    _consumeChapterGap(
      sourceIndex: sourceIndex,
      targetIndex: targetIndex,
      sourceStart: sourceCursor,
      sourceEnd: match.sourceIndex,
      targetStart: targetCursor,
      targetEnd: match.targetIndex,
      sourceIsEnglish: sourceIsEnglish,
      scores: scores,
      chapterPairs: chapterPairs,
      scopes: scopes,
      warnings: warnings,
    );
    final score = scores[match.sourceIndex][match.targetIndex];
    final sourceId = sourceIndex.chapters[match.sourceIndex].id;
    final targetId = targetIndex.chapters[match.targetIndex].id;
    chapterPairs.add(
      ChapterPair(
        sourceChapterId: sourceId,
        targetChapterId: targetId,
        origin: 'auto',
        score: score,
        confidence: chapterConfidence('auto', score),
      ),
    );
    scopes.add(
      _ScopeDraft(
        mode: 'chapter',
        sourceChapterIds: [sourceId],
        targetChapterIds: [targetId],
      ),
    );
    sourceCursor = match.sourceIndex + 1;
    targetCursor = match.targetIndex + 1;
  }

  _consumeChapterGap(
    sourceIndex: sourceIndex,
    targetIndex: targetIndex,
    sourceStart: sourceCursor,
    sourceEnd: sourceCount,
    targetStart: targetCursor,
    targetEnd: targetCount,
    sourceIsEnglish: sourceIsEnglish,
    scores: scores,
    chapterPairs: chapterPairs,
    scopes: scopes,
    warnings: warnings,
  );

  return _ChapterPlan(
    chapterPairs: chapterPairs,
    scopes: scopes,
    warnings: warnings,
  );
}

void _consumeChapterGap({
  required _DocumentIndex sourceIndex,
  required _DocumentIndex targetIndex,
  required int sourceStart,
  required int sourceEnd,
  required int targetStart,
  required int targetEnd,
  required bool sourceIsEnglish,
  required List<List<int>> scores,
  required List<ChapterPair> chapterPairs,
  required List<_ScopeDraft> scopes,
  required Set<String> warnings,
}) {
  final sourceIds = [
    for (var i = sourceStart; i < sourceEnd; i++) sourceIndex.chapters[i].id,
  ];
  final targetIds = [
    for (var j = targetStart; j < targetEnd; j++) targetIndex.chapters[j].id,
  ];
  if (sourceIds.isEmpty && targetIds.isEmpty) return;

  if (sourceIds.isEmpty || targetIds.isEmpty) {
    scopes.add(
      _ScopeDraft(
        mode: 'side_only',
        sourceChapterIds: sourceIds,
        targetChapterIds: targetIds,
      ),
    );
    return;
  }

  final equalCount = sourceIds.length == targetIds.length;
  var positionalConflict = false;
  if (equalCount) {
    for (var k = 0; k < sourceIds.length; k++) {
      if (ordinalConflict(
        sourceIndex.chapterProfiles[sourceStart + k].title.ordinal,
        targetIndex.chapterProfiles[targetStart + k].title.ordinal,
      )) {
        positionalConflict = true;
        break;
      }
    }
  }

  if (equalCount && !positionalConflict) {
    warnings.add('CHAPTER_ORDER_FALLBACK');
    for (var k = 0; k < sourceIds.length; k++) {
      var score = scores[sourceStart + k][targetStart + k];
      if (score < 0) {
        score = _chapterScore(
          sourceIndex.chapterProfiles[sourceStart + k],
          targetIndex.chapterProfiles[targetStart + k],
          sourceIsEnglish,
          ignoreConflict: true,
        );
      }
      chapterPairs.add(
        ChapterPair(
          sourceChapterId: sourceIds[k],
          targetChapterId: targetIds[k],
          origin: 'fallback_order',
          score: score < 0 ? 0 : score,
          confidence: 'low',
        ),
      );
      scopes.add(
        _ScopeDraft(
          mode: 'chapter',
          sourceChapterIds: [sourceIds[k]],
          targetChapterIds: [targetIds[k]],
        ),
      );
    }
    return;
  }

  warnings.add('CHAPTER_FLAT_FALLBACK');
  if (_gapHasOrdinalConflict(
    sourceIndex,
    targetIndex,
    sourceStart,
    sourceEnd,
    targetStart,
    targetEnd,
    equalCount,
    positionalConflict,
  )) {
    warnings.add('CHAPTER_ORDINAL_CONFLICT');
  }
  scopes.add(
    _ScopeDraft(
      mode: 'flat',
      sourceChapterIds: sourceIds,
      targetChapterIds: targetIds,
    ),
  );
}

bool _gapHasOrdinalConflict(
  _DocumentIndex sourceIndex,
  _DocumentIndex targetIndex,
  int sourceStart,
  int sourceEnd,
  int targetStart,
  int targetEnd,
  bool equalCount,
  bool positionalConflict,
) {
  if (equalCount) return positionalConflict;
  for (var i = sourceStart; i < sourceEnd; i++) {
    for (var j = targetStart; j < targetEnd; j++) {
      if (ordinalConflict(
        sourceIndex.chapterProfiles[i].title.ordinal,
        targetIndex.chapterProfiles[j].title.ordinal,
      )) {
        return true;
      }
    }
  }
  return false;
}

int _chapterScore(
  ChapterProfile source,
  ChapterProfile target,
  bool sourceIsEnglish, {
  bool ignoreConflict = false,
}) {
  final english = sourceIsEnglish ? source : target;
  final chinese = sourceIsEnglish ? target : source;
  if (ignoreConflict &&
      ordinalConflict(english.title.ordinal, chinese.title.ordinal)) {
    // 顺序退化仍记录实际证据分；冲突时候选已被排除，这里按无 ordinal 加分重算。
    return chapterEvidenceScore(
      english: ChapterProfile(
        chapter: english.chapter,
        title: TitleFeatures(
          folded: english.title.folded,
          ordinal: null,
          kind: english.title.kind,
          key: english.title.key,
        ),
        bodyUnits: english.bodyUnits,
        alignableCount: english.alignableCount,
      ),
      chinese: ChapterProfile(
        chapter: chinese.chapter,
        title: TitleFeatures(
          folded: chinese.title.folded,
          ordinal: null,
          kind: chinese.title.kind,
          key: chinese.title.key,
        ),
        bodyUnits: chinese.bodyUnits,
        alignableCount: chinese.alignableCount,
      ),
    );
  }
  return chapterEvidenceScore(english: english, chinese: chinese);
}

ScopeResult _alignScope({
  required _ScopeDraft draft,
  required _DocumentIndex sourceIndex,
  required _DocumentIndex targetIndex,
  required bool sourceIsEnglish,
}) {
  final sourceParagraphs = <ParagraphProfile>[
    for (final chapterId in draft.sourceChapterIds)
      ...sourceIndex.alignableByChapter[chapterId] ??
          const <ParagraphProfile>[],
  ];
  final targetParagraphs = <ParagraphProfile>[
    for (final chapterId in draft.targetChapterIds)
      ...targetIndex.alignableByChapter[chapterId] ??
          const <ParagraphProfile>[],
  ];

  final List<AlignmentBlock> blocks;
  if (draft.mode == 'side_only') {
    blocks = [
      for (final paragraph in sourceParagraphs)
        _sourceOnly(paragraph.paragraph.id),
      for (final paragraph in targetParagraphs)
        _targetOnly(paragraph.paragraph.id),
    ];
  } else {
    blocks = _alignParagraphs(
      sourceParagraphs: sourceParagraphs,
      targetParagraphs: targetParagraphs,
      sourceIsEnglish: sourceIsEnglish,
    );
  }

  return ScopeResult(
    mode: draft.mode,
    sourceChapterIds: List<String>.unmodifiable(draft.sourceChapterIds),
    targetChapterIds: List<String>.unmodifiable(draft.targetChapterIds),
    blocks: blocks,
  );
}

List<AlignmentBlock> _alignParagraphs({
  required List<ParagraphProfile> sourceParagraphs,
  required List<ParagraphProfile> targetParagraphs,
  required bool sourceIsEnglish,
}) {
  final scores = _paragraphScoreTable(
    sourceParagraphs,
    targetParagraphs,
    sourceIsEnglish,
  );
  final primary = matchDp(
    sourceCount: sourceParagraphs.length,
    targetCount: targetParagraphs.length,
    pairAllowed: (i, j) => scores[i][j] >= 64,
    gain: (i, j) => scores[i][j] - 63,
  );

  final blocks = <AlignmentBlock>[];
  var sourceCursor = 0;
  var targetCursor = 0;
  for (final match in primary) {
    blocks.addAll(
      _alignParagraphGap(
        sourceParagraphs: sourceParagraphs,
        targetParagraphs: targetParagraphs,
        sourceStart: sourceCursor,
        sourceEnd: match.sourceIndex,
        targetStart: targetCursor,
        targetEnd: match.targetIndex,
        scores: scores,
        sourceIsEnglish: sourceIsEnglish,
      ),
    );
    blocks.add(
      _pairedBlock(
        sourceId: sourceParagraphs[match.sourceIndex].paragraph.id,
        targetId: targetParagraphs[match.targetIndex].paragraph.id,
        origin: 'auto',
        score: scores[match.sourceIndex][match.targetIndex],
        confidence: paragraphAutoConfidence(
          scores[match.sourceIndex][match.targetIndex],
        ),
      ),
    );
    sourceCursor = match.sourceIndex + 1;
    targetCursor = match.targetIndex + 1;
  }
  blocks.addAll(
    _alignParagraphGap(
      sourceParagraphs: sourceParagraphs,
      targetParagraphs: targetParagraphs,
      sourceStart: sourceCursor,
      sourceEnd: sourceParagraphs.length,
      targetStart: targetCursor,
      targetEnd: targetParagraphs.length,
      scores: scores,
      sourceIsEnglish: sourceIsEnglish,
    ),
  );
  return blocks;
}

List<AlignmentBlock> _alignParagraphGap({
  required List<ParagraphProfile> sourceParagraphs,
  required List<ParagraphProfile> targetParagraphs,
  required int sourceStart,
  required int sourceEnd,
  required int targetStart,
  required int targetEnd,
  required List<List<int>> scores,
  required bool sourceIsEnglish,
}) {
  final sourceGap = sourceParagraphs.sublist(sourceStart, sourceEnd);
  final targetGap = targetParagraphs.sublist(targetStart, targetEnd);
  if (sourceGap.isEmpty && targetGap.isEmpty) return const [];
  if (sourceGap.isEmpty) {
    return [
      for (final paragraph in targetGap) _targetOnly(paragraph.paragraph.id),
    ];
  }
  if (targetGap.isEmpty) {
    return [
      for (final paragraph in sourceGap) _sourceOnly(paragraph.paragraph.id),
    ];
  }

  final relaxed = matchDp(
    sourceCount: sourceGap.length,
    targetCount: targetGap.length,
    pairAllowed: (i, j) => scores[sourceStart + i][targetStart + j] >= 50,
    gain: (i, j) => scores[sourceStart + i][targetStart + j] - 49,
  );

  final blocks = <AlignmentBlock>[];
  var sourceCursor = 0;
  var targetCursor = 0;
  for (final match in relaxed) {
    blocks.addAll(
      _flushEqualOrUnpaired(
        sourceGap: sourceGap,
        targetGap: targetGap,
        sourceStart: sourceCursor,
        sourceEnd: match.sourceIndex,
        targetStart: targetCursor,
        targetEnd: match.targetIndex,
        scores: scores,
        sourceOffset: sourceStart,
        targetOffset: targetStart,
      ),
    );
    blocks.add(
      _pairedBlock(
        sourceId: sourceGap[match.sourceIndex].paragraph.id,
        targetId: targetGap[match.targetIndex].paragraph.id,
        origin: 'fallback_relaxed',
        score:
            scores[sourceStart + match.sourceIndex][targetStart +
                match.targetIndex],
        confidence: 'low',
      ),
    );
    sourceCursor = match.sourceIndex + 1;
    targetCursor = match.targetIndex + 1;
  }
  blocks.addAll(
    _flushEqualOrUnpaired(
      sourceGap: sourceGap,
      targetGap: targetGap,
      sourceStart: sourceCursor,
      sourceEnd: sourceGap.length,
      targetStart: targetCursor,
      targetEnd: targetGap.length,
      scores: scores,
      sourceOffset: sourceStart,
      targetOffset: targetStart,
    ),
  );
  return blocks;
}

List<AlignmentBlock> _flushEqualOrUnpaired({
  required List<ParagraphProfile> sourceGap,
  required List<ParagraphProfile> targetGap,
  required int sourceStart,
  required int sourceEnd,
  required int targetStart,
  required int targetEnd,
  required List<List<int>> scores,
  required int sourceOffset,
  required int targetOffset,
}) {
  final sourceLeft = sourceGap.sublist(sourceStart, sourceEnd);
  final targetLeft = targetGap.sublist(targetStart, targetEnd);
  if (sourceLeft.isEmpty && targetLeft.isEmpty) return const [];
  if (sourceLeft.isNotEmpty &&
      targetLeft.isNotEmpty &&
      sourceLeft.length == targetLeft.length) {
    return [
      for (var k = 0; k < sourceLeft.length; k++)
        _pairedBlock(
          sourceId: sourceLeft[k].paragraph.id,
          targetId: targetLeft[k].paragraph.id,
          origin: 'fallback_order',
          score:
              scores[sourceOffset + sourceStart + k][targetOffset +
                  targetStart +
                  k],
          confidence: 'low',
        ),
    ];
  }
  return [
    for (final paragraph in sourceLeft) _sourceOnly(paragraph.paragraph.id),
    for (final paragraph in targetLeft) _targetOnly(paragraph.paragraph.id),
  ];
}

List<List<int>> _paragraphScoreTable(
  List<ParagraphProfile> sourceParagraphs,
  List<ParagraphProfile> targetParagraphs,
  bool sourceIsEnglish,
) {
  return [
    for (final source in sourceParagraphs)
      [
        for (final target in targetParagraphs)
          paragraphScore(
            english: sourceIsEnglish ? source.features : target.features,
            chinese: sourceIsEnglish ? target.features : source.features,
          ),
      ],
  ];
}

List<ScopeResult> _applyManualLayouts({
  required List<ScopeResult> scopes,
  required List<ManualLayout> manuals,
  required _DocumentIndex sourceIndex,
  required _DocumentIndex targetIndex,
  required Set<String> warnings,
}) {
  if (manuals.isEmpty) return scopes;
  final byKey = <ScopeKey, ManualLayout>{
    for (final layout in manuals) layout.scopeKey: layout,
  };
  final used = <ScopeKey>{};
  final next = <ScopeResult>[];

  for (final scope in scopes) {
    final layout = byKey[scope.key];
    if (layout == null) {
      next.add(scope);
      continue;
    }
    used.add(scope.key);
    final sourceIds = _scopeParagraphIds(scope.sourceChapterIds, sourceIndex);
    final targetIds = _scopeParagraphIds(scope.targetChapterIds, targetIndex);
    final validation = validateManualLayout(
      sourceIds: sourceIds,
      targetIds: targetIds,
      blocks: layout.blocks,
    );
    if (!validation.isValid) {
      warnings.add('MANUAL_LAYOUT_REJECTED');
      next.add(scope);
      continue;
    }
    warnings.add('MANUAL_OVERRIDE_USED');
    next.add(
      scope.copyWith(
        blocks: [
          for (final block in layout.blocks)
            manualBlockFromIds(
              block.sourceParagraphIds,
              block.targetParagraphIds,
            ),
        ],
      ),
    );
  }

  for (final layout in manuals) {
    if (!used.contains(layout.scopeKey)) {
      warnings.add('MANUAL_OVERRIDE_ORPHANED');
    }
  }
  return next;
}

List<String> _scopeParagraphIds(List<String> chapterIds, _DocumentIndex index) {
  return [
    for (final chapterId in chapterIds)
      for (final paragraph
          in index.alignableByChapter[chapterId] ?? const <ParagraphProfile>[])
        paragraph.paragraph.id,
  ];
}

void _collectParagraphWarnings(List<ScopeResult> scopes, Set<String> warnings) {
  for (final scope in scopes) {
    for (final block in scope.blocks) {
      if (block.origin == 'fallback_relaxed') {
        warnings.add('PARAGRAPH_RELAXED_FALLBACK');
      }
      if (block.origin == 'fallback_order') {
        warnings.add('PARAGRAPH_ORDER_FALLBACK');
      }
      if (block.isUnpaired) {
        warnings.add('UNPAIRED_PARAGRAPHS');
      }
    }
  }
}

String _statusOf(List<ScopeResult> scopes) {
  var ns = 0;
  var nt = 0;
  var paired = 0;
  var unpairedAlignable = 0;
  for (final scope in scopes) {
    for (final block in scope.blocks) {
      ns += block.sourceParagraphIds.length;
      nt += block.targetParagraphIds.length;
      if (block.isPaired) {
        paired++;
      } else {
        unpairedAlignable++;
      }
    }
  }
  if (ns == 0 && nt == 0) return 'empty';
  if (ns == 0 || nt == 0) return 'single';
  if (paired == 0) return 'no_pairs';
  if (unpairedAlignable == 0) return 'aligned';
  return 'partial';
}

AlignmentBlock _pairedBlock({
  required String sourceId,
  required String targetId,
  required String origin,
  required int score,
  required String confidence,
}) {
  return AlignmentBlock(
    sourceParagraphIds: [sourceId],
    targetParagraphIds: [targetId],
    kind: 'one_to_one',
    origin: origin,
    score: score,
    confidence: confidence,
  );
}

AlignmentBlock _sourceOnly(String id) {
  return AlignmentBlock(
    sourceParagraphIds: [id],
    targetParagraphIds: const [],
    kind: 'source_only',
    origin: 'auto',
    score: null,
    confidence: 'none',
  );
}

AlignmentBlock _targetOnly(String id) {
  return AlignmentBlock(
    sourceParagraphIds: const [],
    targetParagraphIds: [id],
    kind: 'target_only',
    origin: 'auto',
    score: null,
    confidence: 'none',
  );
}

/// 供手动拆分/合并使用：取出某作用域当前可对齐段落序列。
List<String> scopeAlignableIds({
  required BookDocument document,
  required List<String> chapterIds,
}) {
  final index = _indexDocument(document);
  return _scopeParagraphIds(chapterIds, index);
}
