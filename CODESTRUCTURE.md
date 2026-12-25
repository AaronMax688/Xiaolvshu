# 效率书（Xiaolvshu）代码架构文档（CODESTRUCTURE）

> 本文档面向协作开发者与其他 Coding Agent，详细列出当前仓库的全部目录结构、核心类、公开接口、数据表 Schema、错误码、平行信息源协议与前后台调度约定。  
> **技术栈**：Flutter 3.x + Dart 3.x + Drift (SQLite + 原生 FTS5)  
> **架构原则**：无独立服务端（纯手机端 + 用户自备 API Key）、显式依赖注入（单一组合根 `AppContainer`）、生产-消费解耦（瀑布流只读本地 SQLite 候选池）。

---

## 1. 目录结构总览

```text
main/
├── 启动效率书.bat                                  # Windows 一键启动与打包菜单（桌面/服务端/手机/Android APK/iOS 指引/测试）
├── 启动本地电脑服务端.bat                           # Windows 极简一键启动本地电脑 7×24 服务端（可设开机自启）
├── .github/workflows/
│   └── build.yml                                   # GitHub Actions 双端云打包（Ubuntu 打 Android APK + macOS 打无签名 iOS IPA）
├── scripts/
│   └── build_ios.sh                                # macOS 专用 iOS 一键打包脚本（支持 --unsigned / --ipa / --run）
├── bin/
│   └── xiaolvshu_server.dart                       # 独立纯 Dart 无界面本地电脑服务端 CLI 入口
├── docs/
│   └── ARCHITECTURE_SPEC.md                        # 阶段一架构与两级 AI 筛选漏斗规格
├── android/                                        # Android 工程（已配国内阿里云镜像、前台服务权限与 Service）
├── ios/                                            # iOS 工程（已配 UIBackgroundModes: fetch/processing 与 BGTask ID）
├── windows/                                        # Windows 桌面调试工程
├── lib/
│   ├── main.dart                                   # 应用启动入口与 XiaolvshuBootstrapApp 装配外壳
│   ├── core/
│   │   ├── app_container.dart                      # 组合根 AppContainer（显式依赖注入 + 桌面端自动拉起本地服务端）
│   │   ├── models/
│   │   │   ├── feed_item.dart                      # FeedItem(含JSON序列化) / RawFeedItem / CoverImage / RefreshReason
│   │   │   ├── interest_profile.dart               # InterestProfile / InterestTag（MD5 Hash 缓存与检索词派生）
│   │   │   ├── app_settings.dart                   # AppSettings（含电脑宿主与手机连接配置）/ ModelEndpointConfig / BackgroundMode
│   │   │   ├── source_models.dart                  # InfoErrorCode / InfoError / SourceEnvelope / SourceHealthRecord
│   │   │   └── agent_models.dart                   # AgentMessage / SummaryCheckpoint / AgentToolCall / AgentTurnResult
│   │   ├── storage/
│   │   │   ├── app_database.dart                   # 纯 Dart AppDatabase（Drift + NativeDatabase + SQLite FTS5 全文检索）
│   │   │   ├── key_store.dart                      # 纯 Dart KeyStore / InMemoryKeyStore / FileKeyStore / SecretKeyNames
│   │   │   └── secure_key_store.dart               # SecureKeyStore（Flutter 系统 Keychain/Keystore 实现）
│   │   ├── server/
│   │   │   ├── local_companion_server.dart         # LocalCompanionServer（dart:io HttpServer + Token 鉴权 + 7×24 定时巡检）
│   │   │   └── remote_server_client.dart           # RemoteServerClient（手机端对接电脑服务端 HTTP 客户端与本地同步）
│   │   ├── sources/
│   │   │   ├── url_normalizer.dart                 # UrlNormalizer（追踪参数清理与跨源 dedupeKey）
│   │   │   ├── article_extractor.dart              # ArticleExtractor（Dart 原生 Readability/Defuddle + 登录墙检测）
│   │   │   ├── rsshub_templates.dart               # RssHubTemplates（内置 8 组常用 RSSHub 路由模板）
│   │   │   ├── source_registry.dart                # InfoSource / ActionSpec / BackendSpec / SourceFetchEngine 调度内核
│   │   │   └── adapters/
│   │   │       ├── deepseek_search_source.dart     # DeepSeekSearchSource（/v1/tools/search 与 /v1/tools/fetch）
│   │   │       ├── web_search_sources.dart         # Tavily / Bocha / Exa / SearXNG 平行搜索源
│   │   │       ├── rss_source.dart                 # RssFeedSource（RSS 2.0/Atom 解析）与 RssHubSource
│   │   │       └── open_community_sources.dart     # HackerNews(Algolia→Firebase) / GitHub / V2EX / WebArticleSource
│   │   ├── ai/
│   │   │   ├── llm_client.dart                     # LlmClient / LlmResponse / LlmException（DeepSeek + OpenAI 兼容）
│   │   │   ├── screening_pipeline.dart             # ScreeningPipeline（两级 AI 筛选漏斗 + Balanced Digest + 按需精读）
│   │   │   └── feed_coordinator.dart               # FeedCoordinator（生产-消费解耦协调器、在途锁、低库存补货、反馈闭环）
│   │   ├── agent/
│   │   │   ├── agent_runner.dart                   # AgentRunner / AgentToolSpec（模型↔工具循环 + 上下文预算治理）
│   │   │   └── turn_orchestrator.dart              # TurnOrchestrator（每会话串行编排 + 摘要检查点 + 5 个内置策展工具）
│   │   └── scheduler/
│   │       └── background_scheduler.dart           # BackgroundScheduler（WorkManager + Android 可选前台服务 + netRecover）
│   └── ui/
│       ├── theme/app_theme.dart                    # XiaolvshuTheme（主绿 #16A34A，Material 3）
│       ├── widgets/feed_card.dart                  # FeedCard（预置宽高比占位、旧缓存弱化、局部收藏/赞/踩操作）
│       └── pages/
│           ├── home_shell.dart                     # HomeShell（底部 5 Tab + 生命周期切回前台补齐）
│           ├── feed_waterfall_page.dart            # FeedWaterfallPage（双列/单列切换、FTS5 检索、四态加载更多）
│           ├── item_detail_page.dart               # ItemDetailPage（按需正文提取、L2 精读、证据链、单卡追问）
│           ├── agent_chat_page.dart                # AgentChatPage（自然语言调优关注点 + 手动编辑画像）
│           ├── sources_health_page.dart            # SourcesHealthPage（平行源开关、健康状态灯、连接测试、RSSHub 模板）
│           └── settings_page.dart                  # SettingsPage（加密密钥管理、双模型配置、DeepSeek 联网开关、前后台模式）
└── test/
    └── widget_test.dart                            # 核心逻辑单元测试（URL/正文提取/RSS/FTS5/调度回退/漏斗）与 UI 冒烟测试
```

