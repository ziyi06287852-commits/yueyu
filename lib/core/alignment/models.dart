import '../models/document.dart';

import 'embedding_cache.dart';
import 'embedding_client.dart';
import 'two_pass_dp.dart';

/// 多对多对齐请求。语言使用 `en` / `zh` 前缀；算法不改写输入文档。
class AlignmentRequest {
  const AlignmentRequest({
    required this.source,
    required this.target,
    required this.sourceLanguage,
    required this.targetLanguage,
    this.manualLayouts = const [],
  });

  final BookDocument source;
  final BookDocument target;
  final String sourceLanguage;
  final String targetLanguage;
  final List<ManualLayout> manualLayouts;
}

/// 请求级失败：不返回半成品对齐结果。
class AlignmentFailure {
  const AlignmentFailure(this.code);

  final String code;

  static const unsupportedLanguagePair = 'UNSUPPORTED_LANGUAGE_PAIR';
  static const duplicateId = 'DUPLICATE_ID';
  static const emptyId = 'EMPTY_ID';
  static const duplicateManualScope = 'DUPLICATE_MANUAL_SCOPE';

  Map<String, Object?> toJson() => {'code': code};

  @override
  bool operator ==(Object other) =>
      other is AlignmentFailure && other.code == code;

  @override
  int get hashCode => code.hashCode;
}

class AlignmentOutcome {
  const AlignmentOutcome.success(this.result) : failure = null;
  const AlignmentOutcome.failure(this.failure) : result = null;

  final AlignmentResult? result;
  final AlignmentFailure? failure;

  bool get isSuccess => result != null;
}

class AlignmentResult {
  const AlignmentResult({
    required this.schemaVersion,
    required this.algorithmVersion,
    required this.status,
    required this.chapterPairs,
    required this.scopes,
    required this.ignoredSourceParagraphIds,
    required this.ignoredTargetParagraphIds,
    required this.warnings,
    this.similarityBackend = 'local',
    this.embeddingFallback = false,
    this.fallbackMessage,
  });

  final int schemaVersion;
  final String algorithmVersion;
  final String status;
  final List<ChapterPair> chapterPairs;
  final List<ScopeResult> scopes;
  final List<String> ignoredSourceParagraphIds;
  final List<String> ignoredTargetParagraphIds;
  final List<String> warnings;
  final String similarityBackend;
  final bool embeddingFallback;
  final String? fallbackMessage;

  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'algorithmVersion': algorithmVersion,
    'status': status,
    'chapterPairs': [for (final pair in chapterPairs) pair.toJson()],
    'scopes': [for (final scope in scopes) scope.toJson()],
    'ignoredSourceParagraphIds': ignoredSourceParagraphIds,
    'ignoredTargetParagraphIds': ignoredTargetParagraphIds,
    'warnings': warnings,
    'similarityBackend': similarityBackend,
    'embeddingFallback': embeddingFallback,
    'fallbackMessage': fallbackMessage,
  };
}

/// 运行时可选依赖：Embedding 配置、缓存与可注入客户端。不含可序列化密钥副本。
class AlignmentRuntime {
  const AlignmentRuntime({
    this.embedding,
    this.cache,
    this.client,
    this.options = const TwoPassDpOptions(),
  });

  final EmbeddingApiConfig? embedding;
  final EmbeddingCache? cache;
  final OpenAiCompatibleEmbeddingClient? client;
  final TwoPassDpOptions options;
}

class ChapterPair {
  const ChapterPair({
    required this.sourceChapterId,
    required this.targetChapterId,
    required this.origin,
    required this.score,
    required this.confidence,
  });

  final String sourceChapterId;
  final String targetChapterId;
  final String origin;
  final int? score;
  final String confidence;

  Map<String, Object?> toJson() => {
    'sourceChapterId': sourceChapterId,
    'targetChapterId': targetChapterId,
    'origin': origin,
    'score': score,
    'confidence': confidence,
  };
}

class ScopeKey {
  const ScopeKey({
    required this.mode,
    required this.sourceChapterIds,
    required this.targetChapterIds,
  });

  final String mode;
  final List<String> sourceChapterIds;
  final List<String> targetChapterIds;

  bool matches(ScopeResult scope) {
    return mode == scope.mode &&
        _listEquals(sourceChapterIds, scope.sourceChapterIds) &&
        _listEquals(targetChapterIds, scope.targetChapterIds);
  }

  Map<String, Object?> toJson() => {
    'mode': mode,
    'sourceChapterIds': sourceChapterIds,
    'targetChapterIds': targetChapterIds,
  };

