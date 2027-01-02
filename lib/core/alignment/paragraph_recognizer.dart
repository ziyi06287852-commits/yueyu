import '../models/document.dart';

/// 识别后的干净段落：由一条或多条原始段落合并而成，ID 全局唯一。
class RecognizedParagraph {
  const RecognizedParagraph({
    required this.id,
    required this.text,
    required this.sourceParagraphIds,
    required this.paragraphs,
  });

  final String id;
  final String text;
  final List<String> sourceParagraphIds;
  final List<Paragraph> paragraphs;

  bool get isImage => paragraphs.length == 1 && paragraphs.single.isImage;
}

/// 一章的段落识别结果，并保留回到原始段落 ID 的无损映射。
class RecognizedChapter {
  const RecognizedChapter({
    required this.chapterId,
    required this.title,
    required this.paragraphs,
  });

  final String chapterId;
  final String title;
  final List<RecognizedParagraph> paragraphs;

  List<String> originalIdsFor(Iterable<String> recognizedIds) {
    final byId = {for (final paragraph in paragraphs) paragraph.id: paragraph};
    return [for (final id in recognizedIds) ...?byId[id]?.sourceParagraphIds];
  }
}

/// 把解析器产出的行/块收成真正的段落，避免 TXT 硬折行造成错位。
///
/// 规则是确定性的：只合并「上一行没有段末标点，且下一行没有对话/标题/列表线索」
/// 的偶然折行；空段、图片、对话起头、标题、列表项和段末标点都保持切开。
RecognizedChapter recognizeChapterParagraphs(Chapter chapter) {
  final recognized = <RecognizedParagraph>[];
  var buffer = <Paragraph>[];

  void flush() {
    if (buffer.isEmpty) return;
    final index = recognized.length;
    recognized.add(
      RecognizedParagraph(
        id: '${chapter.id}/r$index',
        text: _joinParagraphTexts(buffer),
        sourceParagraphIds: [for (final paragraph in buffer) paragraph.id],
        paragraphs: List<Paragraph>.unmodifiable(buffer),
      ),
    );
    buffer = <Paragraph>[];
  }

  for (final paragraph in chapter.paragraphs) {
    if (paragraph.isEmpty && !paragraph.isImage) {
      flush();
      continue;
    }
    if (buffer.isEmpty) {
      buffer.add(paragraph);
      continue;
    }
    if (_shouldMergeHardWrap(buffer.last, paragraph)) {
      buffer.add(paragraph);
    } else {
      flush();
      buffer.add(paragraph);
    }
  }
  flush();

  return RecognizedChapter(
    chapterId: chapter.id,
    title: chapter.title,
    paragraphs: recognized,
  );
}

BookDocument recognizeDocumentParagraphs(BookDocument document) {
  return BookDocument(
    title: document.title,
    author: document.author,
    language: document.language,
    sourceFormat: document.sourceFormat,
    chapters: [
      for (final chapter in document.chapters)
        Chapter(
          id: chapter.id,
          title: chapter.title,
          paragraphs: [
            for (final recognized in recognizeChapterParagraphs(
              chapter,
            ).paragraphs)
              Paragraph(
                id: recognized.id,
                text: recognized.text,
                language: recognized.paragraphs.first.language,
                index: recognized.paragraphs.first.index,
                image: recognized.isImage
                    ? recognized.paragraphs.single.image
                    : null,
              ),
          ],
        ),
    ],
  );
}

/// 把识别段 ID 展开回原始段落 ID；未知 ID 原样保留。
List<String> expandRecognizedIds(
  List<String> recognizedIds,
  Map<String, RecognizedParagraph> recognizedById,
) {
  return [
    for (final id in recognizedIds)
      if (recognizedById[id] != null)
        ...recognizedById[id]!.sourceParagraphIds
      else
        id,
  ];
}

bool _shouldMergeHardWrap(Paragraph previous, Paragraph next) {
  if (previous.isImage || next.isImage) return false;
  if (previous.isEmpty || next.isEmpty) return false;
  if (_endsWithParagraphPunctuation(previous.text)) return false;
  if (_looksLikeHeading(previous.text) || _looksLikeHeading(next.text)) {
    return false;
  }
  if (_startsWithDialogueOrQuote(next.text)) return false;
  if (_startsWithListOrQuoteItem(next.text)) return false;
  if (_startsWithIndentCue(next.text)) return false;
  if (_startsWithListOrQuoteItem(previous.text) &&
      !_looksLikeWrapContinuation(next.text)) {
    return false;
  }
  return true;
}

