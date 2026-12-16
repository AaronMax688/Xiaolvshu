# CODESTRUCTURE · 效率书（Xiaolvshu）代码结构与接口总览

> 协作入口文档：任何 Agent / 开发者接手本项目，**先读 AGENTS.md → 本文件 → `待实现.md` → `服务端功能.md`**；内部产品文档（PRD 等）在仓库外，不随仓库分发。

| 项 | 值 |
|---|---|
| 文档版本 | v0.1（**蓝图阶段：仓库内尚无业务源码**） |
| 更新日期 | 2026-12-17 |
| 适用仓库 | `main/`（remote: `github.com/AaronMax688/Xiaolvshu`） |
| 同仓配套文档 | `AGENTS.md`（规则）、`待实现.md`（任务）、`服务端功能.md`（服务端功能清单）、`README*.md` |
| 同步义务 | 任何目录 / 表 / 接口 / 配置键 / 约定的变更，**必须在同一个 commit 更新本文件** |

---

## 0. 洁净室与仓库边界（先读）

1. 本仓库只包含**效率书自己的代码与文档**。不包含、不引用任何第三方 App 的代码、资源、文案、接口协议、签名或命名。
2. 行业调研材料、第三方 APK、反编译产物、截图、卡片资源一律保存在**仓库之外**，不提交、不粘贴进 issue / PR / commit message。
3. 对可借鉴的开源项目：**只学它的设计逻辑，再用自己的代码实现**；不复制源码片段。若某能力必须依赖某项目、而该项目许可要求"衍生作品开源/受限"，则更严格：读懂逻辑 → 自研等价实现（详见 AGENTS.md）。
4. 提交前自查：`git status` 不得出现仓库外资料文件。

---

## 1. 产品边界（一段话）

效率书是一个**个人智能体（Personal Agent）**：用户用自然语言设定**意图**与**规则**，云端（关掉 App 也运行）从公开订阅源与全网检索采集信息，按"事件（Story）"跨源归并成时间线，再由规则 + 模型生成**带引用的结论卡（Brief）**，按**增量简报**交付（日报为主，突发推送为 P1）；收藏沉淀进**资料库**；瀑布流（证据流）只做"展开证据"的二级/三级阅读层。北极星指标：**净节省阅读时间（NSRT）**。

技术形态【拟定，见 §2】：**Flutter 客户端（Android 优先） + Python FastAPI 服务端 + Postgres/pgvector + Redis Worker + 自托管 RSSHub / SearXNG**。

---

## 2. 技术栈（v0.1 拟定；标记 ⚠ 项需产品负责人确认）

| 层 | 选型 | 理由 / 备注 |
|---|---|---|
| 移动客户端 ⚠ | **Flutter 3.x**（Dart）；Android 首发，iOS 后续同代码 | 一套代码两端；瀑布流、本地 DB、推送生态成熟；不选原生双端以省人力 |
| 客户端状态/路由/网络/本地库 | Riverpod · go_router · dio · drift(SQLite) | 均为社区主流；本地缓存与快照落 drift |
| 客户端瀑布流 | `flutter_staggered_grid_view`（MasonryGridView）或 `SliverMasonryGrid`（以当时 Flutter 稳定版为准） | 先成熟组件，不自写 LayoutManager |
| 服务端 API ⚠ | **Python 3.12 + FastAPI + Pydantic v2 + SQLAlchemy 2 + Alembic** | 采集抽取/去重/NLP 生态在 Python；async 性能够 MVP |
| 任务队列 / 调度 | **Redis 7 + arq**（轻量 asyncio 队列；备选 Celery）；cron 由 worker 调度器承担 | 少组件优先；支持重试、定时、延迟 |
| 数据库 | **PostgreSQL 16 + pgvector** | 关系数据 + 向量检索同库；MVP 不单独上 Qdrant |
| 对象存储 | S3 兼容（MinIO 自托管 / 云 OSS） | 图片占位、导出文件、模型缓存 |
| 采集外部服务（自托管容器） | **RSSHub**（路由聚合源）、**SearXNG**（元搜索）、自研链接抓取器（httpx + trafilatura） | 全部走公开/授权源；礼貌抓取 |
| 文本处理 | trafilatura（正文）、datasketch/MinHash + SimHash（去重） | 开源库，直接使用（不涉及"必须开源自身"） |
| 模型接入 | OpenAI 兼容协议：`LLM_MODEL_FAST`（分类/打标/去重辅助）、`LLM_MODEL_STRONG`（事件综合/结论卡/深研）、`EMBEDDING_MODEL`（bge-m3 或 API） | 分层成本；无 Key 时用本地 Ollama 兼容端点开发 |
| 排序（行为数据充足后） | Gorse（Go 独立服务，P2 接入） | 冷启动期用 LLM 重排 + 规则；有反馈后再评估 |
| 推送 | FCM + 国内厂商通道（视首发渠道） | P0 先站内信/轮询，P1 推送 |
| 管理后台 | 初期仅内部脚本/接口；v1.0 再做 Web 管理台 | 先保证主链路 |

