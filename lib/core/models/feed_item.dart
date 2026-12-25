import 'dart:convert';

/// 信息条目的来源新鲜度状态（借鉴小红书弱网缓存标记）
enum FeedItemOrigin {
  fresh,
  cached,
  stale,
  placeholder,
}

/// 刷新/拉取触发原因（全链路可观测，借鉴小红书 reason code）
enum RefreshReason {
  coldStart,
  pullRefresh,
  loadMore,
  lowStockAutoRefill,
  netRecover,
  backgroundWorkManager,
  backgroundForegroundService,
  manualRetry,
  interestChanged,
}

/// 瀑布流卡片封面图信息（预置宽高比，杜绝滑动跳动）
class CoverImage {
  final String url;
  final int width;
  final int height;

  const CoverImage({
    required this.url,
    required this.width,
    required this.height,
  });

  double get aspectRatio {
    if (width <= 0 || height <= 0) return 1.33;
    final ratio = width / height;
    return ratio.clamp(0.65, 1.85);
  }

  Map<String, dynamic> toJson() => {
        'url': url,
        'width': width,
        'height': height,
      };

  factory CoverImage.fromJson(Map<String, dynamic> json) {
    return CoverImage(
      url: (json['url'] ?? '').toString(),
      width: (json['width'] as num?)?.toInt() ?? 400,
      height: (json['height'] as num?)?.toInt() ?? 300,
    );
  }
}

/// 原始抓取条目（所有平行信息源统一归一化到此结构）
class RawFeedItem {
  final String sourceId;
  final String sourceName;
  final String title;
  final String url;
  final String? author;
  final String snippet;
  final String? content;
  final CoverImage? cover;
  final DateTime publishedAt;
  final DateTime fetchedAt;
  final String dedupeKey;
  final String access; // 'public' | 'authorized'
  final String contentScope; // 'full' | 'search_results' | 'page_text' | 'snippet'
  final bool completenessVerified;
  final Map<String, dynamic> rawMeta;

  const RawFeedItem({
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.url,
    this.author,
    this.snippet = '',
    this.content,
    this.cover,
    required this.publishedAt,
    required this.fetchedAt,
    required this.dedupeKey,
    this.access = 'public',
    this.contentScope = 'snippet',
    this.completenessVerified = false,
    this.rawMeta = const {},
  });
}

/// 已入库并呈现在瀑布流中的条目模型
class FeedItem {
  final String id;
  final String dedupeKey;
  final String sourceId;
  final String sourceName;
  final String title;
  final String url;
  final String? author;
  final String summary;
  final String? fullContent;
  final String? aiDeepAnalysis;
  final CoverImage? cover;
  final double score;
  final String scoreReason;
  final List<String> tags;
  final List<String> evidenceUrls;
  final DateTime publishedAt;
  final DateTime fetchedAt;
  final FeedItemOrigin origin;
  final bool isRead;
  final bool isBookmarked;
  final int feedback; // -1 不感兴趣, 0 无, 1 多看这类

  const FeedItem({
    required this.id,
    required this.dedupeKey,
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.url,
    this.author,
    required this.summary,
    this.fullContent,
    this.aiDeepAnalysis,
    this.cover,
    required this.score,
    this.scoreReason = '',
    this.tags = const [],
    this.evidenceUrls = const [],
    required this.publishedAt,
    required this.fetchedAt,
    this.origin = FeedItemOrigin.fresh,
    this.isRead = false,
    this.isBookmarked = false,
    this.feedback = 0,
  });

  FeedItem copyWith({
    String? summary,
    String? fullContent,
    String? aiDeepAnalysis,
    CoverImage? cover,
    double? score,
    String? scoreReason,
    List<String>? tags,
    List<String>? evidenceUrls,
    FeedItemOrigin? origin,
    bool? isRead,
    bool? isBookmarked,
    int? feedback,
  }) {
    return FeedItem(
      id: id,
      dedupeKey: dedupeKey,
      sourceId: sourceId,
      sourceName: sourceName,
      title: title,
      url: url,
      author: author,
      summary: summary ?? this.summary,
      fullContent: fullContent ?? this.fullContent,
      aiDeepAnalysis: aiDeepAnalysis ?? this.aiDeepAnalysis,
      cover: cover ?? this.cover,
      score: score ?? this.score,
      scoreReason: scoreReason ?? this.scoreReason,
      tags: tags ?? this.tags,
      evidenceUrls: evidenceUrls ?? this.evidenceUrls,
      publishedAt: publishedAt,
      fetchedAt: fetchedAt,
      origin: origin ?? this.origin,
      isRead: isRead ?? this.isRead,
      isBookmarked: isBookmarked ?? this.isBookmarked,
      feedback: feedback ?? this.feedback,
    );
  }

  /// 稳定的无图占位宽高比（避免纯文字卡高度一致单调，同时不会在滚动时跳动）
  double get stableCardAspectRatio {
    if (cover != null) return cover!.aspectRatio;
    final h = id.codeUnits.fold<int>(0, (acc, c) => acc + c) % 3;
    return switch (h) {
      0 => 1.15,
      1 => 1.35,
      _ => 0.95,
    };
  }

  String encodeTags() => jsonEncode(tags);
  String encodeEvidenceUrls() => jsonEncode(evidenceUrls);
  String? encodeCover() => cover == null ? null : jsonEncode(cover!.toJson());

  Map<String, dynamic> toJson() => {
        'id': id,
        'dedupeKey': dedupeKey,
        'sourceId': sourceId,
        'sourceName': sourceName,
        'title': title,
        'url': url,
        'author': author,
        'summary': summary,
        'fullContent': fullContent,
        'aiDeepAnalysis': aiDeepAnalysis,
        'cover': cover?.toJson(),
        'score': score,
        'scoreReason': scoreReason,
        'tags': tags,
        'evidenceUrls': evidenceUrls,
        'publishedAt': publishedAt.millisecondsSinceEpoch,
        'fetchedAt': fetchedAt.millisecondsSinceEpoch,
        'origin': origin.name,
        'isRead': isRead,
        'isBookmarked': isBookmarked,
        'feedback': feedback,
      };

  factory FeedItem.fromJson(Map<String, dynamic> json) {
    return FeedItem(
      id: (json['id'] ?? '').toString(),
      dedupeKey: (json['dedupeKey'] ?? '').toString(),
      sourceId: (json['sourceId'] ?? '').toString(),
      sourceName: (json['sourceName'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      url: (json['url'] ?? '').toString(),
      author: json['author']?.toString(),
      summary: (json['summary'] ?? '').toString(),
      fullContent: json['fullContent']?.toString(),
      aiDeepAnalysis: json['aiDeepAnalysis']?.toString(),
      cover: json['cover'] is Map
          ? CoverImage.fromJson(Map<String, dynamic>.from(json['cover'] as Map))
          : null,
      score: (json['score'] as num?)?.toDouble() ?? 6.0,
      scoreReason: (json['scoreReason'] ?? '').toString(),
      tags: ((json['tags'] as List?) ?? const []).map((e) => e.toString()).toList(),
      evidenceUrls:
          ((json['evidenceUrls'] as List?) ?? const []).map((e) => e.toString()).toList(),
      publishedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['publishedAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      ),
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['fetchedAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      ),
      origin: FeedItemOrigin.values.firstWhere(
        (o) => o.name == json['origin'],
        orElse: () => FeedItemOrigin.fresh,
      ),
      isRead: json['isRead'] as bool? ?? false,
      isBookmarked: json['isBookmarked'] as bool? ?? false,
      feedback: (json['feedback'] as num?)?.toInt() ?? 0,
    );
  }
}
