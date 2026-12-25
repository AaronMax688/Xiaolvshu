import 'dart:io';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:xml/xml.dart';

import '../../models/feed_item.dart';
import '../../models/source_models.dart';
import '../rsshub_templates.dart';
import '../source_registry.dart';
import '../url_normalizer.dart';

/// RSS 2.0 / Atom 开放订阅源
class RssFeedSource extends InfoSource {
  final Dio dio;
  RssFeedSource({required this.dio});

  @override
  String get id => 'rss';

  @override
  String get name => 'RSS / Atom 订阅';

  @override
  String get description => '直连公开 RSS 2.0 与 Atom 订阅源，零风控、稳定高效';

  @override
  Future<({bool configured, String? hint})> checkConfigured(SourceExecutionContext ctx) async {
    if (ctx.settings.customRssUrls.isEmpty) {
      return (configured: false, hint: '尚未添加自定义 RSS 链接，可在「信息源」页添加');
    }
    return (configured: true, hint: null);
  }

  @override
  Map<String, ActionSpec> get actions => {
        'timeline': ActionSpec(
          name: 'timeline',
          description: '拉取全部已订阅的 RSS/Atom 链接最新条目',
          liveTestParams: const {'limitPerFeed': 3},
          backends: [BackendSpec(id: 'rss_http', execute: _fetchConfiguredFeeds)],
        ),
      };

  Future<List<RawFeedItem>> _fetchConfiguredFeeds(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final limitPerFeed = (params['limitPerFeed'] as num?)?.toInt() ?? 10;
    final urls = (params['urls'] as List?)?.map((e) => e.toString()).toList() ??
        ctx.settings.customRssUrls;
    return fetchFeedUrls(
      dio: dio,
      urls: urls,
      sourceId: id,
      defaultSourceName: name,
      limitPerFeed: limitPerFeed,
      timeout: ctx.remainingTime,
    );
  }

  /// 通用 RSS / Atom 拉取与解析工具（供 RSS 与 RSSHub 共用）
  static Future<List<RawFeedItem>> fetchFeedUrls({
    required Dio dio,
    required List<String> urls,
    required String sourceId,
    required String defaultSourceName,
    required int limitPerFeed,
    required Duration timeout,
  }) async {
    final all = <RawFeedItem>[];
    final errors = <String>[];

    for (final rawUrl in urls) {
      final url = rawUrl.trim();
      if (url.isEmpty) continue;
      try {
        final res = await dio.get<String>(
          url,
          options: Options(
            responseType: ResponseType.plain,
            receiveTimeout: timeout,
            headers: const {'User-Agent': 'Xiaolvshu/0.1 (RSS Reader)'},
          ),
        );
        final body = res.data ?? '';
        if (body.trim().isEmpty) continue;
        all.addAll(
          parseFeedXml(
            xmlString: body,
            sourceId: sourceId,
            fallbackSourceName: defaultSourceName,
            limit: limitPerFeed,
          ),
        );
      } catch (e) {
        errors.add('$url: $e');
      }
    }

    if (all.isEmpty && errors.isNotEmpty) {
      throw InfoError(
        code: InfoErrorCode.upstreamBroken,
        message: '全部订阅源拉取失败（${errors.first}）',
        hint: '请检查 RSS 链接或 RSSHub 实例地址是否可访问',
      );
    }
    return all;
  }

  /// 纯解析函数（便于单元测试直接验证 RSS 2.0 & Atom 解析）
  static List<RawFeedItem> parseFeedXml({
    required String xmlString,
    required String sourceId,
    required String fallbackSourceName,
    int limit = 20,
  }) {
    final doc = XmlDocument.parse(xmlString);
    final now = DateTime.now();
    final items = <RawFeedItem>[];

    // 1) RSS 2.0 (<rss><channel><item>)
    final channel = doc.findAllElements('channel').firstOrNull;
    if (channel != null) {
      final feedTitle = channel.getElement('title')?.innerText.trim() ?? fallbackSourceName;
      for (final itemEl in channel.findElements('item').take(limit)) {
        final title = itemEl.getElement('title')?.innerText.trim() ?? '';
        final link = itemEl.getElement('link')?.innerText.trim() ?? '';
        if (title.isEmpty && link.isEmpty) continue;
        final rawDesc = itemEl.getElement('content:encoded')?.innerText ??
            itemEl.getElement('description')?.innerText ??
            '';
        final plainText = _stripHtml(rawDesc);
        final cover = _extractImgFromHtml(rawDesc) ?? _extractEnclosureCover(itemEl);
        final pubRaw = itemEl.getElement('pubDate')?.innerText.trim();
        final author = itemEl.getElement('author')?.innerText.trim() ??
            itemEl.getElement('dc:creator')?.innerText.trim();

        items.add(
          RawFeedItem(
            sourceId: sourceId,
            sourceName: feedTitle.isEmpty ? fallbackSourceName : feedTitle,
            title: title.isEmpty ? link : title,
            url: link,
            author: author,
            snippet: plainText.length > 260 ? '${plainText.substring(0, 260)}...' : plainText,
            content: plainText.length > 260 ? plainText : null,
            cover: cover,
            publishedAt: _parseRssDate(pubRaw) ?? now,
            fetchedAt: now,
            dedupeKey: UrlNormalizer.dedupeKey(url: link, fallbackTitle: title, sourceId: sourceId),
            access: 'public',
            contentScope: plainText.length > 400 ? 'full' : 'snippet',
            completenessVerified: plainText.length > 400,
          ),
        );
      }
      return items;
    }

    // 2) Atom (<feed><entry>)
    final feed = doc.findAllElements('feed').firstOrNull;
    if (feed != null) {
      final feedTitle = feed.getElement('title')?.innerText.trim() ?? fallbackSourceName;
      for (final entry in feed.findElements('entry').take(limit)) {
        final title = entry.getElement('title')?.innerText.trim() ?? '';
        String link = '';
        for (final l in entry.findElements('link')) {
          final rel = l.getAttribute('rel');
          final href = l.getAttribute('href') ?? '';
          if (href.isNotEmpty && (rel == null || rel == 'alternate')) {
            link = href;
            break;
          }
        }
        if (title.isEmpty && link.isEmpty) continue;
        final rawDesc = entry.getElement('content')?.innerText ??
            entry.getElement('summary')?.innerText ??
            '';
        final plainText = _stripHtml(rawDesc);
        final cover = _extractImgFromHtml(rawDesc);
        final pubRaw = entry.getElement('published')?.innerText.trim() ??
            entry.getElement('updated')?.innerText.trim();
        final author = entry.getElement('author')?.getElement('name')?.innerText.trim();

        items.add(
          RawFeedItem(
            sourceId: sourceId,
            sourceName: feedTitle.isEmpty ? fallbackSourceName : feedTitle,
            title: title.isEmpty ? link : title,
            url: link,
            author: author,
            snippet: plainText.length > 260 ? '${plainText.substring(0, 260)}...' : plainText,
            content: plainText.length > 260 ? plainText : null,
            cover: cover,
            publishedAt: _parseRssDate(pubRaw) ?? now,
            fetchedAt: now,
            dedupeKey: UrlNormalizer.dedupeKey(url: link, fallbackTitle: title, sourceId: sourceId),
            access: 'public',
            contentScope: plainText.length > 400 ? 'full' : 'snippet',
            completenessVerified: plainText.length > 400,
          ),
        );
      }
    }

    return items;
  }

