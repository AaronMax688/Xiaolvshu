import 'dart:async';

import '../models/app_settings.dart';
import '../models/feed_item.dart';
import '../models/source_models.dart';
import '../storage/app_database.dart';
import '../storage/secure_key_store.dart';

/// 单个信息源后端执行函数
typedef BackendExecutor = Future<List<RawFeedItem>> Function(
  Map<String, dynamic> params,
  SourceExecutionContext ctx,
);

/// 后端声明（有序排列：首选 → 备选）
class BackendSpec {
  final String id;
  final BackendExecutor execute;

  const BackendSpec({
    required this.id,
    required this.execute,
  });
}

/// 动作声明（借鉴 agent-reach Action 模型）
class ActionSpec {
  final String name;
  final String description;
  final List<String> requiredParams;
  final List<BackendSpec> backends;
  final Duration timeout;
  final Map<String, dynamic>? liveTestParams;

  const ActionSpec({
    required this.name,
    required this.description,
    this.requiredParams = const [],
    required this.backends,
    this.timeout = const Duration(seconds: 25),
    this.liveTestParams,
  });
}

/// 声明式信息源抽象
abstract class InfoSource {
  String get id;
  String get name;
  String get description;
  String get adapterVersion => '1.0.0';

  /// 是否需要用户配置 API Key 才可运行
  bool get requiresApiKey => false;

  /// 声明该源支持的动作
  Map<String, ActionSpec> get actions;

  /// 用于体检页验证的代表动作名
  String get probeActionName => actions.keys.first;

  /// 判断本源当前是否满足运行前置条件（不发网络请求）
  Future<({bool configured, String? hint})> checkConfigured(SourceExecutionContext ctx) async =>
      (configured: true, hint: null);
}

/// 执行上下文：向适配器传递配置、密钥与剩余截止时间
class SourceExecutionContext {
  final AppSettings settings;
  final KeyStore keyStore;
  final DateTime deadline;

  const SourceExecutionContext({
    required this.settings,
    required this.keyStore,
    required this.deadline,
  });

  Duration get remainingTime {
    final diff = deadline.difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }
}

/// 异步信号量（实现每源 2 并发 / 全局 4 并发控制）
class _AsyncSemaphore {
  final int maxPermits;
  int _inUse = 0;
  final List<Completer<void>> _waiters = [];

  _AsyncSemaphore(this.maxPermits);

  Future<void> acquire(Duration maxWait) async {
    if (_inUse < maxPermits) {
      _inUse++;
      return;
    }
    final completer = Completer<void>();
    _waiters.add(completer);
    try {
      await completer.future.timeout(maxWait);
    } on TimeoutException {
      _waiters.remove(completer);
      throw InfoError(
        code: InfoErrorCode.busy,
        message: '信息源并发队列繁忙（等待超过 ${maxWait.inSeconds} 秒）',
        hint: '请稍后重试或减少同时启用的信息源数量',
      );
    }
  }

  void release() {
    if (_waiters.isNotEmpty) {
      final next = _waiters.removeAt(0);
      if (!next.isCompleted) next.complete();
    } else if (_inUse > 0) {
      _inUse--;
    }
  }
}

class _BackendPauseEntry {
  final DateTime until;
  final String adapterVersion;
  final InfoErrorCode code;

  const _BackendPauseEntry({
    required this.until,
    required this.adapterVersion,
    required this.code,
  });
}

/// 声明式信息源注册表与调度内核（移植 agent-reach 协议层核心机制）
class SourceFetchEngine {
  static const int maxGlobalConcurrency = 4;
  static const int maxPerSourceConcurrency = 2;
  static const Duration rateLimitCooldown = Duration(seconds: 3600);
  static const Duration timeoutPauseTtl = Duration(seconds: 60);
  static const Duration brokenPauseTtl = Duration(seconds: 120);
  static const Duration minSameSourceInterval = Duration(milliseconds: 1200);

  final AppDatabase database;
  final KeyStore keyStore;

  final Map<String, InfoSource> _sources = {};
  final _AsyncSemaphore _globalSemaphore = _AsyncSemaphore(maxGlobalConcurrency);
  final Map<String, _AsyncSemaphore> _perSourceSemaphores = {};
  final Map<String, _BackendPauseEntry> _backendPauses = {};
  final Map<String, DateTime> _lastRequestAt = {};

