import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_container.dart';
import '../../core/models/app_settings.dart';
import '../../core/storage/secure_key_store.dart';
import '../theme/app_theme.dart';

/// 模型密钥、平行搜索源、前后台双态运行与「本地电脑服务端」配置页
class SettingsPage extends StatefulWidget {
  final AppContainer container;

  const SettingsPage({super.key, required this.container});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppSettings _settings = AppSettings.defaults();

  final _deepSeekKeyCtrl = TextEditingController();
  final _l1BaseCtrl = TextEditingController();
  final _l1ModelCtrl = TextEditingController();
  final _l1KeyCtrl = TextEditingController();
  final _l2BaseCtrl = TextEditingController();
  final _l2ModelCtrl = TextEditingController();
  final _l2KeyCtrl = TextEditingController();
  final _bochaKeyCtrl = TextEditingController();
  final _tavilyKeyCtrl = TextEditingController();
  final _exaKeyCtrl = TextEditingController();
  final _githubTokenCtrl = TextEditingController();
  final _rssHubBaseCtrl = TextEditingController();
  final _searxngBaseCtrl = TextEditingController();

  // 本地电脑服务端（宿主）与手机连接（客户端）
  final _desktopPortCtrl = TextEditingController(text: '8787');
  final _desktopIntervalCtrl = TextEditingController(text: '20');
  final _remoteUrlCtrl = TextEditingController();
  final _remoteTokenCtrl = TextEditingController();

  List<String> _desktopUrls = [];
  String _desktopToken = '';
  bool _saving = false;
  bool _testingRemote = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _deepSeekKeyCtrl.dispose();
    _l1BaseCtrl.dispose();
    _l1ModelCtrl.dispose();
    _l1KeyCtrl.dispose();
    _l2BaseCtrl.dispose();
    _l2ModelCtrl.dispose();
    _l2KeyCtrl.dispose();
    _bochaKeyCtrl.dispose();
    _tavilyKeyCtrl.dispose();
    _exaKeyCtrl.dispose();
    _githubTokenCtrl.dispose();
    _rssHubBaseCtrl.dispose();
    _searxngBaseCtrl.dispose();
    _desktopPortCtrl.dispose();
    _desktopIntervalCtrl.dispose();
    _remoteUrlCtrl.dispose();
    _remoteTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = await widget.container.database.loadSettings();
    final ks = widget.container.keyStore;

    _deepSeekKeyCtrl.text = (await ks.read(SecretKeyNames.deepSeekApiKey)) ?? '';
    _l1KeyCtrl.text = (await ks.read(SecretKeyNames.l1ApiKey)) ?? '';
    _l2KeyCtrl.text = (await ks.read(SecretKeyNames.l2ApiKey)) ?? '';
    _bochaKeyCtrl.text = (await ks.read(SecretKeyNames.bochaApiKey)) ?? '';
    _tavilyKeyCtrl.text = (await ks.read(SecretKeyNames.tavilyApiKey)) ?? '';
    _exaKeyCtrl.text = (await ks.read(SecretKeyNames.exaApiKey)) ?? '';
    _githubTokenCtrl.text = (await ks.read(SecretKeyNames.githubToken)) ?? '';
    _remoteTokenCtrl.text = (await ks.read(SecretKeyNames.remoteServerToken)) ?? '';

    _l1BaseCtrl.text = s.l1Model.baseUrl;
    _l1ModelCtrl.text = s.l1Model.model;
    _l2BaseCtrl.text = s.l2Model.baseUrl;
    _l2ModelCtrl.text = s.l2Model.model;
    _rssHubBaseCtrl.text = s.rssHubBaseUrl;
    _searxngBaseCtrl.text = s.searxngBaseUrl;
    _desktopPortCtrl.text = s.desktopServerPort.toString();
    _desktopIntervalCtrl.text = s.desktopServerAutoRefillMinutes.toString();
    _remoteUrlCtrl.text = s.remoteServerUrl;

    if (AppContainer.isDesktopHost) {
      _desktopToken = await widget.container.localCompanionServer.ensureAccessToken();
      if (widget.container.localCompanionServer.isRunning) {
        _desktopUrls = await widget.container.localCompanionServer.discoverReachableUrls();
      }
    }

