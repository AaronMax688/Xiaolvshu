import 'dart:async';
import 'dart:convert';

import '../ai/feed_coordinator.dart';
import '../ai/llm_client.dart';
import '../models/agent_models.dart';
import '../models/feed_item.dart';
import '../sources/source_registry.dart';
import '../storage/app_database.dart';
import '../storage/secure_key_store.dart';
import 'agent_runner.dart';

/// 面向会话的回合编排器（借鉴 nanobot AgentLoop：每会话串行、先持久化输入、摘要检查点、工具装配）
class TurnOrchestrator {
  static const String curatorSessionKey = 'curator:main';
  static const int compactTriggerCount = 16;

  final AppDatabase database;
  final KeyStore keyStore;
  final FeedCoordinator feedCoordinator;
  final SourceFetchEngine sourceEngine;
  final AgentRunner runner;
  final LlmClient llmClient;

  final Map<String, Future<void>> _sessionLocks = {};

  TurnOrchestrator({
    required this.database,
    required this.keyStore,
    required this.feedCoordinator,
    required this.sourceEngine,
    required this.runner,
    required this.llmClient,
  });

  /// 向策展助手发送一条自然语言指令（全局会话或单张卡片追问会话）
  Future<AgentTurnResult> handleUserTurn({
    required String sessionKey,
    required String userInput,
    FeedItem? contextItem,
  }) async {
    final trimmed = userInput.trim();
    if (trimmed.isEmpty) {
      return const AgentTurnResult(
        replyText: '请输入你想调整的关注方向或追问的问题。',
        stopReason: 'error',
        errorMessage: '输入为空',
      );
    }

    // 每会话串行化队列，防止同一会话并发覆写状态
    final prev = _sessionLocks[sessionKey] ?? Future<void>.value();
    final completer = Completer<void>();
    _sessionLocks[sessionKey] = completer.future;

    try {
      await prev;
      return await _executeTurn(
        sessionKey: sessionKey,
        userInput: trimmed,
        contextItem: contextItem,
      );
    } finally {
      if (!completer.isCompleted) completer.complete();
    }
  }

  Future<AgentTurnResult> _executeTurn({
    required String sessionKey,
    required String userInput,
    FeedItem? contextItem,
  }) async {
    final now = DateTime.now();

    // 1. 先持久化用户输入（防中途崩溃丢失输入）
    await database.appendAgentMessage(
      AgentMessage(
        id: 'u_${now.microsecondsSinceEpoch}',
        sessionKey: sessionKey,
        role: 'user',
        content: userInput,
        createdAt: now,
      ),
    );

    final settings = await database.loadSettings();
    final profile = await database.loadInterestProfile();
    final apiKey = await keyStore.readModelKey(SecretKeyNames.l2ApiKey);

    if (apiKey == null || apiKey.isEmpty) {
      const msg = '尚未配置大模型 API Key，暂时无法启动策展助手对话。请前往「设置」页填入 DeepSeek 或 OpenAI 兼容 Key。';
      await database.appendAgentMessage(
        AgentMessage(
          id: 'a_${DateTime.now().microsecondsSinceEpoch}',
          sessionKey: sessionKey,
          role: 'assistant',
          content: msg,
          createdAt: DateTime.now(),
        ),
      );
      return const AgentTurnResult(
        replyText: msg,
        stopReason: 'error',
        errorMessage: '未配置 API Key',
      );
    }

    // 2. 加载摘要检查点与历史回放（H/δ 压缩边界）
    final checkpoint = await database.loadCheckpoint(sessionKey);
    final history = await database.loadSessionMessages(sessionKey, limit: 60);

    final replayMessages = <Map<String, dynamic>>[];
    if (checkpoint != null && checkpoint.summaryText.isNotEmpty) {
      replayMessages.add({
        'role': 'system',
        'content': '【历史对话摘要检查点】\n${checkpoint.summaryText}',
      });
    }
    final startIdx = (checkpoint != null && checkpoint.coveredMessageCount < history.length)
        ? checkpoint.coveredMessageCount
        : 0;
    for (final m in history.skip(startIdx)) {
      if (m.role == 'user' || m.role == 'assistant') {
        replayMessages.add(m.toOpenAiMessage());
      }
    }

    // 3. 构建系统提示词（注入当前关注点画像与可选卡片上下文）
    final itemContextBlock = contextItem == null
        ? ''
        : '''
当前用户正在阅读的卡片：
- 标题：${contextItem.title}
- 来源：${contextItem.sourceName}
- 链接：${contextItem.url}
- 摘要：${contextItem.summary}
- 正文节选：${(contextItem.fullContent ?? '').length > 1800 ? contextItem.fullContent!.substring(0, 1800) : (contextItem.fullContent ?? '尚未抓取正文')}
''';

    final systemPrompt = '''你是「效率书」内置的端侧信息策展助手（Personal Agent）。
职责：
1. 帮用户用自然语言管理关注点、增加/取消屏蔽词、调整筛选标准；每当用户明确要求“多关注某方向 / 少推某类内容 / 屏蔽某词”时，务必调用 `update_user_interests` 工具落盘修改。
2. 帮用户检索本地已归档的高分内容（`search_local_feed`），或按需立即触发一轮新内容补货（`trigger_feed_refill`）。
3. 回答用户围绕当前文章或行业话题的深度追问，结论客观、简洁、有依据，绝不编造事实。

当前用户关注点画像：
- 关注方向：${profile.rawInterestsText}
- 正向强化词：${profile.boostedKeywords.join("、")}
- 负向屏蔽词：${profile.negativeKeywords.join("、")}
- 最低入池分数阈值：${profile.minScoreThreshold}
$itemContextBlock''';

    final tools = _buildCuratorTools();

    try {
      final result = await runner.run(
        endpoint: settings.l2Model,
        apiKey: apiKey,
        systemPrompt: systemPrompt,
        initialMessages: replayMessages,
        tools: tools,
        enableDeepSeekWebTools: settings.enableDeepSeekWebTools,
      );

      await database.appendAgentMessage(
        AgentMessage(
          id: 'a_${DateTime.now().microsecondsSinceEpoch}',
          sessionKey: sessionKey,
          role: 'assistant',
          content: result.replyText,
          createdAt: DateTime.now(),
        ),
      );

      // 对话条数超过阈值时静默生成摘要检查点（不阻塞主回复）
      final totalAfter = history.length + 1;
      if (totalAfter - startIdx >= compactTriggerCount) {
        unawaited(_compactSessionQuietly(sessionKey: sessionKey, apiKey: apiKey));
      }

      return result;
    } catch (e) {
      final errText = '策展助手执行失败：$e';
      await database.appendAgentMessage(
        AgentMessage(
          id: 'a_${DateTime.now().microsecondsSinceEpoch}',
          sessionKey: sessionKey,
          role: 'assistant',
          content: errText,
          createdAt: DateTime.now(),
        ),
      );
      return AgentTurnResult(
        replyText: errText,
        stopReason: 'error',
        errorMessage: e.toString(),
      );
    }
  }

