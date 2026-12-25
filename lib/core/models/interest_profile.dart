import 'dart:convert';
import 'package:crypto/crypto.dart';

/// 从用户关注点自然语言提取出的结构化兴趣标签（带 Hash 缓存）
class InterestTag {
  final String name;
  final String description;
  final double weight; // 0.2 ~ 2.0

  const InterestTag({
    required this.name,
    required this.description,
    this.weight = 1.0,
  });

  InterestTag copyWith({String? name, String? description, double? weight}) {
    return InterestTag(
      name: name ?? this.name,
      description: description ?? this.description,
      weight: weight ?? this.weight,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'description': description,
        'weight': weight,
      };

  factory InterestTag.fromJson(Map<String, dynamic> json) {
    return InterestTag(
      name: (json['name'] ?? json['tag'] ?? '').toString().trim(),
      description: (json['description'] ?? '').toString().trim(),
      weight: ((json['weight'] as num?)?.toDouble() ?? 1.0).clamp(0.2, 2.0),
    );
  }
}

/// 用户关注点画像（USER_INTERESTS）：驱动抓取词、L1/L2 筛选及反馈闭环
class InterestProfile {
  /// 用户自然语言描述的关注方向
  final String rawInterestsText;

  /// 负向屏蔽关键词/主题（不感兴趣反馈自动写入）
  final List<String> negativeKeywords;

  /// 正向强化关键词（多看这类/收藏自动加权）
  final List<String> boostedKeywords;

  /// 信息源偏好权重 sourceId -> weight (0.3 ~ 2.0)
  final Map<String, double> sourceWeights;

  /// 缓存的结构化标签与对应的兴趣文本 Hash
  final List<InterestTag> cachedTags;
  final String? cachedHash;

  /// L1 筛选最低过线分数 (0~10)
  final double minScoreThreshold;

  /// Balanced Digest 单标签最大占比 (0.1~1.0)
  final double maxPerTagRatio;

  const InterestProfile({
    required this.rawInterestsText,
    this.negativeKeywords = const [],
    this.boostedKeywords = const [],
    this.sourceWeights = const {},
    this.cachedTags = const [],
    this.cachedHash,
    this.minScoreThreshold = 5.5,
    this.maxPerTagRatio = 0.45,
  });

  factory InterestProfile.defaultProfile() {
    return const InterestProfile(
      rawInterestsText: 'AI Agent 与大模型最新进展、端侧推理与开源工具、独立开发与科技产品动态',
      negativeKeywords: ['明星八卦', '软文推广', '标题党'],
      boostedKeywords: ['开源', '架构', '发布'],
      cachedTags: [
        InterestTag(name: 'AI与Agent', description: '大模型、Agent架构、工具生态与最新开源发布', weight: 1.2),
        InterestTag(name: '开发与工程', description: '实用开源项目、移动端/端侧工程实践与性能方案', weight: 1.0),
        InterestTag(name: '科技产品', description: '有真实信息增量的新产品、行业关键变化', weight: 0.9),
      ],
    );
  }

  /// 计算规范化后的关注点内容 Hash（仅内容变更时重跑标签提取）
  String computeHash() {
    final normalizedLines = rawInterestsText
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && !e.startsWith('#'))
        .join('\n');
    final neg = [...negativeKeywords]..sort();
    final boost = [...boostedKeywords]..sort();
    final payload = '$normalizedLines||neg:${neg.join(",")}||boost:${boost.join(",")}';
    return md5.convert(utf8.encode(payload)).toString();
  }

  /// 是否需要重新调用 L1 模型提取结构化标签
  bool get needsTagExtraction => cachedTags.isEmpty || cachedHash != computeHash();

  /// 从关注点与标签自动生成搜索关键词（供平行搜索源使用）
  List<String> deriveSearchQueries({int maxQueries = 3}) {
    final queries = <String>[];
    for (final tag in cachedTags) {
      if (tag.name.isNotEmpty) {
        queries.add(tag.name);
      }
      if (queries.length >= maxQueries) break;
    }
    if (queries.isEmpty) {
      final parts = rawInterestsText
          .split(RegExp(r'[,，、\n；;]+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty);
      queries.addAll(parts.take(maxQueries));
    }
    return queries.isEmpty ? ['AI Agent 开源'] : queries;
  }

  InterestProfile copyWith({
    String? rawInterestsText,
    List<String>? negativeKeywords,
    List<String>? boostedKeywords,
    Map<String, double>? sourceWeights,
    List<InterestTag>? cachedTags,
    String? cachedHash,
    double? minScoreThreshold,
    double? maxPerTagRatio,
  }) {
    return InterestProfile(
      rawInterestsText: rawInterestsText ?? this.rawInterestsText,
      negativeKeywords: negativeKeywords ?? this.negativeKeywords,
      boostedKeywords: boostedKeywords ?? this.boostedKeywords,
      sourceWeights: sourceWeights ?? this.sourceWeights,
      cachedTags: cachedTags ?? this.cachedTags,
      cachedHash: cachedHash ?? this.cachedHash,
      minScoreThreshold: minScoreThreshold ?? this.minScoreThreshold,
      maxPerTagRatio: maxPerTagRatio ?? this.maxPerTagRatio,
    );
  }

  Map<String, dynamic> toJson() => {
        'rawInterestsText': rawInterestsText,
        'negativeKeywords': negativeKeywords,
        'boostedKeywords': boostedKeywords,
        'sourceWeights': sourceWeights,
        'cachedTags': cachedTags.map((e) => e.toJson()).toList(),
        'cachedHash': cachedHash,
        'minScoreThreshold': minScoreThreshold,
        'maxPerTagRatio': maxPerTagRatio,
      };

  factory InterestProfile.fromJson(Map<String, dynamic> json) {
    final weightsRaw = (json['sourceWeights'] as Map?) ?? const {};
    final weights = <String, double>{};
    for (final entry in weightsRaw.entries) {
      final v = (entry.value as num?)?.toDouble();
      if (v != null) weights[entry.key.toString()] = v;
    }
    final tagsRaw = (json['cachedTags'] as List?) ?? const [];
    return InterestProfile(
      rawInterestsText: (json['rawInterestsText'] ?? '').toString(),
      negativeKeywords: ((json['negativeKeywords'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      boostedKeywords: ((json['boostedKeywords'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      sourceWeights: weights,
      cachedTags: tagsRaw
          .whereType<Map>()
          .map((e) => InterestTag.fromJson(Map<String, dynamic>.from(e)))
          .where((t) => t.name.isNotEmpty)
          .toList(),
      cachedHash: json['cachedHash']?.toString(),
      minScoreThreshold: (json['minScoreThreshold'] as num?)?.toDouble() ?? 5.5,
      maxPerTagRatio: (json['maxPerTagRatio'] as num?)?.toDouble() ?? 0.45,
    );
  }
}
