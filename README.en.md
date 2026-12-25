# Xiaolvshu 📗

[简体中文](./README.md) | **English**

**Personal Information Terminal in the Agent Era**

> **Xiaolvshu (效率书)** is a serverless, local-first mobile Personal Agent built with **Flutter + Dart + Drift (SQLite + native FTS5)**. Powered solely by your phone and your own API keys, it queries parallel web sources around your custom points of interest, screens and deduplicates items through a low-cost two-stage AI funnel, and presents them in a smooth waterfall-style information feed.

---

## Key Features (v0.1 MVP)

* **Zero-server, privacy-first**: No backend server required. All API keys are encrypted in system Keychain / Android Keystore (`flutter_secure_storage`), and all candidate feeds, interest profiles, and chat histories remain in local SQLite.
* **Declarative parallel source engine**: Supports upfront parameter validation, concurrency slots (2 per source / 4 global), 429 platform cooldown short-circuiting (3600s), short-lived backend pause TTL with adapter version fingerprinting, ordered backend fallbacks, and `FINAL_CODES` early-stop protection, plus one-tap source health checks.
* **Two-stage AI screening funnel (Producer–Consumer decoupled)**:
  * **Consumer side**: The waterfall feed paginates directly from local SQLite in milliseconds without blocking scroll; when unread stock drops below threshold (default `< 15`), background refill triggers silently.
  * **L1 low-cost batch screening**: MD5 hash caching for interest tag extraction (0 tokens when unchanged) and batched title scoring (with automatic JSON repair retry, plus local keyword/freshness heuristic fallback when no API key is configured).
  * **L2 refinement & on-demand deep reading**: Semantic event-level deduplication (merging multi-source `evidenceUrls`), Balanced Digest per-tag quota caps, and on-demand full-text extraction + L2 deep reading only when you open a card.
* **Smooth waterfall feed + SQLite FTS5 full-text search**:
  * One-tap toggle between dual-column masonry waterfall and single-column reading view;
  * Aspect-ratio cover placeholders to prevent layout jumps, 4-state load-more footer with anti-reentry lock, and stale-cache visual dimming;
  * Native local SQLite FTS5 full-text search (with LIKE fallback).
* **Dual-mode foreground & background scheduling**:
  * **Foreground**: Incremental catch-up on launch/resume and automatic network-recovery (`netRecover`) retry;
  * **Android background**: Battery-friendly `WorkManager` periodic sync by default, plus an optional **Strong Foreground Mode** switch (persistent notification foreground service + battery optimization whitelist prompt);
  * **iOS background**: Configured with `BGAppRefreshTask` / `BGProcessingTask` plus instant foreground catch-up (respecting iOS OS background limits).
* **Optional Local Desktop Companion Server (Private 24/7 Node)**:
  * Turn your own Windows / macOS / Linux PC into a private 24/7 Xiaolvshu server with zero cloud hosting cost, overcoming mobile OS background restrictions;
  * **Two ways to run**: One-tap toggle inside the Desktop App Settings (auto-discovers LAN URLs & generates a Bearer Token), or standalone headless CLI via `dart run bin/xiaolvshu_server.dart --port 8787`;
  * Phones connect over LAN or Tailscale to sync pre-screened feeds into local SQLite for offline reading, push feedback/interest updates, and reuse the desktop's API keys for deep reading & curator chat—while staying 100% standalone whenever disconnected.
* **Curator Personal Agent feedback loop**:
  * Card actions (like more / not interested / bookmark) and natural-language instructions directly update your local `USER_INTERESTS` profile, negative keywords, and source weights;
  * Supports DeepSeek native server-side web tools (`deepseek_web_search` / `deepseek_read_url`), 5 local agent tools, and rolling session summary checkpoints.

---

## Built-in Parallel Sources

All search APIs and open feeds operate **in parallel**; a failure in one source never blocks the others:

| Source | ID | Capabilities & Fallback | Authentication |
|---|---|---|---|
| **DeepSeek Web Search** | `deepseek_search` | Official `POST /v1/tools/search` & `/v1/tools/fetch` | DeepSeek API Key |
| **Bocha Search** | `bocha_search` | Chinese web search REST API | Bocha API Key (optional) |
| **Tavily Search** | `tavily_search` | High-precision web search API for AI agents | Tavily API Key (optional) |
| **Exa Search** | `exa_search` | Neural semantic search for tech & English web content | Exa API Key (optional) |
| **SearXNG** | `searxng_search` | Self-hosted or public SearXNG JSON API | Instance URL (optional) |
| **RSS / Atom** | `rss` | Native RSS 2.0 & Atom XML parser | None |
| **RSSHub Templates** | `rsshub` | Built-in templates (Bilibili, Zhihu, Weibo, Sspai, 36Kr, Juejin, GitHub Trending) | Custom/public RSSHub base URL |
| **Hacker News** | `hackernews` | Algolia API primary → official Firebase API fallback | None |
| **GitHub** | `github` | Recently active high-star open-source repositories | None (optional PAT for higher limits) |
| **V2EX** | `v2ex` | Public hot topics JSON API | None |
| **Web Article Extractor** | `web_article` | Local Dart Readability/Defuddle extraction (with login-wall/shell detection) → DeepSeek Fetch fallback | None (DeepSeek Key for fallback) |

