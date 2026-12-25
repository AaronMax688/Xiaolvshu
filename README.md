# Xiaolvshu 📗 效率书

**简体中文** | [English](./README.en.md)

**Agent 时代的端侧个人信息终端**

> **效率书（Xiaolvshu）** 是一款面向移动端的 **无服务端、本地优先（Local-First）Personal Agent**，基于 **Flutter + Dart + Drift（SQLite + 原生 FTS5）** 构建。仅依靠用户的手机与自备 API Key，即可围绕自定义关注点并行检索全网信息，通过两级 AI 漏斗低成本筛选与事件去重，并以丝滑的类小红书双列瀑布流呈现。

---

## 核心特性（v0.1 MVP 已实现）

* **零服务端、隐私优先**：无需部署任何后端服务器。所有 API Key 均通过系统 Keychain / Android Keystore（`flutter_secure_storage`）加密托管；全部资讯池、兴趣画像与对话历史仅保存在手机本地 SQLite 数据库中。
* **声明式平行信息源内核**：支持参数前置校验、单源 2 / 全局 4 并发槽、429 平台级冷却短路（3600s）、后端短暂停用 TTL 与版本指纹失效、有序后端回退以及 `FINAL_CODES` 止损；内置一键「信息源体检」。
* **两级 AI 筛选漏斗（生产-消费解耦）**：
  * **消费侧**：瀑布流直接从本地 SQLite 候选池毫秒级分页读取，不阻塞滑动；当未读库存低于阈值（默认 `< 15` 条）时静默触发后台补货。
  * **L1 低成本批量粗筛**：对关注点文本做 MD5 哈希缓存（兴趣未变 0 Token），按批打包标题评分（JSON 异常自动修复重试；未填 Key 时自动降级为本地关键词与新鲜度规则筛选并清晰提示）。
  * **L2 精排与按需精读**：语义事件级去重（合并同事件多源证据链 `evidenceUrls`）+ Balanced Digest 分类配额均衡（防单一热点刷屏）；仅在点击展开卡片时按需提取正文并生成 L2 深度精读。
* **类小红书双列瀑布流 + SQLite FTS5 全文检索**：
  * 支持双列瀑布流 / 单列阅读视图一键切换；
  * 封面图预置宽高比防跳动、加载更多四态状态机与在途锁、弱网旧缓存视觉弱化；
  * 内置端侧 SQLite FTS5 全文搜索（支持中英文检索与 LIKE 降级兜底）。
* **前后台双态调度**：
  * **前台**：启动增量补齐、网络恢复（`netRecover`）自动重试；
  * **Android 后台**：默认省电 `WorkManager` 周期拉取，并支持用户在设置中手动开启 **Android 强后台模式**（前台服务常驻通知 + 电池优化白名单引导）；
  * **iOS 后台**：配置 `BGAppRefreshTask` / `BGProcessingTask` 系统调度，配合切回前台秒级补齐（遵循 iOS 客观系统边界）。
* **可选「本地电脑作为服务端」（7×24 私有协同节点）**：
  * 支持将用户自己的 Windows / macOS / Linux 电脑直接变成效率书私有服务端，彻底突破手机端后台限制且无需购买云服务器；
  * **双启动方式**：桌面版 App 设置页一键开启（自动展示局域网 IP 与 Bearer Token），或通过独立纯 Dart 命令行 `dart run bin/xiaolvshu_server.dart --port 8787` 挂在常开电脑/NAS 上；
  * 手机端通过局域网或 Tailscale 连接后，可秒级同步候选池落盘离线刷流、回传反馈与画像，甚至可免配手机端 API Key 直接复用电脑端密钥执行精读与助手对话；关闭即可随时恢复 100% 手机单机模式。
* **隐身式 Personal Agent 策展闭环**：
  * 卡片「多看这类 / 不感兴趣 / 收藏」以及自然语言对话（策展助手 / 卡片内联追问）均会直接更新本地 `USER_INTERESTS` 画像、屏蔽词与信息源权重；
  * 支持 DeepSeek 原生服务端联网工具（`deepseek_web_search` / `deepseek_read_url`）与 5 个端侧工具，配合会话摘要检查点控制上下文预算。

---

## 已内置平行信息源

所有检索与开放源在获取层**平行并列**，单源异常互不影响：

| 信息源 | ID | 能力与回退策略 | 鉴权要求 |
|---|---|---|---|
| **DeepSeek 联网检索** | `deepseek_search` | 官方 `POST /v1/tools/search` 全网检索与 `/v1/tools/fetch` 正文抓取 | DeepSeek API Key |
| **博查中文搜索** | `bocha_search` | 国内中文 Web Search REST API | 博查 API Key（可选） |
| **Tavily 搜索** | `tavily_search` | 面向 Agent 的高精度检索 API | Tavily API Key（可选） |
| **Exa 语义搜索** | `exa_search` | 神经语义检索技术与英文资讯 | Exa API Key（可选） |
| **SearXNG 聚合搜索** | `searxng_search` | 连接用户自建或公共 SearXNG JSON 实例 | 实例域名（可选） |
| **RSS / Atom 订阅** | `rss` | 原生解析 RSS 2.0 与 Atom XML | 无需 Key |
| **RSSHub 模板订阅** | `rsshub` | 内置 B站 / 知乎 / 微博 / 少数派 / 36氪 / 掘金 / GitHub Trending 路由模板 | 填入公共/自建实例域名 |
| **Hacker News** | `hackernews` | 首选 Algolia API → 自动回退 Firebase 官方 API | 无需 Key |
| **GitHub 开源项目** | `github` | 检索近期活跃高星开源仓库 | 无需 Key（可选 PAT 提额） |
| **V2EX 热门** | `v2ex` | 公开热门主题 JSON API | 无需 Key |
| **网页正文提取** | `web_article` | 首选 Dart 原生 Readability/Defuddle 提取（含登录墙/空壳检测）→ 回退 DeepSeek Fetch | 无需 Key（回退用 DeepSeek Key） |

