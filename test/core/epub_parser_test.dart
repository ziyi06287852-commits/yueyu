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

    test('按正文顺序保留 img 与 svg image，并解析相对路径', () {
      final document = EpubParser.parseBytes(
        buildCustomEpub(
          chapters: {
            'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:xlink="http://www.w3.org/1999/xlink">
<body>
  <h1>插图章</h1>
  <p>前文</p>
  <p><img src="../images/pic%20one.png?x=1#frag" alt="封面图"/></p>
  <p>后文</p>
  <div>
    <svg xmlns="http://www.w3.org/2000/svg">
      <image xlink:href="../images/plate.png" alt="插页"/>
    </svg>
  </div>
</body>
</html>
''',
          },
          resources: {
            'images/pic one.png': kTestPngBytes,
            'images/plate.png': kTestPngBytes,
          },
        ),
      );
      final paragraphs = document.chapters.single.paragraphs;
      expect(paragraphs.map((p) => p.text).toList(), [
        '前文',
        '[图片]',
        '后文',
        '[图片]',
      ]);
      expect(paragraphs[1].image?.href, 'OEBPS/images/pic one.png');
      expect(paragraphs[1].image?.alt, '封面图');
      expect(paragraphs[3].image?.href, 'OEBPS/images/plate.png');
      expect(paragraphs[3].isImage, isTrue);

      final images = EpubParser.extractImages(
        buildCustomEpub(
          chapters: {
            'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:xlink="http://www.w3.org/1999/xlink">
<body>
  <h1>插图章</h1>
  <p>前文</p>
  <p><img src="../images/pic%20one.png?x=1#frag" alt="封面图"/></p>
  <p>后文</p>
  <div>
    <svg xmlns="http://www.w3.org/2000/svg">
      <image xlink:href="../images/plate.png" alt="插页"/>
    </svg>
  </div>
</body>
</html>
''',
          },
          resources: {
            'images/pic one.png': kTestPngBytes,
            'images/plate.png': kTestPngBytes,
          },
        ),
        document,
      );
      expect(
        images.keys,
        containsAll(['OEBPS/images/pic one.png', 'OEBPS/images/plate.png']),
      );
      expect(images['OEBPS/images/pic one.png'], kTestPngBytes);
    });

    test('纯图片章节不会因为没有文字被丢弃', () {
      final document = EpubParser.parseBytes(
        buildCustomEpub(
          chapters: {
            'cover': '''
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:xlink="http://www.w3.org/1999/xlink">
<head><title>封面</title></head>
<body>
  <svg xmlns="http://www.w3.org/2000/svg" width="100%" height="100%">
    <image href="../images/cover.png"/>
  </svg>
</body>
</html>
''',
            'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>正文</h1><p>Hello.</p></body></html>
''',
          },
          resources: {'images/cover.png': kTestPngBytes},
        ),
      );
      expect(document.chapters, hasLength(2));
      expect(document.chapters.first.paragraphs, hasLength(1));
      expect(document.chapters.first.paragraphs.single.text, '[图片]');
      expect(
        document.chapters.first.paragraphs.single.image?.href,
        'OEBPS/images/cover.png',
      );
    });

    test('缺失或超限图片优雅降级，不导致整本书失败', () {
      final bytes = buildCustomEpub(
        chapters: {
          'ch1': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>缺图</h1>
  <p>Still readable.</p>
  <p><img src="missing.png" alt="gone"/></p>
  <p><img src="../images/huge.png" alt="huge"/></p>
</body>
</html>
''',
        },
        resources: {'images/huge.png': List<int>.filled(64, 1)},
      );
      final document = EpubParser.parseBytes(bytes);
      expect(document.chapters.single.paragraphs.map((p) => p.text), [
        'Still readable.',
        '[图片]',
        '[图片]',
      ]);
      expect(
        document.chapters.single.paragraphs[1].image?.href,
        'OEBPS/text/missing.png',
      );

      final images = EpubParser.extractImages(
        bytes,
        document,
        maxImageBytes: 16,
      );
      expect(images.containsKey('OEBPS/text/missing.png'), isFalse);
      expect(images.containsKey('OEBPS/images/huge.png'), isFalse);
    });
  });
}