  List<AgentToolSpec> _buildCuratorTools() {
    return [
      AgentToolSpec(
        name: 'get_user_interests',
        description: '读取用户当前的关注点画像、正向强化词和负向屏蔽词',
        parametersSchema: const {'type': 'object', 'properties': {}},
        execute: (_) async {
          final p = await database.loadInterestProfile();
          return jsonEncode(p.toJson());
        },
      ),
      AgentToolSpec(
        name: 'update_user_interests',
        description: '更新用户本地关注点画像（支持追加关注方向、添加/移除正向强化词与负向屏蔽词、调整最低入池分）',
        parametersSchema: const {
          'type': 'object',
          'properties': {
            'raw_interests_text': {
              'type': 'string',
              'description': '完整的关注方向描述（如不修改整体可省略）',
            },
            'add_boost_keywords': {
              'type': 'array',
              'items': {'type': 'string'},
              'description': '新增正向强化词',
            },
            'add_negative_keywords': {
              'type': 'array',
              'items': {'type': 'string'},
              'description': '新增负向屏蔽词',
            },
            'remove_negative_keywords': {
              'type': 'array',
              'items': {'type': 'string'},
              'description': '取消屏蔽的词',
            },
            'min_score_threshold': {
              'type': 'number',
              'description': '新的入池分数阈值(3.0~9.0)',
            },
          },
        },
        execute: (args) async {
          final current = await database.loadInterestProfile();
          final neg = List<String>.from(current.negativeKeywords);
          final boost = List<String>.from(current.boostedKeywords);

          for (final w in (args['add_boost_keywords'] as List?) ?? const []) {
            final s = w.toString().trim();
            if (s.isNotEmpty && !boost.contains(s)) boost.add(s);
            neg.remove(s);
          }
          for (final w in (args['add_negative_keywords'] as List?) ?? const []) {
            final s = w.toString().trim();
            if (s.isNotEmpty && !neg.contains(s)) neg.add(s);
            boost.remove(s);
          }
          for (final w in (args['remove_negative_keywords'] as List?) ?? const []) {
            neg.remove(w.toString().trim());
          }

          final rawText = (args['raw_interests_text']?.toString().trim() ?? '');
          final minScore = (args['min_score_threshold'] as num?)?.toDouble();

          final updated = current.copyWith(
            rawInterestsText: rawText.isNotEmpty ? rawText : current.rawInterestsText,
            negativeKeywords: neg,
            boostedKeywords: boost,
            minScoreThreshold: minScore != null ? minScore.clamp(3.0, 9.0) : current.minScoreThreshold,
          );
          await database.saveInterestProfile(updated);
          return jsonEncode({
            'ok': true,
            'message': '已更新用户关注点画像，下次拉取与筛选立即生效',
            'profile': updated.toJson(),
          });
        },
      ),
      AgentToolSpec(
        name: 'search_local_feed',
        description: '使用端侧 SQLite FTS5 全文检索本地已入库的资讯条目',
        parametersSchema: const {
          'type': 'object',
          'properties': {
            'query': {'type': 'string', 'description': '检索关键词'},
            'limit': {'type': 'integer', 'description': '返回条数上限(默认8)'},
          },
          'required': ['query'],
        },
        execute: (args) async {
          final query = (args['query'] ?? '').toString();
          final limit = ((args['limit'] as num?)?.toInt() ?? 8).clamp(1, 20);
          final items = await database.searchFeedFts(query, limit: limit);
          return jsonEncode({
            'ok': true,
            'count': items.length,
            'items': items
                .map(
                  (e) => {
                    'title': e.title,
                    'source': e.sourceName,
                    'score': e.score,
                    'summary': e.summary,
                    'url': e.url,
                  },
                )
                .toList(),
          });
        },
      ),
      AgentToolSpec(
        name: 'trigger_feed_refill',
        description: '立即从已启用的平行信息源拉取一轮最新内容并筛选入池',
        parametersSchema: const {'type': 'object', 'properties': {}},
        execute: (_) async {
          final report = await feedCoordinator.refillCandidates(
            reason: RefreshReason.interestChanged,
          );
          return jsonEncode({
            'ok': !report.allSourcesFailed,
            'fetched_raw': report.fetchedRawCount,
            'newly_inserted': report.newlyInsertedCount,
            'unread_stock': report.unreadStockAfter,
            'warning': report.warningMessage,
          });
        },
      ),
      AgentToolSpec(
        name: 'web_search_now',
        description: '直接调用已配置的平行搜索源（优先 DeepSeek Search / 博查 / Tavily / Exa）实时检索某个主题',
        parametersSchema: const {
          'type': 'object',
          'properties': {
            'query': {'type': 'string', 'description': '检索关键词'},
          },
          'required': ['query'],
        },
        execute: (args) async {
          final query = (args['query'] ?? '').toString().trim();
          final settings = await database.loadSettings();
          const candidates = ['deepseek_search', 'bocha_search', 'tavily_search', 'exa_search', 'searxng_search'];
          for (final sid in candidates) {
            if (!settings.enabledSourceIds.contains(sid)) continue;
            final env = await sourceEngine.runAction(
              sourceId: sid,
              actionName: 'search',
              params: {'query': query, 'limit': 5},
              settings: settings,
            );
            if (env.ok && env.items.isNotEmpty) {
              return jsonEncode({
                'ok': true,
                'source': sid,
                'items': env.items
                    .map((i) => {'title': i.title, 'url': i.url, 'snippet': i.snippet})
                    .toList(),
              });
            }
          }
          return jsonEncode({
            'ok': false,
            'error': '暂无可用的联网搜索源，请检查 DeepSeek/博查/Tavily 等 API Key 配置',
          });
        },
      ),
    ];
  }

  Future<void> _compactSessionQuietly({
    required String sessionKey,
    required String apiKey,
  }) async {
    try {
      final settings = await database.loadSettings();
      final messages = await database.loadSessionMessages(sessionKey, limit: 80);
      if (messages.length < compactTriggerCount) return;

      final prefixCount = messages.length - 4;
      final oldLines = messages
          .take(prefixCount)
          .map((m) => '${m.role}: ${m.content.length > 240 ? m.content.substring(0, 240) : m.content}')
          .join('\n');

      final res = await llmClient.chat(
        endpoint: settings.l1Model,
        apiKey: apiKey,
        messages: [
          {
            'role': 'system',
            'content': '请用不超过 220 字客观浓缩以下历史对话的关键事实与用户偏好变化，仅保留对后续对话有用的信息。',
          },
          {'role': 'user', 'content': oldLines},
        ],
      );
      if (res.content.isNotEmpty) {
        await database.saveCheckpoint(
          SummaryCheckpoint(
            sessionKey: sessionKey,
            summaryText: res.content,
            coveredMessageCount: prefixCount,
            updatedAt: DateTime.now(),
          ),
        );
      }
    } catch (_) {}
  }
}