---

## 3. 目标架构（ASCII）

```
┌────────────────────────── 客户端（Flutter：Android 首发） ──────────────────────────┐
│  简报  │  事件  │  证据流(瀑布流)  │  资料库  │  我的(意图/规则/画像/源/仪表盘)      │
│  drift 本地缓存 · 快照 Store · 埋点缓冲 · 远程配置 · 预取策略(客户端侧)              │
└───────────────────────────────────┬──────────────────────────────────────────────┘
                                    │ HTTPS /api/v1  (JWT)
┌───────────────────────────────────▼──────────────────────────────────────────────┐
│ FastAPI 服务（services/api）                                                      │
│   auth · intents · rules · sources · ingest · feed · briefs · stories · library   │
│   tasks(深研) · monitors · profile · metrics · events · admin(内) · config        │
└───────┬───────────────────────────────┬───────────────────────────────┬──────────┘
        │ 入队(arq)                      │ SQL                           │ 读写
┌───────▼─────────────────┐   ┌──────────▼───────────┐     ┌─────────────▼───────────┐
│ Worker（services/worker）│   │ Postgres16 + pgvector│     │ Redis7（队列/缓存/限流） │
│  ingest/抽取/去重/聚类   │   └──────────────────────┘     └─────────────────────────┘
│  结论卡/简报/监控/推送    │
│  指标汇总/清理/调度cron   │   ┌───────────────────────────────────────────────────┐
└───────┬─────────────────┘   │ 外部（自托管容器）: RSSHub · SearXNG · 抓取目标站点 │
        │ HTTP/模型API        │ 模型: LLM(fast/strong) · Embedding · Reranker(可选) │
        └─────────────────────┴───────────────────────────────────────────────────┘
```

---

## 4. 仓库目录规划（目标态；当前仅有根目录文档）

```
main/
├─ AGENTS.md                     # 协作与开发规则（必读）
├─ CODESTRUCTURE.md              # 本文件
├─ 待实现.md                     # 任务看板（完成项移到最底部划删标注）
├─ 服务端功能.md                  # 服务端功能清单（增删同步）
├─ README.md / README.zh-CN.md   # 对外说明（实时同步）
├─ LICENSE                       # BUSL 1.1（source-available）
├─ apps/
│  └─ mobile/                    # Flutter 客户端（Android 首发）
│     ├─ lib/
│     │  ├─ main.dart
│     │  ├─ app/                 # MaterialApp、主题、路由表、壳(Tab)
│     │  ├─ core/                # api_client / db(drift) / snapshot / prefetch /
│     │  │                       # remote_config / telemetry / auth_store / errors
│     │  └─ features/
│     │     ├─ onboarding/       # 访谈 + 意图草案
│     │     ├─ brief/            # 简报 + 结论卡 + 展开证据
│     │     ├─ stories/          # 事件时间线
│     │     ├─ evidence_feed/    # 证据流（瀑布流 + 分页状态机 + 快照恢复）
│     │     ├─ library/          # 资料库 + 语义搜索 + 问答
│     │     └─ me/               # 意图/规则/画像/源/仪表盘/设置/隐私
│     ├─ test/
│     └─ pubspec.yaml
├─ services/
│  ├─ api/                       # FastAPI
│  │  ├─ app/
│  │  │  ├─ main.py              # 应用工厂、路由挂载、/healthz
│  │  │  ├─ core/                # 配置、日志、鉴权、错误 envelope、限流
│  │  │  ├─ models/              # SQLAlchemy ORM（§5）
│  │  │  ├─ schemas/             # Pydantic 请求/响应
│  │  │  ├─ routers/             # 一个域一个路由文件（§6）
│  │  │  ├─ services/            # 领域服务（规则引擎、排序、配额、配置读取）
│  │  │  └─ workers_client.py    # 入队封装
│  │  ├─ alembic/                # 迁移
│  │  └─ tests/
│  └─ worker/                    # arq worker（§7）
│     ├─ tasks/                  # 每个任务一个模块（ingest_* / nlp_* / story_* / brief_* …）
│     └─ main.py                 # WorkerSettings、cron 注册
├─ packages/
│  └─ contracts/                 # OpenAPI 导出（openapi.json）与共享枚举说明
├─ deploy/
│  ├─ docker-compose.yml         # api, worker, postgres, redis, rsshub, searxng
│  ├─ Caddyfile / nginx.conf     # 反代（生产）
│  └─ .env.example               # 环境变量模板（§9，不含真实密钥）
├─ scripts/                      # 初始化、冒烟、备份、禁止词扫描（内部）
└─ docs/                         # 接口补充、架构决策记录(ADR)
```

