import 'dart:math' as math;

import '../../core/core.dart';

/// 一个段落的对照：原文与译文可以有一侧缺失。
///
/// 这是外壳阶段的临时配对：章节按顺序、段落按顺序 1:1 候选。真正的双语
/// 对齐算法接入后，应替换这里的生成方式，界面只依赖 [PairedParagraph]。
class PairedParagraph {
  const PairedParagraph({this.source, this.target});

  final String? source;
  final String? target;
}

/// 生成一章内要显示的对照段落列表。
List<PairedParagraph> pairChapterParagraphs(Chapter source, Chapter? target) {
  final sourceParagraphs = source.paragraphs;
  final targetParagraphs = target?.paragraphs ?? const <Paragraph>[];
  final count = math.max(sourceParagraphs.length, targetParagraphs.length);
  return [
    for (var index = 0; index < count; index++)
      PairedParagraph(
        source: index < sourceParagraphs.length
            ? sourceParagraphs[index].text
            : null,
        target: index < targetParagraphs.length
            ? targetParagraphs[index].text
            : null,
      ),
  ];
}
