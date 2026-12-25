import 'package:dio/dio.dart';

import '../../models/feed_item.dart';
import '../../models/source_models.dart';
import '../../storage/secure_key_store.dart';
import '../article_extractor.dart';
import '../source_registry.dart';
import '../url_normalizer.dart';
import 'deepseek_search_source.dart';

/// Hacker News 开放源（首选 Algolia API → 回退 Firebase 官方 API）
class HackerNewsSource extends InfoSource {
  final Dio dio;
  HackerNewsSource({required this.dio});

  @override
  String get id => 'hackernews';

  @override
  String get name => 'Hacker News';

  @override
  String get description => '全球硬核科技与工程讨论社区（Algolia → Firebase 自动回退）';

  @override
  Map<String, ActionSpec> get actions => {
        'top': ActionSpec(
          name: 'top',
          description: '获取 Hacker News 热门与高讨论度条目',
          liveTestParams: const {'limit': 5},
          backends: [
            BackendSpec(id: 'hn_algolia', execute: _fetchAlgolia),
            BackendSpec(id: 'hn_firebase', execute: _fetchFirebase),
          ],
        ),
        'search': ActionSpec(
          name: 'search',
          description: '按关键词搜索 Hacker News',
          requiredParams: const ['query'],
          liveTestParams: const {'query': 'LLM', 'limit': 5},
          backends: [
            BackendSpec(id: 'hn_algolia_search', execute: _fetchAlgolia),
          ],
        ),
      };

  Future<List<RawFeedItem>> _fetchAlgolia(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final query = (params['query'] ?? '').toString().trim();
    final limit = ((params['limit'] as num?)?.toInt() ?? 12).clamp(1, 30);

    final res = await dio.get<dynamic>(
      query.isEmpty
          ? 'https://hn.algolia.com/api/v1/search?tags=front_page&hitsPerPage=$limit'
          : 'https://hn.algolia.com/api/v1/search_by_date',
      queryParameters: query.isEmpty ? null : {'query': query, 'tags': 'story', 'hitsPerPage': limit},
      options: Options(receiveTimeout: ctx.remainingTime),
    );

    final hits = (res.data is Map && res.data['hits'] is List) ? res.data['hits'] as List : const [];
    final now = DateTime.now();
    return hits.whereType<Map>().map((h) {
      final title = (h['title'] ?? '').toString().trim();
      final objectId = (h['objectID'] ?? '').toString();
      final url = ((h['url'] ?? '').toString().trim().isNotEmpty)
          ? h['url'].toString().trim()
          : 'https://news.ycombinator.com/item?id=$objectId';
      final points = (h['points'] as num?)?.toInt() ?? 0;
      final comments = (h['num_comments'] as num?)?.toInt() ?? 0;
      final createdAt = DateTime.tryParse((h['created_at'] ?? '').toString()) ?? now;

      return RawFeedItem(
        sourceId: id,
        sourceName: name,
        title: title,
        url: url,
        author: h['author']?.toString(),
        snippet: 'HN 热度 $points 分 · $comments 条评论',
        publishedAt: createdAt,
        fetchedAt: now,
        dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: title, sourceId: id),
        access: 'public',
        contentScope: 'snippet',
        rawMeta: {'points': points, 'comments': comments, 'hn_id': objectId},
      );
    }).where((e) => e.title.isNotEmpty).toList();
  }

  Future<List<RawFeedItem>> _fetchFirebase(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final limit = ((params['limit'] as num?)?.toInt() ?? 10).clamp(1, 20);
    final idsRes = await dio.get<dynamic>(
      'https://hacker-news.firebaseio.com/v0/topstories.json',
      options: Options(receiveTimeout: ctx.remainingTime),
    );
    final ids = (idsRes.data is List ? idsRes.data as List : const []).take(limit).toList();
    final now = DateTime.now();
    final results = <RawFeedItem>[];

    for (final rawId in ids) {
      final itemRes = await dio.get<dynamic>(
        'https://hacker-news.firebaseio.com/v0/item/$rawId.json',
        options: Options(receiveTimeout: ctx.remainingTime),
      );
      if (itemRes.data is! Map) continue;
      final m = itemRes.data as Map;
      final title = (m['title'] ?? '').toString().trim();
      if (title.isEmpty) continue;
      final url = (m['url'] ?? 'https://news.ycombinator.com/item?id=$rawId').toString();
      final ts = (m['time'] as num?)?.toInt();
      results.add(
        RawFeedItem(
          sourceId: id,
          sourceName: name,
          title: title,
          url: url,
          author: m['by']?.toString(),
          snippet: 'HN 热度 ${m['score'] ?? 0} 分 · ${m['descendants'] ?? 0} 条评论',
          publishedAt: ts != null ? DateTime.fromMillisecondsSinceEpoch(ts * 1000) : now,
          fetchedAt: now,
          dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: title, sourceId: id),
          access: 'public',
          contentScope: 'snippet',
        ),
      );
    }
    return results;
  }
}

