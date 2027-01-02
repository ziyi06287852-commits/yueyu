import 'text_features.dart';

class TitleFeatures {
  const TitleFeatures({
    required this.folded,
    required this.ordinal,
    required this.kind,
    required this.key,
  });

  final String folded;
  final int? ordinal;
  final String? kind;
  final String key;
}

TitleFeatures extractTitleFeatures(String title) {
  final folded = foldText(title);
  final codes = folded.runes.toList();
  final candidates = <_OrdinalCandidate>[
    ..._chineseOrdinalCandidates(codes),
    ..._englishOrdinalCandidates(codes),
    ..._bareOrdinalCandidates(codes),
  ];
  candidates.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    if (byStart != 0) return byStart;
    return a.priority.compareTo(b.priority);
  });

  int? ordinal;
  String? kind;
  for (final candidate in candidates) {
    if (candidate.ordinal == null) continue;
    ordinal = candidate.ordinal;
    kind = candidate.kind;
    break;
  }

  if (ordinal == null) {
    kind = _kindWithoutOrdinal(folded, codes);
  }

  return TitleFeatures(
    folded: folded,
    ordinal: ordinal,
    kind: kind,
    key: titleKey(folded),
  );
}

class _OrdinalCandidate {
  const _OrdinalCandidate({
    required this.start,
    required this.priority,
    required this.ordinal,
    required this.kind,
  });

  final int start;
  final int priority;
  final int? ordinal;
  final String? kind;
}

List<_OrdinalCandidate> _chineseOrdinalCandidates(List<int> codes) {
  final result = <_OrdinalCandidate>[];
  for (var i = 0; i < codes.length; i++) {
    if (codes[i] != 0x7B2C) continue; // 第
    var cursor = _skipSpaces(codes, i + 1);
    final parsed = _parseNum(codes, cursor);
    if (parsed == null) {
      result.add(
        _OrdinalCandidate(start: i, priority: 0, ordinal: null, kind: null),
      );
      continue;
    }
    cursor = _skipSpaces(codes, parsed.end);
    if (cursor >= codes.length) continue;
    final kind = _chineseKind(codes[cursor]);
    if (kind == null) continue;
    result.add(
      _OrdinalCandidate(
        start: i,
        priority: 0,
        ordinal: parsed.value,
        kind: kind,
      ),
    );
  }
  return result;
}

List<_OrdinalCandidate> _englishOrdinalCandidates(List<int> codes) {
  const keywords = <String, String>{
    'chapter': 'chapter',
    'part': 'part',
    'volume': 'part',
    'book': 'part',
    'section': 'section',
    'appendix': 'appendix',
  };
  final result = <_OrdinalCandidate>[];
  for (var i = 0; i < codes.length; i++) {
    if (!_isWordBoundaryBefore(codes, i)) continue;
    for (final entry in keywords.entries) {
      final word = entry.key;
      if (!_matchesAsciiWord(codes, i, word)) continue;
      final afterWord = i + word.length;
      if (!_isWordBoundaryAfter(codes, afterWord)) continue;
      var cursor = afterWord;
      if (cursor >= codes.length || !_isSpace(codes[cursor])) continue;
      cursor = _skipSpaces(codes, cursor);
      final parsed = _parseNum(codes, cursor);
      if (parsed == null) {
        result.add(
          _OrdinalCandidate(start: i, priority: 1, ordinal: null, kind: null),
        );
        continue;
      }
      if (!_isWordBoundaryAfter(codes, parsed.end)) continue;
      result.add(
        _OrdinalCandidate(
          start: i,
          priority: 1,
          ordinal: parsed.value,
          kind: entry.value,
        ),
      );
    }
  }
  return result;
}

List<_OrdinalCandidate> _bareOrdinalCandidates(List<int> codes) {
  if (codes.isEmpty || !_isAsciiDigit(codes[0])) return const [];
  var cursor = 0;
  while (cursor < codes.length && _isAsciiDigit(codes[cursor])) {
    cursor++;
  }
  final value = int.parse(String.fromCharCodes(codes.sublist(0, cursor)));
  cursor = _skipSpaces(codes, cursor);
  if (cursor >= codes.length) return const [];
  final mark = codes[cursor];
  if (mark != 0x2E && mark != 0x29 && mark != 0x3A && mark != 0x3001) {
    return const [];
  }
  cursor++;
  if (cursor < codes.length && !_isSpace(codes[cursor])) {
    // 规格要求标记后必须有空白：`\s*` 在 Dart 默认不是 Unicode，但 fold 后空白已是空格。
    // 裸前缀写作 `^([0-9]+)\s*[.):、]\s*`，标记后的 `\s*` 允许零个空白。
  }
  return [_OrdinalCandidate(start: 0, priority: 2, ordinal: value, kind: null)];
}

