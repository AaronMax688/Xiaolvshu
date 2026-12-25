# 效率书（Xiaolvshu）v0.1 架构与端侧两级 AI 筛选规格

> 本文档对应阶段一架构定稿：确定 **两级 AI 筛选漏斗协议**、**多模型与 DeepSeek 联网配置规范**、以及 **平行信息源与内置 RSSHub 模板清单**。  
> 技术栈：**Flutter 3.x + Dart 3.x + Drift (SQLite + FTS5)**，无独立服务端（纯手机端 + 用户自备 API Key）。

---

## 1. 总体数据流（生产-消费解耦）

```text
[前台增量刷新 / Android WorkManager / Android 可选前台服务 / iOS BGTask / 未读库存 < 15 触发]
        │
        ▼
┌──────────────────────────────────────────────────────────┐
│ 信息获取内核 SourceFetchEngine（声明式平行源 + 后端回退）    │
│ 平行源：DeepSeek Search / Tavily / Exa / Brave / 博查 /   │
│        RSS & RSSHub / GitHub / HN / V2EX / Web Fetch     │
│ 机制：参数前置校验 → 平台冷却(3600s) → 并发槽(单源2/全局4)   │
│      → 有序后端回退 → FINAL_CODES 止损 → 统一 Envelope    │
└──────────────────────────────────────────────────────────┘
        │  归一化 RawFeedItem[]
        ▼
┌──────────────────────────────────────────────────────────┐
│ 本地快速去重 & 新鲜度过滤（0 Token）                       │
│ 1) URL 规范化（去 utm_*/fbclid/gclid/片段）+ dedupeKey    │
│ 2) 本地 SQLite 历史查重 & 新鲜度窗口过滤                    │
└──────────────────────────────────────────────────────────┘
        │  新增待筛选条目
        ▼
┌──────────────────────────────────────────────────────────┐
│ L1 粗筛漏斗（廉价快模型，按批 50~100 条标题打包）           │
│ 1) 用户关注点自然语言 → MD5 Hash 校验 → 变更才重提结构化标签 │
│ 2) 结合负向屏蔽词与关注点权重，批量输出 score(0~10)+tag+理由│
│ 3) 过滤低于阈值条目（默认 < 5.5 丢弃），通过者进入 L2 去重  │
└──────────────────────────────────────────────────────────┘
        │
        ▼
┌──────────────────────────────────────────────────────────┐
│ L2 精排与事件去重（仅对 L1 过线条目）                       │
│ 1) 语义事件级去重（同产品不同事件保留，同事件合并证据链接）   │
│ 2) Balanced Digest 分类配额均衡（防单一热点刷屏）           │
│ 3) 写入本地 SQLite 候选池（附封面宽高比、来源、初始摘要）     │
└──────────────────────────────────────────────────────────┘
        │
        ▼
┌──────────────────────────────────────────────────────────┐
│ 消费侧：类小红书双列瀑布流（毫秒级分页读取本地 SQLite）       │
│ - 点击展开卡片 → 按需正文提取(Dart Readability → DeepSeek  │
│   Fetch 回退) + L2 强模型精读摘要 + 可选联网追问            │
│ - 不感兴趣 / 多看这类 / 收藏 / 对话指令 → 更新 USER_INTERESTS│
└──────────────────────────────────────────────────────────┘
```

---

## 2. 两级 AI 筛选漏斗协议

### 2.1 阶段 A：关注点标签提取（Hash 缓存）
* 对用户全部关注点文本 + 负向屏蔽规则做规范化后计算 `SHA-256 / MD5` 摘要。
* 仅当摘要变化时调用 L1 模型提取结构化标签 `List<InterestTag>`（字段：`id`, `name`, `description`, `weight`, `negativeRules`），存入本地表 `interest_tags`。未变化时直接复用缓存，0 Token 消耗。

### 2.2 阶段 B：L1 批量标题粗筛（低成本核心）
* **批大小**：默认 `batchSize = 60`（可配置 `30~100`），仅传递 `[idx, title, sourceName, publishedAt, shortSnippet(<=120字)]`。
* **输出契约（严格 JSON，解析失败触发 1 次自动 Repair 重试）**：
```json
{
  "results": [
    {
      "idx": 0,
      "score": 8.2,
      "tags": ["端侧AI", "芯片"],
      "one_line": "一句话核心价值说明",
      "keep": true
    }
  ]
}
```
* **降级兜底**：若用户尚未填写 API Key 或模型临时不可用，自动降级为**本地规则 + 关键词匹配 + 时间新鲜度打分**，并明确提示错误原因与修复指引，保证瀑布流不崩溃、不白屏。

