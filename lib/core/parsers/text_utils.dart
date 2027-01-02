import 'dart:convert';
import 'dart:typed_data';

import 'package:chinese_codec/chinese_codec.dart' show gb18030;

import 'parse_exception.dart';

/// 把导入文件的原始字节解码成 Dart 字符串。
///
/// 支持 UTF-8（含 BOM）、带 BOM 的 UTF-16，以及作为最后兜底的中文 GB18030。
/// `chinese_codec` 是纯 Dart 包（含四字节字符，无平台插件），鸿蒙分支也能直接用。
String decodeTextBytes(List<int> bytes, {String context = '文本'}) {
  if (bytes.isEmpty) return '';

  // UTF-8 BOM
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return _decodeUtf8Strict(bytes.sublist(3), context);
  }

  // UTF-16 BOM
  if (bytes.length >= 2) {
    final littleEndian = bytes[0] == 0xFF && bytes[1] == 0xFE;
    final bigEndian = bytes[0] == 0xFE && bytes[1] == 0xFF;
    if (littleEndian || bigEndian) {
      return _decodeUtf16(
        bytes.sublist(2),
        littleEndian: littleEndian,
      ).replaceAll('\u0000', '');
    }
  }

  // 没有 BOM 时尝试 UTF-8；失败再检查无 BOM 的 UTF-16 规律。
  try {
    return utf8.decode(bytes, allowMalformed: false).replaceAll('\u0000', '');
  } on FormatException {
    final utf16 = _tryDetectUtf16WithoutBom(bytes);
    if (utf16 != null) return utf16.replaceAll('\u0000', '');
    String? gb18030Text;
    try {
      gb18030Text = gb18030.decode(bytes);
    } catch (_) {
      gb18030Text = null;
    }
    if (gb18030Text != null) return gb18030Text.replaceAll('\u0000', '');
    throw BookParseException('$context 编码无法识别，且按 GB18030 解码失败。');
  }
}

String _decodeUtf8Strict(List<int> bytes, String context) {
  try {
    return utf8.decode(bytes, allowMalformed: false);
  } on FormatException {
    throw BookParseException('$context 的 UTF-8 内容已损坏，无法解码。');
  }
}

String _decodeUtf16(List<int> bytes, {required bool littleEndian}) {
  if (bytes.length.isOdd) {
    throw BookParseException('UTF-16 文本的字节数不是偶数，文件可能已损坏。');
  }
  final codeUnits = <int>[];
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    final first = bytes[i];
    final second = bytes[i + 1];
    codeUnits.add(littleEndian ? first | (second << 8) : (first << 8) | second);
  }
  return String.fromCharCodes(codeUnits);
}

String? _tryDetectUtf16WithoutBom(List<int> bytes) {
  if (bytes.length < 8 || bytes.length.isOdd) return null;
  var evenZeros = 0;
  var oddZeros = 0;
  final sampleLength = bytes.length < 512 ? bytes.length : 512;
  final pairs = sampleLength ~/ 2;
  for (var i = 0; i + 1 < sampleLength; i += 2) {
    if (bytes[i] == 0) evenZeros++;
    if (bytes[i + 1] == 0) oddZeros++;
  }
  // 英文为主的 UTF-16 中，其中一个字节位置会大量出现 0。
  if (oddZeros > pairs * 0.3 && evenZeros < pairs * 0.1) {
    return _decodeUtf16(bytes, littleEndian: true);
  }
  if (evenZeros > pairs * 0.3 && oddZeros < pairs * 0.1) {
    return _decodeUtf16(bytes, littleEndian: false);
  }
  return null;
}

/// 合并行内空白（空格、制表符、不换行空格），但不改变换行。
String normalizeInlineWhitespace(String input) {
  return input.replaceAll(RegExp(r'[ \t\f\v\u00A0]+'), ' ').trim();
}

const Map<String, String> _namedEntities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
  'hellip': '…',
  'mdash': '—',
  'ndash': '–',
  'lsquo': '‘',
  'rsquo': '’',
  'ldquo': '“',
  'rdquo': '”',
  'middot': '·',
  'copy': '©',
  'reg': '®',
  'trade': '™',
};