---

## 2. 本地数据库 Schema（`lib/core/storage/app_database.dart`）

数据库文件：`xiaolvshu_v1.sqlite`（WAL 模式；测试环境使用 `AppDatabase.inMemory()`）。

| 表名 | 类型 | 关键字段 | 用途 |
|---|---|---|---|
| `kv_store` | 普通表 | `k (PK)`, `v`, `updated_at` | 存储 `app_settings`、`interest_profile` 等配置 JSON |
| `feed_items` | 普通表 | `id (PK)`, `dedupe_key (UNIQUE)`, `source_id`, `source_name`, `title`, `url`, `summary`, `full_content`, `ai_deep_analysis`, `cover_json`, `score`, `tags_json`, `evidence_urls_json`, `published_at`, `fetched_at`, `origin`, `is_read`, `is_bookmarked`, `feedback` | 瀑布流候选条目池；复合索引 `idx_feed_items_rank(feedback, is_read, score DESC, published_at DESC)` |
| `feed_items_fts` | **FTS5 虚拟表** | `item_id (UNINDEXED)`, `title`, `summary`, `full_content`, `tags_text` | 端侧毫秒级全文检索（`unicode61` 分词器，带 LIKE 降级兜底） |
| `source_health` | 普通表 | `source_id (PK)`, `status`, `adapter_version`, `last_success_at`, `cooldown_until`, `last_error_code`, `last_error_message`, `hint` | 信息源体检台账与限流冷却记录（适配器版本指纹变更自动失效） |
| `agent_messages` | 普通表 | `id (PK)`, `session_key`, `role`, `content`, `tool_call_id`, `tool_name`, `created_at` | 全局策展会话（`curator:main`）与单卡追问会话（`item:<id>`）持久化 |
| `agent_checkpoints` | 普通表 | `session_key (PK)`, `summary_text`, `covered_count`, `updated_at` | 借鉴 `nanobot` H/δ 压缩的会话摘要检查点 |