  static String _stripHtml(String raw) {
    if (raw.trim().isEmpty) return '';
    final doc = html_parser.parseFragment(raw);
    return (doc.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static CoverImage? _extractImgFromHtml(String raw) {
    if (raw.isEmpty || !raw.contains('<img')) return null;
    final frag = html_parser.parseFragment(raw);
    final img = frag.querySelector('img');
    final src = img?.attributes['src']?.trim();
    if (src == null || src.isEmpty || !src.startsWith('http')) return null;
    final w = int.tryParse(img?.attributes['width'] ?? '') ?? 640;
    final h = int.tryParse(img?.attributes['height'] ?? '') ?? 420;
    return CoverImage(url: src, width: w, height: h);
  }

  static CoverImage? _extractEnclosureCover(XmlElement itemEl) {
    final enc = itemEl.getElement('enclosure');
    if (enc == null) return null;
    final type = enc.getAttribute('type') ?? '';
    final url = enc.getAttribute('url') ?? '';
    if (type.startsWith('image/') && url.startsWith('http')) {
      return CoverImage(url: url, width: 640, height: 420);
    }
    return null;
  }

  static DateTime? _parseRssDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final iso = DateTime.tryParse(raw);
    if (iso != null) return iso;
    try {
      return HttpDate.parse(raw);
    } catch (_) {
      return null;
    }
  }
}

/// RSSHub 内置模板订阅源（根据用户填写的公共/自建 RSSHub 实例自动拼接路由）
class RssHubSource extends InfoSource {
  final Dio dio;
  RssHubSource({required this.dio});

  @override
  String get id => 'rsshub';

  @override
  String get name => 'RSSHub 模板订阅';

  @override
  String get description => '内置 B站/知乎/微博/少数派/36Kr/掘金路由模板，填入实例域名即用';

  @override
  Future<({bool configured, String? hint})> checkConfigured(SourceExecutionContext ctx) async {
    if (ctx.settings.rssHubBaseUrl.trim().isEmpty) {
      return (configured: false, hint: '请先在设置中填写 RSSHub 实例地址');
    }
    if (ctx.settings.enabledRssHubRoutes.isEmpty) {
      return (configured: false, hint: '尚未启用任何 RSSHub 路由模板，请在「信息源」页勾选');
    }
    return (configured: true, hint: null);
  }

  @override
  Map<String, ActionSpec> get actions => {
        'timeline': ActionSpec(
          name: 'timeline',
          description: '拉取已勾选的 RSSHub 路由模板',
          liveTestParams: const {'limitPerFeed': 3},
          backends: [BackendSpec(id: 'rsshub_http', execute: _fetch)],
        ),
      };

  Future<List<RawFeedItem>> _fetch(
    Map<String, dynamic> params,
    SourceExecutionContext ctx,
  ) async {
    final base = ctx.settings.rssHubBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final routes = ctx.settings.enabledRssHubRoutes;
    final urls = routes.map((r) {
      final clean = r.startsWith('/') ? r : '/$r';
      return '$base$clean';
    }).toList();

    // 若是在体检时且用户未勾选路由，拿默认模板第一个做探针
    if (urls.isEmpty) {
      urls.add(RssHubTemplates.builtin.first.buildUrl(base));
    }

    return RssFeedSource.fetchFeedUrls(
      dio: dio,
      urls: urls,
      sourceId: id,
      defaultSourceName: name,
      limitPerFeed: (params['limitPerFeed'] as num?)?.toInt() ?? 8,
      timeout: ctx.remainingTime,
    );
  }
}
