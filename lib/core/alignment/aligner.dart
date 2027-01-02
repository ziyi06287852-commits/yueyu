import '../models/document.dart';
import 'embedding_scorer.dart';
import 'language.dart';
import 'manual.dart';
import 'match_dp.dart';
import 'models.dart';
import 'paragraph_recognizer.dart';
import 'scoring.dart';
import 'similarity.dart';
import 'text_features.dart';
import 'title_features.dart';
import 'two_pass_dp.dart';

/// 本地多对多对齐。测试与无 Key 场景走这条同步路径。
AlignmentOutcome alignDocuments(AlignmentRequest request) {
  return _alignDocuments(
    request: request,
    similarityForScope: null,
    backendId: 'local',
    embeddingFallback: false,
    fallbackMessage: null,
  );
}

/// 可选 Embedding 对齐：Key 为空、离线或请求失败时自动退回本地特征打分。
Future<AlignmentOutcome> alignDocumentsAsync(
  AlignmentRequest request, {
  AlignmentRuntime runtime = const AlignmentRuntime(),
}) async {
  final failure = _validateRequest(request);
  if (failure != null) return AlignmentOutcome.failure(failure);

  final embedding = runtime.embedding;
  if (embedding == null || !embedding.hasApiKey) {
    return alignDocuments(request);
  }

  final sourceIndex = _indexDocument(request.source);
  final targetIndex = _indexDocument(request.target);
  final sourceTexts = [
    for (final chapter in sourceIndex.recognizedByChapter.values)
      for (final paragraph in chapter.paragraphs)
        if (extractParagraphFeatures(paragraph.text).units > 0) paragraph.text,
  ];
  final targetTexts = [
    for (final chapter in targetIndex.recognizedByChapter.values)
      for (final paragraph in chapter.paragraphs)
        if (extractParagraphFeatures(paragraph.text).units > 0) paragraph.text,
  ];

  final prepared = await prepareEmbeddingScorer(
    config: embedding,
    sourceTexts: sourceTexts,
    targetTexts: targetTexts,
    maxAlign: runtime.options.maxAlign,
    cache: runtime.cache,
    client: runtime.client,
  );
  if (!prepared.isSuccess) {
    return _alignDocuments(
      request: request,
      similarityForScope: null,
      backendId: 'local',
      embeddingFallback: true,
      fallbackMessage: '语义向量不可用，已改用本地多对多对齐',
    );
  }

  return _alignDocuments(
    request: request,
    similarityForScope: prepared.scorer,
    backendId: 'embedding',
    embeddingFallback: false,
    fallbackMessage: null,
  );
}

AlignmentOutcome _alignDocuments({
  required AlignmentRequest request,
  required SpanSimilarity? similarityForScope,
  required String backendId,
  required bool embeddingFallback,
  required String? fallbackMessage,
}) {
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
        similarityOverride: similarityForScope,
      ),
  ];

  final warnings = <String>{...chapterPlan.warnings};
  if (embeddingFallback) {
    warnings.add('EMBEDDING_FALLBACK');
  }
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
      algorithmVersion: 'm2m-v1',
      status: status,
      chapterPairs: chapterPlan.chapterPairs,
      scopes: scopes,
      ignoredSourceParagraphIds: sourceIndex.ignoredIds,
      ignoredTargetParagraphIds: targetIndex.ignoredIds,
      warnings: sortedWarnings,
      similarityBackend: backendId,
      embeddingFallback: embeddingFallback,
      fallbackMessage: fallbackMessage,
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
    required this.recognizedByChapter,
    required this.recognizedById,
    required this.alignableByChapter,
    required this.ignoredIds,
  });

  final List<Chapter> chapters;
  final List<ChapterProfile> chapterProfiles;
  final Map<String, RecognizedChapter> recognizedByChapter;
  final Map<String, RecognizedParagraph> recognizedById;
  final Map<String, List<RecognizedParagraph>> alignableByChapter;
  final List<String> ignoredIds;
}

