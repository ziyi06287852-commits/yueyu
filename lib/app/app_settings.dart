import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../core/alignment/embedding_client.dart';

/// 阅读主题：跟随系统亮暗、日间、夜间、护眼。
enum ReadingThemeSetting { system, light, dark, sepia }

/// 全局阅读设置。字号的取值范围由界面上的滑块约束，读取时再夹一次。
///
/// Embedding API Key 不放进本对象的 JSON：密钥只存在本机独立文件，备份导出必须排除。
class AppSettings {
  const AppSettings({
    this.theme = ReadingThemeSetting.system,
    this.fontSize = 18,
    this.lineHeight = 1.6,
    this.embeddingBaseUrl = EmbeddingApiConfig.defaultBaseUrl,
    this.embeddingModel = EmbeddingApiConfig.defaultModel,
  });

  static const double minFontSize = 14;
  static const double maxFontSize = 30;
  static const double minLineHeight = 1.2;
  static const double maxLineHeight = 2.0;

  final ReadingThemeSetting theme;
  final double fontSize;
  final double lineHeight;
  final String embeddingBaseUrl;
  final String embeddingModel;

  AppSettings copyWith({
    ReadingThemeSetting? theme,
    double? fontSize,
    double? lineHeight,
    String? embeddingBaseUrl,
    String? embeddingModel,
  }) {
    return AppSettings(
      theme: theme ?? this.theme,
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      embeddingBaseUrl: embeddingBaseUrl ?? this.embeddingBaseUrl,
      embeddingModel: embeddingModel ?? this.embeddingModel,
    );
  }

  AppSettings clamped() {
    final baseUrl = embeddingBaseUrl.trim().isEmpty
        ? EmbeddingApiConfig.defaultBaseUrl
        : embeddingBaseUrl.trim();
    final model = embeddingModel.trim().isEmpty
        ? EmbeddingApiConfig.defaultModel
        : embeddingModel.trim();
    return copyWith(
      fontSize: fontSize.clamp(minFontSize, maxFontSize).toDouble(),
      lineHeight: lineHeight.clamp(minLineHeight, maxLineHeight).toDouble(),
      embeddingBaseUrl: baseUrl,
      embeddingModel: model,
    );
  }

  /// 可写入 settings.json / 未来备份的字段。明确不含 API Key。
  Map<String, Object?> toJson() => {
    'theme': theme.name,
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'embeddingBaseUrl': embeddingBaseUrl,
    'embeddingModel': embeddingModel,
  };

  /// 备份导出专用：与 [toJson] 相同，再次强调密钥不在其中。
  Map<String, Object?> toBackupJson() => toJson();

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
      embeddingBaseUrl:
          json['embeddingBaseUrl'] as String? ??
          EmbeddingApiConfig.defaultBaseUrl,
      embeddingModel:
          json['embeddingModel'] as String? ?? EmbeddingApiConfig.defaultModel,
    ).clamped();
  }
}

/// 设置控制器：改动立即通知界面，并按顺序写入 `settings.json`。
/// API Key 写到同目录的独立文件，永不进入 settings.json。
class AppSettingsController extends ChangeNotifier {
  AppSettingsController({
    required this.file,
    AppSettings initial = const AppSettings(),
  }) : _settings = initial;

  final File file;
  AppSettings _settings;
  String _embeddingApiKey = '';
  Future<void> _saveQueue = Future<void>.value();

  AppSettings get settings => _settings;
  String get embeddingApiKey => _embeddingApiKey;

  File get _apiKeyFile =>
      File('${file.parent.path}${Platform.pathSeparator}embedding_api_key');

  EmbeddingApiConfig embeddingConfig() {
    return EmbeddingApiConfig(
      baseUrl: _settings.embeddingBaseUrl,
      model: _settings.embeddingModel,
      apiKey: _embeddingApiKey,
    );
  }

  Future<void> load() async {
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          _settings = AppSettings.fromJson(Map<String, dynamic>.from(decoded))
              .clamped();
        }
      }
    } catch (_) {
      // 设置文件损坏或不可读时回退默认值，不影响打开书。
      _settings = const AppSettings();
    }
    try {
      if (await _apiKeyFile.exists()) {
        _embeddingApiKey = (await _apiKeyFile.readAsString()).trim();
      } else {
        _embeddingApiKey = '';
      }
    } catch (_) {
      _embeddingApiKey = '';
    }
    notifyListeners();
  }

  Future<void> update(AppSettings next) {
    _settings = next.clamped();
    notifyListeners();
    final snapshot = jsonEncode(_settings.toJson());
    _saveQueue = _saveQueue.then((_) => _writeAtomically(file, snapshot));
    return _saveQueue;
  }

  Future<void> updateEmbeddingApiKey(String apiKey) {
    _embeddingApiKey = apiKey.trim();
    notifyListeners();
    final snapshot = _embeddingApiKey;
    _saveQueue = _saveQueue.then((_) async {
      if (snapshot.isEmpty) {
        try {
          if (await _apiKeyFile.exists()) await _apiKeyFile.delete();
        } catch (_) {}
        return;
      }
      await _writeAtomically(_apiKeyFile, snapshot);
    });
    return _saveQueue;
  }

  Future<void> _writeAtomically(File target, String snapshot) async {
    File? temp;
    try {
      await target.parent.create(recursive: true);
      temp = File(
        '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await temp.writeAsString(snapshot, flush: true);
      try {
        await temp.rename(target.path);
      } on FileSystemException {
        // Windows 上部分文件系统不允许 rename 覆盖已有文件。
        if (await target.exists()) await target.delete();
        await temp.rename(target.path);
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