  SourceFetchEngine({
    required this.database,
    required this.keyStore,
  });

  void register(InfoSource source) {
    _sources[source.id] = source;
  }

  List<InfoSource> get allSources => _sources.values.toList(growable: false);

  InfoSource? getSource(String sourceId) => _sources[sourceId];

  /// 统一执行入口：参数前置校验 → 平台冷却检查 → 并发排队（暂停计时）→ 有序后端回退 → FINAL_CODES 止损
  Future<SourceEnvelope> runAction({
    required String sourceId,
    required String actionName,
    required Map<String, dynamic> params,
    required AppSettings settings,
    String? preferredBackendId,
    bool ignoreCooldown = false,
  }) async {
    final startedAt = DateTime.now();
    final source = _sources[sourceId];
    if (source == null) {
      return SourceEnvelope(
        ok: false,
        sourceId: sourceId,
        action: actionName,
        elapsedMs: 0,
        error: InfoError(
          code: InfoErrorCode.badInput,
          message: '未注册的信息源：$sourceId',
          hint: '请检查信息源配置是否正确',
        ),
      );
    }

    final action = source.actions[actionName];
    if (action == null) {
      return SourceEnvelope(
        ok: false,
        sourceId: sourceId,
        action: actionName,
        elapsedMs: 0,
        error: InfoError(
          code: InfoErrorCode.badInput,
          message: '信息源 ${source.name} 不支持动作 $actionName',
          hint: '可用动作：${source.actions.keys.join(", ")}',
        ),
      );
    }

    // 1. 参数前置校验
    for (final req in action.requiredParams) {
      final val = params[req];
      if (val == null || (val is String && val.trim().isEmpty)) {
        return SourceEnvelope(
          ok: false,
          sourceId: sourceId,
          action: actionName,
          elapsedMs: DateTime.now().difference(startedAt).inMilliseconds,
          error: InfoError(
            code: InfoErrorCode.badInput,
            message: '缺少必填参数：$req',
            hint: '请补充参数 $req 后重试',
          ),
        );
      }
    }

    // 2. 前置凭据/配置检查
    final tempCtx = SourceExecutionContext(
      settings: settings,
      keyStore: keyStore,
      deadline: DateTime.now().add(action.timeout),
    );
    final configCheck = await source.checkConfigured(tempCtx);
    if (!configCheck.configured) {
      final err = InfoError(
        code: InfoErrorCode.needSetup,
        message: '${source.name} 尚未完成配置',
        hint: configCheck.hint ?? '请前往「设置」页配置对应的 API Key 或参数',
      );
      await _recordHealth(source, SourceStatus.needsSetup, error: err);
      return SourceEnvelope(
        ok: false,
        sourceId: sourceId,
        action: actionName,
        elapsedMs: DateTime.now().difference(startedAt).inMilliseconds,
        error: err,
      );
    }

    // 3. 平台级冷却短路检查（指纹变更则冷却失效）
    if (!ignoreCooldown) {
      final health = await database.getSourceHealth(sourceId);
      if (health != null &&
          health.adapterVersion == source.adapterVersion &&
          health.isInCooldown) {
        final retryAfter = health.cooldownUntil!.difference(DateTime.now()).inSeconds;
        return SourceEnvelope(
          ok: false,
          sourceId: sourceId,
          action: actionName,
          elapsedMs: DateTime.now().difference(startedAt).inMilliseconds,
          error: InfoError(
            code: InfoErrorCode.rateLimited,
            message: '${source.name} 处于限流冷却期，剩余约 $retryAfter 秒',
            hint: '已自动短路避免继续触发限流，稍后自动恢复',
            retryAfterSeconds: retryAfter,
          ),
        );
      }
    }

    // 4. 并发排队（排队时间不计入动作超时 deadline）
    final perSourceSem = _perSourceSemaphores.putIfAbsent(
      sourceId,
      () => _AsyncSemaphore(maxPerSourceConcurrency),
    );
    try {
      await _globalSemaphore.acquire(const Duration(seconds: 30));
      try {
        await perSourceSem.acquire(const Duration(seconds: 30));
      } catch (_) {
        _globalSemaphore.release();
        rethrow;
      }
    } on InfoError catch (busyErr) {
      return SourceEnvelope(
        ok: false,
        sourceId: sourceId,
        action: actionName,
        elapsedMs: DateTime.now().difference(startedAt).inMilliseconds,
        error: busyErr,
      );
    }

    final attempts = <BackendAttempt>[];
    InfoError? lastError;

    try {
      // 同源最小间隔节流
      final lastAt = _lastRequestAt[sourceId];
      if (lastAt != null) {
        final gap = DateTime.now().difference(lastAt);
        if (gap < minSameSourceInterval) {
          await Future<void>.delayed(minSameSourceInterval - gap);
        }
      }
      _lastRequestAt[sourceId] = DateTime.now();

      final deadline = DateTime.now().add(action.timeout);
      final backends = preferredBackendId == null
          ? action.backends
          : action.backends.where((b) => b.id == preferredBackendId).toList();

      for (final backend in backends) {
        final pauseKey = '$sourceId::$actionName::${backend.id}';
        final pause = _backendPauses[pauseKey];
        if (pause != null &&
            pause.adapterVersion == source.adapterVersion &&
            DateTime.now().isBefore(pause.until)) {
          attempts.add(
            BackendAttempt(
              backendId: backend.id,
              ok: false,
              elapsedMs: 0,
              errorCode: pause.code,
              message: '后端暂停中，已自动跳过',
            ),
          );
          continue;
        }

        final remaining = deadline.difference(DateTime.now());
        if (remaining <= Duration.zero) {
          lastError = InfoError(
            code: InfoErrorCode.timeout,
            message: '${source.name} 执行超时（>${action.timeout.inSeconds}s）',
            hint: '请检查网络状况后重试',
          );
          break;
        }

        final bStart = DateTime.now();
        try {
          final ctx = SourceExecutionContext(
            settings: settings,
            keyStore: keyStore,
            deadline: deadline,
          );
          final items = await backend.execute(params, ctx).timeout(remaining);
          _backendPauses.remove(pauseKey);
          attempts.add(
            BackendAttempt(
              backendId: backend.id,
              ok: true,
              elapsedMs: DateTime.now().difference(bStart).inMilliseconds,
            ),
          );
          await _recordHealth(source, SourceStatus.ready);
          return SourceEnvelope(
            ok: true,
            sourceId: sourceId,
            action: actionName,
            backendId: backend.id,
            items: items,
            elapsedMs: DateTime.now().difference(startedAt).inMilliseconds,
            attempts: attempts,
          );
        } catch (rawErr) {
          final err = classifyError(rawErr, sourceName: source.name);
          lastError = err;
          attempts.add(
            BackendAttempt(
              backendId: backend.id,
              ok: false,
              elapsedMs: DateTime.now().difference(bStart).inMilliseconds,
              errorCode: err.code,
              message: err.message,
            ),
          );

          // 写入后端短暂停用或平台冷却
          if (err.code == InfoErrorCode.timeout) {
            _backendPauses[pauseKey] = _BackendPauseEntry(
              until: DateTime.now().add(timeoutPauseTtl),
              adapterVersion: source.adapterVersion,
              code: err.code,
            );
          } else if (err.code == InfoErrorCode.upstreamBroken) {
            _backendPauses[pauseKey] = _BackendPauseEntry(
              until: DateTime.now().add(brokenPauseTtl),
              adapterVersion: source.adapterVersion,
              code: err.code,
            );
          } else if (err.code == InfoErrorCode.rateLimited) {
            final cooldown = Duration(seconds: err.retryAfterSeconds ?? rateLimitCooldown.inSeconds);
            await _recordHealth(
              source,
              SourceStatus.cooldown,
              error: err,
              cooldownUntil: DateTime.now().add(cooldown),
            );
          }

          // FINAL_CODES 立即停止回退
          if (err.code.isFinal) {
            break;
          }
        }
      }

      final finalErr = lastError ??
          InfoError(
            code: InfoErrorCode.upstreamBroken,
            message: '${source.name} 全部后端均不可用',
            hint: '请稍后在「信息源体检」中重新测试连通性',
          );
      if (finalErr.code != InfoErrorCode.rateLimited) {
        await _recordHealth(source, SourceStatus.broken, error: finalErr);
      }
      return SourceEnvelope(
        ok: false,
        sourceId: sourceId,
        action: actionName,
        elapsedMs: DateTime.now().difference(startedAt).inMilliseconds,
        attempts: attempts,
        error: finalErr,
      );
    } finally {
      perSourceSem.release();
      _globalSemaphore.release();
    }
  }

