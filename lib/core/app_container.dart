import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'agent/agent_runner.dart';
import 'agent/turn_orchestrator.dart';
import 'ai/feed_coordinator.dart';
import 'ai/llm_client.dart';
import 'ai/screening_pipeline.dart';
import 'scheduler/background_scheduler.dart';
import 'server/local_companion_server.dart';
import 'server/remote_server_client.dart';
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
  final RemoteServerClient remoteServerClient;
  final FeedCoordinator feedCoordinator;
  final TurnOrchestrator turnOrchestrator;
  final BackgroundScheduler backgroundScheduler;
  final LocalCompanionServer localCompanionServer;

  AppContainer._({
    required this.database,
    required this.keyStore,
    required this.dio,
    required this.sourceEngine,
    required this.llmClient,
    required this.screeningPipeline,
    required this.remoteServerClient,
    required this.feedCoordinator,
    required this.turnOrchestrator,
    required this.backgroundScheduler,
    required this.localCompanionServer,
  });

  static bool get isDesktopHost =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static Future<AppContainer> bootstrap({
    AppDatabase? database,
    KeyStore? keyStore,
    Dio? dio,
    bool autoStartDesktopServer = true,
  }) async {
    late final AppDatabase db;
    if (database != null) {
      db = database;
    } else {
      final dir = await getApplicationDocumentsDirectory();
      db = await AppDatabase.openFile(File(p.join(dir.path, 'xiaolvshu_v1.sqlite')));
    }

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
    final remoteClient = RemoteServerClient(dio: http, keyStore: ks);
    final coordinator = FeedCoordinator(
      database: db,
      sourceEngine: engine,
      screeningPipeline: screening,
      remoteClient: remoteClient,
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
    final companionServer = LocalCompanionServer(
      database: db,
      keyStore: ks,
      sourceEngine: engine,
      feedCoordinator: coordinator,
      turnOrchestrator: orchestrator,
    );

    // 若运行在桌面端且用户已开启“把本机电脑作为服务端”，启动时自动拉起服务
    if (autoStartDesktopServer && isDesktopHost) {
      final settings = await db.loadSettings();
      if (settings.desktopServerEnabled) {
        try {
          await companionServer.start(
            port: settings.desktopServerPort,
            autoRefillMinutes: settings.desktopServerAutoRefillMinutes,
          );
        } catch (e) {
          debugPrint('[Xiaolvshu DesktopServer] 自动启动失败：$e');
        }
      }
    }

    return AppContainer._(
      database: db,
      keyStore: ks,
      dio: http,
      sourceEngine: engine,
      llmClient: llm,
      screeningPipeline: screening,
      remoteServerClient: remoteClient,
      feedCoordinator: coordinator,
      turnOrchestrator: orchestrator,
      backgroundScheduler: scheduler,
      localCompanionServer: companionServer,
    );
  }

  Future<void> dispose() async {
    await localCompanionServer.stop();
    await backgroundScheduler.dispose();
    await database.close();
  }
}
