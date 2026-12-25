import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/app_container.dart';
import '../../core/models/feed_item.dart';
import 'agent_chat_page.dart';
import 'feed_waterfall_page.dart';
import 'settings_page.dart';
import 'sources_health_page.dart';

/// 效率书主框架（底部 5 Tab：发现瀑布流 / 收藏与检索 / 策展助手 / 信息源体检 / 设置）
class HomeShell extends StatefulWidget {
  final AppContainer container;

  const HomeShell({super.key, required this.container});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  final GlobalKey<FeedWaterfallPageState> _feedKey = GlobalKey<FeedWaterfallPageState>();
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initScheduler();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _initScheduler() async {
    final settings = await widget.container.database.loadSettings();
    await widget.container.backgroundScheduler.initialize(
      settings: settings,
      onNetRecovered: () {
        // 借鉴小红书 netRecover：断网恢复后自动检查并补货
        _feedKey.currentState?.triggerRemoteRefill(RefreshReason.netRecover);
      },
      onStrongBgTick: () {
        // Android 强后台前台服务定时触发静默补货
        unawaited(
          widget.container.feedCoordinator.refillCandidates(
            reason: RefreshReason.backgroundForegroundService,
          ),
        );
      },
    );
  }

  /// App 从后台切回前台时自动检查未读库存，实现 iOS/Android 秒级增量补齐
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.container.feedCoordinator.ensureStockIfLow());
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      FeedWaterfallPage(key: _feedKey, container: widget.container),
      FeedWaterfallPage(container: widget.container, bookmarkedOnly: true),
      AgentChatPage(
        container: widget.container,
        onProfileUpdated: () =>
            _feedKey.currentState?.triggerRemoteRefill(RefreshReason.interestChanged),
      ),
      SourcesHealthPage(container: widget.container),
      SettingsPage(container: widget.container),
    ];

    return Scaffold(
      body: IndexedStack(index: _tabIndex, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            selectedIcon: Icon(Icons.explore),
            label: '发现',
          ),
          NavigationDestination(
            icon: Icon(Icons.bookmarks_outlined),
            selectedIcon: Icon(Icons.bookmarks),
            label: '收藏',
          ),
          NavigationDestination(
            icon: Icon(Icons.auto_awesome_outlined),
            selectedIcon: Icon(Icons.auto_awesome),
            label: '助手',
          ),
          NavigationDestination(
            icon: Icon(Icons.hub_outlined),
            selectedIcon: Icon(Icons.hub),
            label: '信息源',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune),
            label: '设置',
          ),
        ],
      ),
    );
  }
}
