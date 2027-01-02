import 'dart:io';

import 'package:test/test.dart';
import 'package:yueyu/core/core.dart';
import 'package:yueyu/core/library/folder_import.dart';

import 'support/epub_fixture.dart';

void main() {
  late Directory temp;
  late LibraryStore store;
  late LibraryService service;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('yueyu_folder_import_');
    store = LibraryStore(Directory('${temp.path}/data'));
    var counter = 0;
    service = LibraryService(store: store, newId: () => 'id${++counter}');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('产品阈值是 50 MB，刚好 50 MB 不触发确认', () {
    expect(kLargeBookBytes, 50 * 1024 * 1024);
    const atLimit = ScannedBookFile(
      displayName: 'limit.txt',
      relativePath: 'limit.txt',
      sizeBytes: kLargeBookBytes,
    );
    const overLimit = ScannedBookFile(
      displayName: 'over.txt',
      relativePath: 'over.txt',
      sizeBytes: kLargeBookBytes + 1,
    );
    expect(atLimit.isLargerThan(kLargeBookBytes), isFalse);
    expect(overLimit.isLargerThan(kLargeBookBytes), isTrue);
  });

  test('扩展名大小写不敏感，只认 txt / epub', () {
    expect(isSupportedBookFileName('a.txt'), isTrue);
    expect(isSupportedBookFileName('a.TXT'), isTrue);
    expect(isSupportedBookFileName('b.Epub'), isTrue);
    expect(isSupportedBookFileName('c.EPUB'), isTrue);
    expect(isSupportedBookFileName('d.pdf'), isFalse);
    expect(isSupportedBookFileName('e.txt.bak'), isFalse);
    expect(isSupportedBookFileName('txt'), isFalse);
  });

  test('递归扫描只收集 txt/epub，忽略其他文件', () async {
    final root = Directory('${temp.path}/books');
    await Directory('${root.path}/nested/deep').create(recursive: true);
    await File('${root.path}/root.txt').writeAsString('root');
    await File('${root.path}/nested/chapter.TXT').writeAsString('nested');
    await File('${root.path}/nested/deep/story.Epub')
        .writeAsBytes(buildTestEpub());
    await File('${root.path}/nested/notes.pdf').writeAsString('nope');
    await File('${root.path}/readme.md').writeAsString('nope');

    final files = await scanLocalBookFiles(root);
    expect(
      files.map((file) => file.relativePath.replaceAll('\\', '/')).toList(),
      ['nested/chapter.TXT', 'nested/deep/story.Epub', 'root.txt'],
    );
    expect(files.every((file) => file.localPath != null), isTrue);
  });

  test('按内容哈希跳过书架已有书籍，不产生重复条目', () async {
    final first = File('${temp.path}/same.txt');
    await first.writeAsString('同一本书的正文');
    await service.importFile(first.path);

    final copy = File('${temp.path}/copy.txt');
    await copy.writeAsString('同一本书的正文');
    final scanned = await scanLocalBookFiles(temp);
    final importer = FolderImportService(library: service);
    final summary = await importer.importScannedFiles(
      files: scanned.where((file) => file.displayName == 'copy.txt').toList(),
      confirmLargeFile: (_) async => true,
    );

    expect(summary.importedCount, 0);
    expect(summary.skippedDuplicateCount, 1);
    expect(summary.failedCount, 0);
    expect(await service.listBooks(), hasLength(1));
    expect(summary.toChineseSummary(), contains('跳过重复 1 本'));
  });

  test('同一批里内容相同的两份文件只导入一本', () async {
    final root = Directory('${temp.path}/batch');
    await root.create();
    await File('${root.path}/a.txt').writeAsString('batch-same');
    await File('${root.path}/b.TXT').writeAsString('batch-same');

    final files = await scanLocalBookFiles(root);
    final summary = await FolderImportService(library: service)
        .importScannedFiles(files: files, confirmLargeFile: (_) async => true);

    expect(summary.importedCount, 1);
    expect(summary.skippedDuplicateCount, 1);
    expect(await service.listBooks(), hasLength(1));
  });

  test('超过阈值时先确认；拒绝则跳过且不读入书架', () async {
    final root = Directory('${temp.path}/large');
    await root.create();
    final big = File('${root.path}/big.txt');
    await big.writeAsString('0123456789abcdef'); // 16 bytes
    await File('${root.path}/small.txt').writeAsString('ok');

    final asked = <String>[];
    final files = await scanLocalBookFiles(root);
    final summary =
        await FolderImportService(
          library: service,
          largeFileBytes: 8,
        ).importScannedFiles(
          files: files,
          confirmLargeFile: (file) async {
            asked.add(file.displayName);
            return false;
          },
        );

    expect(asked, ['big.txt']);
    expect(summary.importedCount, 1);
    expect(summary.skippedLargeCount, 1);
    expect(summary.failedCount, 0);
    expect((await service.listBooks()).single.title, 'small');
    expect(summary.toChineseSummary(), contains('跳过过大或失败 1 本'));
    expect(summary.toChineseSummary(), contains('big.txt：超过 50 MB，已跳过'));
  });

  test('超过阈值且用户确认后仍会导入', () async {
    final file = File('${temp.path}/huge.txt');
    await file.writeAsString('0123456789');
    final scanned = ScannedBookFile(
      displayName: 'huge.txt',
      relativePath: 'huge.txt',
      sizeBytes: await file.length(),
      localPath: file.path,
    );
    final summary = await FolderImportService(
      library: service,
      largeFileBytes: 4,
    ).importScannedFiles(files: [scanned], confirmLargeFile: (_) async => true);
    expect(summary.importedCount, 1);
    expect(summary.skippedLargeCount, 0);
    expect(await service.listBooks(), hasLength(1));
  });

  test('损坏文件计入失败，并给出简要原因与汇总', () async {
    final root = Directory('${temp.path}/mixed');
    await root.create();
    await File('${root.path}/good.txt').writeAsString('可读正文');
    await File('${root.path}/bad.epub').writeAsBytes([1, 2, 3, 4]);

    final progress = <String>[];
    final files = await scanLocalBookFiles(root);
    final summary = await FolderImportService(library: service)
        .importScannedFiles(
          files: files,
          confirmLargeFile: (_) async => true,
          onProgress: (item) => progress.add(item.label),
        );

    expect(summary.importedCount, 1);
    expect(summary.failedCount, 1);
    expect(summary.skippedDuplicateCount, 0);
    expect(progress, isNotEmpty);
    expect(progress.last, contains('正在导入'));
    final text = summary.toChineseSummary();
    expect(text, contains('已导入 1 本'));
    expect(text, contains('跳过重复 0 本'));
    expect(text, contains('跳过过大或失败 1 本'));
    expect(text, contains('bad.epub'));
    expect(await service.listBooks(), hasLength(1));
  });

  test('扫描空目录返回空列表', () async {
    final root = Directory('${temp.path}/empty');
    await root.create();
    expect(await scanLocalBookFiles(root), isEmpty);
  });

  test('Android 缓存路径带时间戳时仍用原始文件名作为书名', () async {
    final cachedTxt = File('${temp.path}/123456789_my-novel.txt');
    await cachedTxt.writeAsString('缓存里的正文第一段');
    final txtSummary = await FolderImportService(library: service)
        .importScannedFiles(
          files: [
            ScannedBookFile(
              displayName: 'my-novel.txt',
              relativePath: 'my-novel.txt',
              sizeBytes: await cachedTxt.length(),
              localPath: cachedTxt.path,
              androidUri: 'content://example/my-novel.txt',
            ),
          ],
          confirmLargeFile: (_) async => true,
          materialize: (file) async => file.localPath!,
        );

    expect(txtSummary.importedCount, 1);
    expect(txtSummary.importedTitles, ['my-novel']);
    expect((await service.listBooks()).single.title, 'my-novel');

    final cachedEpub = File('${temp.path}/987654321_untitled-story.epub');
    await cachedEpub.writeAsBytes(
      buildCustomEpub(
        title: null,
        chapters: {
          'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>Only Chapter</h1>
  <p>Once upon a cache.</p>
</body>
</html>
''',
        },
      ),
    );
    final epubSummary = await FolderImportService(library: service)
        .importScannedFiles(
          files: [
            ScannedBookFile(
              displayName: 'untitled-story.epub',
              relativePath: 'untitled-story.epub',
              sizeBytes: await cachedEpub.length(),
              localPath: cachedEpub.path,
              androidUri: 'content://example/untitled-story.epub',
            ),
          ],
          confirmLargeFile: (_) async => true,
          materialize: (file) async => file.localPath!,
        );

    expect(epubSummary.importedCount, 1);
    expect(epubSummary.importedTitles, ['untitled-story']);
    expect(
      (await service.listBooks()).map((book) => book.title),
      containsAll(['my-novel', 'untitled-story']),
    );
  });
}
