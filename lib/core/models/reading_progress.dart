/// 阅读进度。章节和段落都用从 0 开始的下标；即使书籍内容更新，界面读取时
/// 也需要自行把下标夹到合法范围内。
class ReadingProgress {
  const ReadingProgress({
    required this.bookId,
    required this.chapterIndex,
    required this.paragraphIndex,
    required this.updatedAt,
    this.chapterScrollOffset = 0,
  });

  final String bookId;
  final int chapterIndex;
  final int paragraphIndex;
  final double chapterScrollOffset;
  final DateTime updatedAt;

  Map<String, Object?> toJson() => {
    'bookId': bookId,
    'chapterIndex': chapterIndex,
    'paragraphIndex': paragraphIndex,
    'chapterScrollOffset': chapterScrollOffset,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  factory ReadingProgress.fromJson(Map<String, dynamic> json) {
    return ReadingProgress(
      bookId: json['bookId'] as String? ?? '',
      chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
      paragraphIndex: (json['paragraphIndex'] as num?)?.toInt() ?? 0,
      chapterScrollOffset:
          (json['chapterScrollOffset'] as num?)?.toDouble() ?? 0,
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
