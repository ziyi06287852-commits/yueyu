/// 用户可读的解析错误。界面可以直接展示 [message]。
class BookParseException implements Exception {
  BookParseException(this.message);

  final String message;

  @override
  String toString() => 'BookParseException: $message';
}
