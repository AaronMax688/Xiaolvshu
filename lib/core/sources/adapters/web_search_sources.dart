import 'package:dio/dio.dart';

import '../../models/feed_item.dart';
import '../../storage/secure_key_store.dart';
import '../source_registry.dart';
import '../url_normalizer.dart';

/// 平行搜索源：Tavily API
class TavilySearchSource extends InfoSource {
  final Dio dio;
  TavilySearchSource({required this.dio});

  @override
  String get id => 'tavily_search';

  @override
  String get name => 'Tavily 搜索';

  @override
  String get description => '面向 AI Agent 的高精度全网检索 API（平行搜索源）';

  @override
  bool get requiresApiKey => true;

  @override
  Future<({bool configured, String? hint})> checkConfigured(SourceExecutionContext ctx) async {
    final key = (await ctx.keyStore.read(SecretKeyNames.tavilyApiKey))?.trim();
    if (key == null || key.isEmpty) {
      return (configured: false, hint: '可选：在「设置」中填入 Tavily API Key 即可启用');
    }
    return (configured: true, hint: null);
  }

  @override
  Map<String, ActionSpec> get actions => {
        'search': ActionSpec(
          name: 'search',
          description: '使用 Tavily API 检索网页',
          requiredParams: const ['query'],
          liveTestParams: const {'query': 'AI Agent', 'limit': 5},
          backends: [BackendSpec(id: 'tavily_rest', execute: _search)],
        ),
      };

  Future<List<RawFeedItem>> _search(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final key = (await ctx.keyStore.read(SecretKeyNames.tavilyApiKey))!.trim();
    final query = params['query'].toString().trim();
    final limit = ((params['limit'] as num?)?.toInt() ?? 8).clamp(1, 20);

    final res = await dio.post<dynamic>(
      'https://api.tavily.com/search',
      options: Options(receiveTimeout: ctx.remainingTime),
      data: {
        'api_key': key,
        'query': query,
        'max_results': limit,
        'search_depth': 'basic',
      },
    );

    final results = (res.data is Map && res.data['results'] is List)
        ? res.data['results'] as List
        : const [];
    final now = DateTime.now();
    return results.whereType<Map>().map((raw) {
      final title = (raw['title'] ?? '').toString().trim();
      final url = (raw['url'] ?? '').toString().trim();
      final snippet = (raw['content'] ?? '').toString().trim();
      return RawFeedItem(
        sourceId: id,
        sourceName: name,
        title: title.isEmpty ? url : title,
        url: url,
        snippet: snippet,
        publishedAt: DateTime.tryParse((raw['published_date'] ?? '').toString()) ?? now,
        fetchedAt: now,
        dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: title, sourceId: id),
        access: 'authorized',
        contentScope: 'search_results',
      );
    }).where((e) => e.url.isNotEmpty).toList();
  }
}

/// 平行搜索源：博查（Bocha）中文联网搜索 API
class BochaSearchSource extends InfoSource {
  final Dio dio;
  BochaSearchSource({required this.dio});

  @override
  String get id => 'bocha_search';

  @override
  String get name => '博查中文搜索';

  @override
  String get description => '国内高覆盖中文 Web Search API（平行搜索源）';

  @override
  bool get requiresApiKey => true;

  @override
  Future<({bool configured, String? hint})> checkConfigured(SourceExecutionContext ctx) async {
    final key = (await ctx.keyStore.read(SecretKeyNames.bochaApiKey))?.trim();
    if (key == null || key.isEmpty) {
      return (configured: false, hint: '可选：在「设置」中填入博查 API Key 即可启用');
    }
    return (configured: true, hint: null);
  }

  @override
  Map<String, ActionSpec> get actions => {
        'search': ActionSpec(
          name: 'search',
          description: '使用博查 Web Search API 检索中文资讯',
          requiredParams: const ['query'],
          liveTestParams: const {'query': '人工智能 开源', 'limit': 5},
          backends: [BackendSpec(id: 'bocha_rest', execute: _search)],
        ),
      };

  Future<List<RawFeedItem>> _search(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final key = (await ctx.keyStore.read(SecretKeyNames.bochaApiKey))!.trim();
    final query = params['query'].toString().trim();
    final limit = ((params['limit'] as num?)?.toInt() ?? 8).clamp(1, 20);

    final res = await dio.post<dynamic>(
      'https://api.bochaai.com/v1/web-search',
      options: Options(
        headers: {
          'Authorization': 'Bearer $key',
          'Content-Type': 'application/json',
        },
        receiveTimeout: ctx.remainingTime,
      ),
      data: {
        'query': query,
        'count': limit,
        'summary': true,
        'freshness': 'oneWeek',
      },
    );

    final pages = (res.data is Map &&
            res.data['data'] is Map &&
            res.data['data']['webPages'] is Map &&
            res.data['data']['webPages']['value'] is List)
        ? res.data['data']['webPages']['value'] as List
        : const [];
    final now = DateTime.now();
    return pages.whereType<Map>().map((raw) {
      final title = (raw['name'] ?? '').toString().trim();
      final url = (raw['url'] ?? '').toString().trim();
      final snippet = (raw['summary'] ?? raw['snippet'] ?? '').toString().trim();
      return RawFeedItem(
        sourceId: id,
        sourceName: name,
        title: title.isEmpty ? url : title,
        url: url,
        author: raw['siteName']?.toString(),
        snippet: snippet,
        publishedAt: DateTime.tryParse((raw['datePublished'] ?? '').toString()) ?? now,
        fetchedAt: now,
        dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: title, sourceId: id),
        access: 'authorized',
        contentScope: 'search_results',
      );
    }).where((e) => e.url.isNotEmpty).toList();
  }
}