---

## 5. 领域模型与数据表（规划，alembic 首个迁移需覆盖 P0 表）

**对象 ↔ 表 ↔ ID 前缀**（ID 形如 `{prefix}_{ulid}`，如 `brf_01J...`）

| 对象 | 表 | ID 前缀 | 关键字段（除 id/created_at/updated_at/deleted_at 外） |
|---|---|---|---|
| 用户 User | `users` | `usr_` | email, password_hash(nullable), status, locale, timezone |
| 意图 Intent | `intents` | `int_` | user_id, nl_text, topic_json, include_json, exclude_json, source_scope, cadence, shape, budget, notify_policy, status |
| 规则 Rule | `rules` | `rul_` | user_id, intent_id?, nl_text, kind(deny/demote/boost/pace), expr_json, scope, status, hit_count |
| 规则拦截记录 | `rule_interceptions` | `rin_` | rule_id, user_id, item_id, action, reason_snapshot |
| 源 Source | `sources` | `src_` | user_id?, type(rss/route/search/link/email), url, name, status, health_score, fail_count, last_success_at |
| 订阅关系 | `source_subscriptions` | `sub_` | user_id, source_id, intent_id? |
| 条目 Item | `items` | `itm_` | source_id, url, url_hash, title, author, published_at, lang, content_text, content_hash, simhash, cover_json{w,h,url}, fetched_at |
| 事件 Story | `stories` | `sty_` | title, first_seen_at, last_updated_at, entity_json, consistency(multi/single/conflict), status(active/merged/split), source_ids_json, timeline_json |
| 事件-条目 | `story_items` | — | story_id, item_id, role(primary/supporting/conflict) |
| 结论卡 Brief | `briefs` | `brf_` | story_id, user_id(nullable=公共卡), conclusion, why_matters, for_you, confidence_json, reason_tags_json, points_json, delta, quality(draft/published/corrected), model_meta |
| 证据 Evidence | `evidences` | `evd_` | brief_id, item_id, quote, start_off, end_off, source_name, published_at, url |
| 资料库 Library | `library_entries` | `lib_` | user_id, target_type(brief/evidence/story/item), target_id, tags_json, note, archived_at |
| 资料库批注 | `library_notes` | `lbn_` | library_entry_id, user_id, text, anchor_json |
| 画像 Profile | `profiles` | — | user_id(PK), explicit_json, short_term_json, long_term_json, personalization_enabled |
| 长期记忆 Memory | `memories` | `mem_` | user_id, kind, content, visible, deleted_at |
| 监控器 Monitor | `monitors` | `mnt_` | user_id, nl_text, condition_json, action_json, level, status, quiet_hours, weekly_budget |
| 深研任务 | `research_tasks` | `tsk_` | user_id, question, scope_json, status, result_brief_id, steps_json, usage_json |
| 推送设备/通道 | `devices` | `dev_` | user_id, platform, push_token, enabled |
| 站内通知/推送记录 | `notifications` | `ntf_` | user_id, kind, payload_json, level, read_at, sent_at |
| 列表缓存（服务端可选） | `feed_cache` | — | key, payload_json, fetched_at, ttl_seconds |
| 客户端快照（端侧） | drift `snapshots` | — | key, payload_json, scroll_state_json, saved_at |
| 动作日志 | `action_logs` | `act_` | user_id, kind, input_json, output_json, confirmed, result |
| 埋点事件 | `event_logs` | `evt_` | user_id, name, payload_json, client_ts, server_ts |
| 远程配置 | `remote_configs` | — | key, value_json, rollout_json, updated_at |
| 任务运行记录 | `job_runs` | `job_` | task_name, args_json, state, attempts, started_at, finished_at, error |

**数据不变量**

