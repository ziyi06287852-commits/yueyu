import 'dart:math' as math;

import 'similarity.dart';

/// 两阶段多对多对齐的可调参数。全部由本实现自行选定，不依赖外部代码。
class TwoPassDpOptions {
  const TwoPassDpOptions({
    this.maxAlign = 5,
    this.win = 8,
    this.skip = -0.20,
    this.lenPenalty = 0.12,
    this.minPairScore = 0.42,
  });

  /// 一个对齐珠最多覆盖的源+译段落数，覆盖 1:1、1:N、N:1、N:M。
  final int maxAlign;

  /// 第二阶段围绕第一阶段路径的窗口半径。
  final int win;

  /// 跳过一段（0:1 或 1:0）的分数，通常为负。
  final double skip;

  /// 长度比偏离全书校准比时的惩罚系数。
  final double lenPenalty;

  /// 低于该相似度的配对不如拆成单边块。
  final double minPairScore;
}

class AlignmentBead {
  const AlignmentBead({
    required this.sourceStart,
    required this.sourceCount,
    required this.targetStart,
    required this.targetCount,
    required this.score,
  });

  final int sourceStart;
  final int sourceCount;
  final int targetStart;
  final int targetCount;
  final double score;
}

/// 标准两阶段多对多 DP：先用 0:1/1:0/1:1 找对角走廊，再在窗口内做多对多。
List<AlignmentBead> alignTwoPassManyToMany({
  required List<String> sourceTexts,
  required List<String> targetTexts,
  required SpanSimilarity similarity,
  TwoPassDpOptions options = const TwoPassDpOptions(),
  double lengthRatio = 1.0,
}) {
  final sourceCount = sourceTexts.length;
  final targetCount = targetTexts.length;
  if (sourceCount == 0 && targetCount == 0) return const [];
  if (sourceCount == 0) {
    return [
      for (var j = 0; j < targetCount; j++)
        AlignmentBead(
          sourceStart: 0,
          sourceCount: 0,
          targetStart: j,
          targetCount: 1,
          score: options.skip,
        ),
    ];
  }
  if (targetCount == 0) {
    return [
      for (var i = 0; i < sourceCount; i++)
        AlignmentBead(
          sourceStart: i,
          sourceCount: 1,
          targetStart: 0,
          targetCount: 0,
          score: options.skip,
        ),
    ];
  }

  final pairScore = List<List<double>>.generate(
    sourceCount,
    (i) => List<double>.generate(
      targetCount,
      (j) => similarity.score(sourceTexts[i], targetTexts[j]),
    ),
  );

  final anchors = _firstPassPath(
    pairScore: pairScore,
    skip: options.skip,
    minPairScore: options.minPairScore,
  );
  final band = _corridorBand(
    sourceCount: sourceCount,
    targetCount: targetCount,
    anchors: anchors,
    win: options.win,
  );

  final beads = _secondPass(
    sourceTexts: sourceTexts,
    targetTexts: targetTexts,
    similarity: similarity,
    options: options,
    lengthRatio: lengthRatio,
    band: band,
  );
  if (beads.isNotEmpty) return beads;

  return _secondPass(
    sourceTexts: sourceTexts,
    targetTexts: targetTexts,
    similarity: similarity,
    options: options,
    lengthRatio: lengthRatio,
    band: [for (var i = 0; i <= sourceCount; i++) (0, targetCount)],
  );
}

