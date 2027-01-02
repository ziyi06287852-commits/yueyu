import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'parse_exception.dart';

/// 只读 ZIP 解析器，供 EPUB 使用。
///
/// 不依赖第三方包；支持 ZIP 的 stored（0）与 deflate（8）两种压缩方式。
/// 解压时按块检查内存上限（不先完整解压再拒绝），并校验条目大小与 CRC32。
class ZipReader {
  ZipReader(
    Uint8List bytes, {
    this.maxEntryBytes = 50 * 1024 * 1024,
    this.maxTotalBytes = 300 * 1024 * 1024,
    this.maxEntries = 20000,
  }) : _bytes = bytes {
    _readDirectory();
  }

  final Uint8List _bytes;
  final int maxEntryBytes;
  final int maxTotalBytes;
  final int maxEntries;
  final Map<String, ZipEntry> _entries = {};
  var _extractedBytes = 0;

  Iterable<ZipEntry> get entries => _entries.values;

  bool contains(String name) => _entries.containsKey(name);

  ZipEntry? entry(String name) => _entries[name];

  /// 读取一个条目；名字不存在时返回 null。结果按需读取、不在内部长期缓存。
  Uint8List? read(String name) {
    final entry = _entries[name];
    if (entry == null || entry.isDirectory) return null;

    if ((entry.flags & 0x0001) != 0) {
      throw BookParseException('EPUB 含有加密条目，无法读取：$name');
    }
    if (entry.uncompressedSize > maxEntryBytes) {
      throw BookParseException('EPUB 内文件过大：$name');
    }
    final remainingTotal = maxTotalBytes - _extractedBytes;
    if (remainingTotal <= 0 || entry.uncompressedSize > remainingTotal) {
      throw BookParseException('EPUB 解压后的总大小超过限制。');
    }
    // 声明大小不可信，但可作为上限；解压过程中会按这个上限逐块拒绝。
    final declaredLimit = entry.uncompressedSize > 0
        ? math.min(entry.uncompressedSize, maxEntryBytes)
        : maxEntryBytes;
    final limit = math.min(declaredLimit, remainingTotal);

    final dataStart =
        entry.localHeaderOffset +
        30 +
        _u16(entry.localHeaderOffset + 26) +
        _u16(entry.localHeaderOffset + 28);
    if (entry.localHeaderOffset < 0 ||
        _u32(entry.localHeaderOffset) != 0x04034b50 ||
        dataStart < 0 ||
        dataStart + entry.compressedSize > _bytes.length) {
      throw BookParseException('EPUB 压缩包结构损坏：$name');
    }
    final compressed = Uint8List.sublistView(
      _bytes,
      dataStart,
      dataStart + entry.compressedSize,
    );

    late Uint8List data;
    switch (entry.compressionMethod) {
      case 0:
        if (entry.compressedSize != entry.uncompressedSize) {
          throw BookParseException('EPUB 内文件大小不一致：$name');
        }
        data = compressed;
      case 8:
        final builder = BytesBuilder(copy: false);
        final output = _LimitedByteSink(
          builder,
          limit: limit,
          name: name,
          tooLargeMessage: entry.uncompressedSize > 0
              ? 'EPUB 内文件大小不一致：$name'
              : 'EPUB 内文件解压后过大：$name',
        );
        try {
          final input = ZLibDecoder(raw: true).startChunkedConversion(output);
          input.add(compressed);
          input.close();
          data = builder.takeBytes();
        } on BookParseException {
          rethrow;
        } on FormatException {
          throw BookParseException('EPUB 内无法解压：$name');
        }
      default:
        throw BookParseException(
          'EPUB 使用了不支持的压缩方式（${entry.compressionMethod}）：$name',
        );
    }

    if (data.length != entry.uncompressedSize) {
      throw BookParseException('EPUB 内文件大小不一致：$name');
    }
    if (_crc32(data) != entry.crc32) {
      throw BookParseException('EPUB 内文件校验失败：$name');
    }
    _extractedBytes += data.length;
    if (_extractedBytes > maxTotalBytes) {
      throw BookParseException('EPUB 解压后的总大小超过限制。');
    }
    return data;
  }

