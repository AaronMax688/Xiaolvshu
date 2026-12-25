import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaolvshu/core/ai/llm_client.dart';
import 'package:xiaolvshu/core/ai/screening_pipeline.dart';
import 'package:xiaolvshu/core/app_container.dart';
import 'package:xiaolvshu/core/models/app_settings.dart';
import 'package:xiaolvshu/core/models/feed_item.dart';
import 'package:xiaolvshu/core/models/interest_profile.dart';
import 'package:xiaolvshu/core/models/source_models.dart';
import 'package:xiaolvshu/core/server/remote_server_client.dart';
import 'package:xiaolvshu/core/sources/adapters/rss_source.dart';
import 'package:xiaolvshu/core/sources/article_extractor.dart';
import 'package:xiaolvshu/core/sources/source_registry.dart';
import 'package:xiaolvshu/core/sources/url_normalizer.dart';
import 'package:xiaolvshu/core/storage/app_database.dart';
import 'package:xiaolvshu/core/storage/secure_key_store.dart';
import 'package:xiaolvshu/main.dart';

class _FakeFallbackSource extends InfoSource {
  int primaryCalls = 0;
  int fallbackCalls = 0;
  final InfoError primaryError;

  _FakeFallbackSource(this.primaryError);

  @override
  String get id => 'fake_test_source';

  @override
  String get name => '测试回退源';

  @override
  String get description => '验证有序后端回退与 FINAL_CODES 止损';

  @override
  Map<String, ActionSpec> get actions => {
        'search': ActionSpec(
          name: 'search',
          description: 'test',
          requiredParams: const ['query'],
          backends: [
            BackendSpec(
              id: 'primary',
              execute: (_, _) async {
                primaryCalls++;
                throw primaryError;
              },
            ),
            BackendSpec(
              id: 'backup',
              execute: (params, _) async {
                fallbackCalls++;
                final now = DateTime.now();
                return [
                  RawFeedItem(
                    sourceId: id,
                    sourceName: name,
                    title: '备选后端成功结果：${params["query"]}',
                    url: 'https://example.com/backup',
                    publishedAt: now,
                    fetchedAt: now,
                    dedupeKey: UrlNormalizer.dedupeKey(url: 'https://example.com/backup'),
                  ),
                ];
              },
            ),
          ],
        ),
      };
}

