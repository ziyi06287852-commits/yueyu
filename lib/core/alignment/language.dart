import '../models/document.dart';
import 'text_features.dart';

/// 把语言标签收成 `en` / `zh`；无法识别时返回 null。
String? canonicalAlignLanguage(String? language) {
  if (language == null) return null;
  final trimmed = language.trim().toLowerCase();
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('en')) return 'en';
  if (trimmed.startsWith('zh')) return 'zh';
  return null;
}

bool isSupportedLanguagePair(String sourceLanguage, String targetLanguage) {
  final source = canonicalAlignLanguage(sourceLanguage);
  final target = canonicalAlignLanguage(targetLanguage);
  if (source == null || target == null) return false;
  return source != target;
}

class ResolvedLanguages {
  const ResolvedLanguages({
    required this.sourceLanguage,
    required this.targetLanguage,
  });

  final String sourceLanguage;
  final String targetLanguage;
}

/// 阅读页接入用：元数据缺失或过于笼统时，按段落语言与正文检测中英。
ResolvedLanguages resolveAlignmentLanguages({
  required BookDocument source,
  required BookDocument target,
  String? sourceLanguageHint,
  String? targetLanguageHint,
}) {
  final sourceDetected = _detectDocumentLanguage(source, sourceLanguageHint);
  final targetDetected = _detectDocumentLanguage(target, targetLanguageHint);

  if (sourceDetected != null &&
      targetDetected != null &&
      sourceDetected != targetDetected) {
    return ResolvedLanguages(
      sourceLanguage: sourceDetected,
      targetLanguage: targetDetected,
    );
  }

  // 一侧已能确定、另一侧不明时，把不明侧补成对侧语言，避免真机导入被误拒。
  if (sourceDetected == 'en' && targetDetected == null) {
    return const ResolvedLanguages(sourceLanguage: 'en', targetLanguage: 'zh');
  }
  if (sourceDetected == 'zh' && targetDetected == null) {
    return const ResolvedLanguages(sourceLanguage: 'zh', targetLanguage: 'en');
  }
  if (targetDetected == 'en' && sourceDetected == null) {
    return const ResolvedLanguages(sourceLanguage: 'zh', targetLanguage: 'en');
  }
  if (targetDetected == 'zh' && sourceDetected == null) {
    return const ResolvedLanguages(sourceLanguage: 'en', targetLanguage: 'zh');
  }

  return ResolvedLanguages(
    sourceLanguage:
        sourceDetected ?? sourceLanguageHint ?? source.language ?? '',
    targetLanguage:
        targetDetected ?? targetLanguageHint ?? target.language ?? '',
  );
}

String? _detectDocumentLanguage(BookDocument document, String? hint) {
  final fromHint = canonicalAlignLanguage(hint);
  if (fromHint != null) return fromHint;
  final fromMeta = canonicalAlignLanguage(document.language);
  if (fromMeta != null) return fromMeta;

  var zhVotes = 0;
  var enVotes = 0;
  final buffer = StringBuffer(document.title);
  for (final chapter in document.chapters) {
    buffer
      ..write(' ')
      ..write(chapter.title);
    for (final paragraph in chapter.paragraphs) {
      final tagged = canonicalAlignLanguage(paragraph.language);
      if (tagged == 'zh') {
        zhVotes++;
      } else if (tagged == 'en') {
        enVotes++;
      }
      buffer
        ..write(' ')
        ..write(paragraph.text);
    }
  }
  if (zhVotes > enVotes && zhVotes > 0) return 'zh';
  if (enVotes > zhVotes && enVotes > 0) return 'en';
  return _detectFromText(buffer.toString());
}

String? _detectFromText(String text) {
  var han = 0;
  var latin = 0;
  for (final code in foldText(text).runes) {
    if (isHanCodePoint(code)) {
      han++;
    } else if (code >= 0x61 && code <= 0x7A) {
      latin++;
    }
  }
  if (han == 0 && latin == 0) return null;
  if (han > latin) return 'zh';
  if (latin > han) return 'en';
  return null;
}

/// 解析器按章重复使用 `p0`/`p1`。对齐规格要求段落 ID 在一侧内唯一，
/// 因此在接入层把冲突 ID 改写成 `chapterId/paragraphId`，不改原始文档。
BookDocument qualifyDocumentIds(BookDocument document) {
  final seenChapters = <String>{};
  final seenParagraphs = <String>{};
  var needsQualify = false;
  for (final chapter in document.chapters) {
    if (chapter.id.isEmpty || !seenChapters.add(chapter.id)) {
      needsQualify = true;
    }
    for (final paragraph in chapter.paragraphs) {
      if (paragraph.id.isEmpty || !seenParagraphs.add(paragraph.id)) {
        needsQualify = true;
      }
    }
  }
  if (!needsQualify) return document;

  return BookDocument(
    title: document.title,
    author: document.author,
    language: document.language,
    sourceFormat: document.sourceFormat,
    chapters: [
      for (
        var chapterIndex = 0;
        chapterIndex < document.chapters.length;
        chapterIndex++
      )
        _qualifyChapter(document.chapters[chapterIndex], chapterIndex),
    ],
  );
}

Chapter _qualifyChapter(Chapter chapter, int chapterIndex) {
  final chapterId = chapter.id.isEmpty ? 'c$chapterIndex' : chapter.id;
  return Chapter(
    id: chapterId,
    title: chapter.title,
    paragraphs: [
      for (
        var paragraphIndex = 0;
        paragraphIndex < chapter.paragraphs.length;
        paragraphIndex++
      )
        Paragraph(
          id: chapter.paragraphs[paragraphIndex].id.isEmpty
              ? '$chapterId/p$paragraphIndex'
              : '$chapterId/${chapter.paragraphs[paragraphIndex].id}',
          text: chapter.paragraphs[paragraphIndex].text,
          language: chapter.paragraphs[paragraphIndex].language,
          index: chapter.paragraphs[paragraphIndex].index ?? paragraphIndex,
          image: chapter.paragraphs[paragraphIndex].image,
        ),
    ],
  );
}
