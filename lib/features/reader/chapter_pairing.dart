import '../../core/core.dart';

/// 阅读页上的一个对照块：原文与译文可以有一侧缺失。
class PairedParagraph {
  const PairedParagraph({
    this.source,
    this.target,
    this.sourceParagraphs = const [],
    this.targetParagraphs = const [],
    this.unpaired = false,
    this.kind = 'one_to_one',
  });

  final String? source;
  final String? target;

  /// 这一侧实际对应的段落。阅读页用它渲染 EPUB 图片，避免只靠拼接文本。
  final List<Paragraph> sourceParagraphs;
  final List<Paragraph> targetParagraphs;
  final bool unpaired;
  final String kind;
}

/// 一次双语对齐后的阅读视图。章节导航仍按原文顺序。
class BilingualReading {
  const BilingualReading({
    required this.source,
    required this.target,
    required this.outcome,
    required this.sourceParagraphs,
    required this.targetParagraphs,
    required this.sourceChapterByParagraph,
  });

  final BookDocument source;
  final BookDocument target;
  final AlignmentOutcome outcome;
  final Map<String, Paragraph> sourceParagraphs;
  final Map<String, Paragraph> targetParagraphs;
  final Map<String, String> sourceChapterByParagraph;

  AlignmentResult? get result => outcome.result;
  String? get errorCode => outcome.failure?.code;

  String get alignmentModeLabel {
    final result = this.result;
    if (result == null) return '本地多对多对齐';
    if (result.similarityBackend == 'embedding' && !result.embeddingFallback) {
      return '语义向量对齐';
    }
    return '本地多对多对齐';
  }

  String? get fallbackHint => result?.fallbackMessage;

  int unpairedCountForSourceChapter(int chapterIndex) {
    return pairsForSourceChapter(chapterIndex)
        .where((pair) => pair.unpaired)
        .length;
  }

  String? targetTitleForSourceChapter(int chapterIndex) {
    if (chapterIndex < 0 || chapterIndex >= source.chapters.length) {
      return null;
    }
    final sourceChapterId = source.chapters[chapterIndex].id;
    final result = this.result;
    if (result == null) {
      if (chapterIndex < target.chapters.length) {
        return target.chapters[chapterIndex].title;
      }
      return null;
    }
    for (final pair in result.chapterPairs) {
      if (pair.sourceChapterId == sourceChapterId) {
        return _chapterTitle(target, pair.targetChapterId);
      }
    }
    for (final scope in result.scopes) {
      if (!scope.sourceChapterIds.contains(sourceChapterId)) continue;
      if (scope.targetChapterIds.isEmpty) return null;
      return [
        for (final id in scope.targetChapterIds)
          _chapterTitle(target, id) ?? id,
      ].join(' / ');
    }
    return null;
  }

  List<PairedParagraph> pairsForSourceChapter(int chapterIndex) {
    if (chapterIndex < 0 || chapterIndex >= source.chapters.length) {
      return const [];
    }
    final result = this.result;
    if (result == null) {
      return _unpairedFallback(chapterIndex);
    }

    final sourceChapterId = source.chapters[chapterIndex].id;
    final assigned = _assignBlocksToSourceChapters();
    return [
      for (final item in assigned)
        if (item.sourceChapterId == sourceChapterId) _toPair(item.block),
    ];
  }

  List<_AssignedBlock> _assignBlocksToSourceChapters() {
    final result = this.result;
    if (result == null) return const [];
    final assigned = <_AssignedBlock>[];
    String? currentSourceChapter;
    String? firstSourceChapter;
    for (final scope in result.scopes) {
      if (scope.sourceChapterIds.isNotEmpty) {
        firstSourceChapter ??= scope.sourceChapterIds.first;
      }
      for (final block in scope.blocks) {
        String? chapterId;
        if (block.sourceParagraphIds.isNotEmpty) {
          chapterId = sourceChapterByParagraph[block.sourceParagraphIds.first];
          currentSourceChapter =
              sourceChapterByParagraph[block.sourceParagraphIds.last];
        } else {
          chapterId =
              currentSourceChapter ??
              (scope.sourceChapterIds.isNotEmpty
                  ? scope.sourceChapterIds.first
                  : firstSourceChapter);
        }
        if (chapterId == null) continue;
        assigned.add(_AssignedBlock(chapterId, block));
      }
    }
    return assigned;
  }

  List<PairedParagraph> _unpairedFallback(int chapterIndex) {
    final sourceChapter = source.chapters[chapterIndex];
    final targetChapter = chapterIndex < target.chapters.length
        ? target.chapters[chapterIndex]
        : null;
    return [
      for (final paragraph in sourceChapter.paragraphs)
        PairedParagraph(
          source: paragraph.text,
          sourceParagraphs: [paragraph],
          unpaired: true,
          kind: 'source_only',
        ),
      if (targetChapter != null)
        for (final paragraph in targetChapter.paragraphs)
          PairedParagraph(
            target: paragraph.text,
            targetParagraphs: [paragraph],
            unpaired: true,
            kind: 'target_only',
          ),
    ];
  }