### 2.3 阶段 C：L2 事件级去重、配额均衡与按需精读
1. **事件级去重**：对当批 `keep == true` 且高分条目按分降序送入去重 Prompt，仅合并**完全同一真实事件/发布/公告**，保留最高分项为主卡并将重复项 URL 挂为 `evidenceUrls`。
2. **分类配额均衡（Balanced Digest）**：每批入池限制单个标签占比不超过 `maxPerTagRatio = 0.4`（可配置），避免某一热点把整个瀑布流占满。
3. **按需 L2 精读（Detail Enrichment）**：用户点击卡片进入详情页时，若正文未抓取则先执行正文提取流水线，再按需调用 L2 强模型输出结构化精读（核心结论、关键事实、延伸视角、原始来源），并缓存到本地 SQLite 避免重复计费。

---

## 3. 多模型 API 与 DeepSeek 联网配置规范

所有密钥均通过 `flutter_secure_storage`（Android Keystore / iOS Keychain）加密存储，严禁写入明文数据库或日志。

| 配置槽位 | 协议支持 | 推荐用途 | 说明 |
|---|---|---|---|
| **L1 粗筛模型** | OpenAI 兼容 / DeepSeek 官方 | 批量标题粗筛、标签提取、事件去重 | 默认推荐 `deepseek-chat`（低成本、高吞吐） |
| **L2 精读与对话模型** | OpenAI 兼容 / DeepSeek 官方 | 详情页深度精读、卡片追问、关注点整理 | 默认推荐 `deepseek-chat` 或 `deepseek-reasoner` |
| **DeepSeek 联网开关** | `deepseek_web_search` + `deepseek_read_url` | 卡片追问与深度精读时由模型自主联网 | 对话工具不额外收工具费，仅按 Token 计费 |
| **DeepSeek 独立工具** | `POST /v1/tools/search` & `/v1/tools/fetch` | 作为平行检索源 + 网页正文提取云端回退 | 按成功次数计费，与其它检索源平行 |
| **其他平行搜索 API（可选）** | Tavily / Exa / Brave / 博查 / SearXNG | 平行检索补全不同索引覆盖面 | 用户按需填写，未填则自动跳过 |

---

## 4. v0.1 平行信息源矩阵与内置 RSSHub 模板

所有信息源遵循统一抽象 `InfoSource`（声明 `id`, `name`, `level`, `actions`, `authKind`, `backends`），全部平行运作，任一源失败不影响其他源入池：

| 渠道 ID | 类型 | 动作 | 后端顺序（首选 → 回退） | 鉴权 |
|---|---|---|---|---|
| `deepseek_search` | 平行搜索 API | `search`, `read` | DeepSeek `/v1/tools/search` / `/v1/tools/fetch` | DeepSeek Key |
| `tavily_search` | 平行搜索 API | `search` | Tavily REST API | Tavily Key |
| `exa_search` | 平行搜索 API | `search` | Exa REST API | Exa Key |
| `bocha_search` | 平行搜索 API | `search` | 博查 Web Search REST API | 博查 Key |
| `rss` | 开放订阅 | `timeline` | 直接 HTTP 拉取 RSS 2.0 / Atom XML | 无 |
| `rsshub` | 内置路由模板 | `timeline` | 用户配置的 RSSHub 实例域名 + 内置路由模板 | 无 / 可选 AccessKey |
| `github` | 开放技术源 | `search`, `trending` | GitHub REST API（支持可选 PAT 提升限额） | 无 / 可选 Token |
| `hackernews` | 开放技术源 | `top`, `search` | Algolia HN Search API → Firebase HN API | 无 |
| `v2ex` | 开放社区源 | `hot`, `node` | V2EX 公开 JSON API v1 | 无 |
| `web_article` | 网页正文提取 | `read` | Dart 原生 Readability/Defuddle 提取 → DeepSeek `/v1/tools/fetch` | 无 / 回退用 DeepSeek Key |

### 内置 RSSHub 常用模板示例（用户只需填自己的/公共 RSSHub 实例域名）
* B 站 UP 主投稿：`/bilibili/user/video/{uid}`
* B 站热榜：`/bilibili/ranking/0/3/1`
* 微博博主：`/weibo/user/{uid}`
* 知乎热榜：`/zhihu/hot`
* 少数派最新：`/sspai/index`
* 36Kr 快讯：`/36kr/newsflashes`
* 掘金热门：`/juejin/trending/all/weekly`
* GitHub Trending：`/github/trending/daily/{language}`

---

## 5. 前后台双态调度规范

| 运行态 | Android 策略 | iOS 策略 |
|---|---|---|
| **前台活跃** | 打开 App 立即增量刷新；未读池 `< 15` 条静默补货；卡片反馈实时更新画像 | 同 Android |
| **后台标准档（默认）** | `WorkManager` 周期后台任务（最短 15 分钟周期，系统省电调度） | `BGAppRefreshTask`（短频拉取）+ `BGProcessingTask`（充电/闲时筛选）+ 切回前台秒级补齐 |
| **Android 强后台档（开关开启）** | `flutter_foreground_task` 前台服务 + 常驻状态栏通知 + 引导用户配置电池白名单，按自定义间隔持续拉取与本地通知 | iOS 客观不支持无服务端 7×24 强常驻（UI 明确告知并引导开启后台刷新） |
