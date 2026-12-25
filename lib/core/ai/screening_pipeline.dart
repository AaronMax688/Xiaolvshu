import 'dart:convert';
import 'dart:math';

import '../models/app_settings.dart';
import '../models/feed_item.dart';
import '../models/interest_profile.dart';
import '../storage/secure_key_store.dart';
import 'llm_client.dart';

/// 筛选漏斗结果统计（供 UI 展示透明反馈与降级告警）
class ScreeningOutcome {
  final List<FeedItem> acceptedItems;
  final InterestProfile updatedProfile;
  final int inputCount;
  final int afterL1Count;
  final int dedupMergedCount;
  final bool usedFallbackHeuristic;
  final String? warningMessage;

  const ScreeningOutcome({
    required this.acceptedItems,
    required this.updatedProfile,
    required this.inputCount,
    required this.afterL1Count,
    required this.dedupMergedCount,
    this.usedFallbackHeuristic = false,
    this.warningMessage,
  });
}

/// 端侧两级 AI 筛选漏斗：
/// - 阶段 A：关注点 Hash 缓存提取结构化标签（兴趣未变 0 Token）
/// - 阶段 B：L1 批量标题粗筛（默认 60 条/批，失败自动 JSON Repair）
/// - 阶段 C：L2 语义事件去重 + Balanced Digest 分类配额均衡
/// - 按需精读：用户点击卡片后才执行正文 L2 精读
class ScreeningPipeline {
  final LlmClient llmClient;
  final KeyStore keyStore;

  ScreeningPipeline({
    required this.llmClient,
    required this.keyStore,
  });

  /// 执行完整 L1 + L2 筛选流水线
  Future<ScreeningOutcome> run({
    required List<RawFeedItem> rawItems,
    required InterestProfile profile,
    required AppSettings settings,
  }) async {
    if (rawItems.isEmpty) {
      return ScreeningOutcome(
        acceptedItems: const [],
        updatedProfile: profile,
        inputCount: 0,
        afterL1Count: 0,
        dedupMergedCount: 0,
      );
    }

    final l1Key = await keyStore.readModelKey(SecretKeyNames.l1ApiKey);
    if (l1Key == null || l1Key.isEmpty) {
      final heuristic = _runHeuristicFallback(rawItems, profile);
      final balanced = applyBalancedDigest(heuristic, maxPerTagRatio: profile.maxPerTagRatio);
      return ScreeningOutcome(
        acceptedItems: balanced,
        updatedProfile: profile,
        inputCount: rawItems.length,
        afterL1Count: heuristic.length,
        dedupMergedCount: 0,
        usedFallbackHeuristic: true,
        warningMessage: '未配置模型 API Key，已降级为本地关键词与新鲜度筛选（配置 DeepSeek Key 后开启 AI 两级漏斗）',
      );
    }

    // 阶段 A：检查关注点 Hash，仅在变化时调用 L1 模型重提结构化标签
    var activeProfile = profile;
    if (profile.needsTagExtraction) {
      try {
        activeProfile = await _extractInterestTags(
          profile: profile,
          settings: settings,
          apiKey: l1Key,
        );
      } catch (_) {
        // 标签提取失败不阻断后续筛选，保留旧标签
      }
    }

    // 阶段 B：L1 批量标题粗筛
    final l1Passed = <FeedItem>[];
    String? warning;
    var usedFallback = false;
    final batchSize = settings.l1BatchSize.clamp(10, 100);

    for (var start = 0; start < rawItems.length; start += batchSize) {
      final end = min(start + batchSize, rawItems.length);
      final batch = rawItems.sublist(start, end);
      try {
        final scored = await _scoreBatchWithL1(
          batch: batch,
          profile: activeProfile,
          settings: settings,
          apiKey: l1Key,
        );
        l1Passed.addAll(scored);
      } catch (e) {
        usedFallback = true;
        warning = 'L1 AI 筛选部分批次失败（$e），已对该批降级为本地规则筛选';
        l1Passed.addAll(_runHeuristicFallback(batch, activeProfile));
      }
    }

    if (l1Passed.isEmpty) {
      return ScreeningOutcome(
        acceptedItems: const [],
        updatedProfile: activeProfile,
        inputCount: rawItems.length,
        afterL1Count: 0,
        dedupMergedCount: 0,
        usedFallbackHeuristic: usedFallback,
        warningMessage: warning,
      );
    }

    // 按分数降序排序后执行 L2 事件级语义去重
    l1Passed.sort((a, b) => b.score.compareTo(a.score));
    List<FeedItem> deduped = l1Passed;
    var mergedCount = 0;

    if (l1Passed.length >= 2) {
      try {
        final result = await _deduplicateEvents(
          items: l1Passed,
          settings: settings,
          apiKey: l1Key,
        );
        deduped = result.items;
        mergedCount = result.mergedCount;
      } catch (_) {
        // 事件去重失败不阻断入池，保留原有条目
      }
    }

    // Balanced Digest：限制单一标签过度刷屏
    final balanced = applyBalancedDigest(
      deduped,
      maxPerTagRatio: activeProfile.maxPerTagRatio,
    );

    return ScreeningOutcome(
      acceptedItems: balanced,
      updatedProfile: activeProfile,
      inputCount: rawItems.length,
      afterL1Count: l1Passed.length,
      dedupMergedCount: mergedCount,
      usedFallbackHeuristic: usedFallback,
      warningMessage: warning,
    );
  }