/// GitHub 开放源（按关键词检索最近热门仓库）
class GitHubSource extends InfoSource {
  final Dio dio;
  GitHubSource({required this.dio});

  @override
  String get id => 'github';

  @override
  String get name => 'GitHub 开源项目';

  @override
  String get description => '检索近期活跃且高星的开源仓库（可选填 GitHub Token 提高限额）';

  @override
  Map<String, ActionSpec> get actions => {
        'search': ActionSpec(
          name: 'search',
          description: '按关注关键词检索近期活跃开源项目',
          liveTestParams: const {'query': 'agent', 'limit': 5},
          backends: [BackendSpec(id: 'github_rest_api', execute: _searchRepos)],
        ),
      };

  Future<List<RawFeedItem>> _searchRepos(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final query = (params['query'] ?? 'ai agent').toString().trim();
    final limit = ((params['limit'] as num?)?.toInt() ?? 10).clamp(1, 20);
    final token = (await ctx.keyStore.read(SecretKeyNames.githubToken))?.trim();

    final headers = <String, String>{
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'Xiaolvshu/0.1',
    };
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }

    final since = DateTime.now().subtract(const Duration(days: 30));
    final sinceStr =
        '${since.year}-${since.month.toString().padLeft(2, '0')}-${since.day.toString().padLeft(2, '0')}';

    final res = await dio.get<dynamic>(
      'https://api.github.com/search/repositories',
      queryParameters: {
        'q': '$query pushed:>=$sinceStr',
        'sort': 'stars',
        'order': 'desc',
        'per_page': limit,
      },
      options: Options(headers: headers, receiveTimeout: ctx.remainingTime),
    );

    final list = (res.data is Map && res.data['items'] is List) ? res.data['items'] as List : const [];
    final now = DateTime.now();
    return list.whereType<Map>().map((repo) {
      final fullName = (repo['full_name'] ?? '').toString();
      final desc = (repo['description'] ?? '').toString().trim();
      final url = (repo['html_url'] ?? '').toString();
      final stars = (repo['stargazers_count'] as num?)?.toInt() ?? 0;
      final lang = (repo['language'] ?? '').toString();
      final updatedAt = DateTime.tryParse((repo['pushed_at'] ?? '').toString()) ?? now;

      return RawFeedItem(
        sourceId: id,
        sourceName: name,
        title: '$fullName ★$stars${lang.isNotEmpty ? " [$lang]" : ""}',
        url: url,
        author: repo['owner'] is Map ? (repo['owner'] as Map)['login']?.toString() : null,
        snippet: desc.isEmpty ? 'GitHub 近期活跃开源项目' : desc,
        publishedAt: updatedAt,
        fetchedAt: now,
        dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: fullName, sourceId: id),
        access: 'public',
        contentScope: 'snippet',
        rawMeta: {'stars': stars, 'language': lang},
      );
    }).where((e) => e.url.isNotEmpty).toList();
  }
}

/// V2EX 公开热榜源
class V2exSource extends InfoSource {
  final Dio dio;
  V2exSource({required this.dio});

  @override
  String get id => 'v2ex';

  @override
  String get name => 'V2EX 热门';

  @override
  String get description => '中文开发者与极客社区公开热门话题接口';

  @override
  Map<String, ActionSpec> get actions => {
        'hot': ActionSpec(
          name: 'hot',
          description: '获取 V2EX 热门主题',
          liveTestParams: const {'limit': 5},
          backends: [BackendSpec(id: 'v2ex_public_api', execute: _fetchHot)],
        ),
      };

