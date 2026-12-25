import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../models/agent_models.dart';
import '../models/app_settings.dart';
import '../models/feed_item.dart';
import '../models/interest_profile.dart';
import '../models/source_models.dart';

/// 效率书本地数据库（纯 Dart：基于 Drift + SQLite + 原生 FTS5 全文检索，手机/桌面/CLI 服务端共用）
class AppDatabase extends GeneratedDatabase {
  AppDatabase(super.executor);

  /// 打开指定路径 SQLite 数据库（手机由 AppContainer 传入文档目录，CLI 服务端传入数据目录）
  static Future<AppDatabase> openFile(File dbFile) async {
    if (!await dbFile.parent.exists()) {
      await dbFile.parent.create(recursive: true);
    }
    final db = AppDatabase(NativeDatabase(dbFile));
    await db.ensureSchema();
    return db;
  }

  /// 内存数据库（用于单元测试与无盘验证）
  static Future<AppDatabase> inMemory() async {
    final db = AppDatabase(NativeDatabase.memory());
    await db.ensureSchema();
    return db;
  }

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  bool _schemaReady = false;

  /// 初始化全部业务表与 SQLite FTS5 全文索引
  Future<void> ensureSchema() async {
    if (_schemaReady) return;
    await customStatement('PRAGMA journal_mode = WAL;');
    await customStatement('PRAGMA foreign_keys = ON;');

    await customStatement('''
      CREATE TABLE IF NOT EXISTS kv_store (
        k TEXT PRIMARY KEY,
        v TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');

    await customStatement('''
      CREATE TABLE IF NOT EXISTS feed_items (
        id TEXT PRIMARY KEY,
        dedupe_key TEXT NOT NULL UNIQUE,
        source_id TEXT NOT NULL,
        source_name TEXT NOT NULL,
        title TEXT NOT NULL,
        url TEXT NOT NULL,
        author TEXT,
        summary TEXT NOT NULL,
        full_content TEXT,
        ai_deep_analysis TEXT,
        cover_json TEXT,
        score REAL NOT NULL,
        score_reason TEXT NOT NULL DEFAULT '',
        tags_json TEXT NOT NULL DEFAULT '[]',
        evidence_urls_json TEXT NOT NULL DEFAULT '[]',
        published_at INTEGER NOT NULL,
        fetched_at INTEGER NOT NULL,
        origin TEXT NOT NULL DEFAULT 'fresh',
        is_read INTEGER NOT NULL DEFAULT 0,
        is_bookmarked INTEGER NOT NULL DEFAULT 0,
        feedback INTEGER NOT NULL DEFAULT 0
      );
    ''');

    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_feed_items_rank
      ON feed_items (feedback, is_read, score DESC, published_at DESC);
    ''');

    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_feed_items_fetched
      ON feed_items (fetched_at DESC);
    ''');

    // SQLite FTS5 全文检索虚拟表（unicode61 分词器支持中英文子串与词元）
    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS feed_items_fts USING fts5(
        item_id UNINDEXED,
        title,
        summary,
        full_content,
        tags_text,
        tokenize = 'unicode61'
      );
    ''');

    await customStatement('''
      CREATE TABLE IF NOT EXISTS source_health (
        source_id TEXT PRIMARY KEY,
        source_name TEXT NOT NULL,
        status TEXT NOT NULL,
        adapter_version TEXT NOT NULL,
        last_success_at INTEGER,
        last_checked_at INTEGER,
        cooldown_until INTEGER,
        last_error_code TEXT,
        last_error_message TEXT,
        hint TEXT
      );
    ''');

    await customStatement('''
      CREATE TABLE IF NOT EXISTS agent_messages (
        id TEXT PRIMARY KEY,
        session_key TEXT NOT NULL,
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        tool_call_id TEXT,
        tool_name TEXT,
        created_at INTEGER NOT NULL
      );
    ''');

    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_agent_messages_session
      ON agent_messages (session_key, created_at ASC);
    ''');

    await customStatement('''
      CREATE TABLE IF NOT EXISTS agent_checkpoints (
        session_key TEXT PRIMARY KEY,
        summary_text TEXT NOT NULL,
        covered_count INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');

    _schemaReady = true;
  }

  // ---------------------------------------------------------------------------
  // KV 配置与关注点画像
  // ---------------------------------------------------------------------------

  Future<void> setKv(String key, String value) async {
    await customStatement(
      '''
      INSERT INTO kv_store (k, v, updated_at)
      VALUES (?, ?, ?)
      ON CONFLICT(k) DO UPDATE SET v = excluded.v, updated_at = excluded.updated_at;
      ''',
      [key, value, DateTime.now().millisecondsSinceEpoch],
    );
  }

