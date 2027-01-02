import 'package:test/test.dart';
import 'package:yueyu/core/core.dart';

import 'support/epub_fixture.dart';

void main() {
  group('EpubParser', () {
    test('按 spine 读取章节、跳过 linear=no、提取元数据', () {
      final document = EpubParser.parseBytes(
        buildTestEpub(),
        fileName: 'fallback.epub',
      );
      expect(document.title, 'Fixture Book & More');
      expect(document.author, 'Jane Doe');
      expect(document.language, 'en');
      expect(document.sourceFormat, SourceFormat.epub);
      expect(document.chapters.map((c) => c.title).toList(), [
        '第一章 起航',
        'Chapter Two',
      ]);
      expect(document.chapters.first.paragraphs.map((p) => p.text).toList(), [
        'Hello world & friends.',
        'Second paragraph 中文.',
        '[图片]',
      ]);
      expect(document.chapters[1].paragraphs.map((p) => p.text).toList(), [
        'The end.',
        'Extra line.',
      ]);
      // linear="no" 的 skip.xhtml 不能被读进来。
      expect(
        document.chapters.expand((c) => c.paragraphs).map((p) => p.text),
        isNot(contains('This linear=no page must be skipped.')),
      );
    });

    test('stored（不压缩）EPUB 同样可读', () {
      final document = BookParser.parseBytes(
        buildTestEpub(deflate: false),
        fileName: 'stored.epub',
      );
      expect(
        document.chapters.first.paragraphs.first.text,
        'Hello world & friends.',
      );
    });

    test('书名参数覆盖 OPF 元数据', () {
      final document = EpubParser.parseBytes(
        buildTestEpub(),
        fileName: 'fallback.epub',
        title: '我改的书名',
      );
      expect(document.title, '我改的书名');
    });

    test('检测加密的 XHTML 并给出 DRM 提示', () {
      expect(
        () => EpubParser.parseBytes(buildTestEpub(drm: true)),
        throwsA(
          isA<BookParseException>().having(
            (error) => error.message,
            'message',
            contains('DRM'),
          ),
        ),
      );
    });

    test('损坏的压缩包给出 BookParseException', () {
      final broken = buildTestEpub().sublist(0, 120);
      expect(
        () => EpubParser.parseBytes(broken),
        throwsA(isA<BookParseException>()),
      );
    });
  });
}
