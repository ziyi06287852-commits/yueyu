import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../models/book.dart';
import '../models/reading_progress.dart';
import '../models/translation_cache.dart';

/// 本地存储错误，例如 JSON 文件损坏或版本不兼容。
class StorageException implements Exception {
  StorageException(this.message);

  final String message;

  @override
  String toString() => 'StorageException: $message';
}

/// 把书架、进度、翻译缓存保存在一个目录里的纯 Dart 存储层。
///
/// 文件布局：
/// ```
/// library.json      书架元数据
/// progress.json     每本书的阅读进度
/// translations.json 翻译缓存
/// books/            用户导入的原书文件
/// images/<bookId>/  从 EPUB 提取出的正文图片
/// ```
/// 所有写操作先写临时文件再改名，避免写到一半时留下半个 JSON。
/// 同一数据根目录的多个 [LibraryStore] 实例在同一个 isolate 内共享一把锁；
/// 跨 isolate 同时写同一个目录不在 MVP 支持范围内。
class LibraryStore {
  LibraryStore(this.rootDir);

  final Directory rootDir;
  static const int _dataVersion = 1;

  static final Map<String, Future<void>> _queues = {};
  static final Random _random = Random();

  File get _libraryFile => File(_pathOf('library.json'));
  File get _progressFile => File(_pathOf('progress.json'));
  File get _translationsFile => File(_pathOf('translations.json'));

  Directory get booksDirectory => Directory(_pathOf('books'));

  Directory get imagesDirectory => Directory(_pathOf('images'));

  Future<List<Book>> loadBooks() => _locked(() async {
    return _readBooksUnlocked();
  });

  Future<void> saveBooks(List<Book> books) => _locked(() async {
    await _writeBooksUnlocked(books);
  });

  /// 新增或替换一本书，避免调用方先读后写造成覆盖。
  Future<void> upsertBook(Book book) => _locked(() async {
    final books = await _readBooksUnlocked();
    final index = books.indexWhere((item) => item.id == book.id);
    if (index < 0) {
      books.insert(0, book);
    } else {
      books[index] = book;
    }
    await _writeBooksUnlocked(books);
  });

  Future<void> deleteBook(String bookId) => _locked(() async {
    final books = await _readBooksUnlocked();
    books.removeWhere((book) => book.id == bookId);
    await _writeBooksUnlocked(books);
  });

  Future<ReadingProgress?> loadProgress(String bookId) => _locked(() async {
    final items = await _readProgressUnlocked();
    return items[bookId];
  });

  Future<Map<String, ReadingProgress>> loadAllProgress() =>
      _locked(_readProgressUnlocked);

  Future<void> saveProgress(ReadingProgress progress) => _locked(() async {
    final items = await _readProgressUnlocked();
    items[progress.bookId] = progress;
    await _writeProgressUnlocked(items);
  });

  Future<void> deleteProgress(String bookId) => _locked(() async {
    final items = await _readProgressUnlocked();
    if (items.remove(bookId) != null) {
      await _writeProgressUnlocked(items);
    }
  });

  Future<TranslationCacheEntry?> loadTranslation(String key) =>
      _locked(() async {
        final entries = await _readTranslationsUnlocked();
        return entries[key];
      });

  Future<Map<String, TranslationCacheEntry>> loadTranslations() =>
      _locked(_readTranslationsUnlocked);

  Future<void> saveTranslation(String key, TranslationCacheEntry entry) =>
      _locked(() async {
        final entries = await _readTranslationsUnlocked();
        entries[key] = entry;
        await _writeTranslationsUnlocked(entries);
      });

  /// 按原文和语言方向读取译文；缓存键碰撞时不会返回别的文本。
  Future<TranslationCacheEntry?> lookupTranslation({
    required String sourceText,
    required String sourceLanguage,
    required String targetLanguage,
    required String provider,
    String promptVersion = 'v1',
  }) async {
    final key = translationCacheKey(
      sourceText: sourceText,
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
      provider: provider,
      promptVersion: promptVersion,
    );
    final entry = await loadTranslation(key);
    if (entry == null ||
        normalizeSourceText(entry.sourceText) !=
            normalizeSourceText(sourceText) ||
        entry.sourceLanguage != sourceLanguage ||
        entry.targetLanguage != targetLanguage ||
        entry.provider != provider ||
        entry.promptVersion != promptVersion) {
      return null;
    }
    return entry;
  }

  Future<void> cacheTranslation(TranslationCacheEntry entry) {
    final key = translationCacheKey(
      sourceText: entry.sourceText,
      sourceLanguage: entry.sourceLanguage,
      targetLanguage: entry.targetLanguage,
      provider: entry.provider,
      promptVersion: entry.promptVersion,
    );
    return saveTranslation(key, entry);
  }

  Future<void> clearTranslations() => _locked(() async {
    await _writeTranslationsUnlocked({});
  });

