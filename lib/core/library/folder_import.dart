import 'dart:io';

import '../parsers/parse_exception.dart';
import '../storage/library_store.dart';
import '../utils/sha256.dart';
import 'library_service.dart';

/// 规格 4.2：超过 50 MB 的书要先确认再导入。
const int kLargeBookBytes = 50 * 1024 * 1024;

/// 判断文件名是否为可导入的 TXT / EPUB（扩展名大小写不敏感）。
bool isSupportedBookFileName(String fileName) {
  final lower = fileName.toLowerCase();
  return lower.endsWith('.txt') || lower.endsWith('.epub');
}

/// 扫描到的一本候选书。桌面有 [localPath]；Android SAF 有 [androidUri]。
class ScannedBookFile {
  const ScannedBookFile({
    required this.displayName,
    required this.relativePath,
    required this.sizeBytes,
    this.localPath,
    this.androidUri,
  });

  final String displayName;
  final String relativePath;
  final int sizeBytes;
  final String? localPath;
  final String? androidUri;

  bool isLargerThan(int threshold) => sizeBytes > threshold;
}

/// 批量导入进度，供界面显示「正在导入 2/5」。
class BatchImportProgress {
  const BatchImportProgress({
    required this.phase,
    required this.current,
    required this.total,
    this.fileName,
  });

  /// `scanning` 或 `importing`。
  final String phase;
  final int current;
  final int total;
  final String? fileName;

  String get label {
    if (phase == 'scanning') {
      return total <= 0 ? '正在扫描文件夹…' : '正在扫描… 已找到 $current 本';
    }
    if (total <= 0) return '正在导入…';
    final name = fileName == null || fileName!.isEmpty ? '' : '：$fileName';
    return '正在导入 $current/$total$name';
  }
}

/// 单本失败或跳过时的简要说明。
class BatchImportIssue {
  const BatchImportIssue({required this.fileName, required this.reason});

  final String fileName;
  final String reason;
}

/// 批量导入结束后的汇总。
class BatchImportSummary {
  const BatchImportSummary({
    required this.importedCount,
    required this.skippedDuplicateCount,
    required this.skippedLargeCount,
    required this.failedCount,
    this.importedTitles = const [],
    this.issues = const [],
  });

  final int importedCount;
  final int skippedDuplicateCount;
  final int skippedLargeCount;
  final int failedCount;
  final List<String> importedTitles;
  final List<BatchImportIssue> issues;

  int get skippedOrFailedCount => skippedLargeCount + failedCount;

  /// 简体中文完成摘要，给对话框直接展示。
  String toChineseSummary() {
    final buffer = StringBuffer()
      ..writeln('扫描完成')
      ..writeln('已导入 $importedCount 本')
      ..writeln('跳过重复 $skippedDuplicateCount 本')
      ..write('跳过过大或失败 $skippedOrFailedCount 本');
    if (issues.isNotEmpty) {
      buffer.writeln();
      for (final issue in issues) {
        buffer
          ..writeln()
          ..write('· ${issue.fileName}：${issue.reason}');
      }
    }
    return buffer.toString();
  }
}

/// 递归列出目录中的 `.txt` / `.epub`（扩展名大小写不敏感）。
///
/// 不跟随符号链接，避免扫到目录外或绕圈。结果按相对路径排序，便于复现。
Future<List<ScannedBookFile>> scanLocalBookFiles(Directory root) async {
  if (!await root.exists()) {
    throw const FileSystemException('所选文件夹不存在或无法访问。');
  }
  final files = <ScannedBookFile>[];
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final displayName = _baseName(entity.path);
    if (!isSupportedBookFileName(displayName)) continue;
    final size = await entity.length();
    files.add(
      ScannedBookFile(
        displayName: displayName,
        relativePath: _relativePath(root.path, entity.path),
        sizeBytes: size,
        localPath: entity.path,
      ),
    );
  }
  files.sort((a, b) => a.relativePath.compareTo(b.relativePath));
  return files;
}

typedef ConfirmLargeFile = Future<bool> Function(ScannedBookFile file);
typedef MaterializeBookFile = Future<String> Function(ScannedBookFile file);
typedef ReleaseBookFile = Future<void> Function(
  ScannedBookFile file,
  String path,
);
typedef BatchProgressCallback = void Function(BatchImportProgress progress);

