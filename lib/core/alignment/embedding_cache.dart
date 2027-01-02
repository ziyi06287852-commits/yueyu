import 'dart:convert';
import 'dart:io';

import '../utils/sha256.dart';
import 'text_features.dart';

/// 本地磁盘上的 Embedding 缓存。键为 `(model, sha256(normalizedText))`。
class EmbeddingCache {
  EmbeddingCache(this.directory);

  final Directory directory;

  Future<List<double>?> read({
    required String model,
    required String text,
  }) async {
    final file = _fileFor(model, text);
    try {
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      final raw = decoded['embedding'];
      if (raw is! List) return null;
      return [
        for (final value in raw)
          if (value is num) value.toDouble(),
      ];
    } catch (_) {
      return null;
    }
  }

  Future<void> write({
    required String model,
    required String text,
    required List<double> embedding,
  }) async {
    await directory.create(recursive: true);
    final file = _fileFor(model, text);
    final payload = jsonEncode({
      'model': model,
      'textHash': cacheKey(model: model, text: text),
      'embedding': embedding,
    });
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(payload, flush: true);
    try {
      await temp.rename(file.path);
    } on FileSystemException {
      if (await file.exists()) await file.delete();
      await temp.rename(file.path);
    }
  }

  String cacheKey({required String model, required String text}) {
    return sha256Hex(utf8.encode('$model\n${normalizeEmbeddingText(text)}'));
  }

  File _fileFor(String model, String text) {
    final key = cacheKey(model: model, text: text);
    return File('${directory.path}${Platform.pathSeparator}$key.json');
  }
}

String normalizeEmbeddingText(String text) {
  return foldText(text);
}