  /// 保存导入的原书文件；[relativePath] 必须是数据目录内的相对路径。
  Future<void> saveContent(String relativePath, List<int> bytes) =>
      _locked(() async {
        final file = _resolveRelative(relativePath);
        await file.parent.create(recursive: true);
        await _atomicWriteBytes(file, bytes);
      });

  Future<Uint8List> readContent(String relativePath) => _locked(() async {
    final file = _resolveRelative(relativePath);
    return file.readAsBytes();
  });

  Future<void> deleteContent(String relativePath) => _locked(() async {
    final file = _resolveRelative(relativePath);
    if (await file.exists()) await file.delete();
  });

  /// 一本书的图片目录相对路径，例如 `images/id1`。
  String bookImagesRelativeDir(String bookId) {
    _assertSafeBookId(bookId);
    return 'images/$bookId';
  }

  /// 某张 EPUB 图片在数据根目录下的相对路径。
  String bookImageRelativePath(String bookId, String archivePath) {
    final normalized = _normalizeArchiveRelativePath(archivePath);
    return '${bookImagesRelativeDir(bookId)}/$normalized';
  }

  /// 解析本地图片文件；路径非法时返回 null，避免阅读页因坏引用崩溃。
  File? bookImageFile(String bookId, String archivePath) {
    try {
      return _resolveRelative(bookImageRelativePath(bookId, archivePath));
    } on StorageException {
      return null;
    }
  }

  Future<void> saveBookImage(
    String bookId,
    String archivePath,
    List<int> bytes,
  ) => _locked(() async {
    final file = _resolveRelative(bookImageRelativePath(bookId, archivePath));
    await file.parent.create(recursive: true);
    await _atomicWriteBytes(file, bytes);
  });

  Future<bool> bookImageExists(String bookId, String archivePath) =>
      _locked(() async {
        try {
          final file = _resolveRelative(
            bookImageRelativePath(bookId, archivePath),
          );
          return await file.exists();
        } on StorageException {
          return false;
        }
      });

