/// 阅读器内部使用的书籍文档模型。
///
/// 解析器（TXT / EPUB）只负责把文件变成 [BookDocument]，界面与双语对齐
/// 都只依赖这里的类型，因此以后更换界面框架时不需要改解析代码。

enum SourceFormat { txt, epub }

SourceFormat sourceFormatFromString(String value) {
  return SourceFormat.values.firstWhere(
    (format) => format.name == value,
    orElse: () => SourceFormat.txt,
  );
}

/// EPUB 正文中的一张图片。`text` 仍保持 `'[图片]'`，方便旧逻辑与测试兼容。
class ParagraphImage {
  const ParagraphImage({this.href, this.alt});

  /// 规范化后的 EPUB 压缩包内路径；无法解析（外链、空 src 等）时为 null。
  final String? href;

  /// `alt` 替代文本；没有则为 null。
  final String? alt;

  Map<String, Object?> toJson() => {'href': href, 'alt': alt};

  factory ParagraphImage.fromJson(Map<String, dynamic> json) {
    return ParagraphImage(
      href: json['href'] as String?,
      alt: json['alt'] as String?,
    );
  }
}

class Paragraph {
  const Paragraph({
    required this.id,
    required this.text,
    this.language,
    this.index,
    this.image,
  });

  final String id;
  final String text;

  /// 语言标签：`en` / `zh` / `other`，由解析器按字符比例标注。
  final String? language;

  /// 段落在章节内的下标；解析器会填写，手工构造时可以为 null。
  final int? index;

  /// 非空表示这一段是图片占位，阅读页应按 [ParagraphImage.href] 显示图片。
  final ParagraphImage? image;

  bool get isImage => image != null;

  bool get isEmpty => text.trim().isEmpty;

  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'language': language,
    'index': index,
    if (image != null) 'image': image!.toJson(),
  };

  factory Paragraph.fromJson(Map<String, dynamic> json) {
    final rawImage = json['image'];
    return Paragraph(
      id: json['id'] as String? ?? '',
      text: json['text'] as String? ?? '',
      language: json['language'] as String?,
      index: (json['index'] as num?)?.toInt(),
      image: rawImage is Map
          ? ParagraphImage.fromJson(Map<String, dynamic>.from(rawImage))
          : null,
    );
  }
}

class Chapter {
  const Chapter({
    required this.id,
    required this.title,
    required this.paragraphs,
  });

  final String id;
  final String title;
  final List<Paragraph> paragraphs;

  /// 段落纯文本。对齐算法使用这个视图，不修改原始段落。
  List<String> get paragraphTexts {
    return [for (final paragraph in paragraphs) paragraph.text];
  }

  int get characterCount {
    var total = 0;
    for (final paragraph in paragraphs) {
      total += paragraph.text.length;
    }
    return total;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'paragraphs': [for (final paragraph in paragraphs) paragraph.toJson()],
  };

  factory Chapter.fromJson(Map<String, dynamic> json) {
    final rawParagraphs = json['paragraphs'] as List<dynamic>? ?? const [];
    return Chapter(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      paragraphs: [
        for (final raw in rawParagraphs)
          Paragraph.fromJson(Map<String, dynamic>.from(raw as Map)),
      ],
    );
  }
}

class BookDocument {
  const BookDocument({
    required this.title,
    required this.chapters,
    this.author,
    this.language,
    this.sourceFormat = SourceFormat.txt,
  });

  final String title;
  final String? author;
  final String? language;
  final List<Chapter> chapters;
  final SourceFormat sourceFormat;

  int get paragraphCount {
    var total = 0;
    for (final chapter in chapters) {
      total += chapter.paragraphs.length;
    }
    return total;
  }

  int get characterCount {
    var total = 0;
    for (final chapter in chapters) {
      total += chapter.characterCount;
    }
    return total;
  }

  bool get isEmpty => paragraphCount == 0;

  Map<String, Object?> toJson() => {
    'title': title,
    'author': author,
    'language': language,
    'sourceFormat': sourceFormat.name,
    'chapters': [for (final chapter in chapters) chapter.toJson()],
  };

  factory BookDocument.fromJson(Map<String, dynamic> json) {
    final rawChapters = json['chapters'] as List<dynamic>? ?? const [];
    return BookDocument(
      title: json['title'] as String? ?? '',
      author: json['author'] as String?,
      language: json['language'] as String?,
      sourceFormat: sourceFormatFromString(
        json['sourceFormat'] as String? ?? '',
      ),
      chapters: [
        for (final raw in rawChapters)
          Chapter.fromJson(Map<String, dynamic>.from(raw as Map)),
      ],
    );
  }
}
