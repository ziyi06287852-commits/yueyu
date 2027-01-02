import 'dart:io';
import 'dart:typed_data';

import '../models/document.dart';
import 'epub_parser.dart';
import 'parse_exception.dart';
import 'txt_parser.dart';

/// 统一入口：按扩展名把本地文件解析成 [BookDocument]。
class BookParser {
  const BookParser._();

  static Future<BookDocument> parseFile(File file, {String? title}) async {
    final bytes = await file.readAsBytes();
    return parseBytes(bytes, fileName: _baseName(file.path), title: title);
  }

  static BookDocument parseBytes(
    Uint8List bytes, {
    required String fileName,
    String? title,
  }) {
    final lowerName = fileName.toLowerCase();
    final fallbackTitle = title ?? titleFromFileName(fileName);
    if (lowerName.endsWith('.epub')) {
      return EpubParser.parseBytes(bytes, title: title, fileName: fileName);
    }
    if (lowerName.endsWith('.txt')) {
      return TxtParser.parseBytes(bytes, title: fallbackTitle);
    }
    throw BookParseException('暂不支持这种文件格式，目前可导入 EPUB 和 TXT。');
  }

  static String? titleFromFileName(String fileName) {
    var name = _baseName(fileName);
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    final title = name.trim();
    return title.isEmpty ? null : title;
  }

  static String _baseName(String path) {
    return path.replaceAll('\\', '/').split('/').last;
  }
}
