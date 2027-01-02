// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/core.dart';
import '../features/library/library_page.dart';
import 'app_settings.dart';
import 'app_theme.dart';

/// 应用根组件：注入服务与设置，按当前主题构建 MaterialApp。
class YueyuApp extends StatefulWidget {
  const YueyuApp({
    super.key,
    required this.libraryService,
    required this.store,
    required this.settingsController,
  });

  final LibraryService libraryService;
  final LibraryStore store;
  final AppSettingsController settingsController;

  @override
  State<YueyuApp> createState() => _YueyuAppState();
}

class _YueyuAppState extends State<YueyuApp> {
  late final ThemeData _lightTheme = buildLightTheme();
  late final ThemeData _darkTheme = buildDarkTheme();
  late final ThemeData _sepiaTheme = buildSepiaTheme();

  @override
  Widget build(BuildContext context) {
    return AppSettingsScope(
      controller: widget.settingsController,
      child: AnimatedBuilder(
        animation: widget.settingsController,
        builder: (context, _) {
          final (
            theme,
            themeMode,
          ) = switch (widget.settingsController.settings.theme) {
            ReadingThemeSetting.light => (_lightTheme, ThemeMode.light),
            ReadingThemeSetting.dark => (_darkTheme, ThemeMode.dark),
            ReadingThemeSetting.sepia => (_sepiaTheme, ThemeMode.light),
            ReadingThemeSetting.system => (_lightTheme, ThemeMode.system),
          };
          return MaterialApp(
            title: '阅•鱼',
            debugShowCheckedModeBanner: false,
            theme: theme,
            darkTheme: _darkTheme,
            themeMode: themeMode,
            home: LibraryPage(
              service: widget.libraryService,
              store: widget.store,
            ),
          );
        },
      ),
    );
  }
}

/// 启动时数据目录初始化失败时显示的错误页，不把堆栈甩给用户。
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '阅•鱼',
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: const [
                Icon(Icons.error_outline, size: 48),
                SizedBox(height: 12),
                Text(
                  '应用数据目录初始化失败。',
                  style: TextStyle(fontSize: 18),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: 8),
                Text('请检查存储空间后重启应用。', textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