  Future<String?> getKv(String key) async {
    final rows = await customSelect(
      'SELECT v FROM kv_store WHERE k = ? LIMIT 1;',
      variables: [Variable.withString(key)],
    ).get();
    if (rows.isEmpty) return null;
    return rows.first.read<String>('v');
  }

  Future<AppSettings> loadSettings() async {
    final raw = await getKv('app_settings');
    if (raw == null || raw.isEmpty) return AppSettings.defaults();
    try {
      return AppSettings.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      return AppSettings.defaults();
    }
  }

  Future<void> saveSettings(AppSettings settings) async {
    await setKv('app_settings', jsonEncode(settings.toJson()));
  }

  Future<InterestProfile> loadInterestProfile() async {
    final raw = await getKv('interest_profile');
    if (raw == null || raw.isEmpty) return InterestProfile.defaultProfile();
    try {
      return InterestProfile.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      return InterestProfile.defaultProfile();
    }
  }

  Future<void> saveInterestProfile(InterestProfile profile) async {
    await setKv('interest_profile', jsonEncode(profile.toJson()));
  }

  // ---------------------------------------------------------------------------
  // 瀑布流候选条目池 CRUD + FTS5 同步
  // ---------------------------------------------------------------------------

  Future<Set<String>> existingDedupeKeys(Iterable<String> keys) async {
    final list = keys.toSet().toList();
    if (list.isEmpty) return {};
    final placeholders = List.filled(list.length, '?').join(',');
    final rows = await customSelect(
      'SELECT dedupe_key FROM feed_items WHERE dedupe_key IN ($placeholders);',
      variables: list.map(Variable.withString).toList(),
    ).get();
    return rows.map((r) => r.read<String>('dedupe_key')).toSet();
  }

  Future<int> upsertFeedItems(List<FeedItem> items) async {
    if (items.isEmpty) return 0;
    var insertedCount = 0;
    await transaction(() async {
      for (final item in items) {
        final existing = await customSelect(
          'SELECT id FROM feed_items WHERE dedupe_key = ? LIMIT 1;',
          variables: [Variable.withString(item.dedupeKey)],
        ).get();

        if (existing.isEmpty) {
          await customStatement(
            '''
            INSERT INTO feed_items (
              id, dedupe_key, source_id, source_name, title, url, author,
              summary, full_content, ai_deep_analysis, cover_json, score,
              score_reason, tags_json, evidence_urls_json, published_at,
              fetched_at, origin, is_read, is_bookmarked, feedback
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            ''',
            [
              item.id,
              item.dedupeKey,
              item.sourceId,
              item.sourceName,
              item.title,
              item.url,
              item.author,
              item.summary,
              item.fullContent,
              item.aiDeepAnalysis,
              item.encodeCover(),
              item.score,
              item.scoreReason,
              item.encodeTags(),
              item.encodeEvidenceUrls(),
              item.publishedAt.millisecondsSinceEpoch,
              item.fetchedAt.millisecondsSinceEpoch,
              item.origin.name,
              item.isRead ? 1 : 0,
              item.isBookmarked ? 1 : 0,
              item.feedback,
            ],
          );
          await _syncFtsRow(item);
          insertedCount++;
        } else {
          final existingId = existing.first.read<String>('id');
          await customStatement(
            '''
            UPDATE feed_items SET
              summary = CASE WHEN length(?) > length(summary) THEN ? ELSE summary END,
              full_content = COALESCE(?, full_content),
              ai_deep_analysis = COALESCE(?, ai_deep_analysis),
              cover_json = COALESCE(?, cover_json),
              score = CASE WHEN ? > score THEN ? ELSE score END,
              origin = ?,
              fetched_at = ?
            WHERE id = ?;
            ''',
            [
              item.summary,
              item.summary,
              item.fullContent,
              item.aiDeepAnalysis,
              item.encodeCover(),
              item.score,
              item.score,
              item.origin.name,
              item.fetchedAt.millisecondsSinceEpoch,
              existingId,
            ],
          );
        }
      }
    });
    return insertedCount;
  }

  Future<void> _syncFtsRow(FeedItem item) async {
    await customStatement(
      'DELETE FROM feed_items_fts WHERE item_id = ?;',
      [item.id],
    );
    await customStatement(
      '''
      INSERT INTO feed_items_fts (item_id, title, summary, full_content, tags_text)
      VALUES (?, ?, ?, ?, ?);
      ''',
      [
        item.id,
        item.title,
        item.summary,
        item.fullContent ?? '',
        item.tags.join(' '),
      ],
    );
  }

