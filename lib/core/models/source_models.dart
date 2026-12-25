import 'feed_item.dart';

/// 统一错误码（借鉴 agent-reach：FINAL_CODES 立即停止回退，避免盲目撞墙）
enum InfoErrorCode {
  needSetup,
  needLogin,
  upstreamBroken,
  timeout,
  rateLimited,
  platformBlocked,
  busy,
  notFound,
  badInput,
  networkUnavailable,
}

extension InfoErrorCodeExt on InfoErrorCode {
  /// 属于终端错误码：换后端无意义，调度器必须立即止损
  bool get isFinal => switch (this) {
        InfoErrorCode.notFound ||
        InfoErrorCode.badInput ||
        InfoErrorCode.platformBlocked ||
        InfoErrorCode.rateLimited ||
        InfoErrorCode.needLogin ||
        InfoErrorCode.busy =>
          true,
        _ => false,
      };

  String get displayLabel => switch (this) {
        InfoErrorCode.needSetup => '未配置凭据',
        InfoErrorCode.needLogin => '需要登录授权',
        InfoErrorCode.upstreamBroken => '上游接口异常',
        InfoErrorCode.timeout => '请求超时',
        InfoErrorCode.rateLimited => '触发频率限制',
        InfoErrorCode.platformBlocked => '平台风控拦截',
        InfoErrorCode.busy => '并发队列繁忙',
        InfoErrorCode.notFound => '目标不存在',
        InfoErrorCode.badInput => '参数无效',
        InfoErrorCode.networkUnavailable => '网络不可用',
      };
}

/// 统一错误信息（自动截断与脱敏，绝不泄漏 Key）
class InfoError implements Exception {
  final InfoErrorCode code;
  final String message;
  final String hint;
  final int? retryAfterSeconds;

  InfoError({
    required this.code,
    required String message,
    required this.hint,
    this.retryAfterSeconds,
  }) : message = _sanitize(message);

  static String _sanitize(String raw) {
    final redacted = raw.replaceAll(
      RegExp(r'(api[_-]?key|token|authorization|bearer)[=:\s]+[^\s&,"]+', caseSensitive: false),
      r'$1=***',
    );
    return redacted.length > 500 ? '${redacted.substring(0, 497)}...' : redacted;
  }

  @override
  String toString() => '[${code.name}] $message ($hint)';
}

/// 单次后端尝试轨迹（不含凭据，便于体检页诊断）
class BackendAttempt {
  final String backendId;
  final bool ok;
  final int elapsedMs;
  final InfoErrorCode? errorCode;
  final String? message;

  const BackendAttempt({
    required this.backendId,
    required this.ok,
    required this.elapsedMs,
    this.errorCode,
    this.message,
  });
}

/// 统一信息获取返回信封（Envelope）
class SourceEnvelope {
  final bool ok;
  final String sourceId;
  final String action;
  final String? backendId;
  final List<RawFeedItem> items;
  final int elapsedMs;
  final List<BackendAttempt> attempts;
  final InfoError? error;

  const SourceEnvelope({
    required this.ok,
    required this.sourceId,
    required this.action,
    this.backendId,
    this.items = const [],
    required this.elapsedMs,
    this.attempts = const [],
    this.error,
  });
}

/// 信息源能力健康状态机（借鉴 agent-reach + Folo 体检面板）
enum SourceStatus {
  ready,
  unverified,
  needsSetup,
  cooldown,
  broken,
  disabled,
}

class SourceHealthRecord {
  final String sourceId;
  final String sourceName;
  final SourceStatus status;
  final String adapterVersion;
  final DateTime? lastSuccessAt;
  final DateTime? lastCheckedAt;
  final DateTime? cooldownUntil;
  final InfoErrorCode? lastErrorCode;
  final String? lastErrorMessage;
  final String? hint;

  const SourceHealthRecord({
    required this.sourceId,
    required this.sourceName,
    required this.status,
    required this.adapterVersion,
    this.lastSuccessAt,
    this.lastCheckedAt,
    this.cooldownUntil,
    this.lastErrorCode,
    this.lastErrorMessage,
    this.hint,
  });

  bool get isInCooldown => cooldownUntil != null && DateTime.now().isBefore(cooldownUntil!);
}