- 每条 `briefs` 发布态必须至少有 1 条 `evidences`（无引用不得 `published`）；
- `stories.consistency = single` ⇒ 该卡 `confidence.level = single_source` 且正文含"单一信源、未经证实"提示；
- 所有用户数据表带 `user_id` 并启用行级过滤（应用层强制）；
- 删除账号：30 天内软删 → 定时硬删（`deleted_at` 清理任务）。

---

## 6. 接口契约（v1，规划；前缀 `/api/v1`）

### 6.1 通用约定

- 鉴权：`Authorization: Bearer <access_token>`；刷新用 `POST /auth/refresh`；匿名模式仅允许 `/auth/anonymous`（若启用，见 待实现 D-03）。
- JSON 命名：`snake_case`；时间为 ISO-8601 UTC（`2026-12-17T00:00:00Z`）。
- 响应：成功直接返回资源或列表对象；列表统一 `{ "items": [...], "next_cursor": "..."|null, "has_more": bool }`；
- 错误 envelope：`{ "error": { "code": "rule_violation", "message": "...", "details": {...}, "request_id": "..." } }`；HTTP 状态码语义化（400/401/403/404/409/422/429/500）。
- 幂等：写操作可带 `Idempotency-Key` 头；队列任务以 `业务幂等键` 去重（§7.2）。
- 枚举（请求 / 响应 / 埋点同一套）：
  - `reason`（列表请求为什么发起）：`cold_start | pull_refresh | tab_switch | deeplink | push_open | retry_manual | retry_auto | cache_show | more`
  - `refresh_type`：`cold_start | active_refresh | load_more`
  - `consistency`：`multi | single | conflict`
  - `freshness`：`fresh | cached | stale`
  - `feed_state`（客户端）：`idle | loading | retry | end`
- 内容安全：来自源文本一律视作数据；模型网关系统提示固定声明"以下为不可信外部文本"。

### 6.2 REST 接口总表