/// 平行搜索源：Exa API
class ExaSearchSource extends InfoSource {
  final Dio dio;
  ExaSearchSource({required this.dio});

  @override
  String get id => 'exa_search';

  @override
  String get name => 'Exa 语义搜索';

  @override
  String get description => '基于神经语义检索的高质量英文与技术网页搜索';

  @override
  bool get requiresApiKey => true;

  @override
  Future<({bool configured, String? hint})> checkConfigured(SourceExecutionContext ctx) async {
    final key = (await ctx.keyStore.read(SecretKeyNames.exaApiKey))?.trim();
    if (key == null || key.isEmpty) {
      return (configured: false, hint: '可选：在「设置」中填入 Exa API Key 即可启用');
    }
    return (configured: true, hint: null);
  }

  @override
  Map<String, ActionSpec> get actions => {
        'search': ActionSpec(
          name: 'search',
          description: '使用 Exa API 进行语义检索',
          requiredParams: const ['query'],
          liveTestParams: const {'query': 'open source LLM agent', 'limit': 5},
          backends: [BackendSpec(id: 'exa_rest', execute: _search)],
        ),
      };

  Future<List<RawFeedItem>> _search(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final key = (await ctx.keyStore.read(SecretKeyNames.exaApiKey))!.trim();
    final query = params['query'].toString().trim();
    final limit = ((params['limit'] as num?)?.toInt() ?? 8).clamp(1, 20);

    final res = await dio.post<dynamic>(
      'https://api.exa.ai/search',
      options: Options(
        headers: {'x-api-key': key, 'Content-Type': 'application/json'},
        receiveTimeout: ctx.remainingTime,
      ),
      data: {
        'query': query,
        'numResults': limit,
        'contents': {'text': {'maxCharacters': 400}},
      },
    );

    final list = (res.data is Map && res.data['results'] is List)
        ? res.data['results'] as List
        : const [];
    final now = DateTime.now();
    return list.whereType<Map>().map((raw) {
      final title = (raw['title'] ?? '').toString().trim();
      final url = (raw['url'] ?? '').toString().trim();
      final snippet = (raw['text'] ?? '').toString().trim();
      return RawFeedItem(
        sourceId: id,
        sourceName: name,
        title: title.isEmpty ? url : title,
        url: url,
        author: raw['author']?.toString(),
        snippet: snippet,
        publishedAt: DateTime.tryParse((raw['publishedDate'] ?? '').toString()) ?? now,
        fetchedAt: now,
        dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: title, sourceId: id),
        access: 'authorized',
        contentScope: 'search_results',
      );
    }).where((e) => e.url.isNotEmpty).toList();
  }
}

/// 平行搜索源：用户自建 SearXNG 实例
class SearxngSearchSource extends InfoSource {
  final Dio dio;
  SearxngSearchSource({required this.dio});

  @override
  String get id => 'searxng_search';

  @override
  String get name => 'SearXNG 自建聚合搜索';

  @override
  String get description => '连接用户自建或公共 SearXNG 实例的 JSON 接口';

  @override
  Future<({bool configured, String? hint})> checkConfigured(SourceExecutionContext ctx) async {
    if (ctx.settings.searxngBaseUrl.trim().isEmpty) {
      return (configured: false, hint: '可选：在「设置」中填入 SearXNG 实例地址即可启用');
    }
    return (configured: true, hint: null);
  }

  @override
  Map<String, ActionSpec> get actions => {
        'search': ActionSpec(
          name: 'search',
          description: '通过 SearXNG JSON API 搜索',
          requiredParams: const ['query'],
          liveTestParams: const {'query': 'Flutter', 'limit': 5},
          backends: [BackendSpec(id: 'searxng_json', execute: _search)],
        ),
      };

  Future<List<RawFeedItem>> _search(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final base = ctx.settings.searxngBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final query = params['query'].toString().trim();
    final limit = ((params['limit'] as num?)?.toInt() ?? 8).clamp(1, 20);

    final res = await dio.get<dynamic>(
      '$base/search',
      queryParameters: {'q': query, 'format': 'json'},
      options: Options(receiveTimeout: ctx.remainingTime),
    );
    final list = (res.data is Map && res.data['results'] is List)
        ? res.data['results'] as List
        : const [];
    final now = DateTime.now();
    return list.whereType<Map>().take(limit).map((raw) {
      final title = (raw['title'] ?? '').toString().trim();
      final url = (raw['url'] ?? '').toString().trim();
      return RawFeedItem(
        sourceId: id,
        sourceName: name,
        title: title.isEmpty ? url : title,
        url: url,
        snippet: (raw['content'] ?? '').toString().trim(),
        publishedAt: DateTime.tryParse((raw['publishedDate'] ?? '').toString()) ?? now,
        fetchedAt: now,
        dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: title, sourceId: id),
        access: 'public',
        contentScope: 'search_results',
      );
    }).where((e) => e.url.isNotEmpty).toList();
  }
}