  /// 按需执行单张卡片的 L2 深度精读（用户点开详情页时触发）
  Future<String> enrichItemDeepAnalysis({
    required FeedItem item,
    required InterestProfile profile,
    required AppSettings settings,
  }) async {
    final l2Key = await keyStore.readModelKey(SecretKeyNames.l2ApiKey);
    if (l2Key == null || l2Key.isEmpty) {
      throw const LlmException(
        message: '未配置精读模型 API Key',
        hint: '请在「设置」中填入 DeepSeek 或 L2 模型 Key 后使用深度精读',
      );
    }

    final bodyText = (item.fullContent ?? item.summary).trim();
    final clipped = bodyText.length > 6000 ? '${bodyText.substring(0, 6000)}...(已截断)' : bodyText;

    final res = await llmClient.chat(
      endpoint: settings.l2Model,
      apiKey: l2Key,
      enableDeepSeekWebTools: settings.enableDeepSeekWebTools,
      temperature: 0.3,
      messages: [
        {
          'role': 'system',
          'content': '''你是「效率书」的高密度信息精读助手。请根据用户的关注方向，对提供的文章输出精炼、客观、高信息密度的中文精读卡片。
要求：
1. 严格区分事实与推测，不编造原文没有的数据；
2. 采用清晰结构：
   - **核心结论**（1~2 句直击要点）
   - **关键事实与细节**（3~5 条要点）
   - **为什么值得你关注**（结合用户关注方向说明价值或可行动启发）
3. 总字数控制在 350~650 字。''',
        },
        {
          'role': 'user',
          'content': '''用户关注方向：${profile.rawInterestsText}

标题：${item.title}
来源：${item.sourceName}
链接：${item.url}
内容：
$clipped''',
        },
      ],
    );

    if (res.content.isEmpty) {
      throw const LlmException(
        message: '精读模型返回内容为空',
        hint: '请稍后重试或切换模型',
      );
    }
    return res.content;
  }

