import 'package:dio/dio.dart';

import '../models/agent_models.dart';
import '../models/feed_item.dart';
import '../models/interest_profile.dart';
import '../storage/app_database.dart';
import '../storage/key_store.dart';

/// 手机端连接电脑服务端异常（带清晰中文原因与局域网/防火墙排查提示）
class RemoteServerException implements Exception {
  final String message;
  final String hint;
  final int? statusCode;

  const RemoteServerException({
    required this.message,
    required this.hint,
    this.statusCode,
  });

  @override
  String toString() => '$message（$hint）';
}

/// 远程电脑服务端状态快照
class RemoteServerStatus {
  final String protocolVersion;
  final bool running;
  final int unreadStock;
  final bool refillInFlight;
  final int enabledSourceCount;
  final String? lastAutoRefillSummary;
  final List<String> urls;

  const RemoteServerStatus({
    required this.protocolVersion,
    required this.running,
    required this.unreadStock,
    required this.refillInFlight,
    required this.enabledSourceCount,
    this.lastAutoRefillSummary,
    this.urls = const [],
  });
}

/// 手机端对接本地电脑服务端（Companion Server）的 HTTP 客户端
class RemoteServerClient {
  final Dio dio;
  final KeyStore keyStore;

  RemoteServerClient({
    required this.dio,
    required this.keyStore,
  });

