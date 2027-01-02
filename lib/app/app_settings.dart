import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

/// 阅读主题：跟随系统亮暗、日间、夜间、护眼。
enum ReadingThemeSetting { system, light, dark, sepia }

/// 全局阅读设置。字号的取值范围由界面上的滑块约束，读取时再夹一次。
class AppSettings {
  const AppSettings({
    this.theme = ReadingThemeSetting.system,
    this.fontSize = 18,
    this.lineHeight = 1.6,
  });

  static const double minFontSize = 14;
  static const double maxFontSize = 30;
  static const double minLineHeight = 1.2;
  static const double maxLineHeight = 2.0;

  final ReadingThemeSetting theme;
  final double fontSize;
  final double lineHeight;

  AppSettings copyWith({
    ReadingThemeSetting? theme,
    double? fontSize,
    double? lineHeight,
  }) {
    return AppSettings(
      theme: theme ?? this.theme,
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
    );
  }

  AppSettings clamped() {
    return copyWith(
      fontSize: fontSize.clamp(minFontSize, maxFontSize).toDouble(),
      lineHeight: lineHeight.clamp(minLineHeight, maxLineHeight).toDouble(),
    );
  }

  Map<String, Object?> toJson() => {
    'theme': theme.name,
    'fontSize': fontSize,
    'lineHeight': lineHeight,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final themeName = json['theme'] as String? ?? '';
    final theme = ReadingThemeSetting.values.firstWhere(
      (item) => item.name == themeName,
      orElse: () => ReadingThemeSetting.system,
    );
    final fontSize = (json['fontSize'] as num?)?.toDouble() ?? 18;
    final lineHeight = (json['lineHeight'] as num?)?.toDouble() ?? 1.6;
    return AppSettings(
      theme: theme,
      fontSize: fontSize,
      lineHeight: lineHeight,
    ).clamped();
  }
}

/// 设置控制器：改动立即通知界面，并按顺序写入 `settings.json`。
class AppSettingsController extends ChangeNotifier {
  AppSettingsController({
    required this.file,
    AppSettings initial = const AppSettings(),
  }) : _settings = initial;

  final File file;
  AppSettings _settings;
  Future<void> _saveQueue = Future<void>.value();

  AppSettings get settings => _settings;

  Future<void> load() async {
    try {
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        _settings = AppSettings.fromJson(Map<String, dynamic>.from(decoded))
            .clamped();
        notifyListeners();
      }
    } catch (_) {
      // 设置文件损坏或不可读时回退默认值，不影响打开书。
      _settings = const AppSettings();
    }
  }

  Future<void> update(AppSettings next) {
    _settings = next.clamped();
    notifyListeners();
    final snapshot = jsonEncode(_settings.toJson());
    _saveQueue = _saveQueue.then((_) async {
      File? temp;
      try {
        await file.parent.create(recursive: true);
        temp = File(
          '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
        );
        await temp.writeAsString(snapshot, flush: true);
        try {
          await temp.rename(file.path);
        } on FileSystemException {
          // Windows 上部分文件系统不允许 rename 覆盖已有文件。
          if (await file.exists()) await file.delete();
          await temp.rename(file.path);
        }
      } catch (_) {
        // 保存失败不打断阅读，下次修改会再试。
        if (temp != null && await temp.exists()) {
          try {
            await temp.delete();
          } catch (_) {
            // 清理临时文件失败时保持静默。
          }
        }
      }
    });
    return _saveQueue;
  }
}

/// 把设置控制器挂到组件树上，阅读页和设置面板通过它读写设置。
class AppSettingsScope extends InheritedNotifier<AppSettingsController> {
  const AppSettingsScope({
    super.key,
    required AppSettingsController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppSettingsController of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<AppSettingsScope>();
    if (scope == null) {
      throw FlutterError('AppSettingsScope 未找到：请检查应用根组件。');
    }
    return scope.notifier!;
  }
}