  Future<InterestProfile> _extractInterestTags({
    required InterestProfile profile,
    required AppSettings settings,
    required String apiKey,
  }) async {
    final res = await llmClient.chat(
      endpoint: settings.l1Model,
      apiKey: apiKey,
      jsonMode: true,
      messages: [
        {
          'role': 'system',
          'content': '''请将用户的自然语言关注方向拆解为 3~6 个结构化信息筛选标签。
仅返回合法 JSON：
{
  "tags": [
    {"name": "简短标签名", "description": "明确收录标准", "weight": 1.0}
  ]
}''',
        },
        {
          'role': 'user',
          'content': '''关注方向：${profile.rawInterestsText}
强化词：${profile.boostedKeywords.join("、")}
屏蔽词：${profile.negativeKeywords.join("、")}''',
        },
      ],
    );

    final parsed = LlmClient.tryExtractJsonObject(res.content);
    final rawList = parsed?['tags'];
    if (rawList is! List || rawList.isEmpty) return profile;

    final tags = rawList
        .whereType<Map>()
        .map((m) => InterestTag.fromJson(Map<String, dynamic>.from(m)))
        .where((t) => t.name.isNotEmpty)
        .toList();
    if (tags.isEmpty) return profile;

    return profile.copyWith(
      cachedTags: tags,
      cachedHash: profile.computeHash(),
    );
  }

  Future<List<FeedItem>> _scoreBatchWithL1({
    required List<RawFeedItem> batch,
    required InterestProfile profile,
    required AppSettings settings,
    required String apiKey,
  }) async {
    final compactInput = [
      for (var i = 0; i < batch.length; i++)
        {
          'idx': i,
          'title': batch[i].title,
          'source': batch[i].sourceName,
          'snippet': batch[i].snippet.length > 120
              ? batch[i].snippet.substring(0, 120)
              : batch[i].snippet,
        }
    ];

    final tagsDesc = profile.cachedTags
        .map((t) => '- ${t.name}（权重 ${t.weight.toStringAsFixed(1)}）：${t.description}')
        .join('\n');

    final systemPrompt = '''你是「效率书」的 L1 批量信息粗筛器。你需要从一批候选标题中挑出真正有信息增量、符合用户兴趣的内容，过滤广告、水帖、标题党和用户屏蔽主题。
用户关注标签：
$tagsDesc
用户原始关注描述：${profile.rawInterestsText}
负向屏蔽词（命中则压低分或置 keep=false）：${profile.negativeKeywords.join("、")}
正向强化词（命中可适当加分）：${profile.boostedKeywords.join("、")}

仅返回合法 JSON，不要附带任何其他文字：
{
  "results": [
    {
      "idx": 0,
      "score": 8.0,
      "tags": ["标签名"],
      "one_line": "不超过40字的中文核心摘要",
      "reason": "简短评分依据",
      "keep": true
    }
  ]
}''';

    final userPrompt = '请评估以下 ${batch.length} 条候选内容：\n${jsonEncode(compactInput)}';

    var res = await llmClient.chat(
      endpoint: settings.l1Model,
      apiKey: apiKey,
      jsonMode: true,
      messages: [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userPrompt},
      ],
    );

    var parsed = LlmClient.tryExtractJsonObject(res.content);
    // 解析失败自动触发一次 Repair 重试（借鉴 Horizon 校验修复机制）
    if (parsed == null || parsed['results'] is! List) {
      res = await llmClient.chat(
        endpoint: settings.l1Model,
        apiKey: apiKey,
        jsonMode: true,
        messages: [
          {'role': 'system', 'content': systemPrompt},
          {
            'role': 'user',
            'content': '$userPrompt\n\n你上次的输出未满足 JSON 格式要求，请严格仅输出包含 results 数组的合法 JSON 对象。',
          },
        ],
      );
      parsed = LlmClient.tryExtractJsonObject(res.content);
    }

    if (parsed == null || parsed['results'] is! List) {
      throw const LlmException(
        message: 'L1 批量筛选返回的 JSON 格式无效',
        hint: '建议检查 L1 模型是否支持稳定 JSON 输出',
      );
    }