/// 解码 XHTML 中常见的命名实体与数字实体。未知命名实体原样保留。
String decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  return input.replaceAllMapped(
    RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z][a-zA-Z0-9]+);'),
    (match) {
      final body = match.group(1)!;
      if (body.startsWith('#x') || body.startsWith('#X')) {
        final value = int.tryParse(body.substring(2), radix: 16);
        return _codePointToString(value) ?? match.group(0)!;
      }
      if (body.startsWith('#')) {
        final value = int.tryParse(body.substring(1));
        return _codePointToString(value) ?? match.group(0)!;
      }
      return _namedEntities[body] ?? match.group(0)!;
    },
  );
}

String? _codePointToString(int? codePoint) {
  if (codePoint == null ||
      codePoint <= 0 ||
      codePoint > 0x10FFFF ||
      (codePoint >= 0xD800 && codePoint <= 0xDFFF)) {
    return null;
  }
  return String.fromCharCode(codePoint);
}

/// 去掉标签，保留文字；属性值里的 `>` 不会提前结束标签。
String stripHtmlTags(String input) {
  final output = StringBuffer();
  var index = 0;
  while (index < input.length) {
    if (input.startsWith('<!--', index)) {
      final end = input.indexOf('-->', index + 4);
      index = end < 0 ? input.length : end + 3;
      continue;
    }
    if (input.startsWith('<![CDATA[', index)) {
      final end = input.indexOf(']]>', index + 9);
      if (end < 0) {
        output.write(input.substring(index + 9));
        break;
      }
      output.write(input.substring(index + 9, end));
      index = end + 3;
      continue;
    }
    if (input.codeUnitAt(index) == 0x3C) {
      final tag = _parseTag(input, index);
      if (tag != null) {
        index = tag.end;
        continue;
      }
      if (input.startsWith('<!', index) || input.startsWith('<?', index)) {
        index = _skipDeclaration(input, index + 1);
        continue;
      }
    }
    output.writeCharCode(input.codeUnitAt(index));
    index++;
  }
  return output.toString();
}

/// 按字符比例粗略判断段落语言：CJK 占非空白字符 > 30% 判 `zh`，
/// 拉丁字母占非空白字符 > 30% 判 `en`，其余为 `other`。
/// 只用于双语分组提示，不宣称是可靠的语言识别。
String detectLanguage(String text) {
  var nonWhitespace = 0;
  var cjk = 0;
  var latin = 0;
  for (final rune in text.runes) {
    if (rune == 0x20 ||
        rune == 0x09 ||
        rune == 0x0A ||
        rune == 0x0D ||
        rune == 0x3000) {
      continue;
    }
    nonWhitespace++;
    if ((rune >= 0x4E00 && rune <= 0x9FFF) ||
        (rune >= 0x3400 && rune <= 0x4DBF) ||
        (rune >= 0xF900 && rune <= 0xFAFF)) {
      cjk++;
    } else if ((rune >= 0x41 && rune <= 0x5A) ||
        (rune >= 0x61 && rune <= 0x7A) ||
        (rune >= 0x00C0 && rune <= 0x024F)) {
      latin++;
    }
  }
  if (nonWhitespace == 0) return 'other';
  if (cjk / nonWhitespace > 0.30) return 'zh';
  if (latin / nonWhitespace > 0.30) return 'en';
  return 'other';
}

