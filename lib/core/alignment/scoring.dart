import '../models/document.dart';
import 'text_features.dart';
import 'title_features.dart';

class ChapterProfile {
  const ChapterProfile({
    required this.chapter,
    required this.title,
    required this.bodyUnits,
    required this.alignableCount,
  });

  final Chapter chapter;
  final TitleFeatures title;
  final int bodyUnits;
  final int alignableCount;
}

class ParagraphProfile {
  const ParagraphProfile({required this.paragraph, required this.features});

  final Paragraph paragraph;
  final ParagraphFeatures features;
}

int chapterEvidenceScore({
  required ChapterProfile english,
  required ChapterProfile chinese,
}) {
  if (_ordinalConflict(english.title.ordinal, chinese.title.ordinal)) {
    return -1;
  }

  var score = 0;
  final enOrd = english.title.ordinal;
  final zhOrd = chinese.title.ordinal;
  if (enOrd != null && zhOrd != null && enOrd == zhOrd) {
    score += 35;
  }

  final enKind = english.title.kind;
  final zhKind = chinese.title.kind;
  if (enKind != null && zhKind != null && enKind == zhKind) {
    score += 15;
  }

  score += _titleScore(english.title.key, chinese.title.key);
  score += _chapterLengthScore(english.bodyUnits, chinese.bodyUnits);
  score += _paragraphCountScore(english.alignableCount, chinese.alignableCount);
  if (score > 100) return 100;
  return score;
}

bool ordinalConflict(int? a, int? b) => _ordinalConflict(a, b);

int paragraphScore({
  required ParagraphFeatures english,
  required ParagraphFeatures chinese,
}) {
  return _lengthScore(english.units, chinese.units) +
      _sentenceScore(english.sentenceUnits, chinese.sentenceUnits) +
      _styleScore(english, chinese) +
      _numberScore(english.numList, chinese.numList) +
      _latinScore(english.latinSet, chinese.latinSet);
}

String chapterConfidence(String origin, int score) {
  if (origin == 'fallback_order') return 'low';
  return score >= 75 ? 'high' : 'medium';
}

String paragraphAutoConfidence(int score) {
  if (score >= 80) return 'high';
  if (score >= 70) return 'medium';
  return 'low';
}

int _titleScore(String keyA, String keyB) {
  if (keyA.isEmpty || keyB.isEmpty) return 0;
  if (keyA == keyB) return 30;
  final gramsA = bigrams(keyA);
  final gramsB = bigrams(keyB);
  final union = {...gramsA, ...gramsB};
  if (union.isEmpty) return 0;
  var intersection = 0;
  for (final gram in gramsA) {
    if (gramsB.contains(gram)) intersection++;
  }
  final jaccard = (100 * intersection) ~/ union.length;
  if (jaccard >= 60) return 20;
  if (jaccard >= 35) return 10;
  if (jaccard > 0) return 5;
  return 0;
}

int _chapterLengthScore(int uEn, int uZh) {
  if (uEn == 0 && uZh == 0) return 10;
  if (uEn == 0 || uZh == 0) return 0;
  final ratio = lengthRatio100(uEn, uZh)!;
  return _bandScore(ratio, const [25, 18, 12, 6, 0]);
}

int _paragraphCountScore(int p1, int p2) {
  if (p1 == 0 && p2 == 0) return 10;
  if (p1 == 0 || p2 == 0) return 0;
  final min = p1 < p2 ? p1 : p2;
  final max = p1 > p2 ? p1 : p2;
  final p = (100 * min) ~/ max;
  if (p >= 80) return 15;
  if (p >= 60) return 10;
  if (p >= 40) return 5;
  return 0;
}

int _lengthScore(int uEn, int uZh) {
  final ratio = lengthRatio100(uEn, uZh);
  if (ratio == null) return 0;
  return _bandScore(ratio, const [40, 30, 20, 10, 0]);
}

int _bandScore(int ratio, List<int> scores) {
  if (ratio >= 65 && ratio <= 150) return scores[0];
  if ((ratio >= 50 && ratio <= 64) || (ratio >= 151 && ratio <= 200)) {
    return scores[1];
  }
  if ((ratio >= 40 && ratio <= 49) || (ratio >= 201 && ratio <= 260)) {
    return scores[2];
  }
  if ((ratio >= 30 && ratio <= 39) || (ratio >= 261 && ratio <= 330)) {
    return scores[3];
  }
  return scores[4];
}

int _sentenceScore(int a, int b) {
  final min = a < b ? a : b;
  final max = a > b ? a : b;
  if (max == 0) return 0;
  final s = (100 * min) ~/ max;
  if (s >= 80) return 15;
  if (s >= 60) return 10;
  if (s >= 40) return 5;
  return 0;
}

int _styleScore(ParagraphFeatures a, ParagraphFeatures b) {
  var score = 0;
  if (a.hasQuote == b.hasQuote) score += 4;
  if (a.hasQuestion == b.hasQuestion) score += 3;
  if (a.hasExclamation == b.hasExclamation) score += 3;
  if (a.hasEllipsis == b.hasEllipsis) score += 3;
  if (a.hasDash == b.hasDash) score += 2;
  return score;
}

int _numberScore(List<String> a, List<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final countsA = _multiset(a);
  final countsB = _multiset(b);
  var intersection = 0;
  for (final entry in countsA.entries) {
    final other = countsB[entry.key] ?? 0;
    intersection += entry.value < other ? entry.value : other;
  }
  final f = (200 * intersection) ~/ (a.length + b.length);
  if (f >= 80) return 15;
  if (f >= 50) return 10;
  if (f >= 25) return 5;
  return 0;
}

int _latinScore(Set<String> latinEn, Set<String> latinZh) {
  if (latinZh.isEmpty) return 0;
  var intersection = 0;
  for (final word in latinZh) {
    if (latinEn.contains(word)) intersection++;
  }
  final j = (100 * intersection) ~/ latinZh.length;
  if (j >= 80) return 15;
  if (j >= 50) return 10;
  if (j > 0) return 5;
  return 0;
}

Map<String, int> _multiset(List<String> items) {
  final counts = <String, int>{};
  for (final item in items) {
    counts[item] = (counts[item] ?? 0) + 1;
  }
  return counts;
}

bool _ordinalConflict(int? a, int? b) => a != null && b != null && a != b;
