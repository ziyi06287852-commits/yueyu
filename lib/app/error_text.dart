import 'dart:io';

import '../core/core.dart';

/// 把核心层异常变成可以说给用户听的一句话，不暴露堆栈或内部路径。
String describeError(Object error, {required String fallback}) {
  if (error is BookParseException) return error.message;
  if (error is StorageException) return error.message;
  if (error is FileSystemException) {
    return '读写文件失败，请检查存储空间后重试。';
  }
  return fallback;
}