String? _kindWithoutOrdinal(String folded, List<int> codes) {
  const frontEn = ['prologue', 'preface', 'foreword', 'introduction'];
  const frontZh = ['序章', '序言', '前言', '引言', '导言'];
  const epilogueEn = ['epilogue', 'conclusion', 'afterword'];
  const epilogueZh = ['后记', '尾声', '结语', '跋'];
  const notesEn = ['notes', 'bibliography', 'references', 'index'];
  const notesZh = ['注释', '尾注', '致谢', '参考书目', '参考文献', '索引'];

  if (_startsWithEnglishWord(codes, 'appendix') || folded.startsWith('附录')) {
    return 'appendix';
  }
  for (final word in frontEn) {
    if (_startsWithEnglishWord(codes, word)) return 'front';
  }
  for (final prefix in frontZh) {
    if (folded.startsWith(prefix)) return 'front';
  }
  for (final word in epilogueEn) {
    if (_startsWithEnglishWord(codes, word)) return 'epilogue';
  }
  for (final prefix in epilogueZh) {
    if (folded.startsWith(prefix)) return 'epilogue';
  }
  if (folded.startsWith('acknowledg')) return 'notes';
  for (final word in notesEn) {
    if (_startsWithEnglishWord(codes, word)) return 'notes';
  }
  for (final prefix in notesZh) {
    if (folded.startsWith(prefix)) return 'notes';
  }
  return null;
}

class _ParsedNum {
  const _ParsedNum(this.value, this.end);
  final int value;
  final int end;
}

_ParsedNum? _parseNum(List<int> codes, int start) {
  if (start >= codes.length) return null;
  if (_isAsciiDigit(codes[start])) {
    var end = start;
    while (end < codes.length && _isAsciiDigit(codes[end])) {
      end++;
    }
    return _ParsedNum(
      int.parse(String.fromCharCodes(codes.sublist(start, end))),
      end,
    );
  }
  if (_isChineseNumeral(codes[start])) {
    var end = start;
    while (end < codes.length && _isChineseNumeral(codes[end])) {
      end++;
    }
    final value = parseChineseNumeral(
      String.fromCharCodes(codes.sublist(start, end)),
    );
    if (value == null) return null;
    return _ParsedNum(value, end);
  }
  if (_isAsciiLower(codes[start])) {
    var end = start;
    while (end < codes.length && _isAsciiLower(codes[end])) {
      end++;
    }
    final token = String.fromCharCodes(codes.sublist(start, end));
    final english = _englishNumber(token);
    if (english != null) return _ParsedNum(english, end);
    final roman = parseRomanNumeral(token);
    if (roman != null) return _ParsedNum(roman, end);
    return null;
  }
  return null;
}

int? parseChineseNumeral(String token) {
  if (token.isEmpty) return null;
  var total = 0;
  var cur = 0;
  for (final rune in token.runes) {
    final digit = _chineseDigit(rune);
    if (digit != null) {
      cur = digit;
      continue;
    }
    final unit = _chineseUnit(rune);
    if (unit == null) return null;
    if (cur == 0) cur = 1;
    total += cur * unit;
    cur = 0;
  }
  final value = total + cur;
  if (value < 0 || value > 9999) return null;
  return value;
}

int? parseRomanNumeral(String token) {
  if (token.isEmpty) return null;
  for (final code in token.runes) {
    if (!_isRomanChar(code)) return null;
  }
  final value = _evalRoman(token);
  if (value < 1 || value > 3999) return null;
  if (_canonicalRoman(value) != token) return null;
  return value;
}

int _evalRoman(String token) {
  var total = 0;
  final codes = token.runes.toList();
  for (var i = 0; i < codes.length; i++) {
    final current = _romanValue(codes[i]);
    final next = i + 1 < codes.length ? _romanValue(codes[i + 1]) : 0;
    if (current < next) {
      total -= current;
    } else {
      total += current;
    }
  }
  return total;
}