List<(int, int)> _firstPassPath({
  required List<List<double>> pairScore,
  required double skip,
  required double minPairScore,
}) {
  final sourceCount = pairScore.length;
  final targetCount = pairScore.first.length;
  final dp = List<List<double>>.generate(
    sourceCount + 1,
    (_) => List<double>.filled(targetCount + 1, 0),
  );
  final pointer = List<List<int>>.generate(
    sourceCount + 1,
    (_) => List<int>.filled(targetCount + 1, 0),
  );

  for (var i = 1; i <= sourceCount; i++) {
    dp[i][0] = dp[i - 1][0] + skip;
    pointer[i][0] = 1; // skip source
  }
  for (var j = 1; j <= targetCount; j++) {
    dp[0][j] = dp[0][j - 1] + skip;
    pointer[0][j] = 2; // skip target
  }

  for (var i = 1; i <= sourceCount; i++) {
    for (var j = 1; j <= targetCount; j++) {
      var best = dp[i - 1][j] + skip;
      var choice = 1;
      final skipTarget = dp[i][j - 1] + skip;
      if (skipTarget > best) {
        best = skipTarget;
        choice = 2;
      }
      final similarity = pairScore[i - 1][j - 1];
      if (similarity >= minPairScore) {
        final paired = dp[i - 1][j - 1] + similarity;
        if (paired >= best) {
          best = paired;
          choice = 3;
        }
      }
      dp[i][j] = best;
      pointer[i][j] = choice;
    }
  }

  final anchors = <(int, int)>[];
  var i = sourceCount;
  var j = targetCount;
  while (i > 0 || j > 0) {
    final choice = pointer[i][j];
    if (choice == 3 && i > 0 && j > 0) {
      anchors.add((i, j));
      i--;
      j--;
    } else if (choice == 1 && i > 0) {
      i--;
    } else if (j > 0) {
      j--;
    } else {
      i--;
    }
  }
  return anchors.reversed.toList();
}

List<(int, int)> _corridorBand({
  required int sourceCount,
  required int targetCount,
  required List<(int, int)> anchors,
  required int win,
}) {
  final points = <(int, int)>[(0, 0), ...anchors, (sourceCount, targetCount)];
  final expected = List<int>.filled(sourceCount + 1, 0);
  for (var p = 0; p < points.length - 1; p++) {
    final start = points[p];
    final end = points[p + 1];
    final srcSpan = end.$1 - start.$1;
    for (var i = start.$1; i <= end.$1; i++) {
      if (srcSpan == 0) {
        expected[i] = end.$2;
      } else {
        final t = (i - start.$1) / srcSpan;
        expected[i] = (start.$2 + (end.$2 - start.$2) * t).round();
      }
    }
  }

  final radius = win < 1 ? 1 : win;
  return [
    for (var i = 0; i <= sourceCount; i++)
      (
        math.max(0, expected[i] - radius),
        math.min(targetCount, expected[i] + radius),
      ),
  ];
}

List<AlignmentBead> _secondPass({
  required List<String> sourceTexts,
  required List<String> targetTexts,
  required SpanSimilarity similarity,
  required TwoPassDpOptions options,
  required double lengthRatio,
  required List<(int, int)> band,
}) {
  final sourceCount = sourceTexts.length;
  final targetCount = targetTexts.length;
  const negInf = -1e12;
  final dp = List<List<double>>.generate(
    sourceCount + 1,
    (_) => List<double>.filled(targetCount + 1, negInf),
  );
  final beads = _beadTypes(options.maxAlign);
  final backA = List<List<int>>.generate(
    sourceCount + 1,
    (_) => List<int>.filled(targetCount + 1, 0),
  );
  final backB = List<List<int>>.generate(
    sourceCount + 1,
    (_) => List<int>.filled(targetCount + 1, 0),
  );

  dp[0][0] = 0;
  for (var i = 0; i <= sourceCount; i++) {
    final low = band[i].$1;
    final high = band[i].$2;
    for (var j = low; j <= high; j++) {
      if (i == 0 && j == 0) continue;
      var best = negInf;
      var bestA = 0;
      var bestB = 0;
      for (final bead in beads) {
        final a = bead.$1;
        final b = bead.$2;
        if (i < a || j < b) continue;
        final prevI = i - a;
        final prevJ = j - b;
        if (prevJ < band[prevI].$1 || prevJ > band[prevI].$2) continue;
        if (dp[prevI][prevJ] <= negInf / 2) continue;
        final score = _beadScore(
          sourceTexts: sourceTexts,
          targetTexts: targetTexts,
          sourceStart: prevI,
          sourceCount: a,
          targetStart: prevJ,
          targetCount: b,
          similarity: similarity,
          options: options,
          lengthRatio: lengthRatio,
        );
        final total = dp[prevI][prevJ] + score;
        if (total > best ||
            (total == best && _preferBead(a, b, bestA, bestB))) {
          best = total;
          bestA = a;
          bestB = b;
        }
      }
      if (best > negInf / 2) {
        dp[i][j] = best;
        backA[i][j] = bestA;
        backB[i][j] = bestB;
      }
    }
  }

  if (dp[sourceCount][targetCount] <= negInf / 2) return const [];

  final reversed = <AlignmentBead>[];
  var i = sourceCount;
  var j = targetCount;
  while (i > 0 || j > 0) {
    final a = backA[i][j];
    final b = backB[i][j];
    if (a == 0 && b == 0) return const [];
    reversed.add(
      AlignmentBead(
        sourceStart: i - a,
        sourceCount: a,
        targetStart: j - b,
        targetCount: b,
        score: _beadScore(
          sourceTexts: sourceTexts,
          targetTexts: targetTexts,
          sourceStart: i - a,
          sourceCount: a,
          targetStart: j - b,
          targetCount: b,
          similarity: similarity,
          options: options,
          lengthRatio: lengthRatio,
        ),
      ),
    );
    i -= a;
    j -= b;
  }
  return reversed.reversed.toList();
}

