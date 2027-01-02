import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 1×1 像素的合法 PNG，仅用于测试图片提取与渲染。
final Uint8List kTestPngBytes = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  ),
);

/// 按给定章节与资源组装一本最小 EPUB，供图片解析测试使用。
Uint8List buildCustomEpub({
  required Map<String, String> chapters,
  Map<String, List<int>> resources = const {},
  List<String>? spineIds,
  bool deflate = true,
  String? title = 'Image Fixture',
  String language = 'en',
}) {
  final ids = spineIds ?? chapters.keys.toList();
  final manifest = StringBuffer();
  for (final id in chapters.keys) {
    manifest.write(
      '<item id="$id" href="text/$id.xhtml" media-type="application/xhtml+xml"/>',
    );
  }
  for (final name in resources.keys) {
    manifest.write(
      '<item id="res_${name.hashCode.abs()}" href="$name" media-type="image/png"/>',
    );
  }
  final spine = StringBuffer();
  for (final id in ids) {
    spine.write('<itemref idref="$id"/>');
  }
  final opf =
      '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    ${title == null || title.isEmpty ? '' : '<dc:title>$title</dc:title>'}
    <dc:language>$language</dc:language>
  </metadata>
  <manifest>$manifest</manifest>
  <spine>$spine</spine>
</package>
''';
  final files = <String, List<int>>{
    'mimetype': utf8.encode('application/epub+zip'),
    'META-INF/container.xml': utf8.encode('''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
'''),
    'OEBPS/content.opf': utf8.encode(opf),
    for (final entry in chapters.entries)
      'OEBPS/text/${entry.key}.xhtml': utf8.encode(entry.value),
    for (final entry in resources.entries) 'OEBPS/${entry.key}': entry.value,
  };
  return buildZip(files, deflate: deflate);
}

/// 测试用的最小 EPUB 生成器。所有内容都是自写的占位文本，不涉及版权书籍。
Uint8List buildTestEpub({
  bool drm = false,
  bool deflate = true,
  bool includeSecondChapter = true,
  String title = 'Fixture Book &amp; More',
}) {
  final manifest = StringBuffer()
    ..write(
      '<item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>',
    )
    ..write(
      '<item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>',
    )
    ..write(
      '<item id="skip" href="text/skip.xhtml" media-type="application/xhtml+xml"/>',
    )
    ..write('<item id="css" href="style.css" media-type="text/css"/>');
  final spine = StringBuffer()
    ..write('<itemref idref="ch1"/>')
    ..write('<itemref idref="ch2"/>')
    ..write('<itemref idref="skip" linear="no"/>');
  final opf =
      '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>$title</dc:title>
    <dc:creator>Jane Doe</dc:creator>
    <dc:language>en</dc:language>
  </metadata>
  <manifest>$manifest</manifest>
  <spine>$spine</spine>
</package>
''';

  final ch1 = '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>Chapter One</title><style>p { color: red; }</style></head>
<body>
  <h1>第一章 起航</h1>
  <p>Hello <em>world</em> &amp; friends.</p>
  <p>Second&nbsp;paragraph &#x4E2D;&#25991;.</p>
  <p><img src="picture.png" alt="a picture"/></p>
  <script>var secret = "NOT A PARAGRAPH";</script>
</body>
</html>
''';
  final ch2 = '''
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter Two</title></head>
<body><h1>Chapter Two</h1><p>The end.</p><div><p>Extra line.</p></div></body></html>
''';
  final skip =
      '<html><body><p>This linear=no page must be skipped.</p></body></html>';

  final files = <String, List<int>>{
    'mimetype': utf8.encode('application/epub+zip'),
    'META-INF/container.xml': utf8.encode('''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
'''),
    'OEBPS/content.opf': utf8.encode(opf),
    'OEBPS/text/ch1.xhtml': utf8.encode(ch1),
    'OEBPS/text/ch2.xhtml': utf8.encode(ch2),
    'OEBPS/text/skip.xhtml': utf8.encode(skip),
    'OEBPS/style.css': utf8.encode('p { color: red; }'),
  };
  if (!includeSecondChapter) {
    files['OEBPS/content.opf'] = utf8.encode(
      opf
          .replaceFirst('<itemref idref="ch2"/>', '')
          .replaceFirst('<itemref idref="skip" linear="no"/>', ''),
    );
  }
  if (drm) {
    files['META-INF/encryption.xml'] = utf8.encode('''
<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <EncryptedData MediaType="application/xhtml+xml"/>
</encryption>
''');
  }
  return buildZip(files, deflate: deflate);
}

/// 写一个测试用 ZIP。支持 stored 与 deflate，文件名按 UTF-8 标记。
Uint8List buildZip(Map<String, List<int>> files, {bool deflate = true}) {
  final localParts = <List<int>>[];
  final centralParts = <List<int>>[];
  var offset = 0;
  final names = files.keys.toList()..sort();

  for (final name in names) {
    final data = files[name]!;
    final nameBytes = utf8.encode(name);
    final method = deflate ? 8 : 0;
    final compressed = deflate
        ? Uint8List.fromList(ZLibEncoder(raw: true).convert(data))
        : Uint8List.fromList(data);
    final checksum = _crc32(data);

    final local = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 0x0800, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint16(10, 0, Endian.little)
      ..setUint16(12, 0, Endian.little)
      ..setUint32(14, checksum, Endian.little)
      ..setUint32(18, compressed.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    localParts
      ..add(local.buffer.asUint8List())
      ..add(nameBytes)
      ..add(compressed);

    final central = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 0x031E, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, 0x0800, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint16(12, 0, Endian.little)
      ..setUint16(14, 0, Endian.little)
      ..setUint32(16, checksum, Endian.little)
      ..setUint32(20, compressed.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint16(34, 0, Endian.little)
      ..setUint16(36, 0, Endian.little)
      ..setUint32(38, 0, Endian.little)
      ..setUint32(42, offset, Endian.little);
    centralParts
      ..add(central.buffer.asUint8List())
      ..add(nameBytes);

    offset += 30 + nameBytes.length + compressed.length;
  }

  final centralDirectory = _join(centralParts);
  final eocd = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(4, 0, Endian.little)
    ..setUint16(6, 0, Endian.little)
    ..setUint16(8, names.length, Endian.little)
    ..setUint16(10, names.length, Endian.little)
    ..setUint32(12, centralDirectory.length, Endian.little)
    ..setUint32(16, offset, Endian.little)
    ..setUint16(20, 0, Endian.little);

  return _join([...localParts, centralDirectory, eocd.buffer.asUint8List()]);
}

Uint8List _join(List<List<int>> parts) {
  final builder = BytesBuilder(copy: false);
  for (final part in parts) {
    builder.add(part);
  }
  return builder.takeBytes();
}

int _crc32(List<int> data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      if ((crc & 1) != 0) {
        crc = (crc >> 1) ^ 0xedb88320;
      } else {
        crc >>= 1;
      }
    }
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}
