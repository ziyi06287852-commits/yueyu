import 'dart:convert';

import '../utils/sha256.dart';

/// 一段译文及其来源信息。
///
/// 缓存键包含原文、语言方向和提供方，所以同一段文字不会被不同模型的结果
/// 互相覆盖；原文改变后自然得到新键。
class TranslationCacheEntry {
  const TranslationCacheEntry({
    required this.sourceText,
    required this.translatedText,
    required this.sourceLanguage,
    required this.targetLanguage,
    required this.provider,
    required this.createdAt,
    this.promptVersion = 'v1',
  });

  final String sourceText;
  final String translatedText;
  final String sourceLanguage;
  final String targetLanguage;
  final String provider;
  final String promptVersion;
  final DateTime createdAt;

  Map<String, Object?> toJson() => {
    'sourceText': sourceText,
    'translatedText': translatedText,
    'sourceLanguage': sourceLanguage,
    'targetLanguage': targetLanguage,
    'provider': provider,
    'promptVersion': promptVersion,
    'createdAt': createdAt.toUtc().toIso8601String(),
  };

  factory TranslationCacheEntry.fromJson(Map<String, dynamic> json) {
    return TranslationCacheEntry(
      sourceText: json['sourceText'] as String? ?? '',
      translatedText: json['translatedText'] as String? ?? '',
      sourceLanguage: json['sourceLanguage'] as String? ?? '',
      targetLanguage: json['targetLanguage'] as String? ?? '',
      provider: json['provider'] as String? ?? '',
      promptVersion: json['promptVersion'] as String? ?? 'v1',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// 规范化待翻译原文：去首尾空白、连续空白折叠为一个空格，保留大小写与标点。
String normalizeSourceText(String sourceText) {
  return sourceText.trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// 计算翻译缓存键：SHA-256（引擎 + 源语言 + 目标语言 + 提示词版本 + 规范化原文）。
///
/// 字段之间用换行分隔。源语言也纳入键中，避免同一句话在不同语言方向之间
/// 误用译文；提示词版本变化后旧缓存自动失效但仍保留在文件里。
String translationCacheKey({
  required String sourceText,
  required String sourceLanguage,
  required String targetLanguage,
  required String provider,
  String promptVersion = 'v1',
}) {
  final input = [
    provider,
    sourceLanguage,
    targetLanguage,
    promptVersion,
    normalizeSourceText(sourceText),
  ].join('\n');
  return sha256Hex(utf8.encode(input));
}