  @override
  bool operator ==(Object other) {
    return other is ScopeKey &&
        other.mode == mode &&
        _listEquals(other.sourceChapterIds, sourceChapterIds) &&
        _listEquals(other.targetChapterIds, targetChapterIds);
  }

  @override
  int get hashCode => Object.hash(
    mode,
    Object.hashAll(sourceChapterIds),
    Object.hashAll(targetChapterIds),
  );
}

class ScopeResult {
  const ScopeResult({
    required this.mode,
    required this.sourceChapterIds,
    required this.targetChapterIds,
    required this.blocks,
  });

  final String mode;
  final List<String> sourceChapterIds;
  final List<String> targetChapterIds;
  final List<AlignmentBlock> blocks;

  ScopeKey get key => ScopeKey(
    mode: mode,
    sourceChapterIds: sourceChapterIds,
    targetChapterIds: targetChapterIds,
  );

  ScopeResult copyWith({List<AlignmentBlock>? blocks}) {
    return ScopeResult(
      mode: mode,
      sourceChapterIds: sourceChapterIds,
      targetChapterIds: targetChapterIds,
      blocks: blocks ?? this.blocks,
    );
  }

  Map<String, Object?> toJson() => {
    'mode': mode,
    'sourceChapterIds': sourceChapterIds,
    'targetChapterIds': targetChapterIds,
    'blocks': [for (final block in blocks) block.toJson()],
  };
}

class AlignmentBlock {
  const AlignmentBlock({
    required this.sourceParagraphIds,
    required this.targetParagraphIds,
    required this.kind,
    required this.origin,
    required this.score,
    required this.confidence,
  });

  final List<String> sourceParagraphIds;
  final List<String> targetParagraphIds;
  final String kind;
  final String origin;
  final int? score;
  final String confidence;

  bool get isPaired =>
      sourceParagraphIds.isNotEmpty && targetParagraphIds.isNotEmpty;

  bool get isUnpaired =>
      sourceParagraphIds.isEmpty || targetParagraphIds.isEmpty;

  AlignmentBlock copyWith({
    List<String>? sourceParagraphIds,
    List<String>? targetParagraphIds,
    String? kind,
    String? origin,
    int? score,
    bool clearScore = false,
    String? confidence,
  }) {
    return AlignmentBlock(
      sourceParagraphIds: sourceParagraphIds ?? this.sourceParagraphIds,
      targetParagraphIds: targetParagraphIds ?? this.targetParagraphIds,
      kind: kind ?? this.kind,
      origin: origin ?? this.origin,
      score: clearScore ? null : (score ?? this.score),
      confidence: confidence ?? this.confidence,
    );
  }

  Map<String, Object?> toJson() => {
    'sourceParagraphIds': sourceParagraphIds,
    'targetParagraphIds': targetParagraphIds,
    'kind': kind,
    'origin': origin,
    'score': score,
    'confidence': confidence,
  };
}

class ManualLayout {
  const ManualLayout({required this.scopeKey, required this.blocks});

  final ScopeKey scopeKey;
  final List<ManualBlock> blocks;
}

class ManualBlock {
  const ManualBlock({
    required this.sourceParagraphIds,
    required this.targetParagraphIds,
  });

  final List<String> sourceParagraphIds;
  final List<String> targetParagraphIds;
}

class ManualEditResult {
  const ManualEditResult.ok(this.blocks) : error = null;
  const ManualEditResult.fail(this.error) : blocks = null;

  final List<AlignmentBlock>? blocks;
  final String? error;

  bool get isSuccess => blocks != null;
}

String blockKind(List<String> sourceIds, List<String> targetIds) {
  final sourceCount = sourceIds.length;
  final targetCount = targetIds.length;
  if (sourceCount == 0 && targetCount == 0) {
    throw ArgumentError('empty block');
  }
  if (sourceCount == 0) return 'target_only';
  if (targetCount == 0) return 'source_only';
  if (sourceCount == 1 && targetCount == 1) return 'one_to_one';
  if (sourceCount == 1) return 'one_to_many';
  if (targetCount == 1) return 'many_to_one';
  return 'many_to_many';
}

AlignmentBlock manualBlockFromIds(
  List<String> sourceIds,
  List<String> targetIds,
) {
  final paired = sourceIds.isNotEmpty && targetIds.isNotEmpty;
  return AlignmentBlock(
    sourceParagraphIds: List<String>.unmodifiable(sourceIds),
    targetParagraphIds: List<String>.unmodifiable(targetIds),
    kind: blockKind(sourceIds, targetIds),
    origin: 'manual',
    score: null,
    confidence: paired ? 'manual' : 'none',
  );
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
