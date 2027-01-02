// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../app/app_settings.dart';

/// 从书架或阅读页弹出阅读设置。
Future<void> showSettingsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => const SettingsSheet(),
  );
}

/// 主题、字号、行距。改动立即生效并自动保存。
class SettingsSheet extends StatelessWidget {
  const SettingsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppSettingsScope.of(context);
    final settings = controller.settings;
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('阅读设置', style: theme.textTheme.titleLarge),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('主题', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in ReadingThemeSetting.values)
                    ChoiceChip(
                      label: Text(_themeLabel(item)),
                      selected: settings.theme == item,
                      onSelected: (_) =>
                          controller.update(settings.copyWith(theme: item)),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text('字号', style: theme.textTheme.labelLarge),
                  ),
                  Text(
                    '${settings.fontSize.round()}',
                    style: theme.textTheme.labelMedium,
                  ),
                ],
              ),
              Slider(
                value: settings.fontSize,
                min: AppSettings.minFontSize,
                max: AppSettings.maxFontSize,
                divisions: 16,
                label: '${settings.fontSize.round()}',
                onChanged: (value) =>
                    controller.update(settings.copyWith(fontSize: value)),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text('行距', style: theme.textTheme.labelLarge),
                  ),
                  Text(
                    settings.lineHeight.toStringAsFixed(1),
                    style: theme.textTheme.labelMedium,
                  ),
                ],
              ),
              Slider(
                value: settings.lineHeight,
                min: AppSettings.minLineHeight,
                max: AppSettings.maxLineHeight,
                divisions: 8,
                label: settings.lineHeight.toStringAsFixed(1),
                onChanged: (value) =>
                    controller.update(settings.copyWith(lineHeight: value)),
              ),
              const SizedBox(height: 4),
              Text(
                '设置会自动保存，立即生效。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _themeLabel(ReadingThemeSetting setting) {
  return switch (setting) {
    ReadingThemeSetting.system => '跟随系统',
    ReadingThemeSetting.light => '日间',
    ReadingThemeSetting.dark => '夜间',
    ReadingThemeSetting.sepia => '护眼',
  };
}
