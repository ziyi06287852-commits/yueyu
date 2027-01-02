import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:yueyu/core/parsers/parse_exception.dart';
import 'package:yueyu/core/parsers/zip_reader.dart';

import 'support/epub_fixture.dart';

void main() {
  group('ZipReader 内存上限与完整性', () {
    test('伪造声明大小的 deflate 流在解压过程中被拒绝', () {
      final payload = List<int>.filled(5 * 1024 * 1024, 0x30);
      final zip = buildZip({'big.bin': payload}, deflate: true);
      final forged = _forgeDeclaredSize(zip, 1);

      expect(
        () => ZipReader(forged, maxEntryBytes: 1000).read('big.bin'),
        throwsA(
          isA<BookParseException>().having(
            (error) => error.message,
            'message',
            anyOf(contains('大小不一致'), contains('过大')),
          ),
        ),
      );
    });

    test('声明大小为 0 的炸弹也不能绕过上限', () {
      final payload = List<int>.filled(5 * 1024 * 1024, 0x30);
      final zip = buildZip({'big.bin': payload}, deflate: true);
      final forged = _forgeDeclaredSize(zip, 0);

      expect(
        () => ZipReader(
          forged,
          maxEntryBytes: 1000,
          maxTotalBytes: 5000,
        ).read('big.bin'),
        throwsA(
          isA<BookParseException>().having(
            (error) => error.message,
            'message',
            contains('过大'),
          ),
        ),
      );
    });

    test('恰好等于单条上限可以读取', () {
      final payload = List<int>.filled(1000, 0x41);
      final zip = buildZip({'ok.bin': payload}, deflate: true);
      final data = ZipReader(
        zip,
        maxEntryBytes: 1000,
        maxTotalBytes: 2000,
      ).read('ok.bin');
      expect(data, hasLength(1000));
      expect(data!.first, 0x41);
    });

    test('总上限跨条目生效', () {
      final zip = buildZip({
        'a.bin': List<int>.filled(600, 0x41),
        'b.bin': List<int>.filled(600, 0x42),
      });
      final reader = ZipReader(zip, maxEntryBytes: 1000, maxTotalBytes: 1000);
      expect(reader.read('a.bin'), hasLength(600));
      expect(() => reader.read('b.bin'), throwsA(isA<BookParseException>()));
    });

    test('条目数超过上限直接拒绝', () {
      final zip = buildZip({
        'a': [1],
        'b': [2],
        'c': [3],
      });
      expect(
        () => ZipReader(zip, maxEntries: 2),
        throwsA(isA<BookParseException>()),
      );
    });

    test('CRC 不匹配的 stored 条目被拒绝', () {
      final zip = buildZip({
        'hello.txt': utf8.encode('Hello world'),
      }, deflate: false);
      final index = _indexOfBytes(zip, utf8.encode('Hello world'));
      expect(index, greaterThan(0));
      final corrupt = Uint8List.fromList(zip);
      corrupt[index] = 0x58; // H -> X，CRC 仍指向旧内容
      expect(
        () => ZipReader(corrupt).read('hello.txt'),
        throwsA(
          isA<BookParseException>().having(
            (error) => error.message,
            'message',
            contains('校验失败'),
          ),
        ),
      );
    });

    test('加密标记的条目被拒绝', () {
      final zip = buildZip({'x.txt': utf8.encode('secret')});
      final corrupt = Uint8List.fromList(zip);
      final central = _indexOfBytes(corrupt, [0x50, 0x4b, 0x01, 0x02]);
      expect(central, greaterThan(0));
      ByteData.sublistView(corrupt)
          .setUint16(central + 8, 0x0801, Endian.little);
      expect(
        () => ZipReader(corrupt).read('x.txt'),
        throwsA(
          isA<BookParseException>().having(
            (error) => error.message,
            'message',
            contains('加密'),
          ),
        ),
      );
    });
  });
}

Uint8List _forgeDeclaredSize(Uint8List zip, int declared) {
  final copy = Uint8List.fromList(zip);
  final data = ByteData.sublistView(copy);
  data.setUint32(22, declared, Endian.little);
  final central = _indexOfBytes(copy, [0x50, 0x4b, 0x01, 0x02]);
  expect(central, greaterThan(0));
  data.setUint32(central + 24, declared, Endian.little);
  return copy;
}

int _indexOfBytes(List<int> haystack, List<int> needle) {
  if (needle.isEmpty) return 0;
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return i;
  }
  return -1;
}