  /// 体检实测（对应 agent-reach `check`）：运行最小代表用例
  Future<SourceEnvelope> probeSource(String sourceId, AppSettings settings) async {
    final source = _sources[sourceId];
    if (source == null) {
      return SourceEnvelope(
        ok: false,
        sourceId: sourceId,
        action: 'probe',
        elapsedMs: 0,
        error: InfoError(
          code: InfoErrorCode.badInput,
          message: '信息源不存在：$sourceId',
          hint: '请确认信息源 ID',
        ),
      );
    }
    final actionName = source.probeActionName;
    final action = source.actions[actionName]!;
    return runAction(
      sourceId: sourceId,
      actionName: actionName,
      params: action.liveTestParams ?? const {'query': 'AI Agent', 'limit': 3},
      settings: settings,
      ignoreCooldown: true,
    );
  }

  Future<void> _recordHealth(
    InfoSource source,
    SourceStatus status, {
    InfoError? error,
    DateTime? cooldownUntil,
  }) async {
    final now = DateTime.now();
    await database.upsertSourceHealth(
      SourceHealthRecord(
        sourceId: source.id,
        sourceName: source.name,
        status: status,
        adapterVersion: source.adapterVersion,
        lastSuccessAt: status == SourceStatus.ready ? now : null,
        lastCheckedAt: now,
        cooldownUntil: status == SourceStatus.ready ? null : cooldownUntil,
        lastErrorCode: status == SourceStatus.ready ? null : error?.code,
        lastErrorMessage: status == SourceStatus.ready ? null : error?.message,
        hint: status == SourceStatus.ready ? '连接正常' : error?.hint,
      ),
    );
  }