/// 把超长段落切成不超过 [maxLength] 的块，优先在句末标点或空格处断开。
List<String> splitLongParagraph(String text, {int maxLength = 2000}) {
  if (maxLength <= 0 || text.length <= maxLength) return [text];
  final pieces = <String>[];
  var rest = text;
  while (rest.length > maxLength) {
    final window = rest.substring(0, maxLength);
    var cut = window.length;
    final punctuation = RegExp(r'[。！？!?；;.\s]["”’）)\]]?');
    Match? lastBreak;
    for (final match in punctuation.allMatches(window)) {
      lastBreak = match;
    }
    if (lastBreak != null && lastBreak.end >= maxLength ~/ 2) {
      cut = lastBreak.end;
    }
    // 如果切在句末标点后、右引号前，把右引号一起带上。
    if (cut > 0 && cut < rest.length) {
      final next = rest.codeUnitAt(cut);
      if (next == 0x22 ||
          next == 0x27 ||
          next == 0x201D ||
          next == 0x2019 ||
          next == 0x300B ||
          next == 0x300D ||
          next == 0x3009 ||
          next == 0x300F ||
          next == 0xFF09 ||
          next == 0x29 ||
          next == 0x5D) {
        cut++;
      }
    }
    // 不要从一个 UTF-16 代理对中间切开（例如 emoji）。
    if (cut > 0) {
      final last = rest.codeUnitAt(cut - 1);
      if (last >= 0xD800 && last <= 0xDBFF) cut--;
    }
    pieces.add(rest.substring(0, cut).trim());
    rest = rest.substring(cut).trimLeft();
  }
  if (rest.isNotEmpty) pieces.add(rest);
  return pieces.where((piece) => piece.isNotEmpty).toList();
}

const Set<String> _htmlBlockTags = {
  'p',
  'div',
  'section',
  'article',
  'li',
  'ul',
  'ol',
  'blockquote',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'tr',
  'td',
  'th',
  'pre',
  'table',
  'figure',
  'figcaption',
  'hr',
  'main',
  'header',
  'footer',
  'nav',
  'aside',
  'dt',
  'dd',
  'dl',
};

const Set<String> _htmlSkippedElements = {'script', 'style', 'head', 'title'};

/// XHTML 正文中的一块内容：普通段落，或一张按出现顺序保留的图片。
class HtmlContentItem {
  const HtmlContentItem.text(this.text)
    : imageSrc = null,
      imageAlt = null,
      isImage = false;

  const HtmlContentItem.image({this.imageSrc, this.imageAlt})
    : text = '[图片]',
      isImage = true;

  final String text;
  final String? imageSrc;
  final String? imageAlt;
  final bool isImage;
}

