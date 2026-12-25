import 'package:dio/dio.dart';

import 'agent/agent_runner.dart';
import 'agent/turn_orchestrator.dart';
import 'ai/feed_coordinator.dart';
import 'ai/llm_client.dart';
import 'ai/screening_pipeline.dart';
import 'scheduler/background_scheduler.dart';
import 'sources/adapters/deepseek_search_source.dart';
import 'sources/adapters/open_community_sources.dart';
import 'sources/adapters/rss_source.dart';
import 'sources/adapters/web_search_sources.dart';
import 'sources/source_registry.dart';
import 'storage/app_database.dart';
import 'storage/secure_key_store.dart';

/// 应用组合根（借鉴 nanobot 显式装配原则：基础设施单一所有者，依赖注入不隐式创建全局单例）
class AppContainer {
  final AppDatabase database;
  final KeyStore keyStore;
  final Dio dio;
  final SourceFetchEngine sourceEngine;
  final LlmClient llmClient;
  final ScreeningPipeline screeningPipeline;
  final FeedCoordinator feedCoordinator;
  final TurnOrchestrator turnOrchestrator;
  final BackgroundScheduler backgroundScheduler;

  AppContainer._({
    required this.database,
    required this.keyStore,
    required this.dio,
    required this.sourceEngine,
    required this.llmClient,
    required this.screeningPipeline,
    required this.feedCoordinator,
    required this.turnOrchestrator,
    required this.backgroundScheduler,
  });

  static Future<AppContainer> bootstrap({
    AppDatabase? database,
    KeyStore? keyStore,
    Dio? dio,
  }) async {
    final db = database ?? await AppDatabase.openDefault();
    final ks = keyStore ?? SecureKeyStore();
    final http = dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
          ),
        );

    final engine = SourceFetchEngine(database: db, keyStore: ks);
    final deepSeekSource = DeepSeekSearchSource(dio: http);

    // 注册全部平行信息源（与 DeepSeek Search/Fetch 平行并列）
    engine
      ..register(deepSeekSource)
      ..register(TavilySearchSource(dio: http))
      ..register(BochaSearchSource(dio: http))
      ..register(ExaSearchSource(dio: http))
      ..register(SearxngSearchSource(dio: http))
      ..register(RssFeedSource(dio: http))
      ..register(RssHubSource(dio: http))
      ..register(HackerNewsSource(dio: http))
      ..register(GitHubSource(dio: http))
      ..register(V2exSource(dio: http))
      ..register(WebArticleSource(dio: http, deepSeekFallback: deepSeekSource));

    final llm = LlmClient(dio: http);
    final screening = ScreeningPipeline(llmClient: llm, keyStore: ks);
    final coordinator = FeedCoordinator(
      database: db,
      sourceEngine: engine,
      screeningPipeline: screening,
    );
    final runner = AgentRunner(llmClient: llm);
    final orchestrator = TurnOrchestrator(
      database: db,
      keyStore: ks,
      feedCoordinator: coordinator,
      sourceEngine: engine,
      runner: runner,
      llmClient: llm,
    );
    final scheduler = BackgroundScheduler();

    return AppContainer._(
      database: db,
      keyStore: ks,
      dio: http,
      sourceEngine: engine,
      llmClient: llm,
      screeningPipeline: screening,
      feedCoordinator: coordinator,
      turnOrchestrator: orchestrator,
      backgroundScheduler: scheduler,
    );
  }

  Future<void> dispose() async {
    await backgroundScheduler.dispose();
    await database.close();
  }
}
