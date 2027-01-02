import 'package:test/test.dart';
import 'package:yueyu/core/alignment/alignment.dart';

void main() {
  test('fold 处理换行、全角 ASCII、ASCII 大小写与空白', () {
    expect(foldText('ＡＢＣ\r\nＤ'), 'abc d');
    expect(foldText('Hello\u3000World'), 'hello world');
    expect(foldText('  Keep   Spaces  '), 'keep spaces');
  });

  test('长度单位、数字、拉丁词、句末与风格特征', () {
    final features = extractParagraphFeatures(
      'At 03:00 the station lost power, and GitHub showed no new alert.',
    );
    expect(features.units, 13);
    expect(features.numList, ['3', '0']);
    expect(features.latinSet.contains('github'), isTrue);
    expect(features.latinSet.contains('at'), isTrue);
    expect(features.sentenceUnits, 1);
    expect(features.hasQuote, isFalse);
    expect(features.hasQuestion, isFalse);

    expect(extractNumList(foldText('03.140 and 3.0 and 00')), [
      '3.14',
      '3',
      '0',
    ]);
    expect(countLengthUnits(foldText('港口2024')), 3);
    expect(lengthRatio100(12, 17), 88);
    expect(parseChineseNumeral('十二'), 12);
    expect(parseChineseNumeral('二十'), 20);
    expect(parseChineseNumeral('二百零三'), 203);
    expect(parseChineseNumeral('两千'), 2000);
    expect(parseRomanNumeral('iv'), 4);
    expect(parseRomanNumeral('iiii'), isNull);
    expect(parseRomanNumeral('iiv'), isNull);
  });

  test('标题序号：英文 Chapter 与中文第十二章', () {
    final english = extractTitleFeatures('Chapter 12: The Long Night');
    expect(english.ordinal, 12);
    expect(english.kind, 'chapter');
    final chinese = extractTitleFeatures('第十二章 漫漫长夜');
    expect(chinese.ordinal, 12);
    expect(chinese.kind, 'chapter');
  });
}