List<(int, int)> _beadTypes(int maxAlign) {
  final limit = maxAlign < 2 ? 2 : maxAlign;
  final beads = <(int, int)>[];
  for (var a = 0; a <= limit; a++) {
    for (var b = 0; b <= limit; b++) {
      if (a + b == 0) continue;
      if (a + b > limit) continue;
      beads.add((a, b));
    }
  }
  beads.sort((left, right) {
    final bySum = (left.$1 + left.$2).compareTo(right.$1 + right.$2);
    if (bySum != 0) return bySum;
    return left.$1.compareTo(right.$1);
  });
  return beads;
}

bool _preferBead(int a, int b, int bestA, int bestB) {
  final paired = a > 0 && b > 0;
  final bestPaired = bestA > 0 && bestB > 0;
  if (paired != bestPaired) return paired;
  final size = a + b;
  final bestSize = bestA + bestB;
  if (size != bestSize) return size < bestSize;
  return a < bestA;
}

double _beadScore({
  required List<String> sourceTexts,
  required List<String> targetTexts,
  required int sourceStart,
  required int sourceCount,
  required int targetStart,
  required int targetCount,
  required SpanSimilarity similarity,
  required TwoPassDpOptions options,
  required double lengthRatio,
}) {
  if (sourceCount == 0) return options.skip * targetCount;
  if (targetCount == 0) return options.skip * sourceCount;

  final sourceSpan = _joinSpan(sourceTexts, sourceStart, sourceCount);
  final targetSpan = _joinSpan(targetTexts, targetStart, targetCount);
  final sim = similarity.score(sourceSpan, targetSpan);
  if (sim < options.minPairScore) {
    return options.skip * (sourceCount + targetCount);
  }
  final penalty = _lengthPenalty(
    sourceSpan: sourceSpan,
    targetSpan: targetSpan,
    lengthRatio: lengthRatio,
    weight: options.lenPenalty,
  );
  var score = sim - penalty;
  if (sourceCount + targetCount > 2) {
    score -= 0.03 * (sourceCount + targetCount - 2);
    var bestOneToOne = 0.0;
    for (var i = 0; i < sourceCount; i++) {
      for (var j = 0; j < targetCount; j++) {
        final one = similarity.score(
          sourceTexts[sourceStart + i],
          targetTexts[targetStart + j],
        );
        if (one > bestOneToOne) bestOneToOne = one;
      }
    }
    // 多对多必须明显好于珠内最好的 1:1，否则多出来的段应保持单边。
    if (sim < bestOneToOne + 0.06) {
      score -= 0.28;
    }
  }
  return score;
}

double _lengthPenalty({
  required String sourceSpan,
  required String targetSpan,
  required double lengthRatio,
  required double weight,
}) {
  final sourceLen = math.max(1, utf8Length(sourceSpan));
  final targetLen = math.max(1, utf8Length(targetSpan));
  // lengthRatio = 全书源侧 UTF-8 长度 / 译侧 UTF-8 长度。
  final expectedTarget = sourceLen / (lengthRatio <= 0 ? 1.0 : lengthRatio);
  final ratio = targetLen / math.max(1.0, expectedTarget);
  final distance = ratio >= 1 ? ratio : 1 / ratio;
  return weight * math.log(distance);
}

String _joinSpan(List<String> texts, int start, int count) {
  if (count <= 0) return '';
  return texts.sublist(start, start + count).join('\n');
}
