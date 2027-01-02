import 'document.dart';

enum BookSourceType { single, bilingualFile, pair }

BookSourceType bookSourceTypeFromString(String value) {
  return BookSourceType.values.firstWhere(
    (type) => type.name == value,
    orElse: () => BookSourceType.single,
  );
}

/// 书架上的一本书。只保存元数据和本地相对路径，书的内容留在设备上。
class Book {
  const Book({
    required this.id,
    required this.title,
    required this.format,
    required this.contentFile,
    required this.chapterCount,
    required this.paragraphCount,
    required this.addedAt,
    this.author,
    this.language,
    this.contentHash,
    this.sourceType = BookSourceType.single,
    this.coverFile,
    this.lastOpenedAt,
  });

  final String id;
  final String title;
  final String? author;
  final String? language;
  final SourceFormat format;
  final BookSourceType sourceType;

  /// 原书字节的 SHA-256，用于重复导入提示与以后备份合并。
  final String? contentHash;

  /// 相对于书架数据根目录的路径，例如 `books/xxx.epub`。
  final String contentFile;

  /// 相对于书架数据根目录的封面路径；没有封面时为 null。
  final String? coverFile;
  final int chapterCount;
  final int paragraphCount;
  final DateTime addedAt;
  final DateTime? lastOpenedAt;

  Book copyWith({
    String? title,
    String? author,
    String? language,
    int? chapterCount,
    int? paragraphCount,
    String? coverFile,
    DateTime? lastOpenedAt,
  }) {
    return Book(
      id: id,
      title: title ?? this.title,
      author: author ?? this.author,
      language: language ?? this.language,
      format: format,
      sourceType: sourceType,
      contentHash: contentHash,
      contentFile: contentFile,
      coverFile: coverFile ?? this.coverFile,
      chapterCount: chapterCount ?? this.chapterCount,
      paragraphCount: paragraphCount ?? this.paragraphCount,
      addedAt: addedAt,
      lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'author': author,
    'language': language,
    'format': format.name,
    'sourceType': sourceType.name,
    'contentHash': contentHash,
    'contentFile': contentFile,
    'coverFile': coverFile,
    'chapterCount': chapterCount,
    'paragraphCount': paragraphCount,
    'addedAt': addedAt.toUtc().toIso8601String(),
    'lastOpenedAt': lastOpenedAt?.toUtc().toIso8601String(),
  };

  factory Book.fromJson(Map<String, dynamic> json) {
    return Book(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '未命名',
      author: json['author'] as String?,
      language: json['language'] as String?,
      format: sourceFormatFromString(json['format'] as String? ?? ''),
      sourceType: bookSourceTypeFromString(json['sourceType'] as String? ?? ''),
      contentHash: json['contentHash'] as String?,
      contentFile: json['contentFile'] as String? ?? '',
      coverFile: json['coverFile'] as String?,
      chapterCount: (json['chapterCount'] as num?)?.toInt() ?? 0,
      paragraphCount: (json['paragraphCount'] as num?)?.toInt() ?? 0,
      addedAt:
          DateTime.tryParse(json['addedAt'] as String? ?? '')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lastOpenedAt: DateTime.tryParse(json['lastOpenedAt'] as String? ?? '')
          ?.toLocal(),
    );
  }
}
