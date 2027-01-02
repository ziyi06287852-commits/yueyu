import 'dart:typed_data';

import '../models/document.dart';
import 'parse_exception.dart';
import 'text_utils.dart';
import 'zip_reader.dart';

/// 最小可用的 EPUB 2/3 正文解析器。
///
/// 读取顺序遵循规范：`META-INF/container.xml` → OPF → 按 spine 顺序读取
/// XHTML 章节。提取文字、章节标题与正文图片引用；DRM 加密内容不在本版范围。
class EpubParser {
  const EpubParser._();

  /// 单张图片解压后的上限，防止畸形 EPUB 撑爆内存。
  static const int maxImageBytes = 8 * 1024 * 1024;

  /// 一本书提取出的图片总大小上限。
  static const int maxBookImageBytes = 64 * 1024 * 1024;

  /// 一本书提取的图片数量上限。
  static const int maxBookImages = 400;

  static final RegExp _attributePattern = RegExp(
    r'''([A-Za-z_][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );

  static BookDocument parseBytes(
    Uint8List bytes, {
    String? title,
    String? fileName,
  }) {
    final zip = ZipReader(bytes);
    final containerBytes = zip.read('META-INF/container.xml');
    if (containerBytes == null) {
      throw BookParseException('EPUB 缺少 META-INF/container.xml。');
    }
    final containerXml = decodeTextBytes(containerBytes, context: 'EPUB 容器文件');
    final rootfileMatch = RegExp(
      r'<rootfile\b([^>]*)>',
      caseSensitive: false,
    ).firstMatch(containerXml);
    final rootfileAttributes = rootfileMatch == null
        ? <String, String>{}
        : _attributes(rootfileMatch.group(1)!);
    final opfPath = rootfileAttributes['full-path'];
    if (opfPath == null || opfPath.isEmpty) {
      throw BookParseException('EPUB 的 container.xml 中没有找到 OPF 文件。');
    }
    final encryptionBytes = zip.read('META-INF/encryption.xml');
    if (encryptionBytes != null) {
      final encryptionXml = decodeTextBytes(
        encryptionBytes,
        context: 'EPUB 加密说明',
      );
      if (encryptionXml.contains('application/xhtml+xml')) {
        throw BookParseException('这本书有 DRM 保护，MVP 读不了。');
      }
    }
    final normalizedOpfPath = _normalizeArchivePath(opfPath);
    final opfBytes = zip.read(normalizedOpfPath);
    if (opfBytes == null) {
      throw BookParseException('EPUB 中缺少 OPF 文件：$opfPath');
    }
    final opfXml = decodeTextBytes(opfBytes, context: 'EPUB OPF 文件');

    final metadataTitle = _firstElementText(opfXml, 'title');
    final creators = _allElementTexts(
      opfXml,
      'creator',
    ).where((value) => value.trim().isNotEmpty).toSet().toList();
    final language = _firstElementText(opfXml, 'language');

    final manifest = <String, _ManifestItem>{};
    for (final match in RegExp(
      r'<item\b([^>]*)>',
      caseSensitive: false,
    ).allMatches(opfXml)) {
      final attributes = _attributes(match.group(1)!);
      final id = attributes['id'];
      final href = attributes['href'];
      if (id == null || href == null) continue;
      manifest[id] = _ManifestItem(
        id: id,
        href: _resolveArchivePath(normalizedOpfPath, href),
        mediaType: attributes['media-type'] ?? '',
        properties: attributes['properties'] ?? '',
      );
    }

    final chapters = <Chapter>[];
    for (final match in RegExp(
      r'<itemref\b([^>]*)>',
      caseSensitive: false,
    ).allMatches(opfXml)) {
      final attributes = _attributes(match.group(1)!);
      if ((attributes['linear'] ?? '').toLowerCase() == 'no') continue;
      final idref = attributes['idref'];
      if (idref == null) continue;
      final item = manifest[idref];
      if (item == null) {
        throw BookParseException('EPUB 的 spine 引用了不存在的章节：$idref');
      }
      final chapterBytes = zip.read(item.href);
      if (chapterBytes == null) {
        throw BookParseException('EPUB 中缺少章节文件：${item.href}');
      }
      final html = decodeTextBytes(
        chapterBytes,
        context: 'EPUB 章节 ${item.href}',
      );
      final chapter = _chapterFromHtml(
        html,
        index: chapters.length,
        fallbackTitle: '第${chapters.length + 1}节',
        chapterHref: item.href,
      );
      if (chapter.paragraphs.isNotEmpty) chapters.add(chapter);
    }

    if (chapters.isEmpty) {
      throw BookParseException('EPUB 中没有找到可读的正文。');
    }

    final fallbackTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (_titleWithoutExtension(fileName) ?? '未命名电子书');
    final metadataTitleClean = _cleanText(metadataTitle ?? '');
    return BookDocument(
      title: (title != null && title.trim().isNotEmpty)
          ? title.trim()
          : (metadataTitleClean.isEmpty ? fallbackTitle : metadataTitleClean),
      author: creators.isEmpty ? null : creators.join(' / '),
      language: language == null || language.isEmpty ? null : language,
      sourceFormat: SourceFormat.epub,
      chapters: chapters,
    );
  }

  /// 按文档中的图片引用从 EPUB 压缩包提取字节。
  ///
  /// 缺失、损坏、加密或超过大小/数量上限的图片会被跳过，不会让整本书失败。
  /// 返回的键是规范化后的压缩包路径，与 [ParagraphImage.href] 一致。
  static Map<String, Uint8List> extractImages(
    Uint8List bytes,
    BookDocument document, {
    int maxImageBytes = EpubParser.maxImageBytes,
    int maxBookImageBytes = EpubParser.maxBookImageBytes,
    int maxBookImages = EpubParser.maxBookImages,
  }) {
    final hrefs = <String>[];
    final seen = <String>{};
    for (final chapter in document.chapters) {
      for (final paragraph in chapter.paragraphs) {
        final href = paragraph.image?.href;
        if (href == null || href.isEmpty || !seen.add(href)) continue;
        hrefs.add(href);
      }
    }
    if (hrefs.isEmpty) return const {};

    late final ZipReader zip;
    try {
      zip = ZipReader(bytes);
    } catch (_) {
      return const {};
    }

    final images = <String, Uint8List>{};
    var totalBytes = 0;
    for (final href in hrefs) {
      if (images.length >= maxBookImages) break;
      final entryName = _findZipEntryName(zip, href);
      if (entryName == null) continue;
      final entry = zip.entry(entryName);
      if (entry == null || entry.isDirectory) continue;
      if (entry.uncompressedSize > maxImageBytes) continue;
      if (totalBytes + entry.uncompressedSize > maxBookImageBytes) continue;

      Uint8List? data;
      try {
        data = zip.read(entryName);
      } catch (_) {
        continue;
      }
      if (data == null || data.isEmpty || data.length > maxImageBytes) {
        continue;
      }
      if (totalBytes + data.length > maxBookImageBytes) continue;
      images[href] = data;
      totalBytes += data.length;
    }
    return images;
  }

  static Chapter _chapterFromHtml(
    String html, {
    required int index,
    required String fallbackTitle,
    required String chapterHref,
  }) {
    var content = extractHtmlBody(html);
    content = content.replaceAll(
      RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1\s*>', caseSensitive: false),
      '\n',
    );

    final heading = firstHtmlHeading(content);
    final htmlTitle = _firstElementText(html, 'title');
    final chapterTitle =
        heading ??
        (_cleanText(htmlTitle ?? '').isEmpty
            ? fallbackTitle
            : _cleanText(htmlTitle!));

    final paragraphs = <Paragraph>[];
    for (final item in htmlToContentItems(content)) {
      // 章节标题通常已经显示在页首，不再重复占用一个正文段落。
      if (!item.isImage && paragraphs.isEmpty && item.text == chapterTitle) {
        continue;
      }
      paragraphs.add(
        Paragraph(
          id: 'p${paragraphs.length}',
          text: item.text,
          language: item.isImage ? 'other' : detectLanguage(item.text),
          index: paragraphs.length,
          image: item.isImage
              ? ParagraphImage(
                  href: _resolveImageHref(chapterHref, item.imageSrc),
                  alt: _cleanAlt(item.imageAlt),
                )
              : null,
        ),
      );
    }
    return Chapter(id: 'c$index', title: chapterTitle, paragraphs: paragraphs);
  }

  static String? _cleanAlt(String? alt) {
    if (alt == null) return null;
    final cleaned = _cleanText(alt);
    return cleaned.isEmpty ? null : cleaned;
  }

  static String? _resolveImageHref(String chapterHref, String? rawHref) {
    if (rawHref == null) return null;
    final trimmed = rawHref.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('data:') ||
        lower.startsWith('http:') ||
        lower.startsWith('https:') ||
        lower.startsWith('mailto:') ||
        lower.startsWith('javascript:')) {
      return null;
    }
    final resolved = _resolveArchivePath(chapterHref, trimmed);
    return resolved.isEmpty ? null : resolved;
  }

  static String? _findZipEntryName(ZipReader zip, String href) {
    if (zip.contains(href)) return href;
    final encoded = href.split('/').map(Uri.encodeComponent).join('/');
    if (encoded != href && zip.contains(encoded)) return encoded;
    final lower = href.toLowerCase();
    for (final entry in zip.entries) {
      if (entry.name.toLowerCase() == lower) return entry.name;
    }
    return null;
  }

  static Map<String, String> _attributes(String tagBody) {
    final attributes = <String, String>{};
    for (final match in _attributePattern.allMatches(tagBody)) {
      attributes[match.group(1)!] = decodeHtmlEntities(
        match.group(2) ?? match.group(3) ?? '',
      );
    }
    return attributes;
  }

  static String? _firstElementText(String xml, String localName) {
    final values = _allElementTexts(xml, localName);
    return values.isEmpty ? null : values.first;
  }

  static List<String> _allElementTexts(String xml, String localName) {
    final pattern = RegExp(
      '<(?:[A-Za-z0-9_-]+:)?$localName\\b[^>]*>([\\s\\S]*?)'
      '</(?:[A-Za-z0-9_-]+:)?$localName\\s*>',
      caseSensitive: false,
    );
    return [
      for (final match in pattern.allMatches(xml))
        _cleanText(decodeHtmlEntities(stripHtmlTags(match.group(1)!))),
    ];
  }

  static String _cleanText(String value) =>
      normalizeInlineWhitespace(value.replaceAll(RegExp(r'\s+'), ' '));

  static String? _titleWithoutExtension(String? fileName) {
    if (fileName == null || fileName.trim().isEmpty) return null;
    var name = fileName.replaceAll('\\', '/').split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    return name.trim().isEmpty ? null : name.trim();
  }
}

class _ManifestItem {
  const _ManifestItem({
    required this.id,
    required this.href,
    required this.mediaType,
    required this.properties,
  });

  final String id;
  final String href;
  final String mediaType;
  final String properties;
}

String _resolveArchivePath(String baseFile, String href) {
  var reference = href.split('#').first.split('?').first;
  try {
    reference = Uri.decodeComponent(reference);
  } on ArgumentError {
    // 保留原始 href；后续找不到条目时会给出明确错误。
  }
  if (reference.startsWith('/')) return _normalizeArchivePath(reference);
  final slash = baseFile.lastIndexOf('/');
  final directory = slash < 0 ? '' : baseFile.substring(0, slash + 1);
  return _normalizeArchivePath('$directory$reference');
}

String _normalizeArchivePath(String path) {
  final parts = <String>[];
  for (final part in path.replaceAll('\\', '/').split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(part);
    }
  }
  return parts.join('/');
}
