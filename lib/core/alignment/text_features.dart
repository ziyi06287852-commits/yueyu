/// 文本折叠、长度单位与段落五类特征。全部按 Unicode 码点处理。

class ParagraphFeatures {
  const ParagraphFeatures({
    required this.folded,
    required this.units,
    required this.numList,
    required this.latinSet,
    required this.sentenceUnits,
    required this.hasQuote,
    required this.hasQuestion,
    required this.hasExclamation,
    required this.hasEllipsis,
    required this.hasDash,
  });

  final String folded;
  final int units;
  final List<String> numList;
  final Set<String> latinSet;
  final int sentenceUnits;
  final bool hasQuote;
  final bool hasQuestion;
  final bool hasExclamation;
  final bool hasEllipsis;
  final bool hasDash;
}

/// 只生成打分用副本：换行、全角 ASCII、ASCII 大小写、空白折叠。
String foldText(String text) {
  final runes = text.runes.toList();
  final mapped = <int>[];
  for (var i = 0; i < runes.length; i++) {
    var code = runes[i];
    if (code == 0x0D) {
      if (i + 1 < runes.length && runes[i + 1] == 0x0A) {
        continue;
      }
      code = 0x0A;
    }
    if (code >= 0xFF01 && code <= 0xFF5E) {
      code -= 0xFEE0;
    } else if (code == 0x3000) {
      code = 0x20;
    }
    if (code >= 0x41 && code <= 0x5A) {
      code += 0x20;
    }
    mapped.add(code);
  }

  final collapsed = <int>[];
  var pendingSpace = false;
  for (final code in mapped) {
    if (_isUnicodeWhiteSpace(code)) {
      pendingSpace = collapsed.isNotEmpty;
      continue;
    }
    if (pendingSpace) {
      collapsed.add(0x20);
      pendingSpace = false;
    }
    collapsed.add(code);
  }
  return String.fromCharCodes(collapsed);
}

ParagraphFeatures extractParagraphFeatures(String text) {
  final folded = foldText(text);
  return ParagraphFeatures(
    folded: folded,
    units: countLengthUnits(folded),
    numList: extractNumList(folded),
    latinSet: extractLatinSet(folded),
    sentenceUnits: countSentenceUnits(folded),
    hasQuote: _hasQuote(folded),
    hasQuestion: folded.contains('?'),
    hasExclamation: folded.contains('!'),
    hasEllipsis: folded.contains('…') || folded.contains('...'),
    hasDash: folded.contains('—') || folded.contains('--'),
  );
}

int countLengthUnits(String folded) {
  var units = 0;
  var inAsciiRun = false;
  for (final code in folded.runes) {
    if (_isAsciiLetterOrDigit(code)) {
      if (!inAsciiRun) {
        units++;
        inAsciiRun = true;
      }
      continue;
    }
    inAsciiRun = false;
    if (isHanCodePoint(code)) units++;
  }
  return units;
}

List<String> extractNumList(String folded) {
  final result = <String>[];
  final codes = folded.runes.toList();
  var i = 0;
  while (i < codes.length) {
    if (!_isAsciiDigit(codes[i])) {
      i++;
      continue;
    }
    final start = i;
    while (i < codes.length && _isAsciiDigit(codes[i])) {
      i++;
    }
    var end = i;
    if (i + 1 < codes.length &&
        codes[i] == 0x2E &&
        _isAsciiDigit(codes[i + 1])) {
      i++;
      while (i < codes.length && _isAsciiDigit(codes[i])) {
        i++;
      }
      end = i;
    }
    result.add(
      _normalizeNumberToken(String.fromCharCodes(codes.sublist(start, end))),
    );
  }
  return result;
}

Set<String> extractLatinSet(String folded) {
  final result = <String>{};
  final codes = folded.runes.toList();
  var i = 0;
  while (i < codes.length) {
    if (!_isAsciiLower(codes[i])) {
      i++;
      continue;
    }
    final start = i;
    while (i < codes.length && _isAsciiLower(codes[i])) {
      i++;
    }
    if (i - start >= 2) {
      result.add(String.fromCharCodes(codes.sublist(start, i)));
    }
  }
  return result;
}