  String _cleanBase(String baseUrl) {
    final trimmed = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) {
      throw const RemoteServerException(
        message: '尚未填写本地电脑服务端地址',
        hint: '请在「设置 → 连接我的本地电脑服务端」中填入电脑局域网或 Tailscale 地址（如 http://192.168.1.8:8787）',
      );
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return 'http://$trimmed';
    }
    return trimmed;
  }

  Future<Options> _authOptions({Duration timeout = const Duration(seconds: 25)}) async {
    final token = (await keyStore.read(SecretKeyNames.remoteServerToken))?.trim() ?? '';
    if (token.isEmpty) {
      throw const RemoteServerException(
        message: '尚未填写电脑服务端访问令牌（Token）',
        hint: '请复制电脑端「效率书服务端」生成的 Token 填到手机设置页',
      );
    }
    return Options(
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      receiveTimeout: timeout,
      sendTimeout: const Duration(seconds: 15),
    );
  }

  /// 检查连接与鉴权状态（用于设置页“测试连接”）
  Future<RemoteServerStatus> checkStatus(String baseUrl) async {
    final base = _cleanBase(baseUrl);
    try {
      final res = await dio.get<dynamic>(
        '$base/api/v1/status',
        options: await _authOptions(timeout: const Duration(seconds: 10)),
      );
      final data = _expectMap(res.data);
      return RemoteServerStatus(
        protocolVersion: (data['protocolVersion'] ?? '1.0.0').toString(),
        running: data['running'] as bool? ?? true,
        unreadStock: (data['unreadStock'] as num?)?.toInt() ?? 0,
        refillInFlight: data['refillInFlight'] as bool? ?? false,
        enabledSourceCount: (data['enabledSourceCount'] as num?)?.toInt() ?? 0,
        lastAutoRefillSummary: data['lastAutoRefillSummary']?.toString(),
        urls: ((data['urls'] as List?) ?? const []).map((e) => e.toString()).toList(),
      );
    } catch (e) {
      throw _wrapError(e, base);
    }
  }

  /// 从电脑服务端拉取已筛选的候选池条目
  Future<List<FeedItem>> fetchFeed(
    String baseUrl, {
    int limit = 80,
    int offset = 0,
    DateTime? since,
  }) async {
    final base = _cleanBase(baseUrl);
    try {
      final res = await dio.get<dynamic>(
        '$base/api/v1/feed',
        queryParameters: {
          'limit': limit,
          'offset': offset,
          if (since != null) 'since': since.millisecondsSinceEpoch,
        },
        options: await _authOptions(),
      );
      final data = _expectMap(res.data);
      final rawList = (data['items'] as List?) ?? const [];
      return rawList
          .whereType<Map>()
          .map((m) => FeedItem.fromJson(Map<String, dynamic>.from(m)))
          .where((e) => e.id.isNotEmpty)
          .toList();
    } catch (e) {
      throw _wrapError(e, base);
    }
  }

  /// 远程触发电脑服务端执行一轮平行信息源抓取 + 两级 AI 筛选
  Future<Map<String, dynamic>> triggerRemoteRefill(
    String baseUrl, {
    required RefreshReason reason,
  }) async {
    final base = _cleanBase(baseUrl);
    try {
      final res = await dio.post<dynamic>(
        '$base/api/v1/refill',
        data: {'reason': reason.name},
        options: await _authOptions(timeout: const Duration(seconds: 90)),
      );
      return _expectMap(res.data);
    } catch (e) {
      throw _wrapError(e, base);
    }
  }

  /// 拉取并把电脑端条目 + 关注点画像同步落盘到手机本地 SQLite（离线可刷）
  Future<({int syncedItems, InterestProfile? remoteProfile})> syncToLocalDatabase({
    required String baseUrl,
    required AppDatabase localDb,
  }) async {
    final items = await fetchFeed(baseUrl, limit: 100);
    final inserted = await localDb.upsertFeedItems(items);
    InterestProfile? remoteProfile;
    try {
      remoteProfile = await fetchInterestProfile(baseUrl);
      await localDb.saveInterestProfile(remoteProfile);
    } catch (_) {}
    return (syncedItems: inserted, remoteProfile: remoteProfile);
  }

  Future<InterestProfile> fetchInterestProfile(String baseUrl) async {
    final base = _cleanBase(baseUrl);
    try {
      final res = await dio.get<dynamic>(
        '$base/api/v1/interests',
        options: await _authOptions(timeout: const Duration(seconds: 15)),
      );
      final data = _expectMap(res.data);
      final p = data['profile'] is Map
          ? Map<String, dynamic>.from(data['profile'] as Map)
          : <String, dynamic>{};
      return InterestProfile.fromJson(p);
    } catch (e) {
      throw _wrapError(e, base);
    }
  }

  Future<void> pushInterestProfile(String baseUrl, InterestProfile profile) async {
    final base = _cleanBase(baseUrl);
    try {
      await dio.put<dynamic>(
        '$base/api/v1/interests',
        data: {'profile': profile.toJson()},
        options: await _authOptions(timeout: const Duration(seconds: 15)),
      );
    } catch (e) {
      throw _wrapError(e, base);
    }
  }

  Future<void> pushItemFeedback({
    required String baseUrl,
    required String itemId,
    int? feedback,
    bool? bookmarked,
  }) async {
    final base = _cleanBase(baseUrl);
    try {
      await dio.post<dynamic>(
        '$base/api/v1/items/${Uri.encodeComponent(itemId)}/feedback',
        data: {
          'feedback': ?feedback,
          'bookmarked': ?bookmarked,
        },
        options: await _authOptions(timeout: const Duration(seconds: 15)),
      );
    } catch (e) {
      throw _wrapError(e, base);
    }
  }

  Future<FeedItem> requestRemoteContent(String baseUrl, String itemId) async {
    final base = _cleanBase(baseUrl);
    try {
      final res = await dio.post<dynamic>(
        '$base/api/v1/items/${Uri.encodeComponent(itemId)}/content',
        options: await _authOptions(timeout: const Duration(seconds: 45)),
      );
      final data = _expectMap(res.data);
      return FeedItem.fromJson(Map<String, dynamic>.from(data['item'] as Map));
    } catch (e) {
      throw _wrapError(e, base);
    }
  }

  Future<FeedItem> requestRemoteDeepAnalysis(String baseUrl, String itemId) async {
    final base = _cleanBase(baseUrl);
    try {
      final res = await dio.post<dynamic>(
        '$base/api/v1/items/${Uri.encodeComponent(itemId)}/analyze',
        options: await _authOptions(timeout: const Duration(seconds: 75)),
      );
      final data = _expectMap(res.data);
      return FeedItem.fromJson(Map<String, dynamic>.from(data['item'] as Map));
    } catch (e) {
      throw _wrapError(e, base);
    }
  }

  Future<AgentTurnResult> sendRemoteAgentChat({
    required String baseUrl,
    required String sessionKey,
    required String message,
    String? contextItemId,
  }) async {
    final base = _cleanBase(baseUrl);
    try {
      final res = await dio.post<dynamic>(
        '$base/api/v1/agent/chat',
        data: {
          'sessionKey': sessionKey,
          'message': message,
          'contextItemId': ?contextItemId,
        },
        options: await _authOptions(timeout: const Duration(seconds: 90)),
      );
      final data = _expectMap(res.data);
      return AgentTurnResult(
        replyText: (data['replyText'] ?? '').toString(),
        profileUpdated: data['profileUpdated'] as bool? ?? false,
        executedTools:
            ((data['executedTools'] as List?) ?? const []).map((e) => e.toString()).toList(),
        stopReason: (data['stopReason'] ?? 'completed').toString(),
        errorMessage: data['errorMessage']?.toString(),
      );
    } catch (e) {
      throw _wrapError(e, base);
    }
  }

  Map<String, dynamic> _expectMap(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    throw const RemoteServerException(
      message: '电脑服务端返回格式异常',
      hint: '请确认目标端口运行的是效率书本地服务端',
    );
  }

  RemoteServerException _wrapError(Object error, String baseUrl) {
    if (error is RemoteServerException) return error;
    if (error is DioException) {
      final code = error.response?.statusCode;
      final serverMsg = error.response?.data is Map
          ? (error.response!.data as Map)['error']?.toString()
          : null;
      if (code == 401) {
        return RemoteServerException(
          message: serverMsg ?? '电脑服务端鉴权失败 (401)',
          hint: 'Token 不匹配，请从电脑端重新复制访问令牌',
          statusCode: 401,
        );
      }
      if (code == 404) {
        return RemoteServerException(
          message: serverMsg ?? '目标接口或条目不存在 (404)',
          hint: '请确保电脑端与手机端均为最新协议版本',
          statusCode: 404,
        );
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        return RemoteServerException(
          message: '连接电脑服务端超时（$baseUrl）',
          hint: '请确认电脑处于开机联网状态且未休眠，或检查局域网/Tailscale 连通性',
        );
      }
      if (error.type == DioExceptionType.connectionError) {
        return RemoteServerException(
          message: '无法连接到电脑服务端（$baseUrl）',
          hint: '请检查手机与电脑是否在同一局域网、电脑端已开启服务且防火墙放行端口',
        );
      }
      return RemoteServerException(
        message: serverMsg ?? '电脑服务端请求失败${code != null ? " ($code)" : ""}：${error.message}',
        hint: '可在「设置」中暂时关闭远程服务端，切回纯手机端侧模式',
        statusCode: code,
      );
    }
    return RemoteServerException(
      message: '与电脑服务端通信出错：$error',
      hint: '请稍后重试或检查电脑端日志',
    );
  }
}