  /// 分页读取瀑布流候选池（排除已标“不感兴趣”的条目，优先展示未读高分）
  Future<List<FeedItem>> queryFeedPage({
    required int limit,
    required int offset,
    bool bookmarkedOnly = false,
    String? tagFilter,
  }) async {
    final whereParts = <String>['feedback >= 0'];
    final vars = <Variable<Object>>[];
    if (bookmarkedOnly) {
      whereParts.add('is_bookmarked = 1');
    }
    if (tagFilter != null && tagFilter.trim().isNotEmpty) {
      whereParts.add('tags_json LIKE ?');
      vars.add(Variable.withString('%"${tagFilter.trim()}"%'));
    }
    vars.add(Variable.withInt(limit));
    vars.add(Variable.withInt(offset));

    final rows = await customSelect(
      '''
      SELECT * FROM feed_items
      WHERE ${whereParts.join(' AND ')}
      ORDER BY is_read ASC, score DESC, published_at DESC
      LIMIT ? OFFSET ?;
      ''',
      variables: vars,
    ).get();
    return rows.map(_mapFeedRow).toList();
  }

  /// 增量查询指定时间之后入库或更新的条目（供手机端从本地电脑服务端拉取同步）
  Future<List<FeedItem>> queryFeedUpdatedSince({
    DateTime? since,
    int limit = 100,
    int offset = 0,
  }) async {
    final where = since == null ? 'feedback >= 0' : 'feedback >= 0 AND fetched_at >= ?';
    final vars = <Variable<Object>>[
      if (since != null) Variable.withInt(since.millisecondsSinceEpoch),
      Variable.withInt(limit),
      Variable.withInt(offset),
    ];
    final rows = await customSelect(
      '''
      SELECT * FROM feed_items
      WHERE $where
      ORDER BY fetched_at DESC, score DESC
      LIMIT ? OFFSET ?;
      ''',
      variables: vars,
    ).get();
    return rows.map(_mapFeedRow).toList();
  }

  /// 统计未读候选池库存（低于阈值时触发后台自动补货）
  Future<int> countUnreadStock() async {
    final rows = await customSelect(
      'SELECT COUNT(*) AS cnt FROM feed_items WHERE is_read = 0 AND feedback >= 0;',
    ).get();
    return rows.first.read<int>('cnt');
  }

  /// 使用 SQLite FTS5 执行端侧全文检索（支持降级 LIKE 兜底处理中文单字）
  Future<List<FeedItem>> searchFeedFts(String query, {int limit = 40}) async {
    final clean = query.trim();
    if (clean.isEmpty) return [];

    // 转义 FTS5 特殊符号，构造前缀短语检索
    final escaped = clean.replaceAll('"', '""');
    try {
      final rows = await customSelect(
        '''
        SELECT fi.* FROM feed_items fi
        INNER JOIN feed_items_fts fts ON fi.id = fts.item_id
        WHERE feed_items_fts MATCH ? AND fi.feedback >= 0
        ORDER BY bm25(feed_items_fts), fi.score DESC
        LIMIT ?;
        ''',
        variables: [Variable.withString('"$escaped"'), Variable.withInt(limit)],
      ).get();
      if (rows.isNotEmpty) {
        return rows.map(_mapFeedRow).toList();
      }
    } catch (_) {
      // 某些短字符或符号组合不命中 FTS5 语法时，平滑降级到 LIKE
    }

    final likePattern = '%$clean%';
    final fallbackRows = await customSelect(
      '''
      SELECT * FROM feed_items
      WHERE feedback >= 0 AND (
        title LIKE ? OR summary LIKE ? OR tags_json LIKE ? OR full_content LIKE ?
      )
      ORDER BY score DESC, published_at DESC
      LIMIT ?;
      ''',
      variables: [
        Variable.withString(likePattern),
        Variable.withString(likePattern),
        Variable.withString(likePattern),
        Variable.withString(likePattern),
        Variable.withInt(limit),
      ],
    ).get();
    return fallbackRows.map(_mapFeedRow).toList();
  }

  Future<FeedItem?> getFeedItemById(String id) async {
    final rows = await customSelect(
      'SELECT * FROM feed_items WHERE id = ? LIMIT 1;',
      variables: [Variable.withString(id)],
    ).get();
    if (rows.isEmpty) return null;
    return _mapFeedRow(rows.first);
  }

