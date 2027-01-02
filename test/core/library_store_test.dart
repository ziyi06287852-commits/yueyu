import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:yueyu/core/core.dart';

Book _book(String id) => Book(
  id: id,
  title: '书 $id',
  format: SourceFormat.txt,
  contentFile: 'books/$id.txt',
  chapterCount: 2,
  paragraphCount: 9,
  addedAt: DateTime.utc(2026, 1, 1),
);

void main() {
  late Directory temp;
  late LibraryStore store;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('yueyu_store_test_');
    store = LibraryStore(temp);
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('空目录读出空书架、空进度、空缓存', () async {
    expect(await store.loadBooks(), isEmpty);
    expect(await store.loadAllProgress(), isEmpty);
    expect(await store.loadTranslations(), isEmpty);
  });

  test('书架增删改与并发 upsert 不丢书', () async {
    await Future.wait([
      for (var i = 0; i < 8; i++) store.upsertBook(_book('b$i')),
    ]);
    final books = await store.loadBooks();
    expect(books.map((b) => b.id).toSet(), {for (var i = 0; i < 8; i++) 'b$i'});
    expect(books, hasLength(8));

    final updated = _book('b3')
        .copyWith(title: '改过的书名', lastOpenedAt: DateTime.utc(2026, 2, 2));
    await store.upsertBook(updated);
    final afterUpdate = await store.loadBooks();
    expect(afterUpdate, hasLength(8));
    expect(afterUpdate.firstWhere((b) => b.id == 'b3').title, '改过的书名');

    await store.deleteBook('b3');
    expect((await store.loadBooks()).map((b) => b.id), isNot(contains('b3')));
    expect(await store.loadBooks(), hasLength(7));
    expect(await File('${temp.path}/library.json.tmp').exists(), isFalse);
  });

  test('进度并发保存不互相覆盖', () async {
    final now = DateTime.utc(2026, 1, 1);
    await Future.wait([
      for (var i = 0; i < 5; i++)
        store.saveProgress(
          ReadingProgress(
            bookId: 'b$i',
            chapterIndex: i,
            paragraphIndex: i * 2,
            chapterScrollOffset: i / 10,
            updatedAt: now,
          ),
        ),
    ]);
    final all = await store.loadAllProgress();
    expect(all.keys.toSet(), {'b0', 'b1', 'b2', 'b3', 'b4'});
    expect(all['b4']!.chapterIndex, 4);
    expect(all['b4']!.chapterScrollOffset, 0.4);
    await store.deleteProgress('b4');
    expect(await store.loadProgress('b4'), isNull);
    expect(await store.loadAllProgress(), hasLength(4));
  });

  test('翻译缓存按原文/方向/引擎命中，清空后消失', () async {
    final entry = TranslationCacheEntry(
      sourceText: 'Hello world',
      translatedText: '你好，世界',
      sourceLanguage: 'en',
      targetLanguage: 'zh',
      provider: 'test-engine',
      createdAt: DateTime.utc(2026, 1, 1),
    );
    await store.cacheTranslation(entry);

    final hit = await store.lookupTranslation(
      sourceText: 'Hello world',
      sourceLanguage: 'en',
      targetLanguage: 'zh',
      provider: 'test-engine',
    );
    expect(hit?.translatedText, '你好，世界');
    final whitespaceHit = await store.lookupTranslation(
      sourceText: '  Hello   world  ',
      sourceLanguage: 'en',
      targetLanguage: 'zh',
      provider: 'test-engine',
    );
    expect(whitespaceHit?.translatedText, '你好，世界');

    expect(
      await store.lookupTranslation(
        sourceText: 'Hello world',
        sourceLanguage: 'en',
        targetLanguage: 'zh',
        provider: 'another-engine',
      ),
      isNull,
    );
    expect(
      await store.lookupTranslation(
        sourceText: 'Different text',
        sourceLanguage: 'en',
        targetLanguage: 'zh',
        provider: 'test-engine',
      ),
      isNull,
    );

    await store.clearTranslations();
    expect(await store.loadTranslations(), isEmpty);
  });

  test('翻译键随原文、方向、引擎变化', () {
    String key({
      String text = 'Hello',
      String from = 'en',
      String to = 'zh',
      String engine = 'e',
      String prompt = 'v1',
    }) {
      return translationCacheKey(
        sourceText: text,
        sourceLanguage: from,
        targetLanguage: to,
        provider: engine,
        promptVersion: prompt,
      );
    }

    expect(key(), key());
    expect(key().length, 64);
    expect(key(text: 'Hello!'), isNot(key()));
    expect(key(to: 'ja'), isNot(key()));
    expect(key(engine: 'e2'), isNot(key()));
    expect(key(text: '  Hello  '), key(text: 'Hello'));
    expect(key(text: 'Hello   world'), key(text: 'Hello world'));
    expect(key(prompt: 'v2'), isNot(key()));
    expect(key(text: 'a|b', engine: 'c'), isNot(key(text: 'a', engine: 'b|c')));
  });

  test('内容文件往返读写与路径穿越拦截', () async {
    await store.saveContent('books/a.txt', utf8.encode('hello'));
    expect(utf8.decode(await store.readContent('books/a.txt')), 'hello');
    await store.deleteContent('books/a.txt');
    expect(await File('${temp.path}/books/a.txt').exists(), isFalse);

    await expectLater(
      store.saveContent('../escape.txt', [1]),
      throwsA(isA<StorageException>()),
    );
    await expectLater(
      store.saveContent('/tmp/escape.txt', [1]),
      throwsA(isA<StorageException>()),
    );
    await expectLater(
      store.saveContent('C:/escape.txt', [1]),
      throwsA(isA<StorageException>()),
    );
  });

  test('EPUB 图片按 bookId 存放并拦截目录穿越', () async {
    await store.saveBookImage('id1', 'OEBPS/images/pic.png', [1, 2, 3]);
    expect(
      await File('${temp.path}/images/id1/OEBPS/images/pic.png').readAsBytes(),
      [1, 2, 3],
    );
    expect(await store.bookImageExists('id1', 'OEBPS/images/pic.png'), isTrue);
    expect(
      store.bookImageFile('id1', 'OEBPS/images/pic.png')!.path,
      endsWith('images/id1/OEBPS/images/pic.png'),
    );

    await expectLater(
      store.saveBookImage('id1', '../escape.png', [1]),
      throwsA(isA<StorageException>()),
    );
    await expectLater(
      store.saveBookImage('../id1', 'OEBPS/pic.png', [1]),
      throwsA(isA<StorageException>()),
    );
    await expectLater(
      store.saveBookImage('id1', '/tmp/escape.png', [1]),
      throwsA(isA<StorageException>()),
    );
    expect(store.bookImageFile('id1', '../escape.png'), isNull);

    await store.deleteBookImages('id1');
    expect(await Directory('${temp.path}/images/id1').exists(), isFalse);
  });

  test('损坏 JSON 与未知版本给用户可读错误', () async {
    await File('${temp.path}/library.json').writeAsString('{not json');
    await expectLater(store.loadBooks(), throwsA(isA<StorageException>()));

    await File('${temp.path}/library.json')
        .writeAsString('{"version":99,"books":[]}');
    await expectLater(store.loadBooks(), throwsA(isA<StorageException>()));
  });

  test('两个实例共享写队列，30+30 并发 upsert 不丢书', () async {
    final first = LibraryStore(temp);
    final second = LibraryStore(temp);
    await Future.wait([
      for (var i = 0; i < 30; i++) first.upsertBook(_book('a$i')),
      for (var i = 0; i < 30; i++) second.upsertBook(_book('b$i')),
    ]);
    final books = await first.loadBooks();
    expect(books, hasLength(60));
    expect(books.map((book) => book.id).toSet(), {
      for (var i = 0; i < 30; i++) 'a$i',
      for (var i = 0; i < 30; i++) 'b$i',
    });
    final leftovers = await temp
        .list()
        .where((entity) => entity.path.endsWith('.tmp'))
        .toList();
    expect(leftovers, isEmpty);
  });

  test('两个实例并发保存 40 本书的进度不互相覆盖', () async {
    final first = LibraryStore(temp);
    final second = LibraryStore(temp);
    final now = DateTime.utc(2026, 1, 1);
    await Future.wait([
      for (var i = 0; i < 20; i++)
        first.saveProgress(
          ReadingProgress(
            bookId: 'a$i',
            chapterIndex: i,
            paragraphIndex: 0,
            updatedAt: now,
          ),
        ),
      for (var i = 0; i < 20; i++)
        second.saveProgress(
          ReadingProgress(
            bookId: 'b$i',
            chapterIndex: i,
            paragraphIndex: 0,
            updatedAt: now,
          ),
        ),
    ]);
    final all = await first.loadAllProgress();
    expect(all, hasLength(40));
    expect(all['a19']!.chapterIndex, 19);
    expect(all['b19']!.chapterIndex, 19);
  });

  test('JSON 内部记录形状错误转成 StorageException', () async {
    final library = File('${temp.path}/library.json');
    await library.writeAsString('{"version":1,"books":[null]}');
    await expectLater(store.loadBooks(), throwsA(isA<StorageException>()));

    await library.writeAsString('{"version":1,"books":[{"title":123}]}');
    await expectLater(store.loadBooks(), throwsA(isA<StorageException>()));

    await File('${temp.path}/progress.json')
        .writeAsString('{"version":1,"items":{"b1":"bad"}}');
    await expectLater(
      store.loadAllProgress(),
      throwsA(isA<StorageException>()),
    );

    await File('${temp.path}/progress.json')
        .writeAsString('{"version":1,"items":{"b1":{"chapterIndex":"x"}}}');
    await expectLater(
      store.loadAllProgress(),
      throwsA(isA<StorageException>()),
    );

    await File('${temp.path}/translations.json')
        .writeAsString('{"version":1,"items":{"k":{"sourceText":123}}}');
    await expectLater(
      store.loadTranslations(),
      throwsA(isA<StorageException>()),
    );
  });

  test('version 缺失或不是整数时拒绝加载', () async {
    await File('${temp.path}/library.json').writeAsString('{"books":[]}');
    await expectLater(store.loadBooks(), throwsA(isA<StorageException>()));

    await File('${temp.path}/library.json')
        .writeAsString('{"version":"1","books":[]}');
    await expectLater(store.loadBooks(), throwsA(isA<StorageException>()));
  });

  test('Book / ReadingProgress / 翻译条目 JSON 往返', () {
    final book = _book('b1');
    expect(Book.fromJson(book.toJson()).title, book.title);

    final progress = ReadingProgress(
      bookId: 'b1',
      chapterIndex: 3,
      paragraphIndex: 7,
      chapterScrollOffset: 123.5,
      updatedAt: DateTime.utc(2026, 1, 2),
    );
    expect(ReadingProgress.fromJson(progress.toJson()).chapterIndex, 3);
    expect(
      ReadingProgress.fromJson(progress.toJson()).chapterScrollOffset,
      123.5,
    );
  });
}