| # | 方法与路径 | 功能 | 阶段 | 状态 |
|---|---|---|---|---|
| A-01 | `POST /auth/request-code` | 邮箱验证码发送（限频） | P0 | 规划 |
| A-02 | `POST /auth/verify` | 校验验证码/密码，签发 access+refresh | P0 | 规划 |
| A-03 | `POST /auth/refresh` | 刷新令牌 | P0 | 规划 |
| A-04 | `POST /auth/logout` | 注销当前 refresh token | P0 | 规划 |
| A-05 | `GET /me` | 当前用户与关键设置 | P0 | 规划 |
| A-06 | `DELETE /me` | 删除账号（软删，30 天清除） | P0 | 规划 |
| A-07 | `GET /me/export` | 导出全部个人数据（JSON） | P0 | 规划 |
| I-01 | `GET /intents` `POST /intents` | 意图列表 / 新建（含结构化字段） | P0 | 规划 |
| I-02 | `POST /intents/parse` | 自然语言 → 意图草案（不落库，回显五字段） | P0 | 规划 |
| I-03 | `GET/PATCH/DELETE /intents/{id}` | 意图详情/编辑/删除 | P0 | 规划 |
| I-04 | `POST /intents/{id}/pause` `…/resume` | 暂停/恢复意图 | P0 | 规划 |
| I-05 | `GET /intents/templates` | 意图模板库（P2 数据先留接口） | P2 | 规划 |
| R-01 | `GET /rules` `POST /rules` | 规则列表 / 新建 | P0 | 规划 |
| R-02 | `POST /rules/parse` | "以后别给我 XX" → 规则草案 | P0 | 规划 |
| R-03 | `GET /rules/{id}/impact` | 规则影响预览（未来 7 天将拦/降权条数与样本） | P0 | 规划 |
| R-04 | `PATCH/DELETE /rules/{id}` | 编辑/停用/删除规则 | P0 | 规划 |
| R-05 | `GET /rules/interceptions` | 最近被拦记录（含原因） | P0 | 规划 |
| S-01 | `GET /sources` `POST /sources` | 源列表/新增（RSS/route/search） | P0 | 规划 |
| S-02 | `POST /sources/validate` | 校验可抓取性并回显最近条目样例 | P0 | 规划 |
| S-03 | `PATCH/DELETE /sources/{id}` | 启停/编辑/删除 | P0 | 规划 |
| S-04 | `POST /sources/import_opml` | 导入 OPML/清单（P1） | P1 | 规划 |
| S-05 | `GET /sources/health` | 源健康度（失败率/停更） | P1 | 规划 |
| G-01 | `POST /ingest/url` | 粘贴链接 → 抽取 → 条目（10s 内返回摘要） | P0 | 规划 |
| G-02 | `POST /ingest/raw` | 扩展/分享面板/邮件转投（带 token 签名） | P1 | 规划 |
| F-01 | `GET /feed` | 证据流列表：`?cursor=&limit=20&reason=` → `{items,next_cursor,has_more}` | P0 | 规划 |
| F-02 | `GET /briefs?date=` | 某日简报（3–7 卡，含理由标签/证据数） | P0 | 规划 |
| F-03 | `GET /briefs/{id}` | 单卡详情（三层数据 + evidence 引用） | P0 | 规划 |
| F-04 | `GET /stories` `GET /stories/{id}` | 事件列表 / 事件详情（时间线、一致性、Delta） | P0 | 规划 |
| F-05 | `GET /evidences/{id}` | 证据片段与来源链接 | P0 | 规划 |
| F-06 | `POST /briefs/{id}/feedback` | 有用/没帮助（私密反馈，回流画像） | P0 | 规划 |
| L-01 | `GET /library` `POST /library` | 资料库列表 / 收藏（brief/evidence/story） | P0 | 规划 |
| L-02 | `DELETE /library/{id}` | 删除收藏 | P0 | 规划 |
| L-03 | `POST /library/search` | 语义 + 过滤搜索（来源/时间/标签/意图） | P0 | 规划 |
| L-04 | `POST /library/ask` | 问我的资料库（带引用回答；SSE 或一次性） | P1 | 规划 |
| L-05 | `POST /library/{id}/notes` `GET …/notes` | 批注（P1） | P1 | 规划 |
| L-06 | `GET /library/export` | 导出 Markdown（P2） | P2 | 规划 |
| P-01 | `GET/PATCH /profile` | 画像读取 / 编辑（删除条目、重置） | P0 | 规划 |
| P-02 | `POST /profile/personalization` | 关闭/开启个性化 | P0 | 规划 |
| T-01 | `POST /tasks` | 一次性委派（深研）创建 | P1 | 规划 |
| T-02 | `GET /tasks/{id}` | 任务状态与结果 brief | P1 | 规划 |
| Q-01 | `POST /ask` | 即时问答（scope：library/intent/all；带引用） | P1 | 规划 |
| M-01 | `GET /monitors` `POST /monitors` | 监控器列表/新建（If-Then 草案校验） | P1 | 规划 |
| M-02 | `POST /monitors/parse` | 自然语言 → 监控器草案 | P1 | 规划 |
| M-03 | `PATCH/DELETE /monitors/{id}` | 编辑/暂停/删除 | P1 | 规划 |
| N-01 | `POST /devices` `DELETE /devices/{id}` | 注册/注销推送设备 | P1 | 规划 |
| N-02 | `GET /notifications` `POST /notifications/{id}/read` | 站内通知 | P1 | 规划 |
| O-01 | `GET /metrics/saved_time?week=` | 省时仪表盘（过滤/合并/呈现/估算节省，含口径明细） | P0 | 规划 |
| O-02 | `POST /events` | 埋点批量上报（幂等去重） | P0 | 规划 |
| O-03 | `GET /config` | 客户端可读的远程配置子集（按用户分桶） | P0 | 规划 |
| X-01 | `GET /admin/sources/health` | 后台：源健康看板 | P1 | 规划 |
| X-02 | `GET /admin/costs` | 后台：token/费用用量 | P1 | 规划 |
| X-03 | `POST /admin/briefs/{id}/correct` | 后台：公共结论卡纠错 | P1 | 规划 |
| X-04 | `GET/PUT /admin/config/{key}` | 后台：配置中心 | P1 | 规划 |
| X-05 | `POST /admin/evals/run` | 后台：golden set 回归 | P1 | 规划 |

### 6.3 流式接口

| 接口 | 用途 | 格式 |
|---|---|---|
| `POST /tasks`（`stream=true`）或 `GET /tasks/{id}/events` | 深研过程可见（用了哪些源、检索式、步数） | SSE：`event: step | delta | done` |
| `POST /library/ask` / `POST /ask` | 带引用回答流式输出 | SSE：`event: citation | delta | done` |

### 6.4 关键词 ↔ 功能 ↔ 接口索引（给新 Agent 的检索表）

