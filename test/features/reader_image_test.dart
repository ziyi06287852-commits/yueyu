import 'dart:io';

// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yueyu/app/app_settings.dart';
import 'package:yueyu/core/core.dart';
import 'package:yueyu/features/reader/reader_page.dart';

import '../app_smoke_test.dart';
import '../core/support/epub_fixture.dart';

void main() {
  late Directory temp;
  late LibraryStore store;
  late LibraryService service;
  late AppSettingsController settings;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('yueyu_reader_image_');
    store = LibraryStore(Directory('${temp.path}/data'));
    service = LibraryService(store: store);
    settings = AppSettingsController(file: File('${temp.path}/settings.json'));
    await settings.load();
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<Book> importEpub(String name, List<int> bytes) async {
    final file = File('${temp.path}/$name');
    await file.writeAsBytes(bytes);
    return service.importFile(file.path);
  }

  Future<void> pumpReader(WidgetTester tester, Book book) async {
    await tester.pumpWidget(
      AppSettingsScope(
        controller: settings,
        child: MaterialApp(
          home: ReaderPage(
            key: ValueKey<String>(book.id),
            service: service,
            store: store,
            book: book,
          ),
        ),
      ),
    );
  }

  testWidgets('阅读页渲染已落盘的 EPUB 图片', (tester) async {
    late Book book;
    await tester.runAsync(() async {
      book = await importEpub(
        'illustrated.epub',
        buildCustomEpub(
          chapters: {
            'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>有图</h1>
  <p>Look here.</p>
  <p><img src="../images/pic.png" alt="dot"/></p>
</body>
</html>
''',
          },
          resources: {'images/pic.png': kTestPngBytes},
        ),
      );
      await pumpReader(tester, book);
    });

    await pumpUntilFound(tester, paragraph('Look here.'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();

    expect(paragraph('Look here.'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.textContaining('图片无法显示'), findsNothing);
  });

  testWidgets('缺图时阅读页显示带 alt 的占位且不崩溃', (tester) async {
    late Book book;
    await tester.runAsync(() async {
      book = await importEpub(
        'missing.epub',
        buildCustomEpub(
          chapters: {
            'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>缺图</h1>
  <p><img src="../images/gone.png" alt="lost picture"/></p>
</body>
</html>
''',
          },
        ),
      );
      await pumpReader(tester, book);
    });

    await pumpUntilFound(tester, find.textContaining('图片无法显示'));
    expect(find.textContaining('图片无法显示'), findsOneWidget);
    expect(find.textContaining('lost picture'), findsOneWidget);
  });
}
