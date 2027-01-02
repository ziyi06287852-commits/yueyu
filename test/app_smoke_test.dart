// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/material.dart'
    show CircularProgressIndicator, MaterialApp, SelectableText, Size, Widget;
import 'package:flutter_test/flutter_test.dart';
import 'package:yueyu/app/app.dart';
import 'package:yueyu/app/app_settings.dart';
import 'package:yueyu/core/core.dart';
import 'package:yueyu/features/reader/reader_page.dart';

/// 页面读写的是磁盘上的真实文件，而 testWidgets 默认运行在“假时钟”里：
/// 磁盘 I/O 的回调要靠真实的事件循环才会回来，只用 pumpAndSettle 等不到，
/// 页面看起来就一直停在加载圈。所以这份测试约定：
///
/// 1. 涉及文件的步骤放进 [WidgetTester.runAsync]（允许真实异步）；
/// 2. 用 [pumpUntilFound]“推一帧 + 真实等待一小会儿”地等页面更新；
/// 3. 等不到就让断言明确失败，不让整轮测试卡死。
///
/// 真机上不存在这个问题，因为真机本来就是真实异步。
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty) {
    // 每轮推进 50ms 假时间，让页面切换动画与磁盘 I/O 一同往前走。
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) break;
    if (DateTime.now().isAfter(deadline)) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  await tester.pump();
}

/// 阅读页正文用 SelectableText 显示；find.text 不保证匹配它，这里单独找。
Finder paragraph(String text, {bool skipOffstage = true}) =>
    find.byWidgetPredicate(
      (widget) =>
          widget is SelectableText &&
          (widget.textSpan?.toPlainText() ?? widget.data) == text,
      description: '正文段落「$text」',
      skipOffstage: skipOffstage,
    );

Widget buildApp(
  LibraryService service,
  LibraryStore store,
  AppSettingsController settings,
) {
  return YueyuApp(
    libraryService: service,
    store: store,
    settingsController: settings,
  );
}

void main() {
  late Directory temp;
  late LibraryStore store;
  late LibraryService service;
  late AppSettingsController settings;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('yueyu_app_smoke_');
    store = LibraryStore(Directory('${temp.path}/data'));
    service = LibraryService(store: store);
    settings = AppSettingsController(file: File('${temp.path}/settings.json'));
    await settings.load();
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  testWidgets('空书架显示引导与导入按钮', (tester) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(buildApp(service, store, settings));
    });

    await pumpUntilFound(tester, find.text('书架还是空的'));

    expect(find.text('书架还是空的'), findsOneWidget);
    expect(find.text('导入书籍'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('导入 TXT 后书架出现书名，点开能读到正文', (tester) async {
    final input = File('${temp.path}/demo.txt');
    await tester.runAsync(() async {
      await input.writeAsString(
        'Hello from the smoke test.\nSecond paragraph.',
      );
      await service.importFile(input.path);
      await tester.pumpWidget(buildApp(service, store, settings));
    });

    await pumpUntilFound(tester, find.text('demo'));
    expect(find.text('demo'), findsOneWidget);
    expect(find.text('书架还是空的'), findsNothing);

    await tester.runAsync(() async {
      await tester.tap(find.text('demo'));
    });

    await pumpUntilFound(tester, paragraph('Hello from the smoke test.'));

    expect(paragraph('Hello from the smoke test.'), findsOneWidget);
    expect(paragraph('Second paragraph.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('双语对照：英文多出的一段标成未配对，后续段落不错位', (tester) async {
    final english = File('${temp.path}/notes-en.txt');
    final chinese = File('${temp.path}/notes-zh.txt');
    late Book englishBook;
    late Book chineseBook;
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      await english.writeAsString('''
Chapter 5 Field Notes
We counted 28 birds at the lake.
Afterward, the committee appended a very long and deliberately boring appendix listing every minor correction, footnote, and unresolved objection.
A second group arrived after lunch at 14:00.
''');
      await chinese.writeAsString('''
第五章 田野笔记
我们在湖边数到28只鸟。
第二组在14:00午饭后到达。
''');
      englishBook = await service.importFile(english.path);
      chineseBook = await service.importFile(chinese.path);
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

    await pumpUntilFound(tester, find.text('未配对'));
    expect(find.text('未配对'), findsWidgets);
    expect(
      paragraph('We counted 28 birds at the lake.', skipOffstage: false),
      findsOneWidget,
    );
    expect(paragraph('我们在湖边数到28只鸟。', skipOffstage: false), findsOneWidget);
    expect(
      paragraph(
        'A second group arrived after lunch at 14:00.',
        skipOffstage: false,
      ),
      findsOneWidget,
    );
    expect(
      paragraph('第二组在14:00午饭后到达。', skipOffstage: false),
      findsOneWidget,
    );
  });
}