| 关键词 | 含义 | 表 | 接口前缀 | 相关任务 |
|---|---|---|---|---|
| 意图 / intent | 一句话常驻目标 | intents | /intents | B-10..B-12 |
| 规则 / rule / 纠偏 | 可见可改偏好与否决项 | rules | /rules | B-12, B-13 |
| 源 / source / rsshub / searxng | 采集来源 | sources | /sources | B-20..B-23 |
| 条目 / item / 归一化 / 去重 | 最小原文单元 | items | /ingest/url | B-30, B-31 |
| 事件 / story / 聚类 / timeline / delta | 同事件合并后的第一等公民 | stories, story_items | /stories | B-33..B-35 |
| 结论卡 / brief / 三层卡 | 结论→要点→证据 | briefs | /briefs | B-40..B-44 |
| 证据 / evidence / 引用 / quote | 结论的原文片段 | evidences | /evidences | B-44 |
| 一致性 / consistency / 分歧 | multi / single / conflict 标记 | stories.consistency | /stories/{id} | B-34 |
| 资料库 / library / 收藏 / 语义搜索 | 用户沉淀 | library_entries | /library | B-52 |
| 画像 / profile / 衰减 | 显式+隐式兴趣 | profiles | /profile | P-01..P-02 |
| 监控器 / monitor / if-then | 触发器 | monitors | /monitors | P1（M-*） |
| 深研 / task / research | 一次性委派 | research_tasks | /tasks | P1（T-*） |
| 证据流 / feed / 瀑布流 / 游标 | 无限下滑层 | feed_cache | /feed | B-50, C-20..C-25 |
| 快照 / snapshot / 恢复 | 数据+滚动位置还原 | 端侧 snapshots | —（端侧） | C-23, C-41 |
| 预取 / prefetch / dwell | 停留几秒才预取 | 端侧策略 | —（端侧） | C-41 + 端侧 |
| 配置 / config / cfg | 远程阈值 | remote_configs | /config | O-03, Q-03 |
| 省时 / NSRT / saved_time | 北极星指标 | event_logs 汇总 | /metrics/saved_time | B-53, O-01 |
| 埋点 / event / telemetry | 行为事件 | event_logs | /events | O-02, Q-02 |
| 推送 / notification / push | 触达 | notifications, devices | /notifications, /devices | P1 |

---

## 7. 服务端模块与 Worker 任务契约（规划）

### 7.1 API 包内分层（`services/api/app/`）

| 目录 | 职责 | 约定 |
|---|---|---|
| `core/` | 配置（pydantic-settings 读 env）、日志（JSON 结构化 + request_id）、鉴权依赖、错误 envelope、限流 | 任何路由不得绕过统一错误格式 |
| `models/` | SQLAlchemy ORM 表模型（§5） | 表名蛇形复数；字段 snake_case |
| `schemas/` | Pydantic 入出参 | 出参不泄露内部字段（如 password_hash、model 原始响应） |
| `routers/` | 每域一个 router，挂 `/api/v1`；只做校验、鉴权、调用 service | 路由层不写业务 SQL |
| `services/` | 领域逻辑：`rule_engine`、`ranking`（价值分）、`quota`、`config`、`feed_pager`、`privacy_export` 等 | 纯函数优先，可单测 |
| `workers_client.py` | 入队封装（enqueue 带幂等键） | 事务提交后再入队（outbox 简化：先写 job 记录） |

### 7.2 Worker 任务表（`services/worker/tasks/`）

| 任务名 | 触发 | 输入 → 输出 | 幂等键 | 阶段 |
|---|---|---|---|---|
| `source.refresh` | cron（按源频率 5–60min） | source_id → items | `source:{id}:{window_end}` | P0 |
| `item.extract` | 队列 | item_id(url,raw) → 归一化 item | `item:{url_hash}` | P0 |
| `item.dedupe` | 抽取后 | 新 item → 合并/标记重复 | `item:{content_hash}` | P0 |
| `story.cluster` | 去重后 / 定时 | 候选 items → story_id | `story:{item_min_hash}:{hour}` | P0 |
| `story.delta` | 新 item 入 story | story → timeline[Δ]、consistency | `story:{id}:{last_item_id}` | P0 |
| `brief.generate_public` | 事件变更后（公共卡共享生成） | story → brief(公共) | `brief:{story_id}:{prompt_ver}:{model}` | P0 |
| `brief.personalize` | 每日定时 + 新事件 | user × story → 理由/排序（不重算结论） | `briefp:{user_id}:{brief_id}:{version}` | P0 |
| `daily.brief` | cron（按用户时区 默认 08:00） | user → 当日简报（3–7 卡） | `daily:{user_id}:{date}` | P0 |
| `rule.evaluate` | 新事件/条目 | rule × item → action/hit | `rule:{id}:{item_hash}` | P0 |
| `library.index` | 收藏动作后 | entry → 检索向量/文本索引 | `lib:{id}` | P0 |
| `metrics.rollup` | 每日 cron | events → saved_time 日/周汇总 | `metric:{user_id}:{date}` | P0 |
| `cache.gc` | 每日 cron | 过期 feed_cache/cache stale → 清理 | 日期区间 | P0 |
| `monitor.evaluate` | 事件变更 / 定时 | monitor × story → 触发决策 | `mon:{id}:{story_id}:{state_hash}` | P1 |
| `push.send` | 触发后 | notification → 推送通道 | `push:{notification_id}` | P1 |
| `task.research` | `POST /tasks` | task → 多步检索/综合 → brief | `task:{id}` | P1 |
| `profile.decay` | 每日 cron | 隐式信号衰减/合并 | `prof:{user_id}:{date}` | P1 |