bool _looksLikeWrapContinuation(String text) {
  final trimmed = text.trimLeft();
  if (trimmed.isEmpty) return false;
  final first = trimmed.runes.first;
  if (first >= 0x61 && first <= 0x7A) return true;
  return false;
}

bool _endsWithParagraphPunctuation(String text) {
  final trimmed = text.trimRight();
  if (trimmed.isEmpty) return false;
  const closers = {'"', "'", '”', '’', '」', '』', '）', ')', ']', '】'};
  var end = trimmed.length;
  while (end > 0 && closers.contains(trimmed[end - 1])) {
    end--;
  }
  if (end == 0) return false;
  final last = trimmed[end - 1];
  return last == '.' ||
      last == '!' ||
      last == '?' ||
      last == '。' ||
      last == '！' ||
      last == '？' ||
      last == '…';
}

bool _looksLikeHeading(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty || trimmed.length > 80) return false;
  if (RegExp(r'^#{1,3}\s+\S').hasMatch(trimmed)) return true;
  if (RegExp(r'^第[0-9０-９零〇一二两三四五六七八九十百千万]+[章节回卷部篇]').hasMatch(trimmed)) {
    return true;
  }
  if (RegExp(
    r'^(chapter|part|book|volume|section|appendix)\s+([0-9]+|[ivxlcdm]+)\b',
    caseSensitive: false,
  ).hasMatch(trimmed)) {
    return true;
  }
  if (RegExp(
    r'^(序章|序言|前言|楔子|引子|后记|尾声|番外|附录|目录|prologue|epilogue|preface|introduction|contents)\b',
    caseSensitive: false,
  ).hasMatch(trimmed)) {
    return true;
  }
  return false;
}

bool _startsWithDialogueOrQuote(String text) {
  final trimmed = text.trimLeft();
  if (trimmed.isEmpty) return false;
  const starters = {'"', "'", '“', '‘', '「', '『', '—', '–'};
  if (starters.contains(trimmed[0])) return true;
  if (trimmed.startsWith('--') || trimmed.startsWith('——')) return true;
  return false;
}

bool _startsWithListOrQuoteItem(String text) {
  final trimmed = text.trimLeft();
  if (trimmed.isEmpty) return false;
  if (RegExp(r'^([-*•·▪]|[0-9]+[.)、]|[（(][0-9]+[）)])\s*\S').hasMatch(trimmed)) {
    return true;
  }
  if (trimmed.startsWith('>') || trimmed.startsWith('》')) return true;
  return false;
}

bool _startsWithIndentCue(String text) {
  if (text.startsWith('\t') || text.startsWith('\u3000')) return true;
  if (text.startsWith('  ')) return true;
  return false;
}

String _joinParagraphTexts(List<Paragraph> paragraphs) {
  if (paragraphs.length == 1) return paragraphs.single.text;
  final buffer = StringBuffer(paragraphs.first.text.trimRight());
  for (var i = 1; i < paragraphs.length; i++) {
    final next = paragraphs[i].text.trimLeft();
    if (buffer.isEmpty) {
      buffer.write(next);
      continue;
    }
    final previous = buffer.toString();
    if (previous.endsWith('-') && _startsWithLatinLetter(next)) {
      final withoutHyphen = previous.substring(0, previous.length - 1);
      buffer
        ..clear()
        ..write(withoutHyphen)
        ..write(next);
      continue;
    }
    if (_needsJoinSpace(previous, next)) {
      buffer.write(' ');
    }
    buffer.write(next);
  }
  return buffer.toString();
}

bool _needsJoinSpace(String previous, String next) {
  if (previous.isEmpty || next.isEmpty) return false;
  final left = previous.runes.last;
  final right = next.runes.first;
  return _isLatinLetterOrDigit(left) && _isLatinLetterOrDigit(right);
}

bool _startsWithLatinLetter(String text) {
  if (text.isEmpty) return false;
  final code = text.runes.first;
  return (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A);
}

bool _isLatinLetterOrDigit(int code) {
  return (code >= 0x30 && code <= 0x39) ||
      (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A);
}
