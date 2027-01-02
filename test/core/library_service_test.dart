import 'dart:io';

import 'package:test/test.dart';
import 'package:yueyu/core/core.dart';

import 'support/epub_fixture.dart';

void main() {
  late Directory temp;
  late LibraryStore store;
  late LibraryService service;
  final fixedNow = DateTime.utc(2026, 3, 4, 5, 6, 7);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('yueyu_service_test_');
    store = LibraryStore(Directory('${temp.path}/data'));
    var counter = 0;
    service = LibraryService(
      store: store,
      now: () => fixedNow,
      newId: () => 'id${++counter}',
    );
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('导入 TXT → 保存 → 读取 → 删除', () async {
    final input = File('${temp.path}/demo.txt');
    await input.writeAsString('Hello\nWorld');
    final book = await service.importFile(input.path);
    expect(book.id, 'id1');
    expect(book.title, 'demo');
    expect(book.format, SourceFormat.txt);
    expect(book.chapterCount, 1);
    expect(book.paragraphCount, 2);
    expect(book.contentFile, 'books/id1.txt');
    expect(book.contentHash, hasLength(64));
    expect(await service.findByContentHash(book.contentHash!), isNotNull);
    expect(await File('${temp.path}/data/books/id1.txt').exists(), isTrue);
    expect((await service.listBooks()).single.id, 'id1');

    final document = await service.loadDocument(book);
    expect(document.chapters.single.paragraphs.map((p) => p.text), [
      'Hello',
      'World',
    ]);

    await store.saveProgress(
      ReadingProgress(
        bookId: book.id,
        chapterIndex: 0,
        paragraphIndex: 1,
        updatedAt: fixedNow,
      ),
    );
    expect((await store.loadProgress(book.id))!.paragraphIndex, 1);

    final opened = await service.markOpened(book.id);
    expect(opened!.lastOpenedAt, fixedNow);

    await service.removeBook(book);
    expect(await service.listBooks(), isEmpty);
    expect(await File('${temp.path}/data/books/id1.txt').exists(), isFalse);
    expect(await store.loadProgress(book.id), isNull);
  });

  test('导入 EPUB 并解析', () async {
    final input = File('${temp.path}/story.epub');
    await input.writeAsBytes(buildTestEpub());
    final book = await service.importFile(input.path);
    expect(book.format, SourceFormat.epub);
    expect(book.title, 'Fixture Book & More');
    expect(book.chapterCount, 2);
    final document = await service.loadDocument(book);
    expect(
      document.chapters.first.paragraphs.first.text,
      'Hello world & friends.',
    );
  });

  test('导入 EPUB 时落盘图片，打开旧书可补提，删书时清理', () async {
    final epubBytes = buildCustomEpub(
      chapters: {
        'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>有图</h1>
  <p>Look:</p>
  <p><img src="../images/pic.png" alt="dot"/></p>
</body>
</html>
''',
      },
      resources: {'images/pic.png': kTestPngBytes},
    );
    final input = File('${temp.path}/illustrated.epub');
    await input.writeAsBytes(epubBytes);
    final book = await service.importFile(input.path);
    final imageFile = File(
      '${temp.path}/data/images/${book.id}/OEBPS/images/pic.png',
    );
    expect(await imageFile.exists(), isTrue);
    expect(await imageFile.readAsBytes(), kTestPngBytes);

    await imageFile.delete();
    expect(await imageFile.exists(), isFalse);
    final document = await service.loadDocument(book);
    expect(
      document.chapters.single.paragraphs.last.image?.href,
      'OEBPS/images/pic.png',
    );
    expect(await imageFile.exists(), isTrue);
    expect(
      service
          .localImageFile(book, document.chapters.single.paragraphs.last)!
          .path,
      imageFile.path,
    );

    await service.removeBook(book);
    expect(await imageFile.exists(), isFalse);
    expect(
      await Directory('${temp.path}/data/images/${book.id}').exists(),
      isFalse,
    );
    expect(
      await File('${temp.path}/data/books/${book.id}.epub').exists(),
      isFalse,
    );
  });

  test('导入空文件失败且不留半成品', () async {
    final input = File('${temp.path}/empty.txt');
    await input.writeAsString('');
    await expectLater(
      service.importFile(input.path),
      throwsA(isA<BookParseException>()),
    );
    expect(await service.listBooks(), isEmpty);
    expect(await File('${temp.path}/data/books/id1.txt').exists(), isFalse);
  });

  test('导入损坏 EPUB 失败且不留半成品', () async {
    final input = File('${temp.path}/bad.epub');
    await input.writeAsBytes([1, 2, 3, 4]);
    await expectLater(
      service.importFile(input.path),
      throwsA(isA<BookParseException>()),
    );
    expect(await service.listBooks(), isEmpty);
    expect(await File('${temp.path}/data/books/id1.epub').exists(), isFalse);
  });
}