  Future<void> updateFeedItemDetail({
    required String id,
    String? fullContent,
    String? aiDeepAnalysis,
    CoverImage? cover,
  }) async {
    await customStatement(
      '''
      UPDATE feed_items SET
        full_content = COALESCE(?, full_content),
        ai_deep_analysis = COALESCE(?, ai_deep_analysis),
        cover_json = COALESCE(?, cover_json),
        is_read = 1
      WHERE id = ?;
      ''',
      [
        fullContent,
        aiDeepAnalysis,
        cover == null ? null : jsonEncode(cover.toJson()),
        id,
      ],
    );
    final updated = await getFeedItemById(id);
    if (updated != null) {
      await _syncFtsRow(updated);
    }
  }

  Future<void> markRead(String id) async {
    await customStatement('UPDATE feed_items SET is_read = 1 WHERE id = ?;', [id]);
  }

  Future<void> toggleBookmark(String id, bool bookmarked) async {
    await customStatement(
      'UPDATE feed_items SET is_bookmarked = ? WHERE id = ?;',
      [bookmarked ? 1 : 0, id],
    );
  }

  Future<void> setFeedback(String id, int feedback) async {
    await customStatement(
      'UPDATE feed_items SET feedback = ? WHERE id = ?;',
      [feedback, id],
    );
  }

  /// 将超过指定小时数的旧条目标记为 stale（弱网展示弱化）
  Future<void> markStaleItemsOlderThan(Duration age) async {
    final cutoff = DateTime.now().subtract(age).millisecondsSinceEpoch;
    await customStatement(
      "UPDATE feed_items SET origin = 'stale' WHERE fetched_at < ? AND origin = 'fresh';",
      [cutoff],
    );
  }

  FeedItem _mapFeedRow(QueryRow row) {
    CoverImage? cover;
    final coverJson = row.readNullable<String>('cover_json');
    if (coverJson != null && coverJson.isNotEmpty) {
      try {
        cover = CoverImage.fromJson(Map<String, dynamic>.from(jsonDecode(coverJson) as Map));
      } catch (_) {}
    }
    List<String> decodeStrList(String? raw) {
      if (raw == null || raw.isEmpty) return const [];
      try {
        return (jsonDecode(raw) as List).map((e) => e.toString()).toList();
      } catch (_) {
        return const [];
      }
    }

    return FeedItem(
      id: row.read<String>('id'),
      dedupeKey: row.read<String>('dedupe_key'),
      sourceId: row.read<String>('source_id'),
      sourceName: row.read<String>('source_name'),
      title: row.read<String>('title'),
      url: row.read<String>('url'),
      author: row.readNullable<String>('author'),
      summary: row.read<String>('summary'),
      fullContent: row.readNullable<String>('full_content'),
      aiDeepAnalysis: row.readNullable<String>('ai_deep_analysis'),
      cover: cover,
      score: row.read<double>('score'),
      scoreReason: row.read<String>('score_reason'),
      tags: decodeStrList(row.readNullable<String>('tags_json')),
      evidenceUrls: decodeStrList(row.readNullable<String>('evidence_urls_json')),
      publishedAt: DateTime.fromMillisecondsSinceEpoch(row.read<int>('published_at')),
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(row.read<int>('fetched_at')),
      origin: FeedItemOrigin.values.firstWhere(
        (o) => o.name == row.read<String>('origin'),
        orElse: () => FeedItemOrigin.cached,
      ),
      isRead: row.read<int>('is_read') == 1,
      isBookmarked: row.read<int>('is_bookmarked') == 1,
      feedback: row.read<int>('feedback'),
    );
  }

  // ---------------------------------------------------------------------------
  // 信息源健康与冷却台账
  // ---------------------------------------------------------------------------

  Future<void> upsertSourceHealth(SourceHealthRecord record) async {
    await customStatement(
      '''
      INSERT INTO source_health (
        source_id, source_name, status, adapter_version, last_success_at,
        last_checked_at, cooldown_until, last_error_code, last_error_message, hint
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(source_id) DO UPDATE SET
        source_name = excluded.source_name,
        status = excluded.status,
        adapter_version = excluded.adapter_version,
        last_success_at = COALESCE(excluded.last_success_at, source_health.last_success_at),
        last_checked_at = excluded.last_checked_at,
        cooldown_until = excluded.cooldown_until,
        last_error_code = excluded.last_error_code,
        last_error_message = excluded.last_error_message,
        hint = excluded.hint;
      ''',
      [
        record.sourceId,
        record.sourceName,
        record.status.name,
        record.adapterVersion,
        record.lastSuccessAt?.millisecondsSinceEpoch,
        record.lastCheckedAt?.millisecondsSinceEpoch,
        record.cooldownUntil?.millisecondsSinceEpoch,
        record.lastErrorCode?.name,
        record.lastErrorMessage,
        record.hint,
      ],
    );
  }

