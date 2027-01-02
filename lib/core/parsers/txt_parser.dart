import 'dart:typed_data';

import '../models/document.dart';
import 'text_utils.dart';

/// 把纯文本切成章节和段落。
///
/// 规则刻意保持可预测：
/// * 每个非空行是一段（不自动合并英文折行，避免把两段误焊在一起）；
/// * 单独成行、且长度有限的「第X章 / Chapter N / 前言」等当作章节标题；
/// * 没有任何章节标题时，整本书作为「全文」一章。
class TxtParser {
  const TxtParser._();

  static final RegExp _chineseHeading = RegExp(
    r'^第[0-9０-９零〇一二两三四五六七八九十百千万]+[章节回卷部篇](?:\s*[:：.\-—]\s*|\s+)?[^\n]*$',
  );
  static final RegExp _englishHeading = RegExp(
    r'^(chapter|part|book|volume)\s+([0-9]+|[ivxlcdm]+)\b[^\n]*$',
    caseSensitive: false,
  );
  static final RegExp _specialHeading = RegExp(
    r'^(序章|序言|前言|楔子|引子|后记|尾声|番外|附录|目录|prologue|epilogue|preface|introduction|contents)(?:\s*[:：\-—]\s*[^\n]*)?$',
    caseSensitive: false,
  );
  static final RegExp _markdownHeading = RegExp(r'^#{1,3}\s+(.+)$');

  static BookDocument parseBytes(
    Uint8List bytes, {
    String? title,
    String? author,
    String? language,
  }) {
    final text = decodeTextBytes(bytes, context: 'TXT 文件');
    return parseText(text, title: title, author: author, language: language);
  }

  static BookDocument parseText(
    String text, {
    String? title,
    String? author,
    String? language,
  }) {
    final lines = <_TxtLine>[];
    for (final rawLine in text.split(RegExp(r'\r\n|\r|\n'))) {
      final line = normalizeInlineWhitespace(rawLine);
      if (line.isEmpty) continue;
      final heading = _headingOf(line);
      lines.add(_TxtLine(line, heading));
    }

    final hasHeadings = lines.any((line) => line.heading != null);
    final chapters = <Chapter>[];

    if (!hasHeadings) {
      final paragraphs = _paragraphsFrom(lines.map((line) => line.text));
      if (paragraphs.isNotEmpty) {
        chapters.add(Chapter(id: 'c0', title: '全文', paragraphs: paragraphs));
      }
    } else {
      var chapterTitle = '前言';
      var chapterLines = <String>[];
      var sawHeading = false;

      void flush() {
        final paragraphs = _paragraphsFrom(chapterLines);
        if (paragraphs.isNotEmpty) {
          chapters.add(
            Chapter(
              id: 'c${chapters.length}',
              title: chapterTitle,
              paragraphs: paragraphs,
            ),
          );
        }
        chapterLines = <String>[];
      }

      for (final line in lines) {
        if (line.heading != null) {
          if (sawHeading || chapterLines.isNotEmpty) flush();
          chapterTitle = line.heading!;
          sawHeading = true;
        } else {
          chapterLines.add(line.text);
        }
      }
      if (chapterLines.isNotEmpty) flush();
    }

    final fallbackTitle = _fallbackTitle(title, text);
    return BookDocument(
      title: fallbackTitle,
      author: author,
      language: language,
      sourceFormat: SourceFormat.txt,
      chapters: chapters,
    );
  }

  static List<Paragraph> _paragraphsFrom(Iterable<String> lines) {
    final paragraphs = <Paragraph>[];
    for (final line in lines) {
      final text = normalizeInlineWhitespace(line);
      if (text.isEmpty) continue;
      for (final piece in splitLongParagraph(text)) {
        paragraphs.add(
          Paragraph(
            id: 'p${paragraphs.length}',
            text: piece,
            language: detectLanguage(piece),
            index: paragraphs.length,
          ),
        );
      }
    }
    return paragraphs;
  }

  static String? _headingOf(String line) {
    if (line.length > 80) return null;
    final markdown = _markdownHeading.firstMatch(line);
    if (markdown != null) {
      final title = normalizeInlineWhitespace(markdown.group(1)!);
      return title.isEmpty ? null : title;
    }
    if (_chineseHeading.hasMatch(line) ||
        _englishHeading.hasMatch(line) ||
        _specialHeading.hasMatch(line)) {
      return line;
    }
    return null;
  }

  static String _fallbackTitle(String? title, String text) {
    if (title != null && title.trim().isNotEmpty) return title.trim();
    for (final rawLine in text.split(RegExp(r'\r\n|\r|\n'))) {
      final line = normalizeInlineWhitespace(rawLine);
      if (line.isEmpty) continue;
      return line.length <= 40 ? line : '${line.substring(0, 40)}…';
    }
    return '未命名文本';
  }
}

class _TxtLine {
  const _TxtLine(this.text, this.heading);

  final String text;
  final String? heading;
}