---

## 3. 核心接口与方法速查

### 3.1 信息获取调度内核（`SourceFetchEngine`）
* `register(InfoSource source)`：注册声明式平行信息源。
* `runAction({sourceId, actionName, params, settings, preferredBackendId, ignoreCooldown}) → Future<SourceEnvelope>`：
  1. 参数前置校验（缺参返回 `InfoErrorCode.badInput`）
  2. 前置凭据/配置检查（缺配置返回 `InfoErrorCode.needSetup`）
  3. 平台级冷却短路检查（429 冷却默认 `3600s`，版本号变更自动失效）
  4. 并发槽控制（全局上限 `4` / 单源上限 `2`，排队时间不计入动作超时 deadline）+ 同源最小间隔 `1200ms`
  5. 按 `ActionSpec.backends` 顺序执行，遇 `FINAL_CODES`（`notFound / badInput / platformBlocked / rateLimited / needLogin / busy`）立即止损；可重试错误写后端短暂停用（`timeout: 60s`、`upstreamBroken: 120s`）后切下一后端。
* `probeSource(String sourceId, AppSettings settings) → Future<SourceEnvelope>`：体检页一键连接测试。

### 3.2 已注册平行信息源 ID 清单
| `sourceId` | 动作 | 后端顺序 | 所需密钥槽位（`SecretKeyNames`） |
|---|---|---|---|
| `deepseek_search` | `search`, `fetch` | `deepseek_tools_search` / `deepseek_tools_fetch` | `deepSeekApiKey` |
| `tavily_search` | `search` | `tavily_rest` | `tavilyApiKey` |
| `bocha_search` | `search` | `bocha_rest` | `bochaApiKey` |
| `exa_search` | `search` | `exa_rest` | `exaApiKey` |
| `searxng_search` | `search` | `searxng_json` | 无（需填 `searxngBaseUrl`） |
| `rss` | `timeline` | `rss_http` | 无（需配置 `customRssUrls`） |
| `rsshub` | `timeline` | `rsshub_http` | 无（需配置 `rssHubBaseUrl` 与路由） |
| `hackernews` | `top`, `search` | `hn_algolia` → `hn_firebase` | 无 |
| `github` | `search` | `github_rest_api` | 可选 `githubToken` |
| `v2ex` | `hot` | `v2ex_public_api` | 无 |
| `web_article` | `read` | `local_dart_readability` → `deepseek_fetch_fallback` | 可选 `deepSeekApiKey` 作回退 |

### 3.3 两级 AI 筛选与生产-消费协调（`ScreeningPipeline` / `FeedCoordinator`）
* `ScreeningPipeline.run({rawItems, profile, settings}) → Future<ScreeningOutcome>`：
  * 阶段 A：`profile.needsTagExtraction` 检查 MD5 哈希，变更才调 L1 提取结构化标签。
  * 阶段 B：L1 批量标题粗筛（`l1BatchSize` 默认 60，JSON 失败自动 1 次 Repair；无 Key 自动降级本地规则筛选并返回告警）。
  * 阶段 C：L2 语义事件去重（合并 `evidenceUrls`）+ `ScreeningPipeline.applyBalancedDigest` 分类配额均衡。