  Future<void> deleteBookImages(String bookId) => _locked(() async {
    final directory = Directory(_pathOf(bookImagesRelativeDir(bookId)));
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  void _assertSafeBookId(String bookId) {
    final normalized = bookId.trim();
    if (normalized.isEmpty ||
        normalized != bookId ||
        normalized.contains('/') ||
        normalized.contains('\\') ||
        normalized.contains('..') ||
        normalized.startsWith('.')) {
      throw StorageException('非法的书籍编号：$bookId');
    }
  }

  String _normalizeArchiveRelativePath(String archivePath) {
    final normalized = archivePath.replaceAll('\\', '/').trim();
    if (normalized.isEmpty ||
        normalized.startsWith('/') ||
        RegExp(r'^[A-Za-z]:').hasMatch(normalized) ||
        normalized.contains('\u0000')) {
      throw StorageException('非法的图片路径：$archivePath');
    }
    final parts = <String>[];
    for (final part in normalized.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        throw StorageException('非法的图片路径：$archivePath');
      }
      parts.add(part);
    }
    if (parts.isEmpty) {
      throw StorageException('非法的图片路径：$archivePath');
    }
    return parts.join('/');
  }

  Future<List<Book>> _readBooksUnlocked() async {
    final data = await _readJson(_libraryFile);
    if (data == null) return <Book>[];
    final rawBooks = data['books'];
    if (rawBooks is! List) {
      throw StorageException('library.json 格式不正确：books 应为列表。');
    }
    final books = <Book>[];
    for (var index = 0; index < rawBooks.length; index++) {
      final record = _asJsonMap(
        rawBooks[index],
        'library.json',
        '第 ${index + 1} 条记录',
      );
      try {
        books.add(Book.fromJson(record));
      } catch (_) {
        throw StorageException('library.json 第 ${index + 1} 条记录字段格式不正确。');
      }
    }
    return books;
  }

  Future<void> _writeBooksUnlocked(List<Book> books) {
    return _writeJson(_libraryFile, {
      'version': _dataVersion,
      'books': [for (final book in books) book.toJson()],
    });
  }

  Future<Map<String, ReadingProgress>> _readProgressUnlocked() async {
    final data = await _readJson(_progressFile);
    if (data == null) return <String, ReadingProgress>{};
    final rawItems = data['items'];
    if (rawItems is! Map) {
      throw StorageException('progress.json 格式不正确：items 应为对象。');
    }
    final progress = <String, ReadingProgress>{};
    for (final entry in rawItems.entries) {
      final record = _asJsonMap(
        entry.value,
        'progress.json',
        '记录 ${entry.key}',
      );
      try {
        progress['${entry.key}'] = ReadingProgress.fromJson(record);
      } catch (_) {
        throw StorageException('progress.json 记录 ${entry.key} 字段格式不正确。');
      }
    }
    return progress;
  }

  Future<void> _writeProgressUnlocked(Map<String, ReadingProgress> items) {
    return _writeJson(_progressFile, {
      'version': _dataVersion,
      'items': {
        for (final entry in items.entries) entry.key: entry.value.toJson(),
      },
    });
  }

  Future<Map<String, TranslationCacheEntry>> _readTranslationsUnlocked() async {
    final data = await _readJson(_translationsFile);
    if (data == null) return <String, TranslationCacheEntry>{};
    final rawItems = data['items'];
    if (rawItems is! Map) {
      throw StorageException('translations.json 格式不正确：items 应为对象。');
    }
    final translations = <String, TranslationCacheEntry>{};
    for (final entry in rawItems.entries) {
      final record = _asJsonMap(
        entry.value,
        'translations.json',
        '记录 ${entry.key}',
      );
      try {
        translations['${entry.key}'] = TranslationCacheEntry.fromJson(record);
      } catch (_) {
        throw StorageException('translations.json 记录 ${entry.key} 字段格式不正确。');
      }
    }
    return translations;
  }

  Future<void> _writeTranslationsUnlocked(
    Map<String, TranslationCacheEntry> items,
  ) {
    return _writeJson(_translationsFile, {
      'version': _dataVersion,
      'items': {
        for (final entry in items.entries) entry.key: entry.value.toJson(),
      },
    });
  }

  Future<Map<String, dynamic>?> _readJson(File file) async {
    if (!await file.exists()) return null;
    final String source;
    try {
      source = await file.readAsString();
    } on FileSystemException {
      rethrow;
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw StorageException('${file.uri.pathSegments.last} 已损坏，不是有效的 JSON。');
    }
    if (decoded is! Map) {
      throw StorageException('${file.uri.pathSegments.last} 顶层应为 JSON 对象。');
    }
    final data = Map<String, dynamic>.from(decoded);
    final fileName = file.uri.pathSegments.last;
    final version = data['version'];
    if (version == null) {
      throw StorageException('$fileName 缺少 version 字段，无法确认数据格式。');
    }
    if (version is! int) {
      throw StorageException('$fileName 的 version 字段格式不正确。');
    }
    if (version != _dataVersion) {
      throw StorageException('$fileName 的数据版本（$version）不受支持。');
    }
    return data;
  }

  Map<String, dynamic> _asJsonMap(
    Object? value,
    String fileName,
    String context,
  ) {
    if (value is! Map) {
      throw StorageException('$fileName 的$context应为 JSON 对象。');
    }
    try {
      return Map<String, dynamic>.from(value);
    } catch (_) {
      throw StorageException('$fileName 的$context格式不正确。');
    }
  }

  Future<void> _writeJson(File file, Object value) async {
    await file.parent.create(recursive: true);
    final text = const JsonEncoder.withIndent('  ').convert(value);
    await _atomicWriteBytes(file, utf8.encode(text));
  }

  Future<void> _atomicWriteBytes(File file, List<int> bytes) async {
    final suffix =
        '$pid.${DateTime.now().microsecondsSinceEpoch}.${_random.nextInt(1 << 32)}';
    final temp = File('${file.path}.$suffix.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      // Dart 的 rename 在目标存在时会原子替换；失败时保留原文件，不能先删旧数据。
      await temp.rename(file.path);
    } finally {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // 清理临时文件失败不掩盖真正的写入错误。
      }
    }
  }

  File _resolveRelative(String relativePath) {
    final normalized = relativePath.replaceAll('\\', '/');
    final segments = normalized.split('/');
    final isAbsolute =
        normalized.startsWith('/') ||
        RegExp(r'^[A-Za-z]:').hasMatch(normalized);
    if (normalized.isEmpty ||
        isAbsolute ||
        segments.any((segment) => segment == '..')) {
      throw StorageException('非法的相对路径：$relativePath');
    }
    return File(_pathOf(normalized));
  }

  String _pathOf(String relativePath) {
    final separator = Platform.pathSeparator;
    final base = rootDir.path.endsWith(separator)
        ? rootDir.path.substring(0, rootDir.path.length - 1)
        : rootDir.path;
    final relative = relativePath
        .replaceAll('/', separator)
        .replaceAll('\\', separator);
    return '$base$separator$relative';
  }

  /// 按数据根目录串行执行操作：同一 isolate 内的多个实例共享同一队列。
  Future<T> _locked<T>(Future<T> Function() action) {
    final rawKey = rootDir.absolute.path;
    final key = Platform.isWindows ? rawKey.toLowerCase() : rawKey;
    final previous = _queues[key] ?? Future<void>.value();
    final completer = Completer<T>();
    final next = previous.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    _queues[key] = next;
    next.whenComplete(() {
      if (identical(_queues[key], next)) _queues.remove(key);
    });
    return completer.future;
  }
}
