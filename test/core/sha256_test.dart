import 'dart:convert';

import 'package:test/test.dart';
import 'package:yueyu/core/core.dart';

void main() {
  test('SHA-256 标准测试向量', () {
    expect(
      sha256Hex(const []),
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
    expect(
      sha256Hex(utf8.encode('abc')),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    expect(
      sha256Hex(
        utf8.encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
      ),
      '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
    );
  });

  test('detectLanguage 粗略标注中英文', () {
    expect(detectLanguage('Hello world, this is English.'), 'en');
    expect(detectLanguage('这是中文段落，标点不算主要比例。'), 'zh');
    expect(detectLanguage('12345 !!!'), 'other');
    expect(detectLanguage(''), 'other');
  });
}
