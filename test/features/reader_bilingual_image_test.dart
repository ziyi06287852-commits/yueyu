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
    temp = await Directory.systemTemp.createTemp(
      'yueyu_reader_bilingual_image_',
    );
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

  testWidgets('多章双语 EPUB 在有额外段落时仍显示并对齐图片', (tester) async {
    late Book englishBook;
    late Book chineseBook;
    tester.view.physicalSize = const Size(900, 2800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.runAsync(() async {
      englishBook = await importEpub(
        'harbor-en.epub',
        buildCustomEpub(
          title: 'Harbor EN',
          language: 'en',
          chapters: {
            'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>Chapter 1 Harbor</h1>
  <p>The harbor opened in 2024. Forty-two ships waited outside the bay.</p>
  <p><img src="../images/harbor.png" alt="harbor map"/></p>
  <p>A signal lamp blinked three times. Then the gate swung open.</p>
</body>
</html>
''',
            'ch2': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>Chapter 2 Notes</h1>
  <p>We counted 28 birds at the lake.</p>
  <p>This extra English line was inserted by the editor and has no Chinese counterpart.</p>
  <p><img src="../images/notes.png" alt="field notes"/></p>
  <p>A second group arrived after lunch at 14:00.</p>
</body>
</html>
''',
          },
          resources: {
            'images/harbor.png': kTestPngBytes,
            'images/notes.png': kTestPngBytes,
          },
        ),
      );
      chineseBook = await importEpub(
        'harbor-zh.epub',
        buildCustomEpub(
          title: '港湾 ZH',
          language: 'zh-Hans',
          chapters: {
            'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>第一章 港湾</h1>
  <p>2024年，港口开放。四十二艘船在湾外等候。</p>
  <p><img src="../images/harbor.png" alt="港口地图"/></p>
  <p>信号灯闪了三次。接着，闸门打开了。</p>
</body>
</html>
''',
            'ch2': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>第二章 笔记</h1>
  <p>我们在湖边数到28只鸟。</p>
  <p><img src="../images/notes.png" alt="田野笔记"/></p>
  <p>第二组在14:00午饭后到达。</p>
</body>
</html>
''',
          },
          resources: {
            'images/harbor.png': kTestPngBytes,
            'images/notes.png': kTestPngBytes,
          },
        ),
      );
      await tester.pumpWidget(
        AppSettingsScope(
          controller: settings,
          child: MaterialApp(
            home: ReaderPage(
              service: service,
              store: store,
              book: englishBook,
              translationBook: chineseBook,
            ),
          ),
        ),
      );
    });

    await pumpUntilFound(
      tester,
      paragraph(
        'The harbor opened in 2024. Forty-two ships waited outside the bay.',
        skipOffstage: false,
      ),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();

    expect(find.byType(Image), findsWidgets);
    expect(find.textContaining('图片无法显示'), findsNothing);
    expect(
      paragraph('2024年，港口开放。四十二艘船在湾外等候。', skipOffstage: false),
      findsOneWidget,
    );

    await tester.runAsync(() async {
      await tester.tap(find.text('下一章'));
    });
    await pumpUntilFound(tester, find.text('未配对'));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();

    expect(find.text('未配对'), findsWidgets);
    expect(
      paragraph(
        'This extra English line was inserted by the editor and has no Chinese counterpart.',
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      paragraph(
        'A second group arrived after lunch at 14:00.',
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(paragraph('第二组在14:00午饭后到达。', skipOffstage: false), findsOneWidget);
    expect(find.byType(Image), findsWidgets);
    expect(find.textContaining('图片无法显示'), findsNothing);
  });
}
