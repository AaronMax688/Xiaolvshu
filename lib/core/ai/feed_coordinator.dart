import '../models/feed_item.dart';
import '../models/interest_profile.dart';
import '../models/source_models.dart';
import '../server/remote_server_client.dart';
import '../sources/source_registry.dart';
import '../storage/app_database.dart';
import '../storage/key_store.dart';
import 'screening_pipeline.dart';

/// 一次后台补货/刷新的完整诊断报告
class RefillReport {
  final RefreshReason reason;
  final int fetchedRawCount;
  final int newlyInsertedCount;
  final int mergedDuplicatesCount;
  final int unreadStockAfter;
  final List<SourceEnvelope> sourceEnvelopes;
  final bool usedFallbackHeuristic;
  final String? warningMessage;
  final bool skippedBecauseInFlight;

  const RefillReport({
    required this.reason,
    this.fetchedRawCount = 0,
    this.newlyInsertedCount = 0,
    this.mergedDuplicatesCount = 0,
    this.unreadStockAfter = 0,
    this.sourceEnvelopes = const [],
    this.usedFallbackHeuristic = false,
    this.warningMessage,
    this.skippedBecauseInFlight = false,
  });

  bool get allSourcesFailed =>
      sourceEnvelopes.isNotEmpty && sourceEnvelopes.every((e) => !e.ok);
}

/// 生产-消费解耦协调器：
/// - 消费侧（瀑布流）直接从本地 SQLite 毫秒级分页读；
/// - 生产侧由在途锁保护，在未读库存 < lowStockThreshold、下拉刷新或后台唤醒时静默补货；
/// - 卡片反馈（不感兴趣/多看这类/收藏）实时回写本地 USER_INTERESTS。
class FeedCoordinator {
  final AppDatabase database;
  final SourceFetchEngine sourceEngine;
  final ScreeningPipeline screeningPipeline;
  final RemoteServerClient? remoteClient;

  bool _refillInFlight = false;
  bool get isRefillInFlight => _refillInFlight;

  FeedCoordinator({
    required this.database,
    required this.sourceEngine,
    required this.screeningPipeline,
    this.remoteClient,
  });

  /// 检查未读库存：若低于设定阈值（默认 15 条）则静默触发后台补货
  Future<RefillReport?> ensureStockIfLow({
    RefreshReason reason = RefreshReason.lowStockAutoRefill,
  }) async {
    if (_refillInFlight) return null;
    final settings = await database.loadSettings();
    final unread = await database.countUnreadStock();
    if (unread >= settings.lowStockThreshold) {
      return null;
    }
    return refillCandidates(reason: reason);
  }