final RegExp _htmlAttributePattern = RegExp(
  r'''([A-Za-z_][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
);

/// 解析开始标签上的属性；属性名转小写，值会解码常见 HTML 实体。
Map<String, String> parseHtmlAttributes(String tagSource) {
  final attributes = <String, String>{};
  for (final match in _htmlAttributePattern.allMatches(tagSource)) {
    attributes[match.group(1)!.toLowerCase()] = decodeHtmlEntities(
      match.group(2) ?? match.group(3) ?? match.group(4) ?? '',
    );
  }
  return attributes;
}

bool _isImageTagName(String name) {
  final local = name.contains(':') ? name.split(':').last : name;
  return local == 'img' || local == 'image';
}

String? _imageSourceFromAttributes(String tagName, Map<String, String> attrs) {
  final local = tagName.contains(':') ? tagName.split(':').last : tagName;
  if (local == 'img') {
    return attrs['src'] ?? attrs['href'] ?? attrs['xlink:href'];
  }
  return attrs['href'] ?? attrs['xlink:href'] ?? attrs['src'];
}

/// 把 XHTML 主体转成带图片位置的内容块。图片段落的 [HtmlContentItem.text]
/// 固定为 `'[图片]'`，与 [htmlToParagraphs] 保持一致。
List<HtmlContentItem> htmlToContentItems(String html) {
  final items = <HtmlContentItem>[];
  final output = StringBuffer();
  var index = 0;

  void flushText() {
    final text = decodeHtmlEntities(output.toString());
    output.clear();
    for (final rawLine in text.split(RegExp(r'\r\n|\r|\n'))) {
      final line = normalizeInlineWhitespace(rawLine);
      if (line.isEmpty) continue;
      for (final piece in splitLongParagraph(line)) {
        items.add(HtmlContentItem.text(piece));
      }
    }
  }

  while (index < html.length) {
    if (html.startsWith('<!--', index)) {
      final end = html.indexOf('-->', index + 4);
      output.write('\n');
      index = end < 0 ? html.length : end + 3;
      continue;
    }
    if (html.startsWith('<![CDATA[', index)) {
      final end = html.indexOf(']]>', index + 9);
      if (end < 0) {
        output.write(html.substring(index + 9));
        break;
      }
      output.write(html.substring(index + 9, end));
      index = end + 3;
      continue;
    }
    if (html.codeUnitAt(index) == 0x3C) {
      final tag = _parseTag(html, index);
      if (tag != null) {
        if (!tag.closing &&
            !tag.selfClosing &&
            _htmlSkippedElements.contains(tag.name)) {
          final closing = RegExp(
            '</${RegExp.escape(tag.name)}\\s*>',
            caseSensitive: false,
          ).firstMatch(html.substring(tag.end));
          output.write('\n');
          index = closing == null ? html.length : tag.end + closing.end;
          continue;
        }
        if (!tag.closing && _isImageTagName(tag.name)) {
          flushText();
          final attributes = parseHtmlAttributes(
            html.substring(index, tag.end),
          );
          items.add(
            HtmlContentItem.image(
              imageSrc: _imageSourceFromAttributes(tag.name, attributes),
              imageAlt: attributes['alt'],
            ),
          );
          if (!tag.selfClosing) {
            final closing = RegExp(
              '</(?:[A-Za-z0-9_-]+:)?${RegExp.escape(tag.name.contains(':') ? tag.name.split(':').last : tag.name)}\\s*>',
              caseSensitive: false,
            ).firstMatch(html.substring(tag.end));
            index = closing == null ? html.length : tag.end + closing.end;
          } else {
            index = tag.end;
          }
          continue;
        }
        if (!tag.closing) {
          if (tag.name == 'br' || _htmlBlockTags.contains(tag.name)) {
            output.write('\n');
          }
        } else if (tag.name == 'br' || _htmlBlockTags.contains(tag.name)) {
          output.write('\n');
        }
        index = tag.end;
        continue;
      }
      if (html.startsWith('<!', index) || html.startsWith('<?', index)) {
        index = _skipDeclaration(html, index + 1);
        continue;
      }
    }
    output.writeCharCode(html.codeUnitAt(index));
    index++;
  }
  flushText();
  return items;
}

/// 把 XHTML 主体转成段落文本。标签扫描会跳过引号里的 `>`，属性值不会漏进正文。
List<String> htmlToParagraphs(String html) {
  final output = StringBuffer();
  var index = 0;
  while (index < html.length) {
    if (html.startsWith('<!--', index)) {
      final end = html.indexOf('-->', index + 4);
      output.write('\n');
      index = end < 0 ? html.length : end + 3;
      continue;
    }
    if (html.startsWith('<![CDATA[', index)) {
      final end = html.indexOf(']]>', index + 9);
      if (end < 0) {
        output.write(html.substring(index + 9));
        break;
      }
      output.write(html.substring(index + 9, end));
      index = end + 3;
      continue;
    }
    if (html.codeUnitAt(index) == 0x3C) {
      final tag = _parseTag(html, index);
      if (tag != null) {
        if (!tag.closing &&
            !tag.selfClosing &&
            _htmlSkippedElements.contains(tag.name)) {
          final closing = RegExp(
            '</${RegExp.escape(tag.name)}\\s*>',
            caseSensitive: false,
          ).firstMatch(html.substring(tag.end));
          output.write('\n');
          index = closing == null ? html.length : tag.end + closing.end;
          continue;
        }
        if (!tag.closing) {
          if (tag.name == 'img') {
            output.write('\n[图片]\n');
          } else if (tag.name == 'br' || _htmlBlockTags.contains(tag.name)) {
            output.write('\n');
          }
        } else if (tag.name == 'br' || _htmlBlockTags.contains(tag.name)) {
          output.write('\n');
        }
        index = tag.end;
        continue;
      }
      if (html.startsWith('<!', index) || html.startsWith('<?', index)) {
        index = _skipDeclaration(html, index + 1);
        continue;
      }
    }
    output.writeCharCode(html.codeUnitAt(index));
    index++;
  }

  final text = decodeHtmlEntities(output.toString());
  final paragraphs = <String>[];
  for (final rawLine in text.split(RegExp(r'\r\n|\r|\n'))) {
    final line = normalizeInlineWhitespace(rawLine);
    if (line.isNotEmpty) paragraphs.addAll(splitLongParagraph(line));
  }
  return paragraphs;
}

/// 从 XHTML 中取出第一个 h1–h6 的纯文本，作为章节标题候选。
String? firstHtmlHeading(String html) {
  final openPattern = RegExp(
    r'''<h([1-6])\b(?:[^>"']|"[^"]*"|'[^']*')*>''',
    caseSensitive: false,
  );
  for (final match in openPattern.allMatches(html)) {
    final level = match.group(1)!;
    final closePattern = RegExp('</h$level\\s*>', caseSensitive: false);
    final close = closePattern.firstMatch(html.substring(match.end));
    if (close == null) continue;
    final inner = html.substring(match.end, match.end + close.start);
    final title = normalizeInlineWhitespace(
      decodeHtmlEntities(stripHtmlTags(inner)),
    );
    if (title.isNotEmpty) return title;
  }
  return null;
}

/// 取 `<body>` 的内容；`<body>` 属性值里含 `>` 也能正确识别。
String extractHtmlBody(String html) {
  final open = RegExp(
    r'''<body\b(?:[^>"']|"[^"]*"|'[^']*')*>''',
    caseSensitive: false,
  ).firstMatch(html);
  if (open == null) return html;
  final close = RegExp(
    r'</body\s*>',
    caseSensitive: false,
  ).firstMatch(html.substring(open.end));
  if (close == null) return html.substring(open.end);
  return html.substring(open.end, open.end + close.start);
}

class _HtmlTag {
  const _HtmlTag({
    required this.name,
    required this.closing,
    required this.selfClosing,
    required this.end,
  });

  final String name;
  final bool closing;
  final bool selfClosing;
  final int end;
}

bool _isAsciiLetter(int code) =>
    (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A);

bool _isAsciiNameChar(int code) =>
    _isAsciiLetter(code) ||
    (code >= 0x30 && code <= 0x39) ||
    code == 0x5F ||
    code == 0x3A ||
    code == 0x2D ||
    code == 0x2E;

/// 从 `<` 开始解析一个标签，属性里的引号内 `>` 不算结束。
_HtmlTag? _parseTag(String input, int start) {
  if (start >= input.length || input.codeUnitAt(start) != 0x3C) return null;
  var cursor = start + 1;
  var closing = false;
  if (cursor < input.length && input.codeUnitAt(cursor) == 0x2F) {
    closing = true;
    cursor++;
  }
  if (cursor >= input.length || !_isAsciiLetter(input.codeUnitAt(cursor))) {
    return null;
  }
  final nameStart = cursor;
  while (cursor < input.length && _isAsciiNameChar(input.codeUnitAt(cursor))) {
    cursor++;
  }
  final name = input.substring(nameStart, cursor).toLowerCase();

  String? quote;
  var lastNonSpace = cursor - 1;
  while (cursor < input.length) {
    final char = input[cursor];
    if (quote != null) {
      if (char == quote) quote = null;
    } else if (char == '"' || char == "'") {
      quote = char;
    } else if (char == '>') {
      final selfClosing =
          !closing &&
          lastNonSpace >= 0 &&
          input.codeUnitAt(lastNonSpace) == 0x2F;
      return _HtmlTag(
        name: name,
        closing: closing,
        selfClosing: selfClosing,
        end: cursor + 1,
      );
    }
    if (char.trim().isNotEmpty) lastNonSpace = cursor;
    cursor++;
  }
  return null;
}

/// 跳过 `<!DOCTYPE ...>`、`<?xml ...?>` 这类声明；同样尊重引号。
int _skipDeclaration(String input, int start) {
  String? quote;
  for (var cursor = start; cursor < input.length; cursor++) {
    final char = input[cursor];
    if (quote != null) {
      if (char == quote) quote = null;
    } else if (char == '"' || char == "'") {
      quote = char;
    } else if (char == '>') {
      return cursor + 1;
    }
  }
  return input.length;
}

Uint8List? bytesSublist(Uint8List bytes, int start, int end) {
  if (start < 0 || end < start || end > bytes.length) return null;
  return Uint8List.sublistView(bytes, start, end);
}