void main() {
  group('URL 规范化与去重指纹', () {
    test('剔除追踪参数后产生完全一致的 dedupeKey', () {
      const urlA = 'https://www.Example.com/post/42/?utm_source=twitter&fbclid=abc&id=9#top';
      const urlB = 'https://example.com/post/42?id=9&gclid=xyz';
      expect(UrlNormalizer.normalize(urlA), equals('https://example.com/post/42?id=9'));
      expect(UrlNormalizer.dedupeKey(url: urlA), equals(UrlNormalizer.dedupeKey(url: urlB)));
    });
  });

  group('Dart 原生正文提取与登录墙检测', () {
    test('正常文章可提取正文与封面宽高', () {
      const html = '''
      <html><head>
        <title>端侧 AI Agent 架构演进</title>
        <meta property="og:image" content="https://cdn.example.com/cover.jpg"/>
        <meta property="og:image:width" content="800"/>
        <meta property="og:image:height" content="600"/>
      </head><body>
        <nav>首页 登录 关注</nav>
        <article>
          <h1>端侧 AI Agent 架构演进</h1>
          <p>随着端侧算力和小模型能力提升，个人信息终端正在向本地优先架构演进，无需独立服务端即可实现信息获取、两级筛选与隐私保护。</p>
          <p>采用生产与消费解耦的本地候选池，可以在保证瀑布流丝滑下滑的同时，大幅降低用户大模型 API 的 Token 开销。</p>
        </article>
      </body></html>
      ''';
      final extracted = ArticleExtractor.extract(html, pageUrl: 'https://example.com/a');
      expect(extracted.isBlockedOrShell, isFalse);
      expect(extracted.text, contains('本地优先架构演进'));
      expect(extracted.cover?.width, equals(800));
      expect(extracted.cover?.height, equals(600));
    });

    test('登录墙/验证页可被准确拦截', () {
      const blockedHtml = '''
      <html><head><title>请登录后查看全部内容</title></head>
      <body><p>请先登录以继续浏览该页面内容，扫码登录后即可查看详情。</p></body></html>
      ''';
      final extracted = ArticleExtractor.extract(blockedHtml);
      expect(extracted.isBlockedOrShell, isTrue);
    });
  });

  group('RSS / Atom 解析', () {
    test('可正确解析 RSS 2.0 与 Atom 格式', () {
      const rss = '''
      <rss version="2.0"><channel>
        <title>效率周刊</title>
        <item>
          <title>Flutter 端侧 SQLite FTS5 实践</title>
          <link>https://example.com/fts5</link>
          <description><![CDATA[<p>本地全文搜索零延迟，支持中英文。</p>]]></description>
        </item>
      </channel></rss>
      ''';
      final items = RssFeedSource.parseFeedXml(
        xmlString: rss,
        sourceId: 'rss',
        fallbackSourceName: 'RSS',
      );
      expect(items.length, equals(1));
      expect(items.first.sourceName, equals('效率周刊'));
      expect(items.first.snippet, contains('本地全文搜索'));
    });
  });

  group('Drift + SQLite FTS5 数据库', () {
    late AppDatabase db;

    setUp(() async {
      db = await AppDatabase.inMemory();
    });

    tearDown(() async {
      await db.close();
    });

    test('条目入库、分页、未读库存、FTS5 检索与反馈过滤', () async {
      final now = DateTime.now();
      final inserted = await db.upsertFeedItems([
        FeedItem(
          id: 'i1',
          dedupeKey: 'k1',
          sourceId: 'github',
          sourceName: 'GitHub',
          title: 'DeepSeek Agent 开源框架发布',
          url: 'https://github.com/demo/agent',
          summary: '支持端侧两级漏斗与本地知识检索',
          score: 9.1,
          tags: const ['AI与Agent'],
          publishedAt: now,
          fetchedAt: now,
        ),
        FeedItem(
          id: 'i2',
          dedupeKey: 'k2',
          sourceId: 'v2ex',
          sourceName: 'V2EX',
          title: '普通闲聊帖',
          url: 'https://v2ex.com/t/1',
          summary: '无关内容',
          score: 5.8,
          tags: const ['杂谈'],
          publishedAt: now,
          fetchedAt: now,
        ),
      ]);

      expect(inserted, equals(2));
      expect(await db.countUnreadStock(), equals(2));

      final searchRes = await db.searchFeedFts('DeepSeek');
      expect(searchRes.length, equals(1));
      expect(searchRes.first.id, equals('i1'));

      // 标记不感兴趣后应从发现流排除
      await db.setFeedback('i2', -1);
      final page = await db.queryFeedPage(limit: 10, offset: 0);
      expect(page.length, equals(1));
      expect(page.first.id, equals('i1'));
    });
  });

  group('信息源调度器：有序回退与 FINAL_CODES 止损', () {
    test('首选上游异常自动回退备选后端成功', () async {
      final db = await AppDatabase.inMemory();
      addTearDown(db.close);
      final engine = SourceFetchEngine(database: db, keyStore: InMemoryKeyStore());
      final fake = _FakeFallbackSource(
        InfoError(code: InfoErrorCode.upstreamBroken, message: '502', hint: 'retry'),
      );
      engine.register(fake);

      final env = await engine.runAction(
        sourceId: fake.id,
        actionName: 'search',
        params: const {'query': 'Flutter'},
        settings: AppSettings.defaults(),
      );

      expect(env.ok, isTrue);
      expect(env.backendId, equals('backup'));
      expect(fake.primaryCalls, equals(1));
      expect(fake.fallbackCalls, equals(1));
    });

    test('遇到 429 RATE_LIMITED (FINAL_CODES) 立即停止回退并写入冷却期', () async {
      final db = await AppDatabase.inMemory();
      addTearDown(db.close);
      final engine = SourceFetchEngine(database: db, keyStore: InMemoryKeyStore());
      final fake = _FakeFallbackSource(
        InfoError(
          code: InfoErrorCode.rateLimited,
          message: '429 Too Many Requests',
          hint: 'wait',
          retryAfterSeconds: 600,
        ),
      );
      engine.register(fake);

      final env1 = await engine.runAction(
        sourceId: fake.id,
        actionName: 'search',
        params: const {'query': 'Flutter'},
        settings: AppSettings.defaults(),
      );
      expect(env1.ok, isFalse);
      expect(env1.error?.code, equals(InfoErrorCode.rateLimited));
      expect(fake.fallbackCalls, equals(0)); // 不换后端继续撞墙

      // 第二次请求直接冷却短路，不再调用 primary
      final env2 = await engine.runAction(
        sourceId: fake.id,
        actionName: 'search',
        params: const {'query': 'Flutter'},
        settings: AppSettings.defaults(),
      );
      expect(env2.ok, isFalse);
      expect(fake.primaryCalls, equals(1));
    });
  });

  group('两级筛选漏斗与 Balanced Digest', () {
    test('JSON 容错提取与分类配额均衡', () {
      const wrapped = '好的，以下是结果：\n```json\n{"results":[{"idx":0,"score":8.5}]}\n```';
      final parsed = LlmClient.tryExtractJsonObject(wrapped);
      expect(parsed, isNotNull);
      expect((parsed!['results'] as List).length, equals(1));

      final now = DateTime.now();
      final items = [
        for (var i = 0; i < 8; i++)
          FeedItem(
            id: 'a$i',
            dedupeKey: 'ka$i',
            sourceId: 'rss',
            sourceName: 'RSS',
            title: 'AI $i',
            url: 'https://example.com/a$i',
            summary: 's',
            score: 9.0 - i * 0.1,
            tags: const ['AI'],
            publishedAt: now,
            fetchedAt: now,
          ),
        for (var i = 0; i < 4; i++)
          FeedItem(
            id: 'b$i',
            dedupeKey: 'kb$i',
            sourceId: 'rss',
            sourceName: 'RSS',
            title: '芯片 $i',
            url: 'https://example.com/b$i',
            summary: 's',
            score: 7.5 - i * 0.1,
            tags: const ['芯片'],
            publishedAt: now,
            fetchedAt: now,
          ),
      ];
      final balanced = ScreeningPipeline.applyBalancedDigest(items, maxPerTagRatio: 0.4);
      final aiCount = balanced.where((e) => e.tags.first == 'AI').length;
      final chipCount = balanced.where((e) => e.tags.first == '芯片').length;
      expect(chipCount, equals(4));
      expect(aiCount, lessThan(8));
    });

    test('无 Key 时自动降级为本地规则筛选并带清晰告警', () async {
      final pipeline = ScreeningPipeline(
        llmClient: LlmClient(dio: Dio()),
        keyStore: InMemoryKeyStore(),
      );
      final now = DateTime.now();
      final outcome = await pipeline.run(
        rawItems: [
          RawFeedItem(
            sourceId: 'github',
            sourceName: 'GitHub',
            title: '开源 AI Agent 工具发布',
            url: 'https://github.com/a/b',
            snippet: '轻量端侧推理架构',
            publishedAt: now,
            fetchedAt: now,
            dedupeKey: 'k_ok',
          ),
          RawFeedItem(
            sourceId: 'rss',
            sourceName: 'RSS',
            title: '某明星八卦大瓜',
            url: 'https://example.com/gossip',
            snippet: '娱乐八卦',
            publishedAt: now,
            fetchedAt: now,
            dedupeKey: 'k_neg',
          ),
        ],
        profile: InterestProfile.defaultProfile(),
        settings: AppSettings.defaults(),
      );
      expect(outcome.usedFallbackHeuristic, isTrue);
      expect(outcome.warningMessage, isNotNull);
      expect(outcome.acceptedItems.length, equals(1));
      expect(outcome.acceptedItems.first.title, contains('AI Agent'));
    });
  });

  group('UI 主框架冒烟测试', () {
    testWidgets('启动装配并渲染发现页与底部 5 个导航栏', (tester) async {
      final db = await AppDatabase.inMemory();
      final now = DateTime.now();
      await db.upsertFeedItems([
        FeedItem(
          id: 'seed_1',
          dedupeKey: 'seed_k1',
          sourceId: 'github',
          sourceName: 'GitHub',
          title: '效率书首条测试卡片',
          url: 'https://example.com/seed1',
          summary: '本地 SQLite 毫秒级驱动双列瀑布流',
          score: 8.8,
          tags: const ['AI与Agent'],
          publishedAt: now,
          fetchedAt: now,
        ),
      ]);
      final container = await AppContainer.bootstrap(
        database: db,
        keyStore: InMemoryKeyStore(),
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(XiaolvshuBootstrapApp(injectedContainer: container));
      await tester.pumpAndSettle();

      expect(find.text('效率书 · 发现'), findsOneWidget);
      expect(find.text('效率书首条测试卡片'), findsOneWidget);
      expect(find.byType(NavigationBar), findsOneWidget);
    });
  });

  group('本地电脑服务端 ↔ 手机远程客户端联调', () {
    test('Token 鉴权拦截、状态查询、条目与画像同步、卡片反馈回传', () async {
      // 绕过 flutter_test 默认返回 400 的全局 HttpOverrides，使用真实本地回环 TCP 联调
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      // 1. 启动电脑端宿主内存实例
      final serverDb = await AppDatabase.inMemory();
      final serverKeyStore = InMemoryKeyStore();
      final now = DateTime.now();
      await serverDb.saveInterestProfile(
        InterestProfile.defaultProfile().copyWith(
          rawInterestsText: '端侧推理与本地 AI 服务端',
        ),
      );
      await serverDb.upsertFeedItems([
        FeedItem(
          id: 'srv_item_1',
          dedupeKey: 'srv_k1',
          sourceId: 'github',
          sourceName: 'GitHub',
          title: '电脑服务端筛选出的高分文章',
          url: 'https://example.com/desktop-server-1',
          summary: '电脑 7×24 巡检后写入，供手机秒级拉取',
          score: 9.3,
          tags: const ['端侧AI'],
          publishedAt: now,
          fetchedAt: now,
        ),
      ]);

      final desktopContainer = await AppContainer.bootstrap(
        database: serverDb,
        keyStore: serverKeyStore,
        autoStartDesktopServer: false,
      );
      addTearDown(desktopContainer.dispose);

      await desktopContainer.localCompanionServer.start(
        bindHost: '127.0.0.1',
        port: 0,
        autoRefillMinutes: 0,
        overrideToken: 'test_secret_token_2026',
      );
      final baseUrl = 'http://127.0.0.1:${desktopContainer.localCompanionServer.port}';

      // 2. 错误 Token 必须被 401 拦截
      final badClient = RemoteServerClient(
        dio: Dio(),
        keyStore: InMemoryKeyStore({SecretKeyNames.remoteServerToken: 'wrong_token'}),
      );
      await expectLater(
        badClient.checkStatus(baseUrl),
        throwsA(isA<RemoteServerException>().having((e) => e.statusCode, 'statusCode', 401)),
      );

      // 3. 正确 Token 连接电脑并同步到手机本地 SQLite
      final phoneDb = await AppDatabase.inMemory();
      addTearDown(phoneDb.close);
      final phoneClient = RemoteServerClient(
        dio: Dio(),
        keyStore: InMemoryKeyStore({SecretKeyNames.remoteServerToken: 'test_secret_token_2026'}),
      );

      final status = await phoneClient.checkStatus(baseUrl);
      expect(status.running, isTrue);
      expect(status.unreadStock, equals(1));

      final synced = await phoneClient.syncToLocalDatabase(
        baseUrl: baseUrl,
        localDb: phoneDb,
      );
      expect(synced.syncedItems, equals(1));
      expect(synced.remoteProfile?.rawInterestsText, contains('本地 AI 服务端'));
      expect(await phoneDb.countUnreadStock(), equals(1));

      // 4. 手机端发送“不感兴趣”反馈回传电脑端，电脑端画像与条目状态同步更新
      await phoneClient.pushItemFeedback(
        baseUrl: baseUrl,
        itemId: 'srv_item_1',
        feedback: -1,
      );
      final updatedOnServer = await serverDb.getFeedItemById('srv_item_1');
      final updatedProfileOnServer = await serverDb.loadInterestProfile();
      expect(updatedOnServer?.feedback, equals(-1));
      expect(updatedProfileOnServer.negativeKeywords, contains('端侧AI'));
    });

    test('手机端默认独立运行隔离性：关闭远程开关时绝不访问服务端，完全走端侧逻辑', () async {
      final db = await AppDatabase.inMemory();
      final container = await AppContainer.bootstrap(
        database: db,
        keyStore: InMemoryKeyStore(),
        autoStartDesktopServer: false,
      );
      addTearDown(container.dispose);

      // 默认配置下：宿主机与远程客户端开关均为 false
      final defaults = AppSettings.defaults();
      expect(defaults.desktopServerEnabled, isFalse);
      expect(defaults.useRemoteDesktopServer, isFalse);
      expect(container.localCompanionServer.isRunning, isFalse);

      // 即使填入了不可达的假服务端地址，只要开关为关闭，就必须 100% 走手机端侧逻辑
      final fakeLocalSource = _FakeFallbackSource(
        InfoError(code: InfoErrorCode.upstreamBroken, message: 'primary fail', hint: 'fallback'),
      );
      container.sourceEngine.register(fakeLocalSource);
      await db.saveSettings(
        defaults.copyWith(
          useRemoteDesktopServer: false,
          remoteServerUrl: 'http://192.0.2.1:9999', // 故意不可达地址
          enabledSourceIds: {fakeLocalSource.id},
        ),
      );

      final report = await container.feedCoordinator.refillCandidates(
        reason: RefreshReason.pullRefresh,
      );
      expect(report.newlyInsertedCount, equals(1));
      expect(fakeLocalSource.fallbackCalls, equals(1));
      expect(await db.countUnreadStock(), equals(1));
    });
  });
}