  PairedParagraph _toPair(AlignmentBlock block) {
    final sourceRefs = _paragraphsFor(
      block.sourceParagraphIds,
      sourceParagraphs,
    );
    final targetRefs = _paragraphsFor(
      block.targetParagraphIds,
      targetParagraphs,
    );
    return PairedParagraph(
      source: _joinTexts(block.sourceParagraphIds, sourceParagraphs),
      target: _joinTexts(block.targetParagraphIds, targetParagraphs),
      sourceParagraphs: sourceRefs,
      targetParagraphs: targetRefs,
      unpaired: block.isUnpaired,
      kind: block.kind,
    );
  }
}

class _AssignedBlock {
  const _AssignedBlock(this.sourceChapterId, this.block);

  final String sourceChapterId;
  final AlignmentBlock block;
}

/// 用段落识别 + 两阶段多对多 DP 对齐两本书。解析器按章复用段落 ID，这里先改写成全局唯一 ID。
BilingualReading alignBilingualDocuments({
  required BookDocument source,
  required BookDocument target,
  String? sourceLanguageHint,
  String? targetLanguageHint,
  List<ManualLayout> manualLayouts = const [],
}) {
  return _readingFromOutcome(
    source: source,
    target: target,
    sourceLanguageHint: sourceLanguageHint,
    targetLanguageHint: targetLanguageHint,
    outcomeBuilder: (request) => alignDocuments(request),
    manualLayouts: manualLayouts,
  );
}

Future<BilingualReading> alignBilingualDocumentsAsync({
  required BookDocument source,
  required BookDocument target,
  String? sourceLanguageHint,
  String? targetLanguageHint,
  List<ManualLayout> manualLayouts = const [],
  AlignmentRuntime runtime = const AlignmentRuntime(),
}) async {
  final qualifiedSource = qualifyDocumentIds(source);
  final qualifiedTarget = qualifyDocumentIds(target);
  final languages = resolveAlignmentLanguages(
    source: qualifiedSource,
    target: qualifiedTarget,
    sourceLanguageHint: sourceLanguageHint,
    targetLanguageHint: targetLanguageHint,
  );
  final outcome = await alignDocumentsAsync(
    AlignmentRequest(
      source: qualifiedSource,
      target: qualifiedTarget,
      sourceLanguage: languages.sourceLanguage,
      targetLanguage: languages.targetLanguage,
      manualLayouts: manualLayouts,
    ),
    runtime: runtime,
  );
  return BilingualReading(
    source: qualifiedSource,
    target: qualifiedTarget,
    outcome: outcome,
    sourceParagraphs: _paragraphMap(qualifiedSource),
    targetParagraphs: _paragraphMap(qualifiedTarget),
    sourceChapterByParagraph: _chapterMap(qualifiedSource),
  );
}

BilingualReading _readingFromOutcome({
  required BookDocument source,
  required BookDocument target,
  required AlignmentOutcome Function(AlignmentRequest request) outcomeBuilder,
  String? sourceLanguageHint,
  String? targetLanguageHint,
  List<ManualLayout> manualLayouts = const [],
}) {
  final qualifiedSource = qualifyDocumentIds(source);
  final qualifiedTarget = qualifyDocumentIds(target);
  final languages = resolveAlignmentLanguages(
    source: qualifiedSource,
    target: qualifiedTarget,
    sourceLanguageHint: sourceLanguageHint,
    targetLanguageHint: targetLanguageHint,
  );
  final outcome = outcomeBuilder(
    AlignmentRequest(
      source: qualifiedSource,
      target: qualifiedTarget,
      sourceLanguage: languages.sourceLanguage,
      targetLanguage: languages.targetLanguage,
      manualLayouts: manualLayouts,
    ),
  );
  return BilingualReading(
    source: qualifiedSource,
    target: qualifiedTarget,
    outcome: outcome,
    sourceParagraphs: _paragraphMap(qualifiedSource),
    targetParagraphs: _paragraphMap(qualifiedTarget),
    sourceChapterByParagraph: _chapterMap(qualifiedSource),
  );
}

/// 兼容旧调用：把两章当作单章书籍做多对多对齐。
List<PairedParagraph> pairChapterParagraphs(Chapter source, Chapter? target) {
  if (target == null) {
    return [
      for (final paragraph in source.paragraphs)
        PairedParagraph(
          source: paragraph.text,
          sourceParagraphs: [paragraph],
          kind: 'source_only',
        ),
    ];
  }
  final reading = alignBilingualDocuments(
    source: BookDocument(title: source.title, chapters: [source]),
    target: BookDocument(title: target.title, chapters: [target]),
  );
  return reading.pairsForSourceChapter(0);
}

Map<String, Paragraph> _paragraphMap(BookDocument document) {
  return {
    for (final chapter in document.chapters)
      for (final paragraph in chapter.paragraphs) paragraph.id: paragraph,
  };
}

Map<String, String> _chapterMap(BookDocument document) {
  return {
    for (final chapter in document.chapters)
      for (final paragraph in chapter.paragraphs) paragraph.id: chapter.id,
  };
}

String? _joinTexts(List<String> ids, Map<String, Paragraph> paragraphs) {
  if (ids.isEmpty) return null;
  return [for (final id in ids) paragraphs[id]?.text ?? id].join('\n');
}

List<Paragraph> _paragraphsFor(
  List<String> ids,
  Map<String, Paragraph> paragraphs,
) {
  return [
    for (final id in ids)
      if (paragraphs[id] != null) paragraphs[id]!,
  ];
}

String? _chapterTitle(BookDocument document, String chapterId) {
  for (final chapter in document.chapters) {
    if (chapter.id == chapterId) return chapter.title;
  }
  return null;
}