  /// 执行一轮补货：
  /// - 若手机端启用了“连接本地电脑服务端”且未传 forceLocal，则优先同步电脑端候选池并按需触发电脑端补货；
  /// - 否则直接在当前设备执行全平行信息源抓取 → 去重 → 两级 AI 筛选 → 写入本地候选池。
  Future<RefillReport> refillCandidates({
    required RefreshReason reason,
    bool forceLocal = false,
  }) async {
    if (_refillInFlight) {
      return RefillReport(reason: reason, skippedBecauseInFlight: true);
    }
    _refillInFlight = true;

    try {
      final settings = await database.loadSettings();

      // 模式 A：手机端已连接本地电脑服务端（离线数据落盘本地 SQLite，断连给出清晰报错）
      if (!forceLocal &&
          settings.useRemoteDesktopServer &&
          settings.remoteServerUrl.trim().isNotEmpty &&
          remoteClient != null) {
        try {
          final baseUrl = settings.remoteServerUrl.trim();
          if (reason == RefreshReason.pullRefresh ||
              reason == RefreshReason.interestChanged ||
              reason == RefreshReason.loadMore) {
            await remoteClient!.triggerRemoteRefill(baseUrl, reason: reason);
          }
          final synced = await remoteClient!.syncToLocalDatabase(
            baseUrl: baseUrl,
            localDb: database,
          );
          final stockAfter = await database.countUnreadStock();
          return RefillReport(
            reason: reason,
            fetchedRawCount: synced.syncedItems,
            newlyInsertedCount: synced.syncedItems,
            unreadStockAfter: stockAfter,
            warningMessage: synced.syncedItems == 0
                ? '已连接本地电脑服务端并同步完成（暂无更多新条目）'
                : null,
          );
        } catch (e) {
          final stockAfter = await database.countUnreadStock();
          return RefillReport(
            reason: reason,
            unreadStockAfter: stockAfter,
            warningMessage: '连接本地电脑服务端失败：$e（可在「设置」关闭远程服务端以切回手机独立运行）',
          );
        }
      }

      // 模式 B：本机（手机单机或电脑服务端自身）直接抓取并执行两级筛选
      final profile = await database.loadInterestProfile();

      // 把超过 24 小时的旧缓存标记为 stale
      await database.markStaleItemsOlderThan(const Duration(hours: 24));

      final queries = profile.deriveSearchQueries(maxQueries: 2);
      final primaryQuery = queries.first;

      // 平行拉取全部已启用的平行信息源（单源失败互不影响）
      final tasks = <Future<SourceEnvelope>>[];
      for (final source in sourceEngine.allSources) {
        if (source.id == 'web_article') continue; // 正文提取源按需调用
        if (!settings.enabledSourceIds.contains(source.id)) continue;

        if (source.actions.containsKey('search')) {
          tasks.add(
            sourceEngine.runAction(
              sourceId: source.id,
              actionName: 'search',
              params: {'query': primaryQuery, 'limit': 10},
              settings: settings,
            ),
          );
        } else if (source.actions.containsKey('timeline')) {
          tasks.add(
            sourceEngine.runAction(
              sourceId: source.id,
              actionName: 'timeline',
              params: {'limitPerFeed': 8},
              settings: settings,
            ),
          );
        } else if (source.actions.containsKey('top')) {
          tasks.add(
            sourceEngine.runAction(
              sourceId: source.id,
              actionName: 'top',
              params: {'limit': 12},
              settings: settings,
            ),
          );
        } else if (source.actions.containsKey('hot')) {
          tasks.add(
            sourceEngine.runAction(
              sourceId: source.id,
              actionName: 'hot',
              params: {'limit': 12},
              settings: settings,
            ),
          );
        }
      }

      if (tasks.isEmpty) {
        final stock = await database.countUnreadStock();
        return RefillReport(
          reason: reason,
          unreadStockAfter: stock,
          warningMessage: '当前未启用任何信息源，请前往「信息源」页开启至少一个数据源',
        );
      }

      final envelopes = await Future.wait(tasks);

      // 跨源本地 URL 规范化去重（0 Token）
      final dedupMap = <String, RawFeedItem>{};
      for (final env in envelopes) {
        if (!env.ok) continue;
        for (final item in env.items) {
          dedupMap.putIfAbsent(item.dedupeKey, () => item);
        }
      }

      // 过滤数据库已存在的历史 dedupeKey，避免重复消耗 Token
      final existingKeys = await database.existingDedupeKeys(dedupMap.keys);
      final freshRaw = dedupMap.entries
          .where((e) => !existingKeys.contains(e.key))
          .map((e) => e.value)
          .toList();

      if (freshRaw.isEmpty) {
        final stock = await database.countUnreadStock();
        final allFailed = envelopes.every((e) => !e.ok);
        final firstErr = envelopes.where((e) => !e.ok).firstOrNull?.error;
        return RefillReport(
          reason: reason,
          fetchedRawCount: dedupMap.length,
          newlyInsertedCount: 0,
          unreadStockAfter: stock,
          sourceEnvelopes: envelopes,
          warningMessage: allFailed
              ? '所有启用的信息源均拉取失败：${firstErr?.message ?? "请检查网络或凭据"}'
              : null,
        );
      }

      // 送入两级 AI 筛选漏斗
      final outcome = await screeningPipeline.run(
        rawItems: freshRaw,
        profile: profile,
        settings: settings,
      );

      // 保存可能已更新的标签 Hash 缓存
      if (outcome.updatedProfile.cachedHash != profile.cachedHash) {
        await database.saveInterestProfile(outcome.updatedProfile);
      }

      final inserted = await database.upsertFeedItems(outcome.acceptedItems);
      final stockAfter = await database.countUnreadStock();

      return RefillReport(
        reason: reason,
        fetchedRawCount: freshRaw.length,
        newlyInsertedCount: inserted,
        mergedDuplicatesCount: outcome.dedupMergedCount,
        unreadStockAfter: stockAfter,
        sourceEnvelopes: envelopes,
        usedFallbackHeuristic: outcome.usedFallbackHeuristic,
        warningMessage: outcome.warningMessage,
      );
    } finally {
      _refillInFlight = false;
    }
  }

