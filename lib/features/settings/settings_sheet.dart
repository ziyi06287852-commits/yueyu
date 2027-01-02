// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import '../../app/app_settings.dart';
import '../../core/alignment/embedding_client.dart';

/// 从书架或阅读页弹出阅读设置。
Future<void> showSettingsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const SettingsSheet(),
  );
}

/// 主题、字号、行距，以及可选的语义对齐 Embedding 设置。
class SettingsSheet extends StatefulWidget {
  const SettingsSheet({super.key});

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late final TextEditingController _baseUrlController;
  late final TextEditingController _modelController;
  late final TextEditingController _apiKeyController;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    final controller = AppSettingsScope.of(context);
    _baseUrlController = TextEditingController(
      text: controller.settings.embeddingBaseUrl,
    );
    _modelController = TextEditingController(
      text: controller.settings.embeddingModel,
    );
    _apiKeyController = TextEditingController(text: controller.embeddingApiKey);
    _initialized = true;
  }

  @override
  void dispose() {
    if (_initialized) {
      _baseUrlController.dispose();
      _modelController.dispose();
      _apiKeyController.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppSettingsScope.of(context);
    final settings = controller.settings;
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          24 + MediaQuery.of(context).viewInsets.bottom,
        ),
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
              const SizedBox(height: 12),
              Text('语义对齐 Embedding（可选）', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                'Key 留空时使用离线本地多对多对齐。密钥只保存在本机，不会写入备份。修改后重新打开对照阅读即可生效。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _baseUrlController,
                decoration: const InputDecoration(
                  labelText: 'Base URL',
                  hintText: EmbeddingApiConfig.defaultBaseUrl,
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (value) => controller.update(
                  settings.copyWith(embeddingBaseUrl: value),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _modelController,
                decoration: const InputDecoration(
                  labelText: 'Model',
                  hintText: EmbeddingApiConfig.defaultModel,
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (value) =>
                    controller.update(settings.copyWith(embeddingModel: value)),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _apiKeyController,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'API Key',
                  hintText: '留空则使用本地对齐',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: controller.updateEmbeddingApiKey,
              ),
              const SizedBox(height: 12),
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