  /// 将任意底层异常归一化为统一错误码
  static InfoError classifyError(Object error, {required String sourceName}) {
    if (error is InfoError) return error;
    if (error is TimeoutException) {
      return InfoError(
        code: InfoErrorCode.timeout,
        message: '$sourceName 请求超时',
        hint: '请检查网络或稍后重试',
      );
    }
    final msg = error.toString();
    final lower = msg.toLowerCase();
    if (lower.contains('429') || lower.contains('rate limit') || lower.contains('too many requests')) {
      return InfoError(
        code: InfoErrorCode.rateLimited,
        message: '$sourceName 触发频率限制 (429)',
        hint: '已自动进入冷却期，避免继续触发封禁',
        retryAfterSeconds: 3600,
      );
    }
    if (lower.contains('401') || lower.contains('unauthorized') || lower.contains('invalid api key')) {
      return InfoError(
        code: InfoErrorCode.needSetup,
        message: '$sourceName API Key 无效或未授权 (401)',
        hint: '请检查「设置」中的 API Key 是否填写正确或余额充足',
      );
    }
    if (lower.contains('403') || lower.contains('cloudflare') || lower.contains('captcha')) {
      return InfoError(
        code: InfoErrorCode.platformBlocked,
        message: '$sourceName 拒绝访问或触发风控 (403)',
        hint: '平台限制自动访问，已停止重试',
      );
    }
    if (lower.contains('404')) {
      return InfoError(
        code: InfoErrorCode.notFound,
        message: '$sourceName 目标资源不存在 (404)',
        hint: '请核对订阅地址或路由路径是否正确',
      );
    }
    if (lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection error')) {
      return InfoError(
        code: InfoErrorCode.networkUnavailable,
        message: '无法连接 $sourceName（网络异常或域名不可达）',
        hint: '请检查手机网络连接或自定义镜像/实例域名',
      );
    }
    return InfoError(
      code: InfoErrorCode.upstreamBroken,
      message: '$sourceName 返回异常：$msg',
      hint: '上游接口可能临时抖动，已自动尝试回退',
    );
  }
}
