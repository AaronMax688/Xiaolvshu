import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../agent/turn_orchestrator.dart';
import '../ai/feed_coordinator.dart';
import '../models/feed_item.dart';
import '../models/interest_profile.dart';
import '../sources/source_registry.dart';
import '../storage/app_database.dart';
import '../storage/key_store.dart';

/// 本地电脑服务端（Companion Desktop Server）：
/// 将用户的个人电脑（Windows/macOS/Linux）作为可选的 7×24 私有服务端，
/// 供手机端通过局域网 / Tailscale / 内网穿透安全连接。
///
/// 安全约束：
/// - 除 `/api/v1/ping` 外全部接口强制校验 `Authorization: Bearer <token>`
/// - 绝不通过任何接口向外部返回电脑本地保存的 API Key 明文
class LocalCompanionServer {
  static const String protocolVersion = '1.0.0';

  final AppDatabase database;
  final KeyStore keyStore;
  final SourceFetchEngine sourceEngine;
  final FeedCoordinator feedCoordinator;
  final TurnOrchestrator turnOrchestrator;

  HttpServer? _server;
  Timer? _periodicTimer;
  String _accessToken = '';
  int _boundPort = 0;
  DateTime? _startedAt;
  DateTime? _lastAutoRefillAt;
  String? _lastAutoRefillSummary;

  LocalCompanionServer({
    required this.database,
    required this.keyStore,
    required this.sourceEngine,
    required this.feedCoordinator,
    required this.turnOrchestrator,
  });

  bool get isRunning => _server != null;
  int get port => _boundPort;
  String get accessToken => _accessToken;
  DateTime? get startedAt => _startedAt;
  DateTime? get lastAutoRefillAt => _lastAutoRefillAt;
  String? get lastAutoRefillSummary => _lastAutoRefillSummary;

  /// 生成或读取持久化的服务端访问 Token
  Future<String> ensureAccessToken({bool regenerate = false}) async {
    if (!regenerate) {
      final existing = (await keyStore.read(SecretKeyNames.desktopServerToken))?.trim();
      if (existing != null && existing.length >= 12) {
        _accessToken = existing;
        return existing;
      }
    }
    final rnd = Random.secure();
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
    final generated = List.generate(28, (_) => chars[rnd.nextInt(chars.length)]).join();
    await keyStore.write(SecretKeyNames.desktopServerToken, generated);
    _accessToken = generated;
    return generated;
  }

  /// 启动本地电脑 HTTP 服务端与 7×24 后台定时巡检
  Future<List<String>> start({
    String bindHost = '0.0.0.0',
    int port = 8787,
    int autoRefillMinutes = 20,
    String? overrideToken,
  }) async {
    if (_server != null) {
      return discoverReachableUrls();
    }

    if (overrideToken != null && overrideToken.trim().isNotEmpty) {
      _accessToken = overrideToken.trim();
      await keyStore.write(SecretKeyNames.desktopServerToken, _accessToken);
    } else {
      await ensureAccessToken();
    }

    try {
      final address = bindHost == '0.0.0.0'
          ? InternetAddress.anyIPv4
          : InternetAddress(bindHost);
      _server = await HttpServer.bind(address, port, shared: false);
      _boundPort = _server!.port;
      _startedAt = DateTime.now();
    } catch (e) {
      throw StateError('无法在 $bindHost:$port 启动本地电脑服务端（端口可能被占用或权限不足）：$e');
    }

    _server!.listen(
      _handleRequest,
      onError: (_) {},
      cancelOnError: false,
    );

    // 启动电脑端真正的 7×24 准点巡检定时器
    _periodicTimer?.cancel();
    if (autoRefillMinutes > 0) {
      final interval = Duration(minutes: autoRefillMinutes.clamp(5, 360));
      _periodicTimer = Timer.periodic(interval, (_) {
        unawaited(_runScheduledRefill());
      });
    }

    return discoverReachableUrls();
  }

  /// 优雅停止本地电脑服务端
  Future<void> stop() async {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    await _server?.close(force: true);
    _server = null;
    _boundPort = 0;
  }

