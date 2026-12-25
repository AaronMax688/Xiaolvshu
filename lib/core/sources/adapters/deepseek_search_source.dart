import 'package:dio/dio.dart';

import '../../models/feed_item.dart';
import '../../models/source_models.dart';
import '../../storage/secure_key_store.dart';
import '../source_registry.dart';
import '../url_normalizer.dart';

/// DeepSeek 官方独立联网工具源（POST /v1/tools/search 与 /v1/tools/fetch）
/// 与 Tavily / Exa / 博查 / RSS / GitHub 等平行并列
class DeepSeekSearchSource extends InfoSource {
  final Dio dio;

  DeepSeekSearchSource({required this.dio});

  @override
  String get id => 'deepseek_search';

  @override
  String get name => 'DeepSeek 联网检索';

  @override
  String get description => '调用 DeepSeek 官方 Search & Fetch API 进行实时全网检索与正文抓取';

  @override
  bool get requiresApiKey => true;

  @override
  Future<({bool configured, String? hint})> checkConfigured(SourceExecutionContext ctx) async {
    if (!ctx.settings.enableDeepSeekSearchSource) {
      return (configured: false, hint: '已在设置中关闭 DeepSeek 联网检索源');
    }
    final key = await ctx.keyStore.readModelKey(SecretKeyNames.deepSeekApiKey);
    if (key == null || key.isEmpty) {
      return (configured: false, hint: '请在「设置」中填写 DeepSeek API Key');
    }
    return (configured: true, hint: null);
  }

  @override
  Map<String, ActionSpec> get actions => {
        'search': ActionSpec(
          name: 'search',
          description: '使用 DeepSeek /v1/tools/search 检索全网信息',
          requiredParams: const ['query'],
          timeout: const Duration(seconds: 30),
          liveTestParams: const {'query': 'AI Agent 开源', 'limit': 5},
          backends: [
            BackendSpec(id: 'deepseek_tools_search', execute: _search),
          ],
        ),
        'fetch': ActionSpec(
          name: 'fetch',
          description: '使用 DeepSeek /v1/tools/fetch 抓取单页 Markdown 正文',
          requiredParams: const ['url'],
          timeout: const Duration(seconds: 30),
          backends: [
            BackendSpec(id: 'deepseek_tools_fetch', execute: _fetchUrl),
          ],
        ),
      };

  Future<List<RawFeedItem>> _search(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final key = await ctx.keyStore.readModelKey(SecretKeyNames.deepSeekApiKey);
    if (key == null || key.isEmpty) {
      throw InfoError(
        code: InfoErrorCode.needSetup,
        message: '未配置 DeepSeek API Key',
        hint: '请先在设置中配置 DeepSeek API Key',
      );
    }

    final query = params['query'].toString().trim();
    final limit = ((params['limit'] as num?)?.toInt() ?? 8).clamp(1, 20);
    final needContent = params['need_content'] as bool? ?? false;

    final response = await dio.post<dynamic>(
      'https://api.deepseek.com/v1/tools/search',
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
        'need_content': needContent,
      },
    );

    final data = response.data;
    final list = (data is Map && data['results'] is List)
        ? data['results'] as List
        : (data is Map && data['data'] is List ? data['data'] as List : const []);

    final now = DateTime.now();
    final items = <RawFeedItem>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final title = (raw['title'] ?? '').toString().trim();
      final url = (raw['url'] ?? raw['link'] ?? '').toString().trim();
      if (title.isEmpty || url.isEmpty) continue;
      final summary = (raw['summary'] ?? raw['snippet'] ?? '').toString().trim();
      final content = raw['content']?.toString().trim();
      final publishedRaw = raw['published_at'] ?? raw['published_time'] ?? raw['date'];
      final publishedAt = _parseDate(publishedRaw) ?? now;

      items.add(
        RawFeedItem(
          sourceId: id,
          sourceName: name,
          title: title,
          url: url,
          author: raw['site_name']?.toString() ?? raw['source']?.toString(),
          snippet: summary,
          content: (content != null && content.isNotEmpty) ? content : null,
          publishedAt: publishedAt,
          fetchedAt: now,
          dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: title, sourceId: id),
          access: 'authorized',
          contentScope: (content != null && content.isNotEmpty) ? 'page_text' : 'search_results',
          completenessVerified: content != null && content.isNotEmpty,
          rawMeta: Map<String, dynamic>.from(raw),
        ),
      );
    }
    return items;
  }

  Future<List<RawFeedItem>> _fetchUrl(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final key = await ctx.keyStore.readModelKey(SecretKeyNames.deepSeekApiKey);
    if (key == null || key.isEmpty) {
      throw InfoError(
        code: InfoErrorCode.needSetup,
        message: '未配置 DeepSeek API Key，无法使用 Fetch 回退',
        hint: '请先在设置中配置 DeepSeek API Key',
      );
    }
    final url = params['url'].toString().trim();
    final response = await dio.post<dynamic>(
      'https://api.deepseek.com/v1/tools/fetch',
      options: Options(
        headers: {
          'Authorization': 'Bearer $key',
          'Content-Type': 'application/json',
        },
        receiveTimeout: ctx.remainingTime,
      ),
      data: {'url': url},
    );

    final data = response.data is Map ? Map<String, dynamic>.from(response.data as Map) : <String, dynamic>{};
    final content = (data['content'] ?? data['markdown'] ?? '').toString().trim();
    if (content.isEmpty) {
      throw InfoError(
        code: InfoErrorCode.upstreamBroken,
        message: 'DeepSeek Fetch 未返回正文内容',
        hint: '目标页面可能需要登录或限制抓取',
      );
    }
    final now = DateTime.now();
    final title = (data['title'] ?? url).toString().trim();
    return [
      RawFeedItem(
        sourceId: id,
        sourceName: name,
        title: title,
        url: url,
        snippet: content.length > 200 ? content.substring(0, 200) : content,
        content: content,
        publishedAt: now,
        fetchedAt: now,
        dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: title, sourceId: id),
        access: 'authorized',
        contentScope: 'page_text',
        completenessVerified: true,
        rawMeta: data,
      ),
    ];
  }

  DateTime? _parseDate(Object? raw) {
    if (raw == null) return null;
    if (raw is int) {
      return raw > 1000000000000
          ? DateTime.fromMillisecondsSinceEpoch(raw)
          : DateTime.fromMillisecondsSinceEpoch(raw * 1000);
    }
    return DateTime.tryParse(raw.toString());
  }
}