_DocumentIndex _indexDocument(BookDocument document) {
  final profiles = <ChapterProfile>[];
  final recognizedByChapter = <String, RecognizedChapter>{};
  final recognizedById = <String, RecognizedParagraph>{};
  final alignableByChapter = <String, List<RecognizedParagraph>>{};
  final ignored = <String>[];

  for (final chapter in document.chapters) {
    var bodyUnits = 0;
    for (final paragraph in chapter.paragraphs) {
      bodyUnits += extractParagraphFeatures(paragraph.text).units;
    }

    final recognized = recognizeChapterParagraphs(chapter);
    recognizedByChapter[chapter.id] = recognized;
    final alignable = <RecognizedParagraph>[];
    for (final paragraph in recognized.paragraphs) {
      recognizedById[paragraph.id] = paragraph;
      final units = extractParagraphFeatures(paragraph.text).units;
      if (units == 0) {
        ignored.addAll(paragraph.sourceParagraphIds);
      } else {
        alignable.add(paragraph);
      }
    }
    for (final paragraph in chapter.paragraphs) {
      if (paragraph.isEmpty && !paragraph.isImage) {
        ignored.add(paragraph.id);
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
    recognizedByChapter: recognizedByChapter,
    recognizedById: recognizedById,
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
  required SpanSimilarity? similarityOverride,
}) {
  final sourceParagraphs = <RecognizedParagraph>[
    for (final chapterId in draft.sourceChapterIds)
      ...sourceIndex.alignableByChapter[chapterId] ??
          const <RecognizedParagraph>[],
  ];
  final targetParagraphs = <RecognizedParagraph>[
    for (final chapterId in draft.targetChapterIds)
      ...targetIndex.alignableByChapter[chapterId] ??
          const <RecognizedParagraph>[],
  ];

  final List<AlignmentBlock> blocks;
  if (draft.mode == 'side_only') {
    blocks = [
      for (final paragraph in sourceParagraphs)
        _sourceOnlyIds(paragraph.sourceParagraphIds),
      for (final paragraph in targetParagraphs)
        _targetOnlyIds(paragraph.sourceParagraphIds),
    ];
  } else {
    blocks = _alignParagraphs(
      sourceParagraphs: sourceParagraphs,
      targetParagraphs: targetParagraphs,
      sourceIsEnglish: sourceIsEnglish,
      similarityOverride: similarityOverride,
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
  required List<RecognizedParagraph> sourceParagraphs,
  required List<RecognizedParagraph> targetParagraphs,
  required bool sourceIsEnglish,
  required SpanSimilarity? similarityOverride,
}) {
  final sourceTexts = [for (final item in sourceParagraphs) item.text];
  final targetTexts = [for (final item in targetParagraphs) item.text];
  final englishTexts = sourceIsEnglish ? sourceTexts : targetTexts;
  final chineseTexts = sourceIsEnglish ? targetTexts : sourceTexts;
  final unitRatio = calibrateLengthRatio(
    englishTexts: englishTexts,
    chineseTexts: chineseTexts,
  );
  final utf8Ratio = _medianUtf8Ratio(sourceTexts, targetTexts);
  final similarity =
      similarityOverride ??
      DirectedLocalScorer(
        inner: LocalFeatureScorer(lengthRatio: unitRatio),
        sourceIsEnglish: sourceIsEnglish,
      );

  final beads = alignTwoPassManyToMany(
    sourceTexts: sourceTexts,
    targetTexts: targetTexts,
    similarity: similarity,
    lengthRatio: utf8Ratio,
  );

  return [
    for (final bead in beads)
      _blockFromBead(
        bead: bead,
        sourceParagraphs: sourceParagraphs,
        targetParagraphs: targetParagraphs,
      ),
  ];
}

AlignmentBlock _blockFromBead({
  required AlignmentBead bead,
  required List<RecognizedParagraph> sourceParagraphs,
  required List<RecognizedParagraph> targetParagraphs,
}) {
  final sourceIds = <String>[
    for (var i = 0; i < bead.sourceCount; i++)
      ...sourceParagraphs[bead.sourceStart + i].sourceParagraphIds,
  ];
  final targetIds = <String>[
    for (var i = 0; i < bead.targetCount; i++)
      ...targetParagraphs[bead.targetStart + i].sourceParagraphIds,
  ];
  if (sourceIds.isEmpty) return _targetOnlyIds(targetIds);
  if (targetIds.isEmpty) return _sourceOnlyIds(sourceIds);
  final score = (bead.score * 100).round().clamp(0, 100);
  return AlignmentBlock(
    sourceParagraphIds: sourceIds,
    targetParagraphIds: targetIds,
    kind: blockKind(sourceIds, targetIds),
    origin: 'auto',
    score: score,
    confidence: paragraphAutoConfidence(score),
  );
}

double _medianUtf8Ratio(List<String> sourceTexts, List<String> targetTexts) {
  final sourceLens = [
    for (final text in sourceTexts)
      if (utf8Length(text) > 0) utf8Length(text),
  ]..sort();
  final targetLens = [
    for (final text in targetTexts)
      if (utf8Length(text) > 0) utf8Length(text),
  ]..sort();
  if (sourceLens.isEmpty || targetLens.isEmpty) return 1;
  final sourceMedian = sourceLens[sourceLens.length ~/ 2];
  final targetMedian = targetLens[targetLens.length ~/ 2];
  if (targetMedian <= 0) return 1;
  return sourceMedian / targetMedian;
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
          in index.alignableByChapter[chapterId] ??
              const <RecognizedParagraph>[])
        ...paragraph.sourceParagraphIds,
  ];
}

void _collectParagraphWarnings(List<ScopeResult> scopes, Set<String> warnings) {
  for (final scope in scopes) {
    for (final block in scope.blocks) {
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

AlignmentBlock _sourceOnlyIds(List<String> ids) {
  return AlignmentBlock(
    sourceParagraphIds: List<String>.unmodifiable(ids),
    targetParagraphIds: const [],
    kind: 'source_only',
    origin: 'auto',
    score: null,
    confidence: 'none',
  );
}

AlignmentBlock _targetOnlyIds(List<String> ids) {
  return AlignmentBlock(
    sourceParagraphIds: const [],
    targetParagraphIds: List<String>.unmodifiable(ids),
    kind: 'target_only',
    origin: 'auto',
    score: null,
    confidence: 'none',
  );
}

/// 供手动拆分/合并使用：取出某作用域当前可对齐的原始段落序列。
List<String> scopeAlignableIds({
  required BookDocument document,
  required List<String> chapterIds,
}) {
  final index = _indexDocument(document);
  return _scopeParagraphIds(chapterIds, index);
}

class DirectedLocalScorer implements SpanSimilarity {
  const DirectedLocalScorer({
    required this.inner,
    required this.sourceIsEnglish,
  });

  final LocalFeatureScorer inner;
  final bool sourceIsEnglish;

  @override
  String get backendId => inner.backendId;

  @override
  double score(String sourceSpan, String targetSpan) {
    if (sourceIsEnglish) {
      return inner.scoreDirected(
        englishSpan: sourceSpan,
        chineseSpan: targetSpan,
      );
    }
    return inner.scoreDirected(
      englishSpan: targetSpan,
      chineseSpan: sourceSpan,
    );
  }
}