  Future<List<RawFeedItem>> _fetchHot(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final limit = ((params['limit'] as num?)?.toInt() ?? 12).clamp(1, 30);
    final res = await dio.get<dynamic>(
      'https://www.v2ex.com/api/topics/hot.json',
      options: Options(receiveTimeout: ctx.remainingTime),
    );
    final list = res.data is List ? res.data as List : const [];
    final now = DateTime.now();

    return list.whereType<Map>().take(limit).map((t) {
      final title = (t['title'] ?? '').toString().trim();
      final url = (t['url'] ?? '').toString().trim();
      final content = (t['content'] ?? '').toString().trim();
      final created = (t['created'] as num?)?.toInt();
      final nodeTitle = t['node'] is Map ? (t['node'] as Map)['title']?.toString() : null;
      final replies = (t['replies'] as num?)?.toInt() ?? 0;

      return RawFeedItem(
        sourceId: id,
        sourceName: nodeTitle != null ? 'V2EX · $nodeTitle' : name,
        title: title,
        url: url,
        author: t['member'] is Map ? (t['member'] as Map)['username']?.toString() : null,
        snippet: content.isNotEmpty
            ? (content.length > 220 ? '${content.substring(0, 220)}...' : content)
            : 'V2EX 热议话题 · $replies 条回复',
        content: content.isNotEmpty ? content : null,
        publishedAt: created != null ? DateTime.fromMillisecondsSinceEpoch(created * 1000) : now,
        fetchedAt: now,
        dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: title, sourceId: id),
        access: 'public',
        contentScope: content.isNotEmpty ? 'full' : 'snippet',
        completenessVerified: content.isNotEmpty,
      );
    }).where((e) => e.url.isNotEmpty).toList();
  }
}

/// 网页正文提取源（首选 Dart 原生 Defuddle/Readability → 失败/空壳自动回退 DeepSeek /v1/tools/fetch）
class WebArticleSource extends InfoSource {
  final Dio dio;
  final DeepSeekSearchSource deepSeekFallback;

  WebArticleSource({
    required this.dio,
    required this.deepSeekFallback,
  });

  @override
  String get id => 'web_article';

  @override
  String get name => '网页正文提取';

  @override
  String get description => '端侧 Dart Readability 算法提取正文，遇空壳/验证页自动回退 DeepSeek Fetch';

  @override
  Map<String, ActionSpec> get actions => {
        'read': ActionSpec(
          name: 'read',
          description: '提取指定 URL 的干净正文与封面图',
          requiredParams: const ['url'],
          timeout: const Duration(seconds: 30),
          liveTestParams: const {'url': 'https://example.com'},
          backends: [
            BackendSpec(id: 'local_dart_readability', execute: _extractLocal),
            BackendSpec(id: 'deepseek_fetch_fallback', execute: _extractViaDeepSeek),
          ],
        ),
      };

  Future<List<RawFeedItem>> _extractLocal(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final url = params['url'].toString().trim();
    final res = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        receiveTimeout: ctx.remainingTime,
        headers: const {
          'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36',
          'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        },
      ),
    );
    final html = res.data ?? '';
    final extracted = ArticleExtractor.extract(html, pageUrl: url);
    if (extracted.isBlockedOrShell) {
      throw InfoError(
        code: InfoErrorCode.upstreamBroken,
        message: extracted.blockReason ?? '本地正文提取失败',
        hint: '自动回退至云端正文抓取后端',
      );
    }
    final now = DateTime.now();
    return [
      RawFeedItem(
        sourceId: id,
        sourceName: name,
        title: extracted.title.isEmpty ? url : extracted.title,
        url: url,
        author: extracted.author,
        snippet: extracted.text.length > 260 ? '${extracted.text.substring(0, 260)}...' : extracted.text,
        content: extracted.text,
        cover: extracted.cover,
        publishedAt: now,
        fetchedAt: now,
        dedupeKey: UrlNormalizer.dedupeKey(url: url, fallbackTitle: extracted.title, sourceId: id),
        access: 'public',
        contentScope: 'page_text',
        completenessVerified: true,
      ),
    ];
  }

  Future<List<RawFeedItem>> _extractViaDeepSeek(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final check = await deepSeekFallback.checkConfigured(ctx);
    if (!check.configured) {
      throw InfoError(
        code: InfoErrorCode.needSetup,
        message: '本地提取受限且未启用 DeepSeek Fetch 回退',
        hint: check.hint ?? '配置 DeepSeek API Key 可增强难抓页面的正文提取',
      );
    }
    final fetchAction = deepSeekFallback.actions['fetch']!;
    return fetchAction.backends.first.execute(params, ctx);
  }
}