    final accepted = <FeedItem>[];
    for (final row in parsed['results'] as List) {
      if (row is! Map) continue;
      final idx = (row['idx'] as num?)?.toInt();
      if (idx == null || idx < 0 || idx >= batch.length) continue;

      final raw = batch[idx];
      final sourceWeight = profile.sourceWeights[raw.sourceId] ?? 1.0;
      final rawScore = ((row['score'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 10.0);
      final finalScore = (rawScore * sourceWeight).clamp(0.0, 10.0);
      final keep = row['keep'] as bool? ?? (finalScore >= profile.minScoreThreshold);

      if (!keep || finalScore < profile.minScoreThreshold) continue;

      final tags = ((row['tags'] as List?) ?? const [])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final oneLine = (row['one_line'] ?? '').toString().trim();
      final reason = (row['reason'] ?? '').toString().trim();

      accepted.add(
        FeedItem(
          id: 'item_${raw.dedupeKey}',
          dedupeKey: raw.dedupeKey,
          sourceId: raw.sourceId,
          sourceName: raw.sourceName,
          title: raw.title,
          url: raw.url,
          author: raw.author,
          summary: oneLine.isNotEmpty
              ? oneLine
              : (raw.snippet.isNotEmpty ? raw.snippet : raw.title),
          fullContent: raw.content,
          cover: raw.cover,
          score: double.parse(finalScore.toStringAsFixed(1)),
          scoreReason: reason,
          tags: tags.isEmpty ? ['综合精选'] : tags,
          evidenceUrls: [raw.url],
          publishedAt: raw.publishedAt,
          fetchedAt: raw.fetchedAt,
          origin: FeedItemOrigin.fresh,
        ),
      );
    }
    return accepted;
  }

  /// L2 事件级语义去重（借鉴 Horizon：仅合并完全同一真实事件，同产品不同事件保持独立）
  Future<({List<FeedItem> items, int mergedCount})> _deduplicateEvents({
    required List<FeedItem> items,
    required AppSettings settings,
    required String apiKey,
  }) async {
    final inspectCount = min(items.length, 40);
    final lines = [
      for (var i = 0; i < inspectCount; i++) '$i. [${items[i].sourceName}] ${items[i].title} — ${items[i].summary}'
    ].join('\n');

    final res = await llmClient.chat(
      endpoint: settings.l1Model,
      apiKey: apiKey,
      jsonMode: true,
      messages: [
        {
          'role': 'system',
          'content': '''你是新闻事件去重助手。请找出描述“完全同一真实事件/发布/公告”的重复条目组。
规则：
- 仅当多条新闻报道的是同一件具体事件时才归为一组；
- 同一产品的不同事件不是重复（例如“某模型发布”与“某模型价格调整”不合并）；
- 不确定时宁可保留分开；
- 每组第一个索引保留为主条目，其余并入证据链接。
仅返回合法 JSON：{"duplicates": [[主索引, 重复索引, ...]]}；若无重复返回 {"duplicates": []}。''',
        },
        {'role': 'user', 'content': lines},
      ],
    );

    final parsed = LlmClient.tryExtractJsonObject(res.content);
    final groups = parsed?['duplicates'];
    if (groups is! List || groups.isEmpty) {
      return (items: items, mergedCount: 0);
    }

    final mutable = List<FeedItem>.from(items);
    final dropIndices = <int>{};

    for (final group in groups) {
      if (group is! List || group.length < 2) continue;
      final valid = group
          .whereType<num>()
          .map((n) => n.toInt())
          .where((idx) => idx >= 0 && idx < inspectCount)
          .toList();
      if (valid.length < 2) continue;

      final primaryIdx = valid.first;
      if (dropIndices.contains(primaryIdx)) continue;
      final evidence = {...mutable[primaryIdx].evidenceUrls};

      for (final dupIdx in valid.skip(1)) {
        if (dupIdx == primaryIdx || dropIndices.contains(dupIdx)) continue;
        evidence.add(mutable[dupIdx].url);
        dropIndices.add(dupIdx);
      }
      mutable[primaryIdx] = mutable[primaryIdx].copyWith(evidenceUrls: evidence.toList());
    }

    final kept = <FeedItem>[];
    for (var i = 0; i < mutable.length; i++) {
      if (!dropIndices.contains(i)) kept.add(mutable[i]);
    }
    return (items: kept, mergedCount: dropIndices.length);
  }

  /// Balanced Digest 分类配额均衡（纯算法，防止单一热点占满整个瀑布流）
  static List<FeedItem> applyBalancedDigest(
    List<FeedItem> sortedItems, {
    double maxPerTagRatio = 0.45,
    int minQuotaPerTag = 3,
  }) {
    if (sortedItems.length <= minQuotaPerTag) return sortedItems;

    final maxPerTag = max(minQuotaPerTag, (sortedItems.length * maxPerTagRatio).ceil());
    final tagCounter = <String, int>{};
    final selected = <FeedItem>[];
    final overflow = <FeedItem>[];

    for (final item in sortedItems) {
      final primaryTag = item.tags.isNotEmpty ? item.tags.first : '综合精选';
      final current = tagCounter[primaryTag] ?? 0;
      if (current < maxPerTag) {
        tagCounter[primaryTag] = current + 1;
        selected.add(item);
      } else {
        overflow.add(item);
      }
    }

    // 如果严格配额导致本批条数过少，从高分溢出项中补足至少一半
    final targetMin = min(sortedItems.length, max(8, (sortedItems.length * 0.7).ceil()));
    if (selected.length < targetMin) {
      selected.addAll(overflow.take(targetMin - selected.length));
    }
    return selected;
  }

  /// 无 Key 或 API 临时故障时的端侧规则降级筛选（保证不断流、有清晰说明）
  List<FeedItem> _runHeuristicFallback(List<RawFeedItem> rawItems, InterestProfile profile) {
    final posKeywords = <String>{
      ...profile.boostedKeywords,
      ...profile.cachedTags.map((t) => t.name),
      ...profile.rawInterestsText
          .split(RegExp(r'[,，、\s\n；;]+'))
          .map((e) => e.trim())
          .where((e) => e.length >= 2),
    };
    final negKeywords = profile.negativeKeywords.map((e) => e.toLowerCase()).toList();
    final now = DateTime.now();

    final results = <FeedItem>[];
    for (final raw in rawItems) {
      final hay = '${raw.title} ${raw.snippet}'.toLowerCase();
      if (negKeywords.any((n) => n.isNotEmpty && hay.contains(n))) {
        continue;
      }

      var score = 5.6;
      final matchedTags = <String>[];
      for (final kw in posKeywords) {
        if (kw.isNotEmpty && hay.contains(kw.toLowerCase())) {
          score += 0.9;
          if (matchedTags.length < 3) matchedTags.add(kw);
        }
      }

      final ageHours = now.difference(raw.publishedAt).inHours.abs();
      if (ageHours <= 24) {
        score += 0.8;
      } else if (ageHours <= 72) {
        score += 0.3;
      }

      final sourceWeight = profile.sourceWeights[raw.sourceId] ?? 1.0;
      score = (score * sourceWeight).clamp(1.0, 9.6);

      results.add(
        FeedItem(
          id: 'item_${raw.dedupeKey}',
          dedupeKey: raw.dedupeKey,
          sourceId: raw.sourceId,
          sourceName: raw.sourceName,
          title: raw.title,
          url: raw.url,
          author: raw.author,
          summary: raw.snippet.isNotEmpty ? raw.snippet : raw.title,
          fullContent: raw.content,
          cover: raw.cover,
          score: double.parse(score.toStringAsFixed(1)),
          scoreReason: matchedTags.isNotEmpty ? '命中关注词：${matchedTags.join("、")}' : '最新开放源动态（规则筛选）',
          tags: matchedTags.isNotEmpty ? matchedTags : [raw.sourceName],
          evidenceUrls: [raw.url],
          publishedAt: raw.publishedAt,
          fetchedAt: raw.fetchedAt,
          origin: FeedItemOrigin.fresh,
        ),
      );
    }

    results.sort((a, b) => b.score.compareTo(a.score));
    return results;
  }
}
