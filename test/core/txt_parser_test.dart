import 'dart:convert';
import 'dart:typed_data';

import 'package:chinese_codec/chinese_codec.dart' show gb18030;
import 'package:test/test.dart';
import 'package:yueyu/core/core.dart';

void main() {
  group('TxtParser', () {
    test('按章节标题切章，保留前言，段落 ID 每章重新开始', () {
      final document = TxtParser.parseText('''
前言
这是前言。

第一章 起点
第一段。
第二段。

Chapter 2 Return
The end.
''');
      expect(document.chapters.map((c) => c.title).toList(), [
        '前言',
        '第一章 起点',
        'Chapter 2 Return',
      ]);
      expect(document.chapters[1].paragraphs.map((p) => p.id).toList(), [
        'p0',
        'p1',
      ]);
      expect(document.chapters[1].paragraphs.map((p) => p.text).toList(), [
        '第一段。',
        '第二段。',
      ]);
      expect(document.chapters[1].paragraphs.first.language, 'zh');
      expect(document.chapters[1].paragraphs.first.index, 0);
      expect(document.chapters[2].paragraphs.single.text, 'The end.');
      expect(document.paragraphCount, 4);
    });

    test('没有标题时整本作为全文一章', () {
      final document = TxtParser.parseText('Hello\n\nWorld');
      expect(document.chapters, hasLength(1));
      expect(document.chapters.single.title, '全文');
      expect(document.chapters.single.paragraphs.map((p) => p.text), [
        'Hello',
        'World',
      ]);
    });

    test('标记标题与特殊标题', () {
      final document = TxtParser.parseText('# 序章\n开场\n## 第一节\n内容\n尾声\n最后');
      expect(document.chapters.map((c) => c.title).toList(), [
        '序章',
        '第一节',
        '尾声',
      ]);
    });

    test('GB18030 中文 TXT 可解析', () {
      final bytes = Uint8List.fromList(gb18030.encode('第一章 开始\n你好，世界。𠀀\n'));
      final document = BookParser.parseBytes(bytes, fileName: 'book.txt');
      expect(document.title, 'book');
      expect(document.chapters.single.title, '第一章 开始');
      expect(document.chapters.single.paragraphs.single.text, '你好，世界。𠀀');
    });

    test('超长段落按长度拆分且不丢字', () {
      final text = List.filled(4501, '甲').join();
      final document = TxtParser.parseText(text);
      final pieces = document.chapters.single.paragraphs;
      expect(pieces.length, 3);
      expect(pieces.every((p) => p.text.length <= 2000), isTrue);
      expect(pieces.map((p) => p.text).join().length, 4501);
    });

    test('UTF-8 BOM 文件不把 BOM 当正文', () {
      final bytes = Uint8List.fromList([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode('Hello'),
      ]);
      final document = BookParser.parseBytes(bytes, fileName: 'bom.txt');
      expect(document.chapters.single.paragraphs.single.text, 'Hello');
    });
  });

  group('BookParser 错误路径', () {
    test('不支持的扩展名', () {
      expect(
        () => BookParser.parseBytes(Uint8List(0), fileName: 'book.pdf'),
        throwsA(isA<BookParseException>()),
      );
    });

    test('损坏的 EPUB', () {
      expect(
        () => BookParser.parseBytes(
          Uint8List.fromList([1, 2, 3]),
          fileName: 'bad.epub',
        ),
        throwsA(isA<BookParseException>()),
      );
    });
  });

  test('BookDocument JSON 往返', () {
    final document = TxtParser.parseText('第一章 开始\n一段');
    final restored = BookDocument.fromJson(document.toJson());
    expect(restored.title, document.title);
    expect(restored.chapters.single.title, '第一章 开始');
    expect(restored.chapters.single.paragraphs.single.text, '一段');
  });
}