int countSentenceUnits(String folded) {
  var count = 0;
  var inRun = false;
  for (final code in folded.runes) {
    if (_isSentenceMark(code)) {
      if (!inRun) {
        count++;
        inRun = true;
      }
    } else {
      inRun = false;
    }
  }
  return count == 0 ? 1 : count;
}

/// `R100 = (500 * Uzh) ~/ (8 * Uen)`；任一侧为 0 时返回 null。
int? lengthRatio100(int uEn, int uZh) {
  if (uEn <= 0 || uZh <= 0) return null;
  return (500 * uZh) ~/ (8 * uEn);
}

bool isHanCodePoint(int code) {
  return (code >= 0x3400 && code <= 0x4DBF) ||
      (code >= 0x4E00 && code <= 0x9FFF) ||
      (code >= 0xF900 && code <= 0xFAFF) ||
      (code >= 0x20000 && code <= 0x2A6DF) ||
      (code >= 0x2A700 && code <= 0x2B73F) ||
      (code >= 0x2B740 && code <= 0x2B81F) ||
      (code >= 0x2B820 && code <= 0x2CEAF) ||
      (code >= 0x2CEB0 && code <= 0x2EBEF) ||
      (code >= 0x2EBF0 && code <= 0x2EE5F) ||
      (code >= 0x2F800 && code <= 0x2FA1F) ||
      (code >= 0x30000 && code <= 0x3134F) ||
      (code >= 0x31350 && code <= 0x323AF);
}

String titleKey(String foldedTitle) {
  final buffer = StringBuffer();
  for (final code in foldedTitle.runes) {
    if (isHanCodePoint(code) || _isAsciiLower(code) || _isAsciiDigit(code)) {
      buffer.writeCharCode(code);
    }
  }
  return buffer.toString();
}

Set<String> bigrams(String key) {
  final codes = key.runes.toList();
  final result = <String>{};
  for (var i = 0; i + 1 < codes.length; i++) {
    result.add(String.fromCharCodes([codes[i], codes[i + 1]]));
  }
  return result;
}

String _normalizeNumberToken(String raw) {
  final dot = raw.indexOf('.');
  final integerPart = dot < 0 ? raw : raw.substring(0, dot);
  var fraction = dot < 0 ? '' : raw.substring(dot + 1);
  var integer = integerPart.replaceFirst(RegExp(r'^0+'), '');
  if (integer.isEmpty) integer = '0';
  fraction = fraction.replaceFirst(RegExp(r'0+$'), '');
  if (fraction.isEmpty) return integer;
  return '$integer.$fraction';
}

bool _hasQuote(String folded) {
  const quotes = {'"', '“', '”', '「', '」', '『', '』'};
  for (final rune in folded.runes) {
    if (quotes.contains(String.fromCharCode(rune))) return true;
  }
  return false;
}

bool _isUnicodeWhiteSpace(int code) {
  return code == 0x09 ||
      code == 0x0A ||
      code == 0x0B ||
      code == 0x0C ||
      code == 0x0D ||
      code == 0x20 ||
      code == 0x85 ||
      code == 0xA0 ||
      code == 0x1680 ||
      (code >= 0x2000 && code <= 0x200A) ||
      code == 0x2028 ||
      code == 0x2029 ||
      code == 0x202F ||
      code == 0x205F ||
      code == 0x3000;
}

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isAsciiLower(int code) => code >= 0x61 && code <= 0x7A;

bool _isAsciiLetterOrDigit(int code) =>
    _isAsciiLower(code) || _isAsciiDigit(code);

bool _isSentenceMark(int code) =>
    code == 0x2E ||
    code == 0x21 ||
    code == 0x3F ||
    code == 0x3002 ||
    code == 0x2026;