  /// 探测本机可供手机连接的局域网 IPv4 地址（如 http://192.168.1.8:8787）
  Future<List<String>> discoverReachableUrls() async {
    if (_boundPort <= 0) return const [];
    final urls = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !addr.address.startsWith('169.254.')) {
            urls.add('http://${addr.address}:$_boundPort');
          }
        }
      }
    } catch (_) {}
    urls.add('http://127.0.0.1:$_boundPort');
    return urls.toSet().toList();
  }

  Future<void> _runScheduledRefill() async {
    try {
      final report = await feedCoordinator.refillCandidates(
        reason: RefreshReason.backgroundForegroundService,
        forceLocal: true,
      );
      _lastAutoRefillAt = DateTime.now();
      _lastAutoRefillSummary = report.warningMessage ??
          '自动巡检完成：新增 ${report.newlyInsertedCount} 条，未读库存 ${report.unreadStockAfter} 条';
    } catch (e) {
      _lastAutoRefillAt = DateTime.now();
      _lastAutoRefillSummary = '自动巡检失败：$e';
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    _setCorsHeaders(req.response);
    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }

    final path = req.uri.path;
    final method = req.method.toUpperCase();

    try {
      // 公开存活探测接口（不暴露任何私密数据）
      if (method == 'GET' && path == '/api/v1/ping') {
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'service': 'xiaolvshu-companion-server',
          'protocolVersion': protocolVersion,
          'requiresAuth': true,
          'timestamp': DateTime.now().millisecondsSinceEpoch,
        });
        return;
      }

      // 其余全部接口强制 Bearer Token 鉴权
      if (!_isAuthorized(req)) {
        await _sendJson(req.response, HttpStatus.unauthorized, {
          'ok': false,
          'error': '访问未授权（Bearer Token 缺失或错误）',
          'hint': '请在手机端「设置 → 连接我的本地电脑服务端」中核对访问令牌 Token',
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/status') {
        final settings = await database.loadSettings();
        final unread = await database.countUnreadStock();
        final urls = await discoverReachableUrls();
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'protocolVersion': protocolVersion,
          'running': isRunning,
          'port': _boundPort,
          'urls': urls,
          'startedAt': _startedAt?.millisecondsSinceEpoch,
          'lastAutoRefillAt': _lastAutoRefillAt?.millisecondsSinceEpoch,
          'lastAutoRefillSummary': _lastAutoRefillSummary,
          'unreadStock': unread,
          'refillInFlight': feedCoordinator.isRefillInFlight,
          'enabledSourceCount': settings.enabledSourceIds.length,
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/feed') {
        final limit = (int.tryParse(req.uri.queryParameters['limit'] ?? '') ?? 50).clamp(1, 200);
        final offset = (int.tryParse(req.uri.queryParameters['offset'] ?? '') ?? 0).clamp(0, 10000);
        final sinceMs = int.tryParse(req.uri.queryParameters['since'] ?? '');
        final items = sinceMs != null
            ? await database.queryFeedUpdatedSince(
                since: DateTime.fromMillisecondsSinceEpoch(sinceMs),
                limit: limit,
                offset: offset,
              )
            : await database.queryFeedPage(limit: limit, offset: offset);
        final unread = await database.countUnreadStock();
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'count': items.length,
          'unreadStock': unread,
          'items': items.map((e) => e.toJson()).toList(),
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/refill') {
        final body = await _readJsonBody(req);
        final reasonName = body['reason']?.toString();
        final reason = RefreshReason.values.firstWhere(
          (r) => r.name == reasonName,
          orElse: () => RefreshReason.pullRefresh,
        );
        final report = await feedCoordinator.refillCandidates(
          reason: reason,
          forceLocal: true,
        );
        _lastAutoRefillAt = DateTime.now();
        _lastAutoRefillSummary = report.warningMessage ??
            '远程触发补货完成：新增 ${report.newlyInsertedCount} 条';
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': !report.allSourcesFailed,
          'fetchedRawCount': report.fetchedRawCount,
          'newlyInsertedCount': report.newlyInsertedCount,
          'mergedDuplicatesCount': report.mergedDuplicatesCount,
          'unreadStockAfter': report.unreadStockAfter,
          'usedFallbackHeuristic': report.usedFallbackHeuristic,
          'skippedBecauseInFlight': report.skippedBecauseInFlight,
          'warningMessage': report.warningMessage,
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/interests') {
        final profile = await database.loadInterestProfile();
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'profile': profile.toJson(),
        });
        return;
      }

      if (method == 'PUT' && path == '/api/v1/interests') {
        final body = await _readJsonBody(req);
        final rawProfile = body['profile'] is Map
            ? Map<String, dynamic>.from(body['profile'] as Map)
            : body;
        final profile = InterestProfile.fromJson(rawProfile);
        await database.saveInterestProfile(profile);
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'profile': profile.toJson(),
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/sources/health') {
        final records = await database.listSourceHealth();
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'sources': records
              .map(
                (r) => {
                  'sourceId': r.sourceId,
                  'sourceName': r.sourceName,
                  'status': r.status.name,
                  'adapterVersion': r.adapterVersion,
                  'lastSuccessAt': r.lastSuccessAt?.millisecondsSinceEpoch,
                  'lastCheckedAt': r.lastCheckedAt?.millisecondsSinceEpoch,
                  'cooldownUntil': r.cooldownUntil?.millisecondsSinceEpoch,
                  'lastErrorCode': r.lastErrorCode?.name,
                  'lastErrorMessage': r.lastErrorMessage,
                  'hint': r.hint,
                },
              )
              .toList(),
        });
        return;
      }

      // 动态路径：/api/v1/sources/<sourceId>/probe
      final probeMatch = RegExp(r'^/api/v1/sources/([^/]+)/probe$').firstMatch(path);
      if (method == 'POST' && probeMatch != null) {
        final sourceId = Uri.decodeComponent(probeMatch.group(1)!);
        final settings = await database.loadSettings();
        final env = await sourceEngine.probeSource(sourceId, settings);
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': env.ok,
          'sourceId': env.sourceId,
          'backendId': env.backendId,
          'itemCount': env.items.length,
          'elapsedMs': env.elapsedMs,
          'error': env.error == null
              ? null
              : {
                  'code': env.error!.code.name,
                  'message': env.error!.message,
                  'hint': env.error!.hint,
                },
        });
        return;
      }

      // 动态路径：/api/v1/items/<id>/feedback | content | analyze
      final itemActionMatch =
          RegExp(r'^/api/v1/items/([^/]+)/(feedback|content|analyze)$').firstMatch(path);
      if (method == 'POST' && itemActionMatch != null) {
        final itemId = Uri.decodeComponent(itemActionMatch.group(1)!);
        final action = itemActionMatch.group(2)!;
        final item = await database.getFeedItemById(itemId);
        if (item == null) {
          await _sendJson(req.response, HttpStatus.notFound, {
            'ok': false,
            'error': '电脑服务端未找到条目：$itemId',
          });
          return;
        }

        if (action == 'feedback') {
          final body = await _readJsonBody(req);
          final feedback = (body['feedback'] as num?)?.toInt();
          final bookmarked = body['bookmarked'] as bool?;
          if (bookmarked != null) {
            await database.toggleBookmark(item.id, bookmarked);
          }
          InterestProfile profile = await database.loadInterestProfile();
          if (feedback != null) {
            profile = await feedCoordinator.applyItemFeedback(
              item: item,
              feedback: feedback,
              syncRemote: false,
            );
          }
          await _sendJson(req.response, HttpStatus.ok, {
            'ok': true,
            'profile': profile.toJson(),
          });
          return;
        }

        if (action == 'content') {
          final updated = await feedCoordinator.loadItemFullContent(item, forceLocal: true);
          await _sendJson(req.response, HttpStatus.ok, {
            'ok': true,
            'item': updated.toJson(),
          });
          return;
        }

        if (action == 'analyze') {
          final updated = await feedCoordinator.runItemDeepAnalysis(item, forceLocal: true);
          await _sendJson(req.response, HttpStatus.ok, {
            'ok': true,
            'item': updated.toJson(),
          });
          return;
        }
      }

      if (method == 'POST' && path == '/api/v1/agent/chat') {
        final body = await _readJsonBody(req);
        final sessionKey =
            (body['sessionKey']?.toString().trim().isNotEmpty == true)
                ? body['sessionKey'].toString().trim()
                : TurnOrchestrator.curatorSessionKey;
        final message = (body['message'] ?? '').toString().trim();
        final contextItemId = body['contextItemId']?.toString();
        final contextItem =
            contextItemId == null ? null : await database.getFeedItemById(contextItemId);

        final res = await turnOrchestrator.handleUserTurn(
          sessionKey: sessionKey,
          userInput: message,
          contextItem: contextItem,
        );
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': res.stopReason != 'error',
          'replyText': res.replyText,
          'profileUpdated': res.profileUpdated,
          'executedTools': res.executedTools,
          'stopReason': res.stopReason,
          'errorMessage': res.errorMessage,
        });
        return;
      }

      await _sendJson(req.response, HttpStatus.notFound, {
        'ok': false,
        'error': '未找到接口：$method $path',
      });
    } catch (e) {
      await _sendJson(req.response, HttpStatus.internalServerError, {
        'ok': false,
        'error': '电脑服务端处理请求失败：$e',
      });
    }
  }

  bool _isAuthorized(HttpRequest req) {
    final authHeader = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    if (!authHeader.startsWith('Bearer ')) return false;
    final provided = authHeader.substring(7).trim();
    return provided.isNotEmpty && provided == _accessToken;
  }

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest req) async {
    final raw = await utf8.decoder.bind(req).join();
    if (raw.trim().isEmpty) return const {};
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
  }

  void _setCorsHeaders(HttpResponse res) {
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Methods', 'GET, POST, PUT, OPTIONS');
    res.headers.set('Access-Control-Allow-Headers', 'Authorization, Content-Type');
  }

  Future<void> _sendJson(HttpResponse res, int statusCode, Map<String, dynamic> data) async {
    res.statusCode = statusCode;
    res.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
    res.write(jsonEncode(data));
    await res.close();
  }
}