---

## Data Flow

```text
[Foreground / netRecover / Android WorkManager & Strong Service / iOS BGTask / Stock < 15]
                                           │
                                           ▼
     Declarative Parallel Source Engine (Slots · Cooldown · Ordered Fallback · FINAL_CODES)
                                           │
                                           ▼
        Cross-source URL Normalization & DB Deduplication (0 Token) → L1 Batch Screening
                                           │
                                           ▼
      L2 Event Deduplication (Evidence Merge) + Balanced Digest → Local SQLite Feed Pool
                                           │
                                           ▼
     Masonry Waterfall Feed ←── Card Feedback / Curator Agent Chat ──→ Local USER_INTERESTS
```

---

## Quick Start

### 1. Prerequisites

* Flutter `>= 3.30` / Dart `>= 3.10` (verified on Flutter `3.50.3` / Dart `3.14.3`)
* Optional mirror environment variables for developers in Mainland China:
  ```powershell
  $env:PUB_HOSTED_URL = "https://pub.flutter-io.cn"
  $env:FLUTTER_STORAGE_BASE_URL = "https://mirror.sjtu.edu.cn/flutter"
  ```

### 2. Install, Test, Run & Build

* **Windows One-Click Launch & Android Build**: Double-click [启动效率书.bat](./启动效率书.bat) (Desktop App / Local Companion Server / Mobile Debug / **One-click Android Release APK & split-per-ABI build** / Tests), or double-click [启动本地电脑服务端.bat](./启动本地电脑服务端.bat) for the headless 24/7 server.
* **macOS Local iOS Build**: Run `chmod +x scripts/build_ios.sh && ./scripts/build_ios.sh` on macOS (supports unsigned `.ipa`, signed `.ipa`, and direct device run).
* **Cloud Build for Android & iOS (No Mac Required)**: Open the **Actions** tab on GitHub, select `Build Xiaolvshu (Android & iOS)`, and click **Run workflow** (or push a `v*` tag) to build Android APKs and an unsigned iOS `.ipa` in the cloud ([.github/workflows/build.yml](./.github/workflows/build.yml)).

Via CLI:

```powershell
# Install dependencies
flutter pub get

# Run static analysis and tests (10 unit & widget tests)
flutter analyze
flutter test

# Run on a connected Android/iOS device or Windows desktop
flutter run
# Or preview on Windows desktop (includes built-in Companion Server toggle)
flutter run -d windows

# Or launch the standalone headless local desktop server (pure Dart)
dart run bin/xiaolvshu_server.dart --port 8787 --interval 20
```

### 3. First-time Setup

1. Open **Settings** and enter your **DeepSeek API Key** (a single key powers web search, fetch fallback, L1/L2 screening, deep reading, and Q&A). You can optionally configure separate L1/L2 models or extra parallel search keys.
2. Open **Sources**, toggle the parallel sources or built-in RSSHub templates you want, and tap **Test Connection** to verify health.
3. Return to **Discover** and pull to refresh; use the **Agent** tab anytime to tune your interests or negative keywords in natural language.

---

## Documentation

* [CODESTRUCTURE.md](./CODESTRUCTURE.md) — repository layout, SQLite/FTS5 schema, public interfaces, and contributor conventions
* [docs/ARCHITECTURE_SPEC.md](./docs/ARCHITECTURE_SPEC.md) — v0.1 architecture and two-stage AI screening funnel specification

---

## Roadmap (v0.2+)

* Integrate `sqlite-vec` on-device vector extension (with optional Embedding API / local lightweight model) alongside FTS5 for hybrid search and local re-ranking
* 1–2s dwell prefetch for full articles/images, lookahead prefetch, and offline cold-start skeleton cards
* Idle/charging incremental memory consolidation (cursor-based) and quiet local notification gating
* OS Share Sheet ingestion ("Share to Xiaolvshu")

---

## License

Licensed under the **Business Source License 1.1 (BSL 1.1)**, converting to **Apache License 2.0** on December 17, 2030. Personal non-commercial use and internal organizational use are free; hosted/SaaS offerings or commercial redistribution require a commercial license. See [LICENSE](./LICENSE) for full terms.
