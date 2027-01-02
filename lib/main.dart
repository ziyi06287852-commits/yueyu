import 'dart:io';

// Flutter 3.50 把 package:flutter/material.dart 标为弃用，建议迁移到
// material_ui；但 material_ui 要求 Flutter >= 3.47，与项目当前鸿蒙基线
// 3.41.9 冲突。统一沿用 flutter/material.dart，整体迁移另行安排。
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'app/app.dart';
import 'app/app_settings.dart';
import 'core/core.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final dataRoot = await _resolveDataRoot();
    final store = LibraryStore(dataRoot);
    final service = LibraryService(store: store);
    final settingsController = AppSettingsController(
      file: File('${dataRoot.path}${Platform.pathSeparator}settings.json'),
    );
    await settingsController.load();
    runApp(
      YueyuApp(
        libraryService: service,
        store: store,
        settingsController: settingsController,
      ),
    );
  } catch (_) {
    runApp(const StartupErrorApp());
  }
}

/// 应用数据目录：书架、进度、设置都保存到这里。
Future<Directory> _resolveDataRoot() async {
  try {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return directory;
  } catch (_) {
    // 手机端拿不到系统目录时直接报错：沙箱临时目录会被清理，不能放书库。
    if (Platform.isAndroid || Platform.isIOS) rethrow;
    // 个别桌面环境拿不到系统目录时退回到用户主目录。
    final base =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (base == null || base.isEmpty) rethrow;
    final directory = Directory('$base${Platform.pathSeparator}yueyu_data');
    await directory.create(recursive: true);
    return directory;
  }
}
