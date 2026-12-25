/// LLM 模型端点配置（支持 DeepSeek 官方与任意 OpenAI 兼容协议）
class ModelEndpointConfig {
  final String providerName;
  final String baseUrl;
  final String model;
  final bool isDeepSeek;

  const ModelEndpointConfig({
    required this.providerName,
    required this.baseUrl,
    required this.model,
    this.isDeepSeek = false,
  });

  factory ModelEndpointConfig.defaultL1() => const ModelEndpointConfig(
        providerName: 'DeepSeek',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-chat',
        isDeepSeek: true,
      );

  factory ModelEndpointConfig.defaultL2() => const ModelEndpointConfig(
        providerName: 'DeepSeek',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-chat',
        isDeepSeek: true,
      );

  ModelEndpointConfig copyWith({
    String? providerName,
    String? baseUrl,
    String? model,
    bool? isDeepSeek,
  }) {
    return ModelEndpointConfig(
      providerName: providerName ?? this.providerName,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      isDeepSeek: isDeepSeek ?? this.isDeepSeek,
    );
  }

  Map<String, dynamic> toJson() => {
        'providerName': providerName,
        'baseUrl': baseUrl,
        'model': model,
        'isDeepSeek': isDeepSeek,
      };

  factory ModelEndpointConfig.fromJson(Map<String, dynamic> json) {
    final baseUrl = (json['baseUrl'] ?? 'https://api.deepseek.com').toString();
    return ModelEndpointConfig(
      providerName: (json['providerName'] ?? 'DeepSeek').toString(),
      baseUrl: baseUrl,
      model: (json['model'] ?? 'deepseek-chat').toString(),
      isDeepSeek: json['isDeepSeek'] as bool? ?? baseUrl.contains('deepseek.com'),
    );
  }
}

/// 后台运行模式（明确区分省电合规与 Android 强后台前台服务）
enum BackgroundMode {
  /// 默认档：Android WorkManager / iOS BGTask 系统周期调度
  standard,

  /// Android 强后台档：开启 Foreground Service（常驻状态栏通知）+ 持续轮询
  androidForegroundStrong,
}

/// 应用核心设置（不含明文 API Key；密钥由 SecureKeyStore 单独管理）
class AppSettings {
  final ModelEndpointConfig l1Model;
  final ModelEndpointConfig l2Model;

  /// 是否启用 DeepSeek 服务端原生联网搜索/读链接工具（精读与对话追问）
  final bool enableDeepSeekWebTools;

  /// 是否启用 DeepSeek 独立 Search & Fetch API 作为平行检索源与正文兜底
  final bool enableDeepSeekSearchSource;

  /// 用户自定义 RSSHub 实例地址（例如 https://rsshub.app 或自建地址）
  final String rssHubBaseUrl;

  /// 用户订阅的自定义 RSS 链接列表
  final List<String> customRssUrls;

  /// 用户启用的内置 RSSHub 模板路径列表
  final List<String> enabledRssHubRoutes;

  /// 用户可选 SearXNG 实例地址（若填则自动作为平行搜索源）
  final String searxngBaseUrl;

  /// 启用的平行信息源 ID 集合
  final Set<String> enabledSourceIds;

  /// 后台模式
  final BackgroundMode backgroundMode;

  /// 后台拉取周期（分钟，WorkManager 最短 15 分钟）
  final int backgroundIntervalMinutes;

  /// 未读候选池低于该阈值时自动静默触发后台补货
  final int lowStockThreshold;

  /// L1 批量筛选单批条数
  final int l1BatchSize;

  /// 瀑布流视图模式：true = 双列瀑布流，false = 单列信息流（借鉴 Folo/Read You 视图切换）
  final bool masonryView;

  /// 【电脑端宿主】是否将当前电脑作为效率书本地服务端（支持 7×24 巡检供手机连接）
  final bool desktopServerEnabled;

  /// 【电脑端宿主】本地服务端监听端口（默认 8787）
  final int desktopServerPort;

  /// 【电脑端宿主】电脑端后台自动巡检拉取间隔（分钟，默认 20）
  final int desktopServerAutoRefillMinutes;

  /// 【手机端连接】是否连接用户自己的本地电脑服务端（关闭则纯手机端侧独立运行）
  final bool useRemoteDesktopServer;

  /// 【手机端连接】本地电脑服务端地址（如 http://192.168.1.8:8787 或 Tailscale IP）
  final String remoteServerUrl;

  const AppSettings({
    required this.l1Model,
    required this.l2Model,
    this.enableDeepSeekWebTools = true,
    this.enableDeepSeekSearchSource = true,
    this.rssHubBaseUrl = 'https://rsshub.app',
    this.customRssUrls = const [
      'https://www.ruanyifeng.com/blog/atom.xml',
    ],
    this.enabledRssHubRoutes = const [],
    this.searxngBaseUrl = '',
    this.enabledSourceIds = const {
      'deepseek_search',
      'hackernews',
      'github',
      'v2ex',
      'rss',
      'rsshub',
    },
    this.backgroundMode = BackgroundMode.standard,
    this.backgroundIntervalMinutes = 30,
    this.lowStockThreshold = 15,
    this.l1BatchSize = 60,
    this.masonryView = true,
    this.desktopServerEnabled = false,
    this.desktopServerPort = 8787,
    this.desktopServerAutoRefillMinutes = 20,
    this.useRemoteDesktopServer = false,
    this.remoteServerUrl = '',
  });

  factory AppSettings.defaults() => AppSettings(
        l1Model: ModelEndpointConfig.defaultL1(),
        l2Model: ModelEndpointConfig.defaultL2(),
      );

