import 'dart:math' as math;

import 'embedding_cache.dart';
import 'embedding_client.dart';
import 'similarity.dart';

/// 用余弦相似度（可选邻域 margin）给段落跨度打分。
class EmbeddingScorer implements SpanSimilarity {
  EmbeddingScorer({required this.vectors, this.useMargin = true});

  final Map<String, List<double>> vectors;
  final bool useMargin;

  @override
  String get backendId => 'embedding';

  @override
  double score(String sourceSpan, String targetSpan) {
    final left = vectors[normalizeEmbeddingText(sourceSpan)];
    final right = vectors[normalizeEmbeddingText(targetSpan)];
    if (left == null || right == null) return 0;
    final cosine = cosineSimilarity(left, right);
    final clipped = cosine < 0 ? 0.0 : (cosine > 1 ? 1.0 : cosine);
    if (!useMargin) return clipped;
    final margin = _neighborhoodMargin(sourceSpan, targetSpan, clipped);
    final mixed = 0.75 * clipped + 0.25 * margin;
    if (mixed < 0) return 0;
    if (mixed > 1) return 1;
    return mixed;
  }

  double _neighborhoodMargin(
    String sourceSpan,
    String targetSpan,
    double cosine,
  ) {
    var bestOther = 0.0;
    final sourceKey = normalizeEmbeddingText(sourceSpan);
    final targetKey = normalizeEmbeddingText(targetSpan);
    final sourceVec = vectors[sourceKey];
    final targetVec = vectors[targetKey];
    if (sourceVec == null || targetVec == null) return cosine;
    for (final entry in vectors.entries) {
      if (entry.key == targetKey) continue;
      final other = cosineSimilarity(sourceVec, entry.value);
      if (other > bestOther) bestOther = other;
    }
    final margin = cosine - bestOther;
    if (margin < 0) return 0;
    if (margin > 1) return 1;
    return margin;
  }
}

double cosineSimilarity(List<double> a, List<double> b) {
  if (a.isEmpty || b.isEmpty || a.length != b.length) return 0;
  var dot = 0.0;
  var normA = 0.0;
  var normB = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    normA += a[i] * a[i];
    normB += b[i] * b[i];
  }
  if (normA <= 0 || normB <= 0) return 0;
  return dot / (math.sqrt(normA) * math.sqrt(normB));
}

class EmbeddingPrepareResult {
  const EmbeddingPrepareResult.ok(this.scorer) : error = null;
  const EmbeddingPrepareResult.fail(this.error) : scorer = null;

  final EmbeddingScorer? scorer;
  final String? error;

  bool get isSuccess => scorer != null;
}

/// 收集单段与多段重叠跨度，先读缓存，缺的再批量请求 API。
Future<EmbeddingPrepareResult> prepareEmbeddingScorer({
  required EmbeddingApiConfig config,
  required List<String> sourceTexts,
  required List<String> targetTexts,
  required int maxAlign,
  EmbeddingCache? cache,
  OpenAiCompatibleEmbeddingClient? client,
}) async {
  if (!config.hasApiKey) {
    return const EmbeddingPrepareResult.fail('API Key 为空');
  }
  try {
    final spans = collectOverlapSpans(
      sourceTexts: sourceTexts,
      targetTexts: targetTexts,
      maxAlign: maxAlign,
    );
    final vectors = <String, List<double>>{};
    final missing = <String>[];
    for (final span in spans) {
      final key = normalizeEmbeddingText(span);
      if (vectors.containsKey(key)) continue;
      final cached = cache == null
          ? null
          : await cache.read(model: config.model, text: span);
      if (cached != null && cached.isNotEmpty) {
        vectors[key] = cached;
      } else if (!missing.contains(span)) {
        missing.add(span);
      }
    }

    if (missing.isNotEmpty) {
      final embedder =
          client ?? OpenAiCompatibleEmbeddingClient(config: config);
      final fetched = await embedder.embed(missing);
      for (var i = 0; i < missing.length; i++) {
        final key = normalizeEmbeddingText(missing[i]);
        vectors[key] = fetched[i];
        if (cache != null) {
          await cache.write(
            model: config.model,
            text: missing[i],
            embedding: fetched[i],
          );
        }
      }
    }
    return EmbeddingPrepareResult.ok(EmbeddingScorer(vectors: vectors));
  } catch (error) {
    return EmbeddingPrepareResult.fail(_safeError(error));
  }
}

List<String> collectOverlapSpans({
  required List<String> sourceTexts,
  required List<String> targetTexts,
  required int maxAlign,
}) {
  final spans = <String>[];
  void addSide(List<String> texts) {
    for (var start = 0; start < texts.length; start++) {
      final limit = maxAlign < texts.length - start
          ? maxAlign
          : texts.length - start;
      for (var count = 1; count <= limit; count++) {
        spans.add(texts.sublist(start, start + count).join('\n'));
      }
    }
  }

  addSide(sourceTexts);
  addSide(targetTexts);
  return spans;
}

String _safeError(Object error) {
  final text = error.toString();
  if (text.toLowerCase().contains('bearer') ||
      text.toLowerCase().contains('api key')) {
    return 'Embedding 请求失败';
  }
  return 'Embedding 请求失败';
}