    if (mounted) setState(() => _settings = s);
  }

  Future<void> _toggleDesktopServer(bool enable) async {
    final server = widget.container.localCompanionServer;
    final port = (int.tryParse(_desktopPortCtrl.text.trim()) ?? 8787).clamp(1024, 65535);
    final interval = (int.tryParse(_desktopIntervalCtrl.text.trim()) ?? 20).clamp(0, 360);

    try {
      List<String> urls = [];
      if (enable) {
        if (server.isRunning) await server.stop();
        urls = await server.start(port: port, autoRefillMinutes: interval);
        _desktopToken = server.accessToken;
      } else {
        await server.stop();
      }
      final updated = _settings.copyWith(
        desktopServerEnabled: enable,
        desktopServerPort: port,
        desktopServerAutoRefillMinutes: interval,
      );
      await widget.container.database.saveSettings(updated);
      if (!mounted) return;
      setState(() {
        _settings = updated;
        _desktopUrls = urls;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enable
                ? '本地电脑服务端已启动，监听端口 ${server.port}'
                : '本地电脑服务端已停止',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('操作本地电脑服务端失败：$e')),
      );
    }
  }

  Future<void> _regenerateDesktopToken() async {
    final server = widget.container.localCompanionServer;
    final newToken = await server.ensureAccessToken(regenerate: true);
    if (!mounted) return;
    setState(() => _desktopToken = newToken);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已重置电脑服务端访问令牌，请同步更新手机端 Token')),
    );
  }

  Future<void> _testAndSyncRemoteServer() async {
    if (_testingRemote) return;
    setState(() => _testingRemote = true);
    try {
      await widget.container.keyStore.write(
        SecretKeyNames.remoteServerToken,
        _remoteTokenCtrl.text,
      );
      final baseUrl = _remoteUrlCtrl.text.trim();
      final status = await widget.container.remoteServerClient.checkStatus(baseUrl);
      final synced = await widget.container.remoteServerClient.syncToLocalDatabase(
        baseUrl: baseUrl,
        localDb: widget.container.database,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '连接成功（协议 v${status.protocolVersion} · 电脑未读池 ${status.unreadStock} 条），'
            '已同步 ${synced.syncedItems} 条内容到本机！',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('连接测试失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _testingRemote = false);
    }
  }

  Future<void> _copyText(String label, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已复制$label')));
  }

  Future<void> _saveAll() async {
    setState(() => _saving = true);
    try {
      final ks = widget.container.keyStore;
      await ks.write(SecretKeyNames.deepSeekApiKey, _deepSeekKeyCtrl.text);
      await ks.write(SecretKeyNames.l1ApiKey, _l1KeyCtrl.text);
      await ks.write(SecretKeyNames.l2ApiKey, _l2KeyCtrl.text);
      await ks.write(SecretKeyNames.bochaApiKey, _bochaKeyCtrl.text);
      await ks.write(SecretKeyNames.tavilyApiKey, _tavilyKeyCtrl.text);
      await ks.write(SecretKeyNames.exaApiKey, _exaKeyCtrl.text);
      await ks.write(SecretKeyNames.githubToken, _githubTokenCtrl.text);
      await ks.write(SecretKeyNames.remoteServerToken, _remoteTokenCtrl.text);

      final desktopPort =
          (int.tryParse(_desktopPortCtrl.text.trim()) ?? _settings.desktopServerPort)
              .clamp(1024, 65535);
      final desktopInterval =
          (int.tryParse(_desktopIntervalCtrl.text.trim()) ??
                  _settings.desktopServerAutoRefillMinutes)
              .clamp(0, 360);

      final updated = _settings.copyWith(
        l1Model: _settings.l1Model.copyWith(
          baseUrl: _l1BaseCtrl.text.trim(),
          model: _l1ModelCtrl.text.trim(),
          isDeepSeek: _l1BaseCtrl.text.contains('deepseek.com'),
        ),
        l2Model: _settings.l2Model.copyWith(
          baseUrl: _l2BaseCtrl.text.trim(),
          model: _l2ModelCtrl.text.trim(),
          isDeepSeek: _l2BaseCtrl.text.contains('deepseek.com'),
        ),
        rssHubBaseUrl: _rssHubBaseCtrl.text.trim(),
        searxngBaseUrl: _searxngBaseCtrl.text.trim(),
        desktopServerPort: desktopPort,
        desktopServerAutoRefillMinutes: desktopInterval,
        remoteServerUrl: _remoteUrlCtrl.text.trim(),
      );
      await widget.container.database.saveSettings(updated);
      final bgStatus = await widget.container.backgroundScheduler.applySettings(updated);

      if (!mounted) return;
      setState(() => _settings = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('配置已加密保存。$bgStatus')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存配置失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isIos = !kIsWeb && Platform.isIOS;
    final isAndroid = !kIsWeb && Platform.isAndroid;
    final isDesktop = AppContainer.isDesktopHost;
    final serverRunning = widget.container.localCompanionServer.isRunning;

    return Scaffold(
      appBar: AppBar(
        title: const Text('模型与运行设置', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          FilledButton(
            onPressed: _saving ? null : _saveAll,
            child: Text(_saving ? '保存中...' : '保存'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          _SectionCard(
            title: 'DeepSeek 主密钥（单 Key 跑通搜 + 抓 + 筛 + 精读）',
            subtitle: '所有 API Key 均通过系统 Keychain / Android Keystore 加密存储，手机可 100% 独立运行，无需任何服务端。',
            children: [
              _SecretField(
                controller: _deepSeekKeyCtrl,
                label: 'DeepSeek API Key（sk-...）',
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用 DeepSeek Search & Fetch 平行检索源'),
                subtitle: const Text('调用 /v1/tools/search 检索全网，并用 /v1/tools/fetch 作正文提取兜底'),
                value: _settings.enableDeepSeekSearchSource,
                onChanged: (v) => setState(
                  () => _settings = _settings.copyWith(enableDeepSeekSearchSource: v),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('精读与追问时开启 DeepSeek 原生联网工具'),
                subtitle: const Text('声明 deepseek_web_search 与 deepseek_read_url，仅按 Token 计费'),
                value: _settings.enableDeepSeekWebTools,
                onChanged: (v) => setState(
                  () => _settings = _settings.copyWith(enableDeepSeekWebTools: v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          _SectionCard(
            title: '双模型漏斗配置（L1 批量粗筛 / L2 深度精读）',
            subtitle: '留空单独 Key 时自动复用上面的 DeepSeek 主密钥；也支持任意 OpenAI 兼容端点。',
            children: [
              _PlainField(controller: _l1BaseCtrl, label: 'L1 粗筛 Base URL'),
              const SizedBox(height: 8),
              _PlainField(controller: _l1ModelCtrl, label: 'L1 粗筛 Model（推荐 deepseek-chat）'),
              const SizedBox(height: 8),
              _SecretField(controller: _l1KeyCtrl, label: 'L1 独立 API Key（可选）'),
              const Divider(height: 22),
              _PlainField(controller: _l2BaseCtrl, label: 'L2 精读/助手 Base URL'),
              const SizedBox(height: 8),
              _PlainField(controller: _l2ModelCtrl, label: 'L2 精读 Model（deepseek-chat / reasoner）'),
              const SizedBox(height: 8),
              _SecretField(controller: _l2KeyCtrl, label: 'L2 独立 API Key（可选）'),
            ],
          ),
          const SizedBox(height: 12),

          _SectionCard(
            title: '前后台双态运行模式',
            subtitle: isIos
                ? 'iOS 受系统策略限制不支持无服务端 7×24 强常驻；默认用 BGTask + 切回前台秒级补齐，也可按需选配下方本地电脑服务端。'
                : '默认采用省电 WorkManager 周期调度；Android 可手动开启前台服务强后台模式持续巡检。',
            children: [
              RadioGroup<BackgroundMode>(
                groupValue: _settings.backgroundMode,
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _settings = _settings.copyWith(backgroundMode: v));
                  }
                },
                child: Column(
                  children: [
                    const RadioListTile<BackgroundMode>(
                      contentPadding: EdgeInsets.zero,
                      title: Text('标准后台模式（推荐 · 省电合规）'),
                      subtitle: Text('Android WorkManager / iOS BGTask 周期补货 + 未读池不足自动补货'),
                      value: BackgroundMode.standard,
                    ),
                    RadioListTile<BackgroundMode>(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Android 强后台模式（前台服务常驻通知）'),
                      subtitle: const Text('持续在后台按间隔巡检关注资讯，需在系统设置关闭电池优化'),
                      value: BackgroundMode.androidForegroundStrong,
                      enabled: !isIos,
                    ),
                  ],
                ),
              ),
              if (isAndroid)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final ok = await widget.container.backgroundScheduler
                          .requestIgnoreBatteryOptimization();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(ok ? '已加入电池优化白名单' : '请在系统设置中手动放行电池优化')),
                      );
                    },
                    icon: const Icon(Icons.battery_saver_rounded, size: 18),
                    label: const Text('申请关闭 Android 电池优化'),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text('未读池低于 ${_settings.lowStockThreshold} 条时自动静默补货'),
                  ),
                  Slider(
                    value: _settings.lowStockThreshold.toDouble(),
                    min: 5,
                    max: 40,
                    divisions: 7,
                    label: '${_settings.lowStockThreshold}',
                    onChanged: (v) => setState(
                      () => _settings = _settings.copyWith(lowStockThreshold: v.round()),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          _SectionCard(
            title: '其他平行检索源与 RSSHub 实例（全部可选）',
            subtitle: '填哪个即启用哪个，与 DeepSeek Search 及开放源完全平行。',
            children: [
              _SecretField(controller: _bochaKeyCtrl, label: '博查中文搜索 API Key'),
              const SizedBox(height: 8),
              _SecretField(controller: _tavilyKeyCtrl, label: 'Tavily API Key'),
              const SizedBox(height: 8),
              _SecretField(controller: _exaKeyCtrl, label: 'Exa API Key'),
              const SizedBox(height: 8),
              _SecretField(controller: _githubTokenCtrl, label: 'GitHub PAT（可选，提高接口限额）'),
              const SizedBox(height: 8),
              _PlainField(controller: _rssHubBaseCtrl, label: 'RSSHub 实例域名（公共或自建）'),
              const SizedBox(height: 8),
              _PlainField(controller: _searxngBaseCtrl, label: 'SearXNG 实例域名（可选）'),
            ],
          ),
          const SizedBox(height: 12),

          _SectionCard(
            title: '进阶可选 · 连接我的本地电脑服务端',
            subtitle:
                '默认关闭，不影响手机 100% 独立单机运行。仅当你想让自己的常开电脑代为 7×24 巡检并同步给手机时才需要开启。',
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用远程本地电脑服务端（可选）'),
                subtitle: const Text('关闭时手机完全端侧直连；开启后优先与你的电脑同步'),
                value: _settings.useRemoteDesktopServer,
                onChanged: (v) => setState(
                  () => _settings = _settings.copyWith(useRemoteDesktopServer: v),
                ),
              ),
              _PlainField(
                controller: _remoteUrlCtrl,
                label: '电脑服务端地址（如 http://192.168.1.8:8787）',
              ),
              const SizedBox(height: 8),
              _SecretField(
                controller: _remoteTokenCtrl,
                label: '电脑服务端访问令牌（Bearer Token）',
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _testingRemote ? null : _testAndSyncRemoteServer,
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: Text(_testingRemote ? '正在连接并同步...' : '测试连接并立即同步'),
                ),
              ),
            ],
          ),

          if (isDesktop) ...[
            const SizedBox(height: 12),
            _SectionCard(
              title: '进阶可选 · 把当前电脑作为效率书服务端',
              subtitle:
                  '默认关闭。开启后本台电脑将按设定间隔持续抓取与两级筛选资讯，供你的手机局域网或 Tailscale 按需连接。',
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    serverRunning
                        ? '本地电脑服务端运行中（端口 ${widget.container.localCompanionServer.port}）'
                        : '开启本地电脑服务端',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: serverRunning ? XiaolvshuTheme.deepGreen : null,
                    ),
                  ),
                  subtitle: const Text('所有接口均受 Bearer Token 鉴权保护，不会暴露本地 API Key'),
                  value: serverRunning,
                  onChanged: _toggleDesktopServer,
                ),
                Row(
                  children: [
                    Expanded(
                      child: _PlainField(
                        controller: _desktopPortCtrl,
                        label: '监听端口（默认 8787）',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _PlainField(
                        controller: _desktopIntervalCtrl,
                        label: '定时巡检间隔（分钟）',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_desktopToken.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFBBF7D0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Text(
                              '访问令牌（Token）',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                            const Spacer(),
                            TextButton(
                              onPressed: () => _copyText('访问令牌', _desktopToken),
                              child: const Text('复制'),
                            ),
                            TextButton(
                              onPressed: _regenerateDesktopToken,
                              child: const Text('重置'),
                            ),
                          ],
                        ),
                        SelectableText(
                          _desktopToken,
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                if (_desktopUrls.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text(
                    '手机端连接地址（点击复制，若连不上请放行系统防火墙端口）：',
                    style: TextStyle(fontSize: 12, color: Color(0xFF4B5563)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _desktopUrls
                        .map(
                          (u) => ActionChip(
                            avatar: const Icon(Icons.copy, size: 14),
                            label: Text(u),
                            onPressed: () => _copyText('连接地址', u),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Widget> children;

  const _SectionCard({
    required this.title,
    required this.subtitle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: XiaolvshuTheme.deepGreen,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280), height: 1.4),
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _PlainField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  const _PlainField({required this.controller, required this.label});

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
    );
  }
}

class _SecretField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  const _SecretField({required this.controller, required this.label});

  @override
  State<_SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<_SecretField> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      obscureText: _obscure,
      decoration: InputDecoration(
        labelText: labelText,
        isDense: true,
        border: const OutlineInputBorder(),
        suffixIcon: IconButton(
          icon: Icon(_obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
    );
  }

  String get labelText => widget.label;
}
