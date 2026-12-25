# Xiaolvshu 📗（效率书）—— Personal information terminals in the Agent era

Xiaolvshu（效率书）is a local-first, serverless mobile Personal Agent built with **Flutter + Dart + Drift (SQLite + FTS5)**. Powered solely by the user's phone and their own API keys, it retrieves information across parallel sources around custom points of interest, filters and deduplicates it through a two-stage AI funnel, and presents it in a smooth waterfall-style information feed.

## Highlights (v0.1 MVP)

- **Zero-server, privacy-first**: All API keys are encrypted in system Keychain / Android Keystore (`flutter_secure_storage`); all feeds, profiles, and conversation history stay in local SQLite.
- **Parallel information sources**: Built-in declarative adapters for **DeepSeek Search & Fetch API** (`/v1/tools/search`, `/v1/tools/fetch`), **Bocha**, **Tavily**, **Exa**, **SearXNG**, **RSS / Atom**, **RSSHub** (with built-in route templates + custom instance URL), **GitHub**, **Hacker News** (Algolia → Firebase fallback), **V2EX**, and local **Dart Readability/Defuddle** article extraction with cloud fallback.
- **Two-stage AI screening funnel (Producer–Consumer decoupled)**:
  - **L1 batch screening**: Interest-hash tag caching + batch title scoring (with JSON auto-repair and local heuristic fallback when no API key is set).
  - **L2 event deduplication & Balanced Digest**: Event-level merge with multi-source evidence links + per-tag quota balancing; on-demand deep reading with optional DeepSeek native web tools (`deepseek_web_search`, `deepseek_read_url`).
- **Smooth waterfall feed + SQLite FTS5**: Masonry/single-column toggle, aspect-ratio cover placeholders, 4-state footer & anti-reentry locks, automatic background refill when unread stock drops below threshold, and local FTS5 full-text search.
- **Dual-mode foreground/background scheduling**:
  - Foreground incremental refill + network-recovery (`netRecover`) auto-retry;
  - Android: `WorkManager` periodic sync (default) + optional **Strong Foreground Service** mode;
  - iOS: `BGAppRefreshTask` / `BGProcessingTask` + instant foreground resume catch-up.
- **Curator Agent feedback loop**: Like/dislike/bookmark actions and natural-language chat directly update local `USER_INTERESTS` and filtering weights.

## Documentation

- [CODESTRUCTURE.md](./CODESTRUCTURE.md) — detailed repository layout, database schema, interfaces, and conventions
- [docs/ARCHITECTURE_SPEC.md](./docs/ARCHITECTURE_SPEC.md) — v0.1 architecture and two-stage AI screening specification

## Quick Start

```bash
# 1. Fetch dependencies
flutter pub get

# 2. Run static analysis and tests
flutter analyze
flutter test

# 3. Run on a connected device or desktop
flutter run
```

## License

This project is licensed under the **Business Source License 1.1 (BSL 1.1)** — see [LICENSE](./LICENSE) for details.
