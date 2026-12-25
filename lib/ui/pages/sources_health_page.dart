import 'package:material_ui/material_ui.dart';

import '../../core/app_container.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/source_models.dart';
import '../../core/sources/rsshub_templates.dart';
import '../theme/app_theme.dart';

/// 信息源体检与 RSSHub 模板订阅页（借鉴 Folo 健康指示灯 + agent-reach doctor/check）
class SourcesHealthPage extends StatefulWidget {
  final AppContainer container;

  const SourcesHealthPage({super.key, required this.container});

  @override
  State<SourcesHealthPage> createState() => _SourcesHealthPageState();
}

class _SourcesHealthPageState extends State<SourcesHealthPage> {
  AppSettings _settings = AppSettings.defaults();
  Map<String, SourceHealthRecord> _healthMap = {};
  final Set<String> _probingIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await widget.container.database.loadSettings();
    final records = await widget.container.database.listSourceHealth();
    if (!mounted) return;
    setState(() {
      _settings = s;
      _healthMap = {for (final r in records) r.sourceId: r};
    });
  }

  Future<void> _toggleSource(String sourceId, bool enabled) async {
    final nextSet = Set<String>.from(_settings.enabledSourceIds);
    if (enabled) {
      nextSet.add(sourceId);
    } else {
      nextSet.remove(sourceId);
    }
    final next = _settings.copyWith(enabledSourceIds: nextSet);
    await widget.container.database.saveSettings(next);
    if (mounted) setState(() => _settings = next);
  }

  Future<void> _probeSource(String sourceId) async {
    if (_probingIds.contains(sourceId)) return;
    setState(() => _probingIds.add(sourceId));
    try {
      final env = await widget.container.sourceEngine.probeSource(sourceId, _settings);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            env.ok
                ? '体检通过：返回 ${env.items.length} 条数据（${env.elapsedMs}ms，后端 ${env.backendId}）'
                : '体检失败：${env.error?.message ?? "未知错误"}（${env.error?.hint ?? ""}）',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _probingIds.remove(sourceId));
    }
  }

  Future<void> _addCustomRss() async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加自定义 RSS / Atom 链接'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'https://example.com/feed.xml',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('添加')),
        ],
      ),
    );
    if (url != null && url.isNotEmpty) {
      final list = List<String>.from(_settings.customRssUrls);
      if (!list.contains(url)) list.add(url);
      final next = _settings.copyWith(customRssUrls: list);
      await widget.container.database.saveSettings(next);
      if (mounted) setState(() => _settings = next);
    }
  }

  Future<void> _toggleRssHubTemplate(RssHubTemplate tpl) async {
    if (tpl.requiresParam) {
      final ctrl = TextEditingController();
      final val = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('订阅 ${tpl.title}'),
          content: TextField(
            controller: ctrl,
            decoration: InputDecoration(
              labelText: tpl.paramHint ?? '参数值',
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('加入路由')),
          ],
        ),
      );
      if (val == null || val.isEmpty) return;
      final resolvedRoute = tpl.routeTemplate.replaceAll(RegExp(r'\{[^}]+\}'), val);
      final routes = List<String>.from(_settings.enabledRssHubRoutes);
      if (!routes.contains(resolvedRoute)) routes.add(resolvedRoute);
      final next = _settings.copyWith(enabledRssHubRoutes: routes);
      await widget.container.database.saveSettings(next);
      if (mounted) setState(() => _settings = next);
      return;
    }

    final routes = List<String>.from(_settings.enabledRssHubRoutes);
    if (routes.contains(tpl.routeTemplate)) {
      routes.remove(tpl.routeTemplate);
    } else {
      routes.add(tpl.routeTemplate);
    }
    final next = _settings.copyWith(enabledRssHubRoutes: routes);
    await widget.container.database.saveSettings(next);
    if (mounted) setState(() => _settings = next);
  }

  @override
  Widget build(BuildContext context) {
    final sources = widget.container.sourceEngine.allSources
        .where((s) => s.id != 'web_article')
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('平行信息源与体检', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: '添加自定义 RSS 链接',
            icon: const Icon(Icons.rss_feed_rounded),
            onPressed: _addCustomRss,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Text(
              '平行信息源状态（DeepSeek Search / 博查 / Tavily / Exa / RSS / RSSHub / GitHub / HN / V2EX 平行运作）',
              style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
            ),
          ),
          ...sources.map((src) {
            final enabled = _settings.enabledSourceIds.contains(src.id);
            final health = _healthMap[src.id];
            final probing = _probingIds.contains(src.id);

            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _StatusDot(status: enabled ? (health?.status ?? SourceStatus.unverified) : SourceStatus.disabled),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            src.name,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                        ),
                        Switch(
                          value: enabled,
                          onChanged: (v) => _toggleSource(src.id, v),
                        ),
                      ],
                    ),
                    Text(
                      src.description,
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF4B5563)),
                    ),
                    if (health != null && health.lastErrorMessage != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${health.lastErrorCode?.displayLabel ?? "异常"}：${health.lastErrorMessage}',
                        style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C)),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          health?.lastSuccessAt != null
                              ? '最近成功：${health!.lastSuccessAt!.hour.toString().padLeft(2, "0")}:${health.lastSuccessAt!.minute.toString().padLeft(2, "0")}'
                              : '尚未体检验证',
                          style: const TextStyle(fontSize: 11.5, color: Color(0xFF9CA3AF)),
                        ),
                        const Spacer(),
                        OutlinedButton(
                          onPressed: probing ? null : () => _probeSource(src.id),
                          child: Text(probing ? '测试中...' : '连接测试'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),

          const SizedBox(height: 12),
          const Text(
            '内置 RSSHub 常用路由模板',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            '当前实例：${_settings.rssHubBaseUrl}（可在设置页改为自建域名）',
            style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
          ),
          const SizedBox(height: 8),
          ...RssHubTemplates.builtin.map((tpl) {
            final selected = _settings.enabledRssHubRoutes.contains(tpl.routeTemplate);
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(tpl.title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                subtitle: Text('${tpl.category} · ${tpl.routeTemplate}', style: const TextStyle(fontSize: 12)),
                trailing: tpl.requiresParam
                    ? const Icon(Icons.add_circle_outline, color: XiaolvshuTheme.brandGreen)
                    : Icon(
                        selected ? Icons.check_circle : Icons.radio_button_unchecked,
                        color: selected ? XiaolvshuTheme.brandGreen : const Color(0xFF9CA3AF),
                      ),
                onTap: () => _toggleRssHubTemplate(tpl),
              ),
            );
          }),

          const SizedBox(height: 12),
          Row(
            children: [
              const Text('已订阅自定义 RSS', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              const Spacer(),
              TextButton.icon(
                onPressed: _addCustomRss,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('新增链接'),
              ),
            ],
          ),
          ..._settings.customRssUrls.map(
            (u) => Card(
              margin: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                dense: true,
                title: Text(u, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () async {
                    final nextList = List<String>.from(_settings.customRssUrls)..remove(u);
                    final next = _settings.copyWith(customRssUrls: nextList);
                    await widget.container.database.saveSettings(next);
                    if (mounted) setState(() => _settings = next);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  final SourceStatus status;
  const _StatusDot({required this.status});

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      SourceStatus.ready => XiaolvshuTheme.brandGreen,
      SourceStatus.unverified => const Color(0xFF9CA3AF),
      SourceStatus.needsSetup => const Color(0xFFF59E0B),
      SourceStatus.cooldown => const Color(0xFF3B82F6),
      SourceStatus.broken => const Color(0xFFEF4444),
      SourceStatus.disabled => const Color(0xFFD1D5DB),
    };
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
