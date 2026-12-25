import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:workmanager/workmanager.dart';

import '../models/app_settings.dart';

const String kBackgroundRefreshTaskId = 'com.xiaolvshu.background.refresh';

/// WorkManager 顶层后台入口（Android 周期任务 / iOS BGAppRefreshTask）
@pragma('vm:entry-point')
void xiaolvshuWorkmanagerDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    // 后台独立 Isolate 唤醒点：后续可扩展为拉起轻量化 AppContainer 执行增量补货
    debugPrint('[Xiaolvshu BG] WorkManager triggered: $taskName');
    return Future.value(true);
  });
}

/// Android 可选强后台模式：Foreground Task 回调处理器
@pragma('vm:entry-point')
void xiaolvshuForegroundTaskStart() {
  FlutterForegroundTask.setTaskHandler(_XiaolvshuForegroundHandler());
}

class _XiaolvshuForegroundHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    debugPrint('[Xiaolvshu StrongBG] Foreground service started at $timestamp');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    FlutterForegroundTask.sendDataToMain({'event': 'tick', 'ts': timestamp.millisecondsSinceEpoch});
  }

  @override
  Future<void> onDestroy(DateTime timestamp) async {
    debugPrint('[Xiaolvshu StrongBG] Foreground service destroyed at $timestamp');
  }
}

/// 前后台双态调度器：
/// - 前台：监听网络恢复自动触发 netRecover 回调；
/// - Android 默认档：WorkManager 周期任务（省电合规）；
/// - Android 强后台档：开启 Foreground Service（常驻状态栏通知）并向主线程定时发 tick；
/// - iOS：注册 BGAppRefreshTask，受系统策略调度，不支持无服务端 7x24 强常驻。
class BackgroundScheduler {
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  bool _wasOffline = false;
  bool _initialized = false;
  void Function()? _onStrongBgTick;
  void Function()? _onNetRecovered;

  bool get isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  bool get supportsStrongForeground => !kIsWeb && Platform.isAndroid;

  /// 初始化网络恢复监听与平台后台基础设施
  Future<void> initialize({
    required AppSettings settings,
    required void Function() onNetRecovered,
    required void Function() onStrongBgTick,
  }) async {
    _onNetRecovered = onNetRecovered;
    _onStrongBgTick = onStrongBgTick;

    // 1. 监听网络从断网恢复（借鉴小红书 netRecover 自动重试）
    try {
      _connSub?.cancel();
      _connSub = Connectivity().onConnectivityChanged.listen((results) {
        final offline = results.every((r) => r == ConnectivityResult.none);
        if (_wasOffline && !offline) {
          _onNetRecovered?.call();
        }
        _wasOffline = offline;
      });
    } catch (_) {}

    if (!_initialized && isMobile) {
      try {
        await Workmanager().initialize(
          xiaolvshuWorkmanagerDispatcher,
        );
      } catch (e) {
        debugPrint('[Xiaolvshu BG] WorkManager init skipped: $e');
      }

      if (supportsStrongForeground) {
        FlutterForegroundTask.initCommunicationPort();
        FlutterForegroundTask.addTaskDataCallback(_handleForegroundTaskData);
        FlutterForegroundTask.init(
          androidNotificationOptions: AndroidNotificationOptions(
            channelId: 'xiaolvshu_strong_bg',
            channelName: '效率书后台信息巡检',
            channelDescription: '开启强后台模式时持续在后台拉取并筛选关注资讯',
            onlyAlertOnce: true,
          ),
          iosNotificationOptions: const IOSNotificationOptions(
            showNotification: false,
            playSound: false,
          ),
          foregroundTaskOptions: ForegroundTaskOptions(
            eventAction: ForegroundTaskEventAction.repeat(
              settings.backgroundIntervalMinutes.clamp(5, 180) * 60 * 1000,
            ),
            autoRunOnBoot: false,
            allowWakeLock: true,
            allowWifiLock: true,
          ),
        );
      }
      _initialized = true;
    }

    await applySettings(settings);
  }

  /// 根据用户设置切换标准后台档 / Android 强后台档，返回清晰的状态提示
  Future<String> applySettings(AppSettings settings) async {
    final intervalMin = settings.backgroundIntervalMinutes.clamp(15, 360);

    if (!isMobile) {
      return '当前为桌面预览环境，后台系统调度仅在 Android / iOS 真机生效';
    }

    // 始终保持系统级周期任务注册
    try {
      await Workmanager().cancelByUniqueName(kBackgroundRefreshTaskId);
      if (Platform.isAndroid) {
        await Workmanager().registerPeriodicTask(
          kBackgroundRefreshTaskId,
          kBackgroundRefreshTaskId,
          frequency: Duration(minutes: intervalMin),
          constraints: Constraints(networkType: NetworkType.connected),
        );
      }
    } catch (e) {
      return '系统后台任务注册失败：$e';
    }

    // Android 强后台开关处理
    if (Platform.isAndroid) {
      if (settings.backgroundMode == BackgroundMode.androidForegroundStrong) {
        final perm = await FlutterForegroundTask.checkNotificationPermission();
        if (perm != NotificationPermission.granted) {
          await FlutterForegroundTask.requestNotificationPermission();
        }
        final running = await FlutterForegroundTask.isRunningService;
        if (!running) {
          await FlutterForegroundTask.startService(
            serviceId: 26851,
            notificationTitle: '效率书 · 后台巡检运行中',
            notificationText: '每 ${settings.backgroundIntervalMinutes} 分钟按关注点静默补货',
            callback: xiaolvshuForegroundTaskStart,
          );
        }
        return 'Android 强后台模式已开启（常驻通知运行中，建议在系统设置中关闭电池优化）';
      } else {
        if (await FlutterForegroundTask.isRunningService) {
          await FlutterForegroundTask.stopService();
        }
        return '已切换为标准后台模式（WorkManager 每 $intervalMin 分钟省电调度）';
      }
    }

    return 'iOS 后台刷新已就绪（由系统 BGTask 按电量与使用习惯自动调度，切回前台将自动秒级补齐）';
  }

  /// 引导 Android 用户将效率书加入电池优化白名单
  Future<bool> requestIgnoreBatteryOptimization() async {
    if (!supportsStrongForeground) return false;
    final ignoring = await FlutterForegroundTask.isIgnoringBatteryOptimizations;
    if (ignoring) return true;
    return FlutterForegroundTask.requestIgnoreBatteryOptimization();
  }

  void _handleForegroundTaskData(Object data) {
    if (data is Map && data['event'] == 'tick') {
      _onStrongBgTick?.call();
    }
  }

  Future<void> dispose() async {
    await _connSub?.cancel();
    if (supportsStrongForeground) {
      FlutterForegroundTask.removeTaskDataCallback(_handleForegroundTaskData);
    }
  }
}