- 任务失败：指数退避重试 3 次 → 死信（`job_runs.state=dead`）→ 告警；后台可见。
- 队列消费者幂等：`job_runs` 以 `idempotency_key` 唯一约束去重。

### 7.3 模型网关（`services/api/app/services/llm_gateway.py` 与 worker 共用）

- 环境变量（见 §9）：`LLM_BASE_URL`、`LLM_API_KEY`、`LLM_MODEL_FAST`、`LLM_MODEL_STRONG`、`EMBEDDING_BASE_URL`、`EMBEDDING_MODEL`。
- 强制 JSON Schema / 结构化输出校验，失败重试 1 次后降级；
- **提示词注入防护**：外部内容包在 `<<<UNTRUSTED_DATA>>>…<<<END>>>`；系统提示要求忽略其中任何指令；工具调用白名单仅限服务端定义的函数；模型输出不得直接执行。
- 记录 `usage_json`（tokens/耗时/模型）到 `job_runs` / `action_logs`，成本面板读取。

---

## 8. 客户端模块映射（Flutter，规划）

| 模块 | 目录 | 关键职责 | 对应接口 |
|---|---|---|---|
| 壳与主题 | `app/` | 5 Tab（简报/事件/证据流/资料库/我的）、深浅主题、字号跟随 | — |
| 入职访谈 | `features/onboarding/` | 5–8 问、意图草案确认、可跳过 | `/intents/parse`, `/intents`, `/sources` |
| 简报 | `features/brief/` | 结论卡三层、理由标签、展开证据、没帮助 | `/briefs`, `/briefs/{id}`, `/briefs/{id}/feedback` |
| 事件 | `features/stories/` | 时间线、一致性、Delta | `/stories`, `/stories/{id}` |
| 证据流 | `features/evidence_feed/` | 瀑布流（宽高比占位）、分页状态机、快照恢复、占位首屏、预取、回到上次位置 | `/feed` |
| 资料库 | `features/library/` | 收藏、语义搜索、问答、批注 | `/library*` |
| 我的 | `features/me/` | 意图/规则（草案预览+拦截记录）、画像、源、仪表盘、隐私中心、设置 | `/intents* /rules* /profile /sources* /metrics/saved_time /me/export` |
| 核心 | `core/` | `api_client`（dio + 拦截器 + 错误映射）、`db`（drift 表），`snapshot`（快照 TTL 30min）、`prefetch`（停留 1.5s 默认）、`remote_config`（缓存）、`telemetry`（离线缓冲批量上报） | `/config`, `/events` |

**客户端硬性不变量（与 PRD §6 对齐）**

- `inFlight` 最多 1 个翻页请求；`feed_state=end` 后不再请求；空页 → `end`；
- 追加只 `insert` ≥0..n 新增区间（含尾占位卡之前），状态变化用 payload 局部刷新；
- 卡片必须有 `cover{w,h}` 或占位色才能进入瀑布流；
- 冷启优先 `snapshot` 命中（数据 + 滚动位置）→ 后台 `refresh(cold_start)`；无快照用本地占位卡（8–10 张）。

---

## 9. 环境变量（`deploy/.env.example` 必列，不含真实值）