  AppSettings copyWith({
    ModelEndpointConfig? l1Model,
    ModelEndpointConfig? l2Model,
    bool? enableDeepSeekWebTools,
    bool? enableDeepSeekSearchSource,
    String? rssHubBaseUrl,
    List<String>? customRssUrls,
    List<String>? enabledRssHubRoutes,
    String? searxngBaseUrl,
    Set<String>? enabledSourceIds,
    BackgroundMode? backgroundMode,
    int? backgroundIntervalMinutes,
    int? lowStockThreshold,
    int? l1BatchSize,
    bool? masonryView,
    bool? desktopServerEnabled,
    int? desktopServerPort,
    int? desktopServerAutoRefillMinutes,
    bool? useRemoteDesktopServer,
    String? remoteServerUrl,
  }) {
    return AppSettings(
      l1Model: l1Model ?? this.l1Model,
      l2Model: l2Model ?? this.l2Model,
      enableDeepSeekWebTools: enableDeepSeekWebTools ?? this.enableDeepSeekWebTools,
      enableDeepSeekSearchSource: enableDeepSeekSearchSource ?? this.enableDeepSeekSearchSource,
      rssHubBaseUrl: rssHubBaseUrl ?? this.rssHubBaseUrl,
      customRssUrls: customRssUrls ?? this.customRssUrls,
      enabledRssHubRoutes: enabledRssHubRoutes ?? this.enabledRssHubRoutes,
      searxngBaseUrl: searxngBaseUrl ?? this.searxngBaseUrl,
      enabledSourceIds: enabledSourceIds ?? this.enabledSourceIds,
      backgroundMode: backgroundMode ?? this.backgroundMode,
      backgroundIntervalMinutes: backgroundIntervalMinutes ?? this.backgroundIntervalMinutes,
      lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
      l1BatchSize: l1BatchSize ?? this.l1BatchSize,
      masonryView: masonryView ?? this.masonryView,
      desktopServerEnabled: desktopServerEnabled ?? this.desktopServerEnabled,
      desktopServerPort: desktopServerPort ?? this.desktopServerPort,
      desktopServerAutoRefillMinutes:
          desktopServerAutoRefillMinutes ?? this.desktopServerAutoRefillMinutes,
      useRemoteDesktopServer: useRemoteDesktopServer ?? this.useRemoteDesktopServer,
      remoteServerUrl: remoteServerUrl ?? this.remoteServerUrl,
    );
  }

  Map<String, dynamic> toJson() => {
        'l1Model': l1Model.toJson(),
        'l2Model': l2Model.toJson(),
        'enableDeepSeekWebTools': enableDeepSeekWebTools,
        'enableDeepSeekSearchSource': enableDeepSeekSearchSource,
        'rssHubBaseUrl': rssHubBaseUrl,
        'customRssUrls': customRssUrls,
        'enabledRssHubRoutes': enabledRssHubRoutes,
        'searxngBaseUrl': searxngBaseUrl,
        'enabledSourceIds': enabledSourceIds.toList(),
        'backgroundMode': backgroundMode.name,
        'backgroundIntervalMinutes': backgroundIntervalMinutes,
        'lowStockThreshold': lowStockThreshold,
        'l1BatchSize': l1BatchSize,
        'masonryView': masonryView,
        'desktopServerEnabled': desktopServerEnabled,
        'desktopServerPort': desktopServerPort,
        'desktopServerAutoRefillMinutes': desktopServerAutoRefillMinutes,
        'useRemoteDesktopServer': useRemoteDesktopServer,
        'remoteServerUrl': remoteServerUrl,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      l1Model: json['l1Model'] is Map
          ? ModelEndpointConfig.fromJson(Map<String, dynamic>.from(json['l1Model'] as Map))
          : ModelEndpointConfig.defaultL1(),
      l2Model: json['l2Model'] is Map
          ? ModelEndpointConfig.fromJson(Map<String, dynamic>.from(json['l2Model'] as Map))
          : ModelEndpointConfig.defaultL2(),
      enableDeepSeekWebTools: json['enableDeepSeekWebTools'] as bool? ?? true,
      enableDeepSeekSearchSource: json['enableDeepSeekSearchSource'] as bool? ?? true,
      rssHubBaseUrl: (json['rssHubBaseUrl'] ?? 'https://rsshub.app').toString(),
      customRssUrls: ((json['customRssUrls'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      enabledRssHubRoutes: ((json['enabledRssHubRoutes'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      searxngBaseUrl: (json['searxngBaseUrl'] ?? '').toString(),
      enabledSourceIds: ((json['enabledSourceIds'] as List?) ??
              const ['deepseek_search', 'hackernews', 'github', 'v2ex', 'rss', 'rsshub'])
          .map((e) => e.toString())
          .toSet(),
      backgroundMode: BackgroundMode.values.firstWhere(
        (m) => m.name == json['backgroundMode'],
        orElse: () => BackgroundMode.standard,
      ),
      backgroundIntervalMinutes: (json['backgroundIntervalMinutes'] as num?)?.toInt() ?? 30,
      lowStockThreshold: (json['lowStockThreshold'] as num?)?.toInt() ?? 15,
      l1BatchSize: (json['l1BatchSize'] as num?)?.toInt() ?? 60,
      masonryView: json['masonryView'] as bool? ?? true,
      desktopServerEnabled: json['desktopServerEnabled'] as bool? ?? false,
      desktopServerPort: (json['desktopServerPort'] as num?)?.toInt() ?? 8787,
      desktopServerAutoRefillMinutes:
          (json['desktopServerAutoRefillMinutes'] as num?)?.toInt() ?? 20,
      useRemoteDesktopServer: json['useRemoteDesktopServer'] as bool? ?? false,
      remoteServerUrl: (json['remoteServerUrl'] ?? '').toString(),
    );
  }
}
