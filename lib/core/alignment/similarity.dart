import 'text_features.dart';

/// 段落跨度相似度，范围约定为 0–1，供两阶段 DP 使用。
abstract class SpanSimilarity {
  String get backendId;

  double score(String sourceSpan, String targetSpan);
}

/// 默认可离线的本地特征打分器：长度、句数、标点/对话、数字锚点、拉丁专名。
class LocalFeatureScorer implements SpanSimilarity {
  const LocalFeatureScorer({this.lengthRatio = 1.6});

  /// 期望的「中文单位 / 英文单位」比值；由全书长度比校准后传入。
  final double lengthRatio;

  @override
  String get backendId => 'local';

  @override
  double score(String sourceSpan, String targetSpan) {
    return scoreFeatures(
      extractParagraphFeatures(sourceSpan),
      extractParagraphFeatures(targetSpan),
      sourceIsEnglishHint: _looksMoreEnglish(sourceSpan, targetSpan),
    );
  }

  double scoreDirected({
    required String englishSpan,
    required String chineseSpan,
  }) {
    return scoreFeatures(
      extractParagraphFeatures(englishSpan),
      extractParagraphFeatures(chineseSpan),
      sourceIsEnglishHint: true,
    );
  }

  double scoreFeatures(
    ParagraphFeatures left,
    ParagraphFeatures right, {
    required bool sourceIsEnglishHint,
  }) {
    final english = sourceIsEnglishHint ? left : right;
    final chinese = sourceIsEnglishHint ? right : left;
    if (english.units == 0 && chinese.units == 0) {
      return left.folded == right.folded && left.folded.isNotEmpty ? 1 : 0.55;
    }
    if (english.units == 0 || chinese.units == 0) return 0.05;

    final length = _lengthScore(english.units, chinese.units);
    final sentences = _sentenceScore(
      english.sentenceUnits,
      chinese.sentenceUnits,
    );
    final style = _styleScore(english, chinese);
    final numbers = _numberScore(english.numList, chinese.numList);
    final latin = _latinScore(english.latinSet, chinese.latinSet);
    final total = length + sentences + style + numbers + latin;
    if (total < 0) return 0;
    if (total > 1) return 1;
    return total;
  }

  double _lengthScore(int englishUnits, int chineseUnits) {
    final expected = lengthRatio <= 0 ? 1.6 : lengthRatio;
    final actual = chineseUnits / englishUnits;
    final ratio = actual / expected;
    final distance = ratio >= 1 ? ratio : 1 / ratio;
    if (distance <= 1.25) return 0.38;
    if (distance <= 1.55) return 0.28;
    if (distance <= 2.0) return 0.16;
    if (distance <= 2.8) return 0.08;
    return 0.0;
  }

  double _sentenceScore(int a, int b) {
    final min = a < b ? a : b;
    final max = a > b ? a : b;
    if (max == 0) return 0;
    final agreement = min / max;
    if (agreement >= 0.8) return 0.16;
    if (agreement >= 0.6) return 0.10;
    if (agreement >= 0.4) return 0.05;
    return 0;
  }

  double _styleScore(ParagraphFeatures a, ParagraphFeatures b) {
    var score = 0.0;
    if (a.hasQuote == b.hasQuote) score += 0.03;
    if (a.hasQuestion == b.hasQuestion) score += 0.025;
    if (a.hasExclamation == b.hasExclamation) score += 0.025;
    if (a.hasEllipsis == b.hasEllipsis) score += 0.02;
    if (a.hasDash == b.hasDash) score += 0.02;
    return score;
  }

  double _numberScore(List<String> a, List<String> b) {
    if (a.isEmpty && b.isEmpty) return 0.04;
    if (a.isEmpty || b.isEmpty) return 0;
    final countsA = <String, int>{};
    final countsB = <String, int>{};
    for (final item in a) {
      countsA[item] = (countsA[item] ?? 0) + 1;
    }
    for (final item in b) {
      countsB[item] = (countsB[item] ?? 0) + 1;
    }
    var intersection = 0;
    for (final entry in countsA.entries) {
      final other = countsB[entry.key] ?? 0;
      intersection += entry.value < other ? entry.value : other;
    }
    final f = (2 * intersection) / (a.length + b.length);
    if (f >= 0.8) return 0.22;
    if (f >= 0.5) return 0.14;
    if (f >= 0.25) return 0.07;
    return 0;
  }

  double _latinScore(Set<String> latinEn, Set<String> latinZh) {
    if (latinZh.isEmpty) return 0.02;
    var intersection = 0;
    for (final word in latinZh) {
      if (latinEn.contains(word)) intersection++;
    }
    final j = intersection / latinZh.length;
    if (j >= 0.8) return 0.20;
    if (j >= 0.5) return 0.12;
    if (j > 0) return 0.06;
    return 0;
  }
}

bool _looksMoreEnglish(String left, String right) {
  var leftLatin = 0;
  var leftHan = 0;
  var rightLatin = 0;
  var rightHan = 0;
  for (final code in left.runes) {
    if (isHanCodePoint(code)) {
      leftHan++;
    } else if ((code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A)) {
      leftLatin++;
    }
  }
  for (final code in right.runes) {
    if (isHanCodePoint(code)) {
      rightHan++;
    } else if ((code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A)) {
      rightLatin++;
    }
  }
  if (leftLatin + rightHan >= rightLatin + leftHan) return true;
  return false;
}

/// 用两侧正文总长度校准中英长度比；样本不足时回到默认 1.6。
double calibrateLengthRatio({
  required Iterable<String> englishTexts,
  required Iterable<String> chineseTexts,
}) {
  final englishUnits = [
    for (final text in englishTexts)
      if (countLengthUnits(foldText(text)) > 0)
        countLengthUnits(foldText(text)),
  ]..sort();
  final chineseUnits = [
    for (final text in chineseTexts)
      if (countLengthUnits(foldText(text)) > 0)
        countLengthUnits(foldText(text)),
  ]..sort();
  if (englishUnits.isNotEmpty && chineseUnits.isNotEmpty) {
    final englishMedian = englishUnits[englishUnits.length ~/ 2];
    final chineseMedian = chineseUnits[chineseUnits.length ~/ 2];
    if (englishMedian > 0) {
      final ratio = chineseMedian / englishMedian;
      // 中英段落单位比通常靠近 1.6；过低/过高多半是多出来的段把总量拉歪了。
      if (ratio >= 1.0 && ratio <= 2.5) return ratio;
    }
  }
  return 1.6;
}

int utf8Length(String text) {
  var length = 0;
  for (final code in text.runes) {
    if (code <= 0x7F) {
      length += 1;
    } else if (code <= 0x7FF) {
      length += 2;
    } else if (code <= 0xFFFF) {
      length += 3;
    } else {
      length += 4;
    }
  }
  return length;
}