  /// 卡片详情按需拉取正文（若已连电脑服务端且未强制本地，可优先委托电脑端抓取并缓存到本地）
  Future<FeedItem> loadItemFullContent(
    FeedItem item, {
    bool forceLocal = false,
  }) async {
    if (item.fullContent != null && item.fullContent!.trim().length >= 160) {
      await database.markRead(item.id);
      return item.copyWith(isRead: true);
    }

    final settings = await database.loadSettings();
    if (!forceLocal &&
        settings.useRemoteDesktopServer &&
        settings.remoteServerUrl.trim().isNotEmpty &&
        remoteClient != null) {
      try {
        final remoteItem = await remoteClient!.requestRemoteContent(
          settings.remoteServerUrl.trim(),
          item.id,
        );
        await database.updateFeedItemDetail(
          id: item.id,
          fullContent: remoteItem.fullContent,
          cover: item.cover ?? remoteItem.cover,
        );
        return remoteItem.copyWith(isRead: true);
      } catch (_) {
        // 远程提取失败时回退到手机端侧本地提取
      }
    }

    final env = await sourceEngine.runAction(
      sourceId: 'web_article',
      actionName: 'read',
      params: {'url': item.url},
      settings: settings,
    );

    if (!env.ok || env.items.isEmpty) {
      await database.markRead(item.id);
      throw env.error ??
          InfoError(
            code: InfoErrorCode.upstreamBroken,
            message: '未能提取该网页正文',
            hint: '可直接点击右上角在系统浏览器中打开原文',
          );
    }

    final extracted = env.items.first;
    final text = extracted.content ?? extracted.snippet;
    await database.updateFeedItemDetail(
      id: item.id,
      fullContent: text,
      cover: item.cover ?? extracted.cover,
    );
    return item.copyWith(
      fullContent: text,
      cover: item.cover ?? extracted.cover,
      isRead: true,
    );
  }

  /// 卡片按需执行 L2 精读并落盘缓存（连接电脑服务端时优先复用电脑端；电脑离线时若手机有本地 Key 自动平滑降级本地精读）
  Future<FeedItem> runItemDeepAnalysis(
    FeedItem item, {
    bool forceLocal = false,
  }) async {
    final settings = await database.loadSettings();
    if (!forceLocal &&
        settings.useRemoteDesktopServer &&
        settings.remoteServerUrl.trim().isNotEmpty &&
        remoteClient != null) {
      try {
        final remoteItem = await remoteClient!.requestRemoteDeepAnalysis(
          settings.remoteServerUrl.trim(),
          item.id,
        );
        await database.updateFeedItemDetail(
          id: item.id,
          aiDeepAnalysis: remoteItem.aiDeepAnalysis,
        );
        return remoteItem.copyWith(isRead: true);
      } catch (_) {
        // 若手机本地也配置了模型 Key，电脑离线时自动降级本地精读，不阻断手机独立体验
        final hasLocalKey =
            (await screeningPipeline.keyStore.readModelKey(SecretKeyNames.l2ApiKey))?.isNotEmpty ==
                true;
        if (!hasLocalKey) {
          rethrow;
        }
      }
    }

    final profile = await database.loadInterestProfile();
    final analysis = await screeningPipeline.enrichItemDeepAnalysis(
      item: item,
      profile: profile,
      settings: settings,
    );
    await database.updateFeedItemDetail(
      id: item.id,
      aiDeepAnalysis: analysis,
    );
    return item.copyWith(aiDeepAnalysis: analysis, isRead: true);
  }

  /// 端侧反馈闭环：不感兴趣 (-1) / 多看这类 (+1) 自动更新本地 USER_INTERESTS（若连电脑端则同步回传）
  Future<InterestProfile> applyItemFeedback({
    required FeedItem item,
    required int feedback,
    bool syncRemote = true,
  }) async {
    await database.setFeedback(item.id, feedback);
    final profile = await database.loadInterestProfile();

    final weights = Map<String, double>.from(profile.sourceWeights);
    final currentWeight = weights[item.sourceId] ?? 1.0;

    final neg = List<String>.from(profile.negativeKeywords);
    final boost = List<String>.from(profile.boostedKeywords);

    if (feedback < 0) {
      weights[item.sourceId] = (currentWeight - 0.12).clamp(0.35, 2.0);
      for (final tag in item.tags.take(1)) {
        if (tag != '综合精选' && !neg.contains(tag)) {
          neg.add(tag);
        }
      }
    } else if (feedback > 0) {
      weights[item.sourceId] = (currentWeight + 0.12).clamp(0.35, 2.0);
      for (final tag in item.tags.take(2)) {
        if (tag != '综合精选' && !boost.contains(tag)) {
          boost.add(tag);
        }
        neg.remove(tag);
      }
    }

    final updated = profile.copyWith(
      sourceWeights: weights,
      negativeKeywords: neg,
      boostedKeywords: boost,
    );
    await database.saveInterestProfile(updated);

    if (syncRemote && remoteClient != null) {
      final settings = await database.loadSettings();
      if (settings.useRemoteDesktopServer && settings.remoteServerUrl.trim().isNotEmpty) {
        try {
          await remoteClient!.pushItemFeedback(
            baseUrl: settings.remoteServerUrl.trim(),
            itemId: item.id,
            feedback: feedback,
          );
        } catch (_) {
          // 离线或电脑暂不可达时不阻断本地反馈体验
        }
      }
    }
    return updated;
  }
}