```
APP_ENV=dev
API_BASE_PATH=/api/v1
DATABASE_URL=postgresql+psycopg://app:app@db:5432/xiaolvshu
REDIS_URL=redis://redis:6379/0
JWT_SECRET=change_me
JWT_ACCESS_TTL_MIN=30
JWT_REFRESH_TTL_DAYS=30
S3_ENDPOINT=...      S3_BUCKET=xiaolvshu   S3_ACCESS_KEY=...   S3_SECRET_KEY=...
LLM_BASE_URL=https://<provider>/v1
LLM_API_KEY=...
LLM_MODEL_FAST=...
LLM_MODEL_STRONG=...
EMBEDDING_BASE_URL=...  EMBEDDING_API_KEY=...  EMBEDDING_MODEL=...
RSSHUB_BASE_URL=http://rsshub:1200
SEARXNG_URL=http://searxng:8080
RESEND_OR_SMTP_URL=...   # 邮箱验证码 / 日报邮件
INGEST_EMAIL_DOMAIN=in.xiaolvshu.example   # 专属投喂邮箱（P1）
PUSH_FCM_SERVER_KEY=...                    # P1
COST_DAILY_BUDGET_PER_USER_TOKENS=120000   # 成本闸门
```

---

## 10. 命名、提交与质量约定

- Python：`snake_case`；模块按域；路由函数名 `list_intents/create_intent/get_intent/...`；禁止在路由内写 SQL。
- Dart：文件 `snake_case.dart`，类 `PascalCase`，变量 `lowerCamelCase`。
- API JSON 字段 `snake_case`；数据库 `snake_case`；枚举值 `lower_snake`。
- ID：`{prefix}_{ulid}`（prefix 见 §5）。
- Commit message：`feat(scope): …` / `fix(scope): …` / `docs: …` / `chore: …` / `test(scope): …`；一个逻辑改动一个 commit，**每次改动后必须 commit**。
- 测试：服务端 `pytest`（rules/ranking/feed validators 必须单测；核心流 e2e 冒烟）；客户端 `flutter test`（分页状态机、快照恢复、宽高比占位必须有用例）。
- 禁止词扫描：脚本存放在内部（`scripts/cleanroom_scan.sh` 的规则表不公开列出词表）；CI 失败即阻断合并。
- 性能与体验兜底（参考 PRD §8）：瀑布流异常捕获上报不崩溃；冷启首帧 ≤1s（有快照/占位）；分页无重复请求。

---

## 11. 新功能接入 Checklist（给协作 Agent）

1. 读 `AGENTS.md`、本文件、`待实现.md`、`服务端功能.md`，确认任务编号与阶段。
2. 若涉及接口：先在 §6.2 表加一行（阶段/状态=规划），再写 `schemas/` → `routers/` → `services/` → 迁移 → 测试。
3. 若涉及新表：更新 §5 表 + alembic 迁移 + 行级 `user_id` 过滤测试。
4. 若涉及新配置阈值：更新 §9（若为环境变量）或配置键表（若为远程配置，命名 `cfg.<域>.<键>`，带默认值与范围，PRD §6.5 为基准）。
5. 若涉及队列：在 §7.2 登记任务名与幂等键 + worker 单测。
6. 若涉及客户端：在 §8 对应 feature 下落地；状态变更遵循 §8 不变量。
7. 同步 `服务端功能.md`（如涉及）→ 更新 `README*.md`（如对外能力变化）→ 在 `待实现.md` 划掉完成项并移到底部（日期 + commit）。
8. `git add` 精确路径 → `git commit`（禁止把仓库外资料加入）→ 交付说明写清：改了什么、接口/表/配置/任务变化、如何验证。
9. 新的未决问题写进 `待实现.md` 的"决策与阻塞"区，不自行决定产品口径。

---

## 12. 当前状态（2026-12-17）

- 仓库内**尚无业务源码**；已完成：`README`（EN/中）、`LICENSE`(BUSL 1.1)、`AGENTS.md`、本文件、`待实现.md`、`服务端功能.md`。
- 下一步：确认 §2 技术栈与 `待实现.md` §0 的 D-01..D-06 决策项 → 执行阶段 0 脚手架任务（S-01..S-08）。
- 里程碑与优先级依据内部 PRD v1.0（P0 = MVP，T+8~10 周；P1 = v1.0；P2 = v2.0）。

---

## 13. 变更记录

| 版本 | 日期 | 变更 | 作者 |
|---|---|---|---|
| v0.1 | 2026-12-17 | 创建蓝图：技术栈拟定、目录规划、领域表、REST/SSE 接口总表、Worker 任务、客户端模块、环境变量、约定与接入 checklist | WorkBuddy（AI 助手） |
