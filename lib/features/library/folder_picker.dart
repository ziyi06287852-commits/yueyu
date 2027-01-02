import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import '../../core/library/folder_import.dart';

/// 用户选中的待扫描文件夹。桌面是真实路径；Android 是 SAF 树 URI。
class PickedBookFolder {
  const PickedBookFolder.local(this.localPath) : androidTreeUri = null;

  const PickedBookFolder.android(this.androidTreeUri) : localPath = null;

  final String? localPath;
  final String? androidTreeUri;

  bool get isAndroidSaf => androidTreeUri != null;
}

/// 选择文件夹并列出其中的 TXT / EPUB。测试可替换实现。
abstract class FolderPicker {
  Future<PickedBookFolder?> pickFolder();

  Future<List<ScannedBookFile>> listBookFiles(PickedBookFolder folder);

  /// 返回可交给 [LibraryService.importFile] 的本地路径。
  Future<String> materialize(ScannedBookFile file);

  /// 导入结束后清理临时副本；桌面原文件不动。
  Future<void> release(ScannedBookFile file, String localPath);
}

FolderPicker createDefaultFolderPicker() {
  if (Platform.isAndroid) return AndroidSafFolderPicker();
  return DesktopFolderPicker();
}

/// Linux / Windows：系统目录对话框 + Dart 递归扫描。
class DesktopFolderPicker implements FolderPicker {
  @override
  Future<PickedBookFolder?> pickFolder() async {
    final path = await getDirectoryPath(confirmButtonText: '选择此文件夹');
    if (path == null || path.isEmpty) return null;
    return PickedBookFolder.local(path);
  }

  @override
  Future<List<ScannedBookFile>> listBookFiles(PickedBookFolder folder) {
    final path = folder.localPath;
    if (path == null || path.isEmpty) {
      throw const FileSystemException('没有选中文件夹。');
    }
    return scanLocalBookFiles(Directory(path));
  }

  @override
  Future<String> materialize(ScannedBookFile file) async {
    final path = file.localPath;
    if (path == null || path.isEmpty) {
      throw const FileSystemException('无法读取这个文件。');
    }
    return path;
  }

  @override
  Future<void> release(ScannedBookFile file, String localPath) async {}
}

/// Android：系统文件夹选择器（SAF），不申请广泛存储权限。
class AndroidSafFolderPicker implements FolderPicker {
  AndroidSafFolderPicker({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const _channelName = 'com.ziyi06287852.yueyu/folder_scan';

  final MethodChannel _channel;

  @override
  Future<PickedBookFolder?> pickFolder() async {
    try {
      final uri = await _channel.invokeMethod<String>('pickDirectory');
      if (uri == null || uri.isEmpty) return null;
      return PickedBookFolder.android(uri);
    } on PlatformException catch (error) {
      throw FileSystemException(error.message ?? '打不开文件夹选择器，请稍后再试。');
    }
  }

  @override
  Future<List<ScannedBookFile>> listBookFiles(PickedBookFolder folder) async {
    final treeUri = folder.androidTreeUri;
    if (treeUri == null || treeUri.isEmpty) {
      throw const FileSystemException('没有选中文件夹。');
    }
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'listBookFiles',
        <String, Object?>{'treeUri': treeUri},
      );
      final files = <ScannedBookFile>[];
      for (final item in raw ?? const <dynamic>[]) {
        if (item is! Map) continue;
        final map = item.cast<Object?, Object?>();
        final name = map['name'] as String? ?? '';
        if (!isSupportedBookFileName(name)) continue;
        files.add(
          ScannedBookFile(
            displayName: name,
            relativePath: map['relativePath'] as String? ?? name,
            sizeBytes: (map['size'] as num?)?.toInt() ?? -1,
            androidUri: map['uri'] as String?,
          ),
        );
      }
      files.sort((a, b) => a.relativePath.compareTo(b.relativePath));
      return files;
    } on PlatformException catch (error) {
      throw FileSystemException(error.message ?? '无法读取所选文件夹。');
    }
  }

  @override
  Future<String> materialize(ScannedBookFile file) async {
    final uri = file.androidUri;
    if (uri == null || uri.isEmpty) {
      throw const FileSystemException('无法读取这个文件。');
    }
    try {
      final path = await _channel.invokeMethod<String>(
        'copyDocumentToCache',
        <String, Object?>{'uri': uri, 'name': file.displayName},
      );
      if (path == null || path.isEmpty) {
        throw const FileSystemException('无法读取这个文件。');
      }
      return path;
    } on PlatformException catch (error) {
      throw FileSystemException(error.message ?? '无法读取这个文件。');
    }
  }

  @override
  Future<void> release(ScannedBookFile file, String localPath) async {
    try {
      await _channel.invokeMethod<void>('deleteCachedCopy', <String, Object?>{
        'path': localPath,
      });
    } catch (_) {
      // 临时副本删不掉不影响书架里已经导入的书。
    }
  }
}
