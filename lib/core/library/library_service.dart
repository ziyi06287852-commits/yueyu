import 'dart:io';
import 'dart:math';

import '../models/book.dart';
import '../models/document.dart';
import '../parsers/book_parser.dart';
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
    BookSourceType sourceType = BookSourceType.single,
  }) async {
    final file = File(path);
    final bytes = await file.readAsBytes();
    final fileName = path.replaceAll('\\', '/').split('/').last;
    final document = BookParser.parseBytes(
      bytes,
      fileName: fileName,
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
      rethrow;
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
  Future<BookDocument> loadDocument(Book book) async {
    final bytes = await store.readContent(book.contentFile);
    final fileName = book.contentFile.replaceAll('\\', '/').split('/').last;
    return BookParser.parseBytes(bytes, fileName: fileName, title: book.title);
  }

  Future<void> removeBook(Book book) async {
    await store.deleteBook(book.id);
    await store.deleteProgress(book.id);
    await store.deleteContent(book.contentFile);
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
