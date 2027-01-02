import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yueyu/app/app_settings.dart';

void main() {
  test('settings.json 与备份序列化都不包含 Embedding API Key', () async {
    final temp = await Directory.systemTemp.createTemp('yueyu_settings_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final file = File('${temp.path}/settings.json');
    final controller = AppSettingsController(file: file);
    await controller.update(
      const AppSettings(
        embeddingBaseUrl: 'https://example.test/v1',
        embeddingModel: 'demo-embed',
      ),
    );
    await controller.updateEmbeddingApiKey('sk-secret-do-not-export');

    final settingsJson = jsonDecode(await file.readAsString()) as Map;
    expect(settingsJson.containsKey('apiKey'), isFalse);
    expect(settingsJson.containsKey('embeddingApiKey'), isFalse);
    expect(
      jsonEncode(settingsJson).contains('sk-secret-do-not-export'),
      isFalse,
    );
    expect(
      jsonEncode(controller.settings.toBackupJson()).contains('sk-secret'),
      isFalse,
    );
    expect(controller.settings.toJson().containsKey('apiKey'), isFalse);

    final keyFile = File('${temp.path}/embedding_api_key');
    expect(await keyFile.readAsString(), 'sk-secret-do-not-export');
  });
}