String _canonicalRoman(int value) {
  const table = <(int, String)>[
    (1000, 'm'),
    (900, 'cm'),
    (500, 'd'),
    (400, 'cd'),
    (100, 'c'),
    (90, 'xc'),
    (50, 'l'),
    (40, 'xl'),
    (10, 'x'),
    (9, 'ix'),
    (5, 'v'),
    (4, 'iv'),
    (1, 'i'),
  ];
  final buffer = StringBuffer();
  var rest = value;
  for (final entry in table) {
    while (rest >= entry.$1) {
      buffer.write(entry.$2);
      rest -= entry.$1;
    }
  }
  return buffer.toString();
}

int? _englishNumber(String token) {
  const words = <String, int>{
    'one': 1,
    'two': 2,
    'three': 3,
    'four': 4,
    'five': 5,
    'six': 6,
    'seven': 7,
    'eight': 8,
    'nine': 9,
    'ten': 10,
    'eleven': 11,
    'twelve': 12,
    'thirteen': 13,
    'fourteen': 14,
    'fifteen': 15,
    'sixteen': 16,
    'seventeen': 17,
    'eighteen': 18,
    'nineteen': 19,
    'twenty': 20,
  };
  return words[token];
}

String? _chineseKind(int code) {
  switch (code) {
    case 0x7AE0: // 章
    case 0x56DE: // 回
      return 'chapter';
    case 0x8282: // 节
      return 'section';
    case 0x5377: // 卷
    case 0x90E8: // 部
    case 0x7BC7: // 篇
      return 'part';
    default:
      return null;
  }
}

int? _chineseDigit(int rune) {
  switch (rune) {
    case 0x96F6: // 零
    case 0x3007: // 〇
      return 0;
    case 0x4E00: // 一
      return 1;
    case 0x4E8C: // 二
    case 0x4E24: // 两
      return 2;
    case 0x4E09: // 三
      return 3;
    case 0x56DB: // 四
      return 4;
    case 0x4E94: // 五
      return 5;
    case 0x516D: // 六
      return 6;
    case 0x4E03: // 七
      return 7;
    case 0x516B: // 八
      return 8;
    case 0x4E5D: // 九
      return 9;
    default:
      return null;
  }
}

int? _chineseUnit(int rune) {
  switch (rune) {
    case 0x5341: // 十
      return 10;
    case 0x767E: // 百
      return 100;
    case 0x5343: // 千
      return 1000;
    default:
      return null;
  }
}

bool _isChineseNumeral(int code) =>
    _chineseDigit(code) != null || _chineseUnit(code) != null;

bool _isRomanChar(int code) =>
    code == 0x69 ||
    code == 0x76 ||
    code == 0x78 ||
    code == 0x6C ||
    code == 0x63 ||
    code == 0x64 ||
    code == 0x6D;

int _romanValue(int code) {
  switch (code) {
    case 0x6D:
      return 1000;
    case 0x64:
      return 500;
    case 0x63:
      return 100;
    case 0x6C:
      return 50;
    case 0x78:
      return 10;
    case 0x76:
      return 5;
    case 0x69:
      return 1;
    default:
      return 0;
  }
}

int _skipSpaces(List<int> codes, int index) {
  var cursor = index;
  while (cursor < codes.length && _isSpace(codes[cursor])) {
    cursor++;
  }
  return cursor;
}

bool _isSpace(int code) => code == 0x20;

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isAsciiLower(int code) => code >= 0x61 && code <= 0x7A;

bool _isAsciiWordChar(int code) =>
    _isAsciiLower(code) ||
    _isAsciiDigit(code) ||
    (code >= 0x41 && code <= 0x5A) ||
    code == 0x5F;

bool _isWordBoundaryBefore(List<int> codes, int index) {
  if (index <= 0) return true;
  return !_isAsciiWordChar(codes[index - 1]);
}

bool _isWordBoundaryAfter(List<int> codes, int index) {
  if (index >= codes.length) return true;
  return !_isAsciiWordChar(codes[index]);
}

bool _matchesAsciiWord(List<int> codes, int start, String word) {
  if (start + word.length > codes.length) return false;
  for (var i = 0; i < word.length; i++) {
    if (codes[start + i] != word.codeUnitAt(i)) return false;
  }
  return true;
}

bool _startsWithEnglishWord(List<int> codes, String word) {
  if (!_matchesAsciiWord(codes, 0, word)) return false;
  return _isWordBoundaryAfter(codes, word.length);
}
