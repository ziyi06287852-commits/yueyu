import 'dart:io';

import 'package:test/test.dart';
import 'package:yueyu/core/alignment/alignment.dart';

import 'support.dart';

class _FakeTransport implements EmbeddingTransport {
  _FakeTransport(this.handler);

  final Future<Map<String, dynamic>> Function(String body) handler;
  final bodies = <String>[];
  final headers = <Map<String, String>>[];

  @override
  Future<Map<String, dynamic>> postJson({
    required Uri uri,
    required Map<String, String> headers,
    required String body,
    required Duration timeout,
  }) {
    bodies.add(body);
    this.headers.add(headers);
    return handler(body);
  }
}

List<double> _vectorFor(String text) {
  final folded = normalizeEmbeddingText(text);
  return [
    folded.contains('harbor') || folded.contains('港口') ? 1 : 0,
    folded.contains('lamp') || folded.contains('信号灯') ? 1 : 0,
    folded.contains('letter') || folded.contains('信') ? 1 : 0,
    folded.length / 100,
  ];
}

Map<String, dynamic> _embeddingResponse(List<String> inputs) {
  return {
    'data': [
      for (var i = 0; i < inputs.length; i++)
        {'index': i, 'embedding': _vectorFor(inputs[i])},
    ],
  };
}

void main() {
  test('缓存命中后不再请求 Embedding API', () async {
    final temp = await Directory.systemTemp.createTemp('yueyu_embed_cache_');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final cache = EmbeddingCache(temp);
    await cache.write(
      model: 'text-embedding-3-small',
      text: 'The harbor opened.',
      embedding: const [1, 0, 0],
    );
    final cached = await cache.read(
      model: 'text-embedding-3-small',
      text: 'The harbor opened.',
    );
    expect(cached, [1, 0, 0]);
    expect(
      cache.cacheKey(
        model: 'text-embedding-3-small',
        text: 'The harbor opened.',
      ),
      cache.cacheKey(
        model: 'text-embedding-3-small',
        text: 'The harbor opened.',
      ),
    );

    var calls = 0;
    final transport = _FakeTransport((body) async {
      calls++;
      return _embeddingResponse(_extractInputs(body));
    });
    final client = OpenAiCompatibleEmbeddingClient(
      config: const EmbeddingApiConfig(apiKey: 'sk-secret'),
      transport: transport,
    );
    final first = await prepareEmbeddingScorer(
      config: const EmbeddingApiConfig(apiKey: 'sk-secret'),
      sourceTexts: const ['The harbor opened.'],
      targetTexts: const ['港口开放。'],
      maxAlign: 2,
      cache: cache,
      client: client,
    );
    expect(first.isSuccess, isTrue);
    expect(calls, greaterThan(0));
    final second = await prepareEmbeddingScorer(
      config: const EmbeddingApiConfig(apiKey: 'sk-secret'),
      sourceTexts: const ['The harbor opened.'],
      targetTexts: const ['港口开放。'],
      maxAlign: 2,
      cache: cache,
      client: OpenAiCompatibleEmbeddingClient(
        config: const EmbeddingApiConfig(apiKey: 'sk-secret'),
        transport: _FakeTransport((_) async {
          fail('cached embeddings should not call the API again');
        }),
      ),
    );
    expect(second.isSuccess, isTrue);
  });

  test('假 Embedding 能完成语义对齐，且请求头不把 Key 写进日志对象', () async {
    final transport = _FakeTransport((body) async {
      final decoded = body;
      expect(decoded.contains('sk-secret'), isFalse);
      final inputs = _extractInputs(body);
      return _embeddingResponse(inputs);
    });
    final client = OpenAiCompatibleEmbeddingClient(
      config: const EmbeddingApiConfig(apiKey: 'sk-secret'),
      transport: transport,
    );
    expect(client.config.toString().contains('sk-secret'), isFalse);
    expect(client.config.toPublicJson().containsKey('apiKey'), isFalse);

    final fixture = v1();
    final outcome = await alignDocumentsAsync(
      AlignmentRequest(
        source: fixture.source,
        target: fixture.target,
        sourceLanguage: 'en',
        targetLanguage: 'zh-Hans',
      ),
      runtime: AlignmentRuntime(
        embedding: const EmbeddingApiConfig(apiKey: 'sk-secret'),
        client: client,
      ),
    );
    expect(outcome.isSuccess, isTrue);
    expect(outcome.result!.similarityBackend, 'embedding');
    expect(outcome.result!.scopes.single.blocks, hasLength(2));
    expect(transport.headers, isNotEmpty);
    expect(
      transport.headers.first['Authorization'] ??
          transport.headers.first['authorization'],
      'Bearer sk-secret',
    );
  });

  test('HTTP 失败时回退到本地打分，并带上非阻塞提示', () async {
    final transport = _FakeTransport((_) async {
      throw EmbeddingClientException('HTTP 503');
    });
    final client = OpenAiCompatibleEmbeddingClient(
      config: const EmbeddingApiConfig(apiKey: 'sk-secret'),
      transport: transport,
    );
    final fixture = v1();
    final outcome = await alignDocumentsAsync(
      AlignmentRequest(
        source: fixture.source,
        target: fixture.target,
        sourceLanguage: 'en',
        targetLanguage: 'zh-Hans',
      ),
      runtime: AlignmentRuntime(
        embedding: const EmbeddingApiConfig(apiKey: 'sk-secret'),
        client: client,
      ),
    );
    expect(outcome.isSuccess, isTrue);
    expect(outcome.result!.similarityBackend, 'local');
    expect(outcome.result!.embeddingFallback, isTrue);
    expect(outcome.result!.fallbackMessage, contains('本地多对多对齐'));
    expect(outcome.result!.warnings, contains('EMBEDDING_FALLBACK'));
    expect(outcome.result!.scopes.single.blocks.first.targetParagraphIds, [
      'z1',
    ]);
  });

  test('空 Key 直接使用本地对齐', () async {
    final fixture = v1();
    final outcome = await alignDocumentsAsync(
      AlignmentRequest(
        source: fixture.source,
        target: fixture.target,
        sourceLanguage: 'en',
        targetLanguage: 'zh-Hans',
      ),
      runtime: const AlignmentRuntime(
        embedding: EmbeddingApiConfig(apiKey: ''),
      ),
    );
    expect(outcome.result!.similarityBackend, 'local');
    expect(outcome.result!.embeddingFallback, isFalse);
  });
}

List<String> _extractInputs(String body) {
  final match = RegExp(r'"input":\[(.*)\]').firstMatch(body);
  if (match == null) return const [];
  return [
    for (final item in RegExp(
      r'"((?:\\.|[^"\\])*)"',
    ).allMatches(match.group(1)!))
      item.group(1)!.replaceAll(r'\"', '"'),
  ];
}