  void _readDirectory() {
    if (_bytes.length < 22) {
      throw BookParseException('这不是有效的 EPUB（压缩包过短）。');
    }

    var eocd = -1;
    final minOffset = _bytes.length - 22 - 0xFFFF;
    for (
      var i = _bytes.length - 22;
      i >= 0 && i >= (minOffset < 0 ? 0 : minOffset);
      i--
    ) {
      if (_u32(i) == 0x06054b50) {
        final commentLength = _u16(i + 20);
        if (i + 22 + commentLength == _bytes.length) {
          eocd = i;
          break;
        }
      }
    }
    if (eocd < 0) {
      throw BookParseException('这不是有效的 EPUB（找不到压缩包目录）。');
    }

    final entryCount = _u16(eocd + 10);
    if (entryCount > maxEntries) {
      throw BookParseException('EPUB 内文件条目过多，已拒绝读取。');
    }
    final directorySize = _u32(eocd + 12);
    final directoryOffset = _u32(eocd + 16);
    if (entryCount == 0xFFFF ||
        directorySize == 0xFFFFFFFF ||
        directoryOffset == 0xFFFFFFFF) {
      throw BookParseException('暂不支持 ZIP64 格式的 EPUB。');
    }
    if (directoryOffset < 0 ||
        directorySize < 0 ||
        directoryOffset + directorySize > _bytes.length) {
      throw BookParseException('EPUB 压缩包目录越界，文件可能已损坏。');
    }

    var cursor = directoryOffset;
    for (var index = 0; index < entryCount; index++) {
      if (cursor + 46 > _bytes.length || _u32(cursor) != 0x02014b50) {
        throw BookParseException('EPUB 压缩包目录损坏。');
      }
      final flags = _u16(cursor + 8);
      final method = _u16(cursor + 10);
      final checksum = _u32(cursor + 16);
      final compressedSize = _u32(cursor + 20);
      final uncompressedSize = _u32(cursor + 24);
      final nameLength = _u16(cursor + 28);
      final extraLength = _u16(cursor + 30);
      final commentLength = _u16(cursor + 32);
      final localHeaderOffset = _u32(cursor + 42);
      final nameStart = cursor + 46;
      final nameEnd = nameStart + nameLength;
      if (nameEnd > _bytes.length) {
        throw BookParseException('EPUB 压缩包文件名越界。');
      }
      if (compressedSize == 0xFFFFFFFF ||
          uncompressedSize == 0xFFFFFFFF ||
          localHeaderOffset == 0xFFFFFFFF) {
        throw BookParseException('暂不支持 ZIP64 格式的 EPUB。');
      }
      // ZIP 的位 11 表示 UTF-8 文件名；EPUB 规范要求条目名使用 UTF-8。
      // 对没有置位的旧压缩包也按 UTF-8 尽力解码。
      final name = utf8.decode(
        Uint8List.sublistView(_bytes, nameStart, nameEnd),
        allowMalformed: true,
      );
      final isDirectory = name.endsWith('/');
      final normalizedName = name.startsWith('/') ? name.substring(1) : name;
      if (normalizedName.isNotEmpty) {
        _entries[normalizedName] = ZipEntry(
          name: normalizedName,
          compressionMethod: method,
          flags: flags,
          crc32: checksum,
          compressedSize: compressedSize,
          uncompressedSize: uncompressedSize,
          localHeaderOffset: localHeaderOffset,
          isDirectory: isDirectory,
        );
      }
      cursor = nameEnd + extraLength + commentLength;
      if (cursor > _bytes.length) {
        throw BookParseException('EPUB 压缩包目录越界。');
      }
    }
  }

  int _u16(int offset) {
    if (offset < 0 || offset + 2 > _bytes.length) {
      throw BookParseException('EPUB 压缩包越界读取。');
    }
    return _bytes[offset] | (_bytes[offset + 1] << 8);
  }

  int _u32(int offset) {
    if (offset < 0 || offset + 4 > _bytes.length) {
      throw BookParseException('EPUB 压缩包越界读取。');
    }
    return _bytes[offset] |
        (_bytes[offset + 1] << 8) |
        (_bytes[offset + 2] << 16) |
        (_bytes[offset + 3] << 24);
  }
}

class ZipEntry {
  const ZipEntry({
    required this.name,
    required this.compressionMethod,
    required this.flags,
    required this.crc32,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
    required this.isDirectory,
  });

  final String name;
  final int compressionMethod;
  final int flags;
  final int crc32;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
  final bool isDirectory;
}

/// 流式解压的输出端：在把数据加入内存之前检查上限。
class _LimitedByteSink implements Sink<List<int>> {
  _LimitedByteSink(
    this._builder, {
    required this.limit,
    required this.name,
    required this.tooLargeMessage,
  });

  final BytesBuilder _builder;
  final int limit;
  final String name;
  final String tooLargeMessage;

  @override
  void add(List<int> chunk) {
    if (_builder.length + chunk.length > limit) {
      throw BookParseException(tooLargeMessage);
    }
    _builder.add(chunk);
  }

  @override
  void close() {}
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
