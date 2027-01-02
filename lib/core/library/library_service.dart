import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../models/book.dart';
import '../models/document.dart';
import '../parsers/book_parser.dart';
import '../parsers/epub_parser.dart';
import '../parsers/parse_exception.dart';
import '../storage/library_store.dart';
import '../utils/sha256.dart';

/// 面向界面的书架服务：导入文件 → 解析校验 → 保存原书与元数据。
///
/// 核心只处理 EPUB/TXT；界面只需调用 [importFile]、[loadDocument] 和
/// [removeBook]，再配合 [store] 读写进度与翻译缓存。
class LibraryService {
  LibraryService({
    required this.store,
    DateTime Function()? now,
    String Function()? newId,
  }) : _now = now ?? DateTime.now,
       _newId = newId ?? _defaultNewId;

  final LibraryStore store;
  final DateTime Function() _now;
  final String Function() _newId;

  Future<List<Book>> listBooks() => store.loadBooks();

  Future<Book?> findBook(String bookId) async {
    for (final book in await store.loadBooks()) {
      if (book.id == bookId) return book;
    }
    return null;
  }

  /// 导入本地 EPUB/TXT。只复制到应用数据目录，原文件保持不变。
  Future<Book> importFile(
    String path, {
    String? title,
    String? fileName,
    BookSourceType sourceType = BookSourceType.single,
  }) async {
    final file = File(path);
    final bytes = await file.readAsBytes();
    final resolvedFileName = (fileName != null && fileName.trim().isNotEmpty)
        ? fileName.trim()
        : path.replaceAll('\\', '/').split('/').last;
    final document = BookParser.parseBytes(
      bytes,
      fileName: resolvedFileName,
      title: title,
    );
    if (document.isEmpty) {
      throw BookParseException('没有找到可读的正文，请检查文件内容。');
    }
    final extension = document.sourceFormat == SourceFormat.epub
        ? 'epub'
        : 'txt';
    final now = _now();
    final id = _newId();
    final relativePath = 'books/$id.$extension';
    final contentHash = sha256Hex(bytes);

    await store.saveContent(relativePath, bytes);
    final book = Book(
      id: id,
      title: document.title,
      author: document.author,
      language: document.language,
      format: document.sourceFormat,
      sourceType: sourceType,
      contentHash: contentHash,
      contentFile: relativePath,
      chapterCount: document.chapters.length,
      paragraphCount: document.paragraphCount,
      addedAt: now,
    );
    try {
      await store.upsertBook(book);
    } catch (_) {
      await store.deleteContent(relativePath);
      await store.deleteBookImages(id);
      rethrow;
    }
    if (document.sourceFormat == SourceFormat.epub) {
      await _storeEpubImages(book, bytes, document);
    }
    return book;
  }

  /// 按内容指纹查找已经导入过的书，供界面提示「已在书架上」。
  Future<Book?> findByContentHash(String contentHash) async {
    for (final book in await store.loadBooks()) {
      if (book.contentHash == contentHash) return book;
    }
    return null;
  }

  /// 从应用数据目录读取并解析一本书。
  ///
  /// EPUB 会在本地图片缺失时从已保存的原书补提取，兼容升级前导入的旧书。
  Future<BookDocument> loadDocument(Book book) async {
    final bytes = await store.readContent(book.contentFile);
    final fileName = book.contentFile.replaceAll('\\', '/').split('/').last;
    final document = BookParser.parseBytes(
      bytes,
      fileName: fileName,
      title: book.title,
    );
    if (book.format == SourceFormat.epub) {
      await _ensureEpubImages(book, bytes, document);
    }
    return document;
  }

  /// 阅读页用来定位已经落盘的 EPUB 图片；路径非法或尚未提取时返回 null。
  File? localImageFile(Book book, Paragraph paragraph) {
    final href = paragraph.image?.href;
    if (href == null || href.isEmpty) return null;
    return store.bookImageFile(book.id, href);
  }

  Future<void> removeBook(Book book) async {
    await store.deleteBook(book.id);
    await store.deleteProgress(book.id);
    await store.deleteContent(book.contentFile);
    await store.deleteBookImages(book.id);
  }

  Future<void> _storeEpubImages(
    Book book,
    Uint8List bytes,
    BookDocument document,
  ) async {
    Map<String, Uint8List> images;
    try {
      images = EpubParser.extractImages(bytes, document);
    } catch (_) {
      return;
    }
    for (final entry in images.entries) {
      try {
        await store.saveBookImage(book.id, entry.key, entry.value);
      } catch (_) {
        // 单张图片落盘失败不影响导入；打开时还会再尝试补提。
      }
    }
  }

  Future<void> _ensureEpubImages(
    Book book,
    Uint8List bytes,
    BookDocument document,
  ) async {
    final missing = <String>[];
    for (final chapter in document.chapters) {
      for (final paragraph in chapter.paragraphs) {
        final href = paragraph.image?.href;
        if (href == null || href.isEmpty) continue;
        try {
          if (!await store.bookImageExists(book.id, href) &&
              !missing.contains(href)) {
            missing.add(href);
          }
        } catch (_) {
          // 非法路径直接跳过，阅读页显示占位。
        }
      }
    }
    if (missing.isEmpty) return;
    await _storeEpubImages(book, bytes, document);
  }

  /// 更新最近打开时间，供书架排序。
  Future<Book?> markOpened(String bookId) async {
    final book = await findBook(bookId);
    if (book == null) return null;
    final updated = book.copyWith(lastOpenedAt: _now());
    await store.upsertBook(updated);
    return updated;
  }

  static String _defaultNewId() {
    final random = Random.secure();
    final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final suffix = random.nextInt(0x7fffffff).toRadixString(36);
    return 'b$time-$suffix';
  }
}
