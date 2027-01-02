// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/material.dart'
    show CircularProgressIndicator, SelectableText, Widget;
import 'package:flutter_test/flutter_test.dart';
import 'package:yueyu/app/app.dart';
import 'package:yueyu/app/app_settings.dart';
import 'package:yueyu/core/core.dart';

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
Finder paragraph(String text) => find.byWidgetPredicate(
  (widget) =>
      widget is SelectableText &&
      (widget.textSpan?.toPlainText() ?? widget.data) == text,
  description: '正文段落「$text」',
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
}
