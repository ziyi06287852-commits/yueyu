import 'dart:io';

// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueyu/core/core.dart';
import 'package:yueyu/core/library/folder_import.dart';
import 'package:yueyu/features/library/folder_picker.dart';
import 'package:yueyu/features/library/library_page.dart';

import '../core/support/epub_fixture.dart';

Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) break;
    if (DateTime.now().isAfter(deadline)) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  await tester.pump();
}

class _FakeFolderPicker implements FolderPicker {
  _FakeFolderPicker(this.root);

  final Directory root;

  @override
  Future<PickedBookFolder?> pickFolder() async =>
      PickedBookFolder.local(root.path);

  @override
  Future<List<ScannedBookFile>> listBookFiles(PickedBookFolder folder) {
    return scanLocalBookFiles(root);
  }

  @override
  Future<String> materialize(ScannedBookFile file) async => file.localPath!;

  @override
  Future<void> release(ScannedBookFile file, String localPath) async {}
}

void main() {
  late Directory temp;
  late Directory books;
  late LibraryStore store;
  late LibraryService service;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('yueyu_folder_scan_ui_');
    books = Directory('${temp.path}/inbox');
    await books.create();
    store = LibraryStore(Directory('${temp.path}/data'));
    service = LibraryService(store: store);
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<void> pumpLibrary(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryPage(
          service: service,
          store: store,
          folderPicker: _FakeFolderPicker(books),
        ),
      ),
    );
  }

  testWidgets('空书架显示扫描文件夹入口', (tester) async {
    await tester.runAsync(() async {
      await pumpLibrary(tester);
    });
    await pumpUntilFound(tester, find.text('扫描文件夹'));
    expect(find.text('书架还是空的'), findsOneWidget);
    expect(find.text('扫描文件夹'), findsWidgets);
    expect(find.byTooltip('扫描文件夹'), findsOneWidget);
  });

  testWidgets('扫描文件夹会导入 txt/epub，并显示中文汇总', (tester) async {
    await tester.runAsync(() async {
      await Directory('${books.path}/sub').create();
      await File('${books.path}/hello.txt').writeAsString('第一段\n\n第二段');
      await File('${books.path}/sub/story.EPUB').writeAsBytes(buildTestEpub());
      await File('${books.path}/ignore.pdf').writeAsString('not a book');
      await pumpLibrary(tester);
    });
    await pumpUntilFound(tester, find.text('扫描文件夹'));

    await tester.runAsync(() async {
      await tester.tap(find.text('扫描文件夹').first);
    });
    await pumpUntilFound(tester, find.text('扫描完成'));

    expect(find.textContaining('已导入 2 本'), findsOneWidget);
    expect(find.textContaining('跳过重复 0 本'), findsOneWidget);
    expect(find.textContaining('跳过过大或失败 0 本'), findsOneWidget);

    await tester.tap(find.text('知道了'));
    await pumpUntilFound(tester, find.text('hello'));
    expect(find.text('hello'), findsOneWidget);
    expect(find.text('Fixture Book & More'), findsOneWidget);
  });

  testWidgets('重复内容会跳过，汇总里写出跳过重复数量', (tester) async {
    await tester.runAsync(() async {
      final existing = File('${temp.path}/already.txt');
      await existing.writeAsString('书架上已有');
      await service.importFile(existing.path);
      await File('${books.path}/again.txt').writeAsString('书架上已有');
      await File('${books.path}/fresh.txt').writeAsString('新来的一本');
      await pumpLibrary(tester);
    });
    await pumpUntilFound(tester, find.byTooltip('扫描文件夹'));

    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('扫描文件夹'));
    });
    await pumpUntilFound(tester, find.text('扫描完成'));

    expect(find.textContaining('已导入 1 本'), findsOneWidget);
    expect(find.textContaining('跳过重复 1 本'), findsOneWidget);
  });
}
