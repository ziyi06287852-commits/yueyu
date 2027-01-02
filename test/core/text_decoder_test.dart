import 'dart:convert';

import 'package:chinese_codec/chinese_codec.dart' show gb18030;
import 'package:test/test.dart';
import 'package:yueyu/core/parsers/parse_exception.dart';
import 'package:yueyu/core/parsers/text_utils.dart';

void main() {
  group('decodeTextBytes', () {
    test('UTF-8 与 BOM', () {
      final plain = utf8.encode('你好，world');
      expect(decodeTextBytes(plain), '你好，world');
      expect(decodeTextBytes([0xEF, 0xBB, 0xBF, ...plain]), '你好，world');
    });

    test('UTF-16 LE / BE 带 BOM', () {
      expect(decodeTextBytes([0xFF, 0xFE, 0x60, 0x4F, 0x7D, 0x59]), '你好');
      expect(decodeTextBytes([0xFE, 0xFF, 0x4F, 0x60, 0x59, 0x7D]), '你好');
    });

    test('中文 GB18030 回退解码（含四字节字符）', () {
      final bytes = gb18030.encode('第一章 中文测试，你好世界。𠀀');
      expect(decodeTextBytes(bytes), '第一章 中文测试，你好世界。𠀀');
      expect(decodeTextBytes([0x95, 0x32, 0x82, 0x36]), '𠀀');
      expect(
        () => decodeTextBytes([0x95, 0x32, 0x82]),
        throwsA(isA<BookParseException>()),
      );
    });

    test('无法解码的字节给出人话错误', () {
      expect(
        () => decodeTextBytes([0xFF, 0xFF, 0xFF]),
        throwsA(isA<BookParseException>()),
      );
    });
  });

  test('HTML 实体、图片占位与超长段落', () {
    final html =
        '<h1>A &amp; B</h1><p>Hello&nbsp;world</p>'
        '<p><img src="x.png"/></p>'
        '<p>${List.filled(4501, '长').join()}</p>';
    final paragraphs = htmlToParagraphs(html);
    expect(paragraphs.take(3), ['A & B', 'Hello world', '[图片]']);
    expect(paragraphs.skip(3).every((p) => p.length <= 2000), isTrue);
    expect(paragraphs.skip(3).join().length, 4501);
  });

  test('firstHtmlHeading 提取标题并解码实体', () {
    expect(firstHtmlHeading('<h2>第一章 &amp; 起航</h2>'), '第一章 & 起航');
    expect(firstHtmlHeading('<p>没有标题</p>'), isNull);
  });

  group('HTML 属性里的 > 不污染正文', () {
    test('段落属性含 >', () {
      expect(htmlToParagraphs('<p title="x > y">Hello</p><p>World</p>'), [
        'Hello',
        'World',
      ]);
    });

    test('图片属性含 >', () {
      expect(htmlToParagraphs('<p><img alt="a > b" src="x.png"/></p>'), [
        '[图片]',
      ]);
    });

    test('标题属性含 >，stripHtmlTags 同样安全', () {
      expect(
        firstHtmlHeading('<h1 title="A > B">Title &amp; More</h1>'),
        'Title & More',
      );
      expect(stripHtmlTags('<p title="a > b">x</p>'), 'x');
    });

    test('嵌套标签、br、注释与 CDATA', () {
      expect(
        htmlToParagraphs(
          '<p>Hello <span>world</span><br/>again</p>'
          '<!-- <p>hide me</p> -->'
          '<p><![CDATA[a < b & c]]></p>',
        ),
        ['Hello world', 'again', 'a < b & c'],
      );
    });

    test('正文里的裸 < 保留为文字', () {
      expect(htmlToParagraphs('<p>a < b and c > d</p>'), ['a < b and c > d']);
    });
  });

  group('splitLongParagraph 断点质量', () {
    test('优先在窗口后半段的句末标点后断开', () {
      final text =
          List.filled(1900, 'A').join() + '.' + List.filled(500, 'B').join();
      final pieces = splitLongParagraph(text);
      expect(pieces.map((piece) => piece.length).toList(), [1901, 500]);
      expect(pieces.first.endsWith('.'), isTrue);
      expect(pieces.join(), text);
    });

    test('窗口前半段的句号不采用，退化为硬切', () {
      final text =
          List.filled(100, 'A').join() + '.' + List.filled(1900, 'B').join();
      final pieces = splitLongParagraph(text);
      expect(pieces.map((piece) => piece.length).toList(), [2000, 1]);
      expect(pieces.join(), text);
    });

    test('句末标点后的右引号一并带走', () {
      final text =
          List.filled(1899, 'A').join() + '。”' + List.filled(300, 'B').join();
      final pieces = splitLongParagraph(text);
      expect(pieces.first.endsWith('。”'), isTrue);
      expect(pieces.join(), text);
    });

    test('不把 emoji 的 UTF-16 代理对切开', () {
      final text = 'A' + List.filled(1500, '😀').join();
      final pieces = splitLongParagraph(text);
      expect(pieces.join(), text);
      for (final piece in pieces) {
        final first = piece.codeUnitAt(0);
        final last = piece.codeUnitAt(piece.length - 1);
        expect(first >= 0xDC00 && first <= 0xDFFF, isFalse);
        expect(last >= 0xD800 && last <= 0xDBFF, isFalse);
      }
      expect(pieces.every((piece) => piece.length <= 2000), isTrue);
    });
  });
}