/// 把扫描结果逐本导入书架：先查大小，再算内容哈希去重。
class FolderImportService {
  FolderImportService({
    required this.library,
    this.largeFileBytes = kLargeBookBytes,
  });

  final LibraryService library;
  final int largeFileBytes;

  Future<BatchImportSummary> importScannedFiles({
    required List<ScannedBookFile> files,
    required ConfirmLargeFile confirmLargeFile,
    MaterializeBookFile? materialize,
    ReleaseBookFile? release,
    BatchProgressCallback? onProgress,
  }) async {
    var imported = 0;
    var skippedDuplicate = 0;
    var skippedLarge = 0;
    var failed = 0;
    final titles = <String>[];
    final issues = <BatchImportIssue>[];
    final seenHashes = <String>{};
    for (final book in await library.listBooks()) {
      final hash = book.contentHash;
      if (hash != null && hash.isNotEmpty) seenHashes.add(hash);
    }

    for (var i = 0; i < files.length; i++) {
      final file = files[i];
      onProgress?.call(
        BatchImportProgress(
          phase: 'importing',
          current: i + 1,
          total: files.length,
          fileName: file.displayName,
        ),
      );

      var size = file.sizeBytes;
      String? localPath;
      try {
        if (file.isLargerThan(largeFileBytes)) {
          final accepted = await confirmLargeFile(file);
          if (!accepted) {
            skippedLarge += 1;
            issues.add(
              BatchImportIssue(
                fileName: file.displayName,
                reason: '超过 50 MB，已跳过',
              ),
            );
            continue;
          }
        }

        localPath = materialize == null
            ? file.localPath
            : await materialize(file);
        if (localPath == null || localPath.isEmpty) {
          throw const FileSystemException('无法读取这个文件。');
        }

        final diskFile = File(localPath);
        size = await diskFile.length();
        if (file.sizeBytes <= largeFileBytes && size > largeFileBytes) {
          final accepted = await confirmLargeFile(
            ScannedBookFile(
              displayName: file.displayName,
              relativePath: file.relativePath,
              sizeBytes: size,
              localPath: localPath,
              androidUri: file.androidUri,
            ),
          );
          if (!accepted) {
            skippedLarge += 1;
            issues.add(
              BatchImportIssue(
                fileName: file.displayName,
                reason: '超过 50 MB，已跳过',
              ),
            );
            continue;
          }
        }

        final bytes = await diskFile.readAsBytes();
        final hash = sha256Hex(bytes);
        if (seenHashes.contains(hash)) {
          skippedDuplicate += 1;
          continue;
        }

        final existing = await library.findByContentHash(hash);
        if (existing != null) {
          seenHashes.add(hash);
          skippedDuplicate += 1;
          continue;
        }

        final importedBook = await library.importFile(
          localPath,
          fileName: file.displayName,
        );
        seenHashes.add(hash);
        imported += 1;
        titles.add(importedBook.title);
      } catch (error) {
        failed += 1;
        issues.add(
          BatchImportIssue(
            fileName: file.displayName,
            reason: _briefError(error),
          ),
        );
      } finally {
        if (localPath != null && release != null) {
          try {
            await release(file, localPath);
          } catch (_) {}
        }
      }
    }

    return BatchImportSummary(
      importedCount: imported,
      skippedDuplicateCount: skippedDuplicate,
      skippedLargeCount: skippedLarge,
      failedCount: failed,
      importedTitles: titles,
      issues: issues,
    );
  }
}

String formatMegabytes(int bytes) {
  final mb = bytes / (1024 * 1024);
  if (mb >= 10) return '${mb.round()} MB';
  return '${mb.toStringAsFixed(1)} MB';
}

String _briefError(Object error) {
  if (error is BookParseException) return error.message;
  if (error is StorageException) return error.message;
  if (error is FileSystemException) {
    return '读写文件失败，请检查存储空间后重试。';
  }
  return '导入失败，请换一个文件试试。';
}

String _baseName(String path) {
  return path.replaceAll('\\', '/').split('/').last;
}

String _relativePath(String root, String path) {
  final normalizedRoot = root.replaceAll('\\', '/');
  final normalizedPath = path.replaceAll('\\', '/');
  final prefix = normalizedRoot.endsWith('/')
      ? normalizedRoot
      : '$normalizedRoot/';
  if (normalizedPath.startsWith(prefix)) {
    return normalizedPath.substring(prefix.length);
  }
  return _baseName(path);
}