  Future<List<SourceHealthRecord>> listSourceHealth() async {
    final rows = await customSelect('SELECT * FROM source_health ORDER BY source_id ASC;').get();
    return rows.map((row) {
      final errName = row.readNullable<String>('last_error_code');
      return SourceHealthRecord(
        sourceId: row.read<String>('source_id'),
        sourceName: row.read<String>('source_name'),
        status: SourceStatus.values.firstWhere(
          (s) => s.name == row.read<String>('status'),
          orElse: () => SourceStatus.unverified,
        ),
        adapterVersion: row.read<String>('adapter_version'),
        lastSuccessAt: _fromMillis(row.readNullable<int>('last_success_at')),
        lastCheckedAt: _fromMillis(row.readNullable<int>('last_checked_at')),
        cooldownUntil: _fromMillis(row.readNullable<int>('cooldown_until')),
        lastErrorCode: errName == null
            ? null
            : InfoErrorCode.values.firstWhere(
                (e) => e.name == errName,
                orElse: () => InfoErrorCode.upstreamBroken,
              ),
        lastErrorMessage: row.readNullable<String>('last_error_message'),
        hint: row.readNullable<String>('hint'),
      );
    }).toList();
  }

  Future<SourceHealthRecord?> getSourceHealth(String sourceId) async {
    final all = await listSourceHealth();
    for (final r in all) {
      if (r.sourceId == sourceId) return r;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Agent 会话历史与摘要检查点
  // ---------------------------------------------------------------------------

  Future<void> appendAgentMessage(AgentMessage msg) async {
    await customStatement(
      '''
      INSERT OR REPLACE INTO agent_messages (
        id, session_key, role, content, tool_call_id, tool_name, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?);
      ''',
      [
        msg.id,
        msg.sessionKey,
        msg.role,
        msg.content,
        msg.toolCallId,
        msg.toolName,
        msg.createdAt.millisecondsSinceEpoch,
      ],
    );
  }

  Future<List<AgentMessage>> loadSessionMessages(String sessionKey, {int limit = 80}) async {
    final rows = await customSelect(
      '''
      SELECT * FROM agent_messages
      WHERE session_key = ?
      ORDER BY created_at ASC
      LIMIT ?;
      ''',
      variables: [Variable.withString(sessionKey), Variable.withInt(limit)],
    ).get();
    return rows
        .map(
          (r) => AgentMessage(
            id: r.read<String>('id'),
            sessionKey: r.read<String>('session_key'),
            role: r.read<String>('role'),
            content: r.read<String>('content'),
            toolCallId: r.readNullable<String>('tool_call_id'),
            toolName: r.readNullable<String>('tool_name'),
            createdAt: DateTime.fromMillisecondsSinceEpoch(r.read<int>('created_at')),
          ),
        )
        .toList();
  }

  Future<void> saveCheckpoint(SummaryCheckpoint checkpoint) async {
    await customStatement(
      '''
      INSERT INTO agent_checkpoints (session_key, summary_text, covered_count, updated_at)
      VALUES (?, ?, ?, ?)
      ON CONFLICT(session_key) DO UPDATE SET
        summary_text = excluded.summary_text,
        covered_count = excluded.covered_count,
        updated_at = excluded.updated_at;
      ''',
      [
        checkpoint.sessionKey,
        checkpoint.summaryText,
        checkpoint.coveredMessageCount,
        checkpoint.updatedAt.millisecondsSinceEpoch,
      ],
    );
  }

  Future<SummaryCheckpoint?> loadCheckpoint(String sessionKey) async {
    final rows = await customSelect(
      'SELECT * FROM agent_checkpoints WHERE session_key = ? LIMIT 1;',
      variables: [Variable.withString(sessionKey)],
    ).get();
    if (rows.isEmpty) return null;
    final r = rows.first;
    return SummaryCheckpoint(
      sessionKey: r.read<String>('session_key'),
      summaryText: r.read<String>('summary_text'),
      coveredMessageCount: r.read<int>('covered_count'),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r.read<int>('updated_at')),
    );
  }

  DateTime? _fromMillis(int? ms) => ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
}
