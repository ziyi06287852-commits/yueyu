import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// OpenAI 兼容 Embedding 请求配置。密钥只留在内存与本机密钥文件，不进入 toJson。
class EmbeddingApiConfig {
  const EmbeddingApiConfig({
    this.baseUrl = defaultBaseUrl,
    this.model = defaultModel,
    this.apiKey = '',
    this.timeout = const Duration(seconds: 20),
    this.batchSize = 32,
  });

  static const defaultBaseUrl = 'https://api.openai.com/v1';
  static const defaultModel = 'text-embedding-3-small';

  final String baseUrl;
  final String model;
  final String apiKey;
  final Duration timeout;
  final int batchSize;

  bool get hasApiKey => apiKey.trim().isNotEmpty;

  /// 可写入设置/备份的公开字段；故意不含 API Key。
  Map<String, Object?> toPublicJson() => {'baseUrl': baseUrl, 'model': model};

  @override
  String toString() =>
      'EmbeddingApiConfig(baseUrl: $baseUrl, model: $model, apiKey: ***)';
}

class EmbeddingClientException implements Exception {
  EmbeddingClientException(this.message);

  final String message;

  @override
  String toString() => 'EmbeddingClientException: $message';
}

/// 可替换的 HTTP 传输层，便于单测注入失败与假向量。
abstract class EmbeddingTransport {
  Future<Map<String, dynamic>> postJson({
    required Uri uri,
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
  });
}

class HttpClientEmbeddingTransport implements EmbeddingTransport {
  HttpClientEmbeddingTransport({HttpClient? client})
    : _client = client ?? HttpClient();

  final HttpClient _client;

  @override
  Future<Map<String, dynamic>> postJson({
    required Uri uri,
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
  }) async {
    final request = await _client.postUrl(uri).timeout(timeout);
    headers.forEach(request.headers.set);
    request.add(utf8.encode(body));
    final response = await request.close().timeout(timeout);
    final payload = await utf8.decodeStream(response).timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw EmbeddingClientException('HTTP ${response.statusCode}');
    }
    final decoded = jsonDecode(payload);
    if (decoded is! Map) {
      throw EmbeddingClientException('响应不是 JSON 对象');
    }
    return Map<String, dynamic>.from(decoded);
  }
}

/// 纯 dart:io 的 OpenAI 兼容 `/embeddings` 客户端。
class OpenAiCompatibleEmbeddingClient {
  OpenAiCompatibleEmbeddingClient({
    required this.config,
    EmbeddingTransport? transport,
  }) : _transport = transport ?? HttpClientEmbeddingTransport();

  final EmbeddingApiConfig config;
  final EmbeddingTransport _transport;

  Future<List<List<double>>> embed(List<String> texts) async {
    if (texts.isEmpty) return const [];
    if (!config.hasApiKey) {
      throw EmbeddingClientException('API Key 为空');
    }
    final uri = embeddingsUri(config.baseUrl);
    final vectors = <List<double>>[];
    final batchSize = config.batchSize < 1 ? 1 : config.batchSize;
    for (var start = 0; start < texts.length; start += batchSize) {
      final end = start + batchSize > texts.length
          ? texts.length
          : start + batchSize;
      final batch = texts.sublist(start, end);
      final response = await _transport.postJson(
        uri: uri,
        headers: {
          HttpHeaders.authorizationHeader: 'Bearer ${config.apiKey}',
          HttpHeaders.contentTypeHeader: 'application/json',
        },
        body: jsonEncode({'model': config.model, 'input': batch}),
        timeout: config.timeout,
      );
      vectors.addAll(_parseEmbeddings(response, batch.length));
    }
    return vectors;
  }
}

Uri embeddingsUri(String baseUrl) {
  final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (trimmed.endsWith('/embeddings')) {
    return Uri.parse(trimmed);
  }
  return Uri.parse('$trimmed/embeddings');
}

List<List<double>> _parseEmbeddings(
  Map<String, dynamic> response,
  int expected,
) {
  final data = response['data'];
  if (data is! List || data.length != expected) {
    throw EmbeddingClientException('Embedding 条数与请求不一致');
  }
  final indexed = List<List<double>?>.filled(expected, null);
  for (var i = 0; i < data.length; i++) {
    final item = data[i];
    if (item is! Map) {
      throw EmbeddingClientException('Embedding 条目格式错误');
    }
    final index = (item['index'] as num?)?.toInt() ?? i;
    final raw = item['embedding'];
    if (index < 0 || index >= expected || raw is! List) {
      throw EmbeddingClientException('Embedding 向量缺失');
    }
    indexed[index] = [
      for (final value in raw)
        if (value is num) value.toDouble(),
    ];
  }
  if (indexed.any((item) => item == null || item.isEmpty)) {
    throw EmbeddingClientException('Embedding 向量不完整');
  }
  return [for (final item in indexed) item!];
}
