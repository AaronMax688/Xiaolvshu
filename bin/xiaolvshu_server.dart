import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:xiaolvshu/core/agent/agent_runner.dart';
import 'package:xiaolvshu/core/agent/turn_orchestrator.dart';
import 'package:xiaolvshu/core/ai/feed_coordinator.dart';
import 'package:xiaolvshu/core/ai/llm_client.dart';
import 'package:xiaolvshu/core/ai/screening_pipeline.dart';
import 'package:xiaolvshu/core/server/local_companion_server.dart';
import 'package:xiaolvshu/core/sources/adapters/deepseek_search_source.dart';
import 'package:xiaolvshu/core/sources/adapters/open_community_sources.dart';
import 'package:xiaolvshu/core/sources/adapters/rss_source.dart';
import 'package:xiaolvshu/core/sources/adapters/web_search_sources.dart';
import 'package:xiaolvshu/core/sources/source_registry.dart';
import 'package:xiaolvshu/core/storage/app_database.dart';
import 'package:xiaolvshu/core/storage/key_store.dart';

/// 效率书独立本地电脑服务端（纯 Dart 无界面 CLI 入口）
/// 用法：
///   dart run bin/xiaolvshu_server.dart --port 8787 --interval 20 --data-dir ./.xiaolvshu_server
/// 可通过环境变量注入密钥（DEEPSEEK_API_KEY / BOCHA_API_KEY / TAVILY_API_KEY / XIAOLVSHU_SERVER_TOKEN 等）。
Future<void> main(List<String> args) async {
  String host = '0.0.0.0';
  int port = 8787;
  int intervalMin = 20;
  String dataDir = p.join(Directory.current.path, '.xiaolvshu_server');
  String? customToken;

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--host':
        if (i + 1 < args.length) host = args[++i];
      case '--port':
        if (i + 1 < args.length) port = int.tryParse(args[++i]) ?? port;
      case '--interval':
        if (i + 1 < args.length) intervalMin = int.tryParse(args[++i]) ?? intervalMin;
      case '--data-dir':
        if (i + 1 < args.length) dataDir = args[++i];
      case '--token':
        if (i + 1 < args.length) customToken = args[++i];
      case '-h':
      case '--help':
        stdout.writeln('''
效率书本地电脑服务端（Xiaolvshu Local Companion Server）

参数：
  --host <IP>        监听地址，默认 0.0.0.0
  --port <端口>      监听端口，默认 8787
  --interval <分钟>  后台自动巡检间隔，默认 20（设 0 关闭定时巡检）
  --data-dir <目录>  本地 SQLite 与配置文件目录，默认 ./.xiaolvshu_server
  --token <令牌>     指定访问鉴权 Bearer Token（不填则自动生成并保存）

环境变量（优先级高于本地 secrets.json）：
  DEEPSEEK_API_KEY / L1_API_KEY / L2_API_KEY / BOCHA_API_KEY / TAVILY_API_KEY / EXA_API_KEY / GITHUB_TOKEN / XIAOLVSHU_SERVER_TOKEN
''');
        return;
    }
  }

  final db = await AppDatabase.openFile(File(p.join(dataDir, 'xiaolvshu_server.sqlite')));
  final keyStore = FileKeyStore(File(p.join(dataDir, 'secrets.json')));
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );

  final engine = SourceFetchEngine(database: db, keyStore: keyStore);
  final deepSeekSource = DeepSeekSearchSource(dio: dio);
  engine
    ..register(deepSeekSource)
    ..register(TavilySearchSource(dio: dio))
    ..register(BochaSearchSource(dio: dio))
    ..register(ExaSearchSource(dio: dio))
    ..register(SearxngSearchSource(dio: dio))
    ..register(RssFeedSource(dio: dio))
    ..register(RssHubSource(dio: dio))
    ..register(HackerNewsSource(dio: dio))
    ..register(GitHubSource(dio: dio))
    ..register(V2exSource(dio: dio))
    ..register(WebArticleSource(dio: dio, deepSeekFallback: deepSeekSource));

  final llm = LlmClient(dio: dio);
  final screening = ScreeningPipeline(llmClient: llm, keyStore: keyStore);
  final coordinator = FeedCoordinator(
    database: db,
    sourceEngine: engine,
    screeningPipeline: screening,
  );
  final orchestrator = TurnOrchestrator(
    database: db,
    keyStore: keyStore,
    feedCoordinator: coordinator,
    sourceEngine: engine,
    runner: AgentRunner(llmClient: llm),
    llmClient: llm,
  );

  final server = LocalCompanionServer(
    database: db,
    keyStore: keyStore,
    sourceEngine: engine,
    feedCoordinator: coordinator,
    turnOrchestrator: orchestrator,
  );

  final urls = await server.start(
    bindHost: host,
    port: port,
    autoRefillMinutes: intervalMin,
    overrideToken: customToken,
  );

  stdout.writeln('=======================================================');
  stdout.writeln('效率书本地电脑服务端已启动（协议版本 ${LocalCompanionServer.protocolVersion}）');
  stdout.writeln('数据目录：$dataDir');
  stdout.writeln('后台自动巡检间隔：${intervalMin > 0 ? "每 $intervalMin 分钟" : "已关闭"}');
  stdout.writeln('访问令牌（Token）：${server.accessToken}');
  stdout.writeln('手机端可填写以下任一地址连接：');
  for (final u in urls) {
    stdout.writeln('  - $u');
  }
  stdout.writeln('提示：按 Ctrl+C 停止服务；如需局域网手机访问，请放行 Windows/macOS 防火墙端口 ${server.port}。');
  stdout.writeln('=======================================================');

  Future<void> shutdown() async {
    stdout.writeln('\n正在停止效率书本地电脑服务端...');
    await server.stop();
    await db.close();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen((_) => shutdown());
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen((_) => shutdown());
  }
}