---

## 系统数据流

```text
[前台增量 / 网络恢复 / Android WorkManager & 可选前台服务 / iOS BGTask / 未读池 < 15]
                                      │
                                      ▼
       声明式平行信息源引擎（并发槽 · 冷却短路 · 有序回退 · FINAL_CODES 止损）
                                      │
                                      ▼
           跨源 URL 规范化去重 & 本地查重（0 Token）→ L1 批量粗筛
                                      │
                                      ▼
         L2 语义事件去重（证据链合并）+ Balanced Digest 配额均衡 → 本地 SQLite 池
                                      │
                                      ▼
        双列瀑布流毫秒级分页消费 ←── 卡片反馈 / 自然语言助手 ──→ 更新本地 USER_INTERESTS
```

---

## 快速开始

### 1. 环境准备

* Flutter `>= 3.30` / Dart `>= 3.10`（本仓库已在 Flutter `3.50.3` / Dart `3.14.3` 验证通过）
* 国内开发建议配置 Flutter 官方镜像环境变量以加速依赖拉取：
  ```powershell
  $env:PUB_HOSTED_URL = "https://pub.flutter-io.cn"
  $env:FLUTTER_STORAGE_BASE_URL = "https://mirror.sjtu.edu.cn/flutter"
  ```
* Android 构建文件已内置阿里云 Maven 镜像优先配置。

### 2. 安装依赖、测试与运行

* **Windows 一键启动与 Android 打包**：双击 [启动效率书.bat](./启动效率书.bat)（支持桌面端运行 / 仅电脑服务端 / 手机真机调试 / **一键打 Android 通用与分架构瘦身 APK** / 一键测试），或双击 [启动本地电脑服务端.bat](./启动本地电脑服务端.bat) 直启 7×24 电脑服务端。
* **macOS 本地 iOS 打包**：在 Mac 终端执行 `chmod +x scripts/build_ios.sh && ./scripts/build_ios.sh`（支持无签名 `.ipa`、正式签名 `.ipa` 与直连真机运行）。
* **无苹果设备云端打 Android / iOS 包**：在 GitHub 仓库的 **Actions** 页选择 `Build Xiaolvshu (Android & iOS)` 点击 **Run workflow**（或推送 `v*` 标签），由云端同时产出 Android APK 与 iOS 无签名 `.ipa` 安装包（配置文件：[.github/workflows/build.yml](./.github/workflows/build.yml)）。

命令行方式：

```powershell
# 拉取依赖
flutter pub get

# 静态检查与自动化测试（10 项核心单元与组件测试）
flutter analyze
flutter test

# 在已连接的 Android / iOS 设备或 Windows 桌面运行
flutter run
# 或指定 Windows 桌面快速预览（内置「本机作为服务端」开关）
flutter run -d windows

# 也可将电脑作为独立无界面 7×24 本地服务端启动（纯 Dart）
dart run bin/xiaolvshu_server.dart --port 8787 --interval 20
```

### 3. 首次使用建议

1. 打开右下角 **「设置」**，填入你的 **DeepSeek API Key**（单个 Key 即可直接跑通“联网搜索 + 网页抓取回退 + L1/L2 筛选精读 + 追问对话”全链路），也可按需配置 L1/L2 双模型或其他平行搜索 Key。
2. 打开 **「信息源」**，启用需要的平行信息源与内置 RSSHub 模板，点击「连接测试」确认连通性。
3. 回到 **「发现」** 下拉刷新，即可在双列瀑布流中浏览筛选后的内容，并通过 **「助手」** 用自然语言随时调整关注点与屏蔽规则。

---

## 项目文档

* [CODESTRUCTURE.md](./CODESTRUCTURE.md) — 完整代码目录、SQLite/FTS5 表结构、核心类接口与二次开发约定
* [docs/ARCHITECTURE_SPEC.md](./docs/ARCHITECTURE_SPEC.md) — v0.1 端侧架构与两级 AI 筛选漏斗协议规格

---

## 后续路线图（v0.2+）

* 集成 `sqlite-vec` 端侧向量扩展（搭配可选 Embedding API / 端侧轻量模型），与 FTS5 组成混合检索和本地个性化重排
* 停留 1~2 秒正文/大图预取与后 1 屏预加载、首次无网骨架占位首屏
* 充电/闲时增量关注点整理（游标机制）与“有事才打扰”本地推送门禁
* 系统分享菜单一键投喂（“分享到效率书”）

---

## 许可证

本项目采用 **Business Source License 1.1 (BSL 1.1)** 许可协议（将于 2030 年 12 月 17 日转换为 Apache License 2.0）。个人非商业用途及组织内部自用免费，对外提供托管服务或商业嵌入式分发需获取商业授权。详见 [LICENSE](./LICENSE)。