* `ScreeningPipeline.enrichItemDeepAnalysis({item, profile, settings}) → Future<String>`：卡片按需精读（可开启 `deepseek_web_search` / `deepseek_read_url`）。
* `FeedCoordinator.ensureStockIfLow()`：检测未读池 `< lowStockThreshold`（默认 15）自动静默补货。
* `FeedCoordinator.refillCandidates({reason}) → Future<RefillReport>`：受 `_refillInFlight` 在途锁保护，平行抓取全部启用源 → URL 去重 → DB 查重 → 漏斗筛选 → 写库。
* `FeedCoordinator.applyItemFeedback({item, feedback})`：`-1`（不感兴趣）降低源权重并写负向屏蔽词；`+1`（多看这类）提升源权重并写正向强化词。

### 3.4 隐身式 Personal Agent（`TurnOrchestrator` / `AgentRunner`）
* `TurnOrchestrator.handleUserTurn({sessionKey, userInput, contextItem}) → Future<AgentTurnResult>`：每会话串行锁、先持久化用户输入、加载摘要检查点、对话满 `16` 条后异步压缩旧前缀。
* 内置工具集：
  * `get_user_interests`：读取当前 `InterestProfile`
  * `update_user_interests`：落盘修改关注方向、正向强化词、负向屏蔽词与最低入池分
  * `search_local_feed`：调用 SQLite FTS5 搜索本地条目
  * `trigger_feed_refill`：立即触发一轮平行源抓取与筛选
  * `web_search_now`：按 `deepseek_search → bocha → tavily → exa → searxng` 顺序即时联网搜索

### 3.5 前后台双态调度（`BackgroundScheduler`）
* 监听 `connectivity_plus` 断网恢复事件触发 `RefreshReason.netRecover`。
* Android 标准档：`Workmanager().registerPeriodicTask(kBackgroundRefreshTaskId, ...)`。
* Android 强后台档：`FlutterForegroundTask.startService(...)`（`foregroundServiceType="dataSync"`），并通过 `requestIgnoreBatteryOptimization()` 引导白名单。
* iOS：配置 `BGAppRefreshTask` / `BGProcessingTask` + `HomeShell.didChangeAppLifecycleState(resumed)` 切回前台秒级补齐。

### 3.6 本地电脑服务端与手机远程同步（`LocalCompanionServer` / `RemoteServerClient`）
* **服务端（`LocalCompanionServer`）**：
  * 桌面 App 设置页一键启停，或通过独立纯 Dart 入口 `dart run bin/xiaolvshu_server.dart --port 8787` 启动；
  * `ensureAccessToken({regenerate})`：生成/重置 28 位随机 Bearer Token；
  * `start({bindHost, port, autoRefillMinutes, overrideToken})`：绑定 `HttpServer`，启动 `Timer.periodic` 7×24 巡检并返回本机可连接局域网 IPv4 URL 列表；
  * 全部 HTTP API：`GET /api/v1/ping`（公开）、`GET /api/v1/status`、`GET /api/v1/feed`、`POST /api/v1/refill`、`GET|PUT /api/v1/interests`、`POST /api/v1/items/<id>/(feedback|content|analyze)`、`GET /api/v1/sources/health`、`POST /api/v1/sources/<id>/probe`、`POST /api/v1/agent/chat`（除 ping 外全需 `Authorization: Bearer <token>`）。
* **手机客户端（`RemoteServerClient`）**：
  * `checkStatus(baseUrl)`、`syncToLocalDatabase({baseUrl, localDb})`、`triggerRemoteRefill(...)`、`pushItemFeedback(...)`、`requestRemoteContent(...)`、`requestRemoteDeepAnalysis(...)`、`sendRemoteAgentChat(...)`；
  * 已深度整合进 `FeedCoordinator` 与 `AgentChatPage`：当手机启用 `useRemoteDesktopServer` 时自动走电脑服务端并同步落盘本地 SQLite，关闭后 100% 恢复单机运行。

---

## 4. 扩展开发约定

1. **新增平行信息源**：在 `lib/core/sources/adapters/` 实现 `InfoSource` 子类，在 `AppContainer.bootstrap` 注册即可自动接入调度器、体检页与瀑布流补货流程。
2. **新增密钥槽位**：统一在 `SecretKeyNames` 定义常量并通过 `KeyStore` 读写，严禁写入 `AppSettings` 或 SQLite。
3. **开源合规**：本仓库遵循 BSL 1.1；严禁引入 GPL/AGPL 代码或调用第三方商业软件私有接口。
