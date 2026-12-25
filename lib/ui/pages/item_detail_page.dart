import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_container.dart';
import '../../core/models/agent_models.dart';
import '../../core/models/feed_item.dart';
import '../theme/app_theme.dart';

/// 卡片详情页（按需正文提取 + L2 强模型精读 + 证据链接 + 卡片内联追问 + 反馈闭环）
class ItemDetailPage extends StatefulWidget {
  final AppContainer container;
  final FeedItem initialItem;

  const ItemDetailPage({
    super.key,
    required this.container,
    required this.initialItem,
  });

  @override
  State<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends State<ItemDetailPage> {
  late FeedItem _item;
  final TextEditingController _askController = TextEditingController();
  List<AgentMessage> _qaMessages = [];

  bool _loadingContent = false;
  bool _loadingAi = false;
  bool _sendingQuestion = false;
  String? _contentError;
  String? _aiError;

  String get _sessionKey => 'item:${_item.id}';

  @override
  void initState() {
    super.initState();
    _item = widget.initialItem;
    _initDetail();
  }

  @override
  void dispose() {
    _askController.dispose();
    super.dispose();
  }

  Future<void> _initDetail() async {
    final history = await widget.container.database.loadSessionMessages(_sessionKey);
    if (mounted) setState(() => _qaMessages = history);

    if (_item.fullContent == null || _item.fullContent!.trim().length < 160) {
      await _fetchFullContent();
    } else {
      await widget.container.database.markRead(_item.id);
      if (mounted) setState(() => _item = _item.copyWith(isRead: true));
    }
  }

  Future<void> _fetchFullContent() async {
    setState(() {
      _loadingContent = true;
      _contentError = null;
    });
    try {
      final updated = await widget.container.feedCoordinator.loadItemFullContent(_item);
      if (!mounted) return;
      setState(() => _item = updated);
    } catch (e) {
      if (!mounted) return;
      setState(() => _contentError = e.toString());
    } finally {
      if (mounted) setState(() => _loadingContent = false);
    }
  }

  Future<void> _runDeepAnalysis() async {
    setState(() {
      _loadingAi = true;
      _aiError = null;
    });
    try {
      final updated = await widget.container.feedCoordinator.runItemDeepAnalysis(_item);
      if (!mounted) return;
      setState(() => _item = updated);
    } catch (e) {
      if (!mounted) return;
      setState(() => _aiError = e.toString());
    } finally {
      if (mounted) setState(() => _loadingAi = false);
    }
  }

  Future<void> _askAboutItem() async {
    final q = _askController.text.trim();
    if (q.isEmpty || _sendingQuestion) return;
    _askController.clear();

    setState(() => _sendingQuestion = true);
    try {
      await widget.container.turnOrchestrator.handleUserTurn(
        sessionKey: _sessionKey,
        userInput: q,
        contextItem: _item,
      );
      final updatedHistory = await widget.container.database.loadSessionMessages(_sessionKey);
      if (!mounted) return;
      setState(() => _qaMessages = updatedHistory);
    } finally {
      if (mounted) setState(() => _sendingQuestion = false);
    }
  }

  Future<void> _openExternal(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法打开链接：$rawUrl')),
      );
    }
  }

  Future<void> _applyFeedback(int value) async {
    await widget.container.feedCoordinator.applyItemFeedback(item: _item, feedback: value);
    if (!mounted) return;
    setState(() => _item = _item.copyWith(feedback: value));
    if (value < 0) {
      Navigator.of(context).pop(_item);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已标记「多看这类」，画像权重已提升')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_item);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_item.sourceName, style: const TextStyle(fontSize: 15)),
          actions: [
            IconButton(
              tooltip: '收藏',
              icon: Icon(_item.isBookmarked ? Icons.bookmark : Icons.bookmark_border),
              onPressed: () async {
                final next = !_item.isBookmarked;
                await widget.container.database.toggleBookmark(_item.id, next);
                if (mounted) setState(() => _item = _item.copyWith(isBookmarked: next));
              },
            ),
            IconButton(
              tooltip: '在浏览器打开原文',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: () => _openExternal(_item.url),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    _item.title,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, height: 1.35),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Chip(label: Text('AI 评分 ${_item.score.toStringAsFixed(1)}')),
                      ..._item.tags.map((t) => Chip(label: Text('#$t'))),
                    ],
                  ),
                  if (_item.scoreReason.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '入选理由：${_item.scoreReason}',
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF4B5563)),
                    ),
                  ],
                  const SizedBox(height: 14),

                  // L2 深度精读卡片
                  Card(
                    color: const Color(0xFFF0FDF4),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.auto_awesome, size: 18, color: XiaolvshuTheme.deepGreen),
                              const SizedBox(width: 6),
                              const Text(
                                'L2 深度精读',
                                style: TextStyle(fontWeight: FontWeight.w700, color: XiaolvshuTheme.deepGreen),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: _loadingAi ? null : _runDeepAnalysis,
                                child: Text(_item.aiDeepAnalysis == null ? '立即生成精读' : '重新生成'),
                              ),
                            ],
                          ),
                          if (_loadingAi)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: LinearProgressIndicator(),
                            )
                          else if (_aiError != null)
                            Text(_aiError!, style: const TextStyle(color: Colors.red, fontSize: 12.5))
                          else if (_item.aiDeepAnalysis != null)
                            SelectableText(
                              _item.aiDeepAnalysis!,
                              style: const TextStyle(fontSize: 14, height: 1.6),
                            )
                          else
                            Text(
                              _item.summary,
                              style: const TextStyle(fontSize: 13.5, height: 1.55),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 反馈闭环按钮
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _applyFeedback(1),
                          icon: const Icon(Icons.thumb_up_outlined, size: 16),
                          label: const Text('多看这类'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _applyFeedback(-1),
                          icon: const Icon(Icons.thumb_down_outlined, size: 16),
                          label: const Text('不感兴趣'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // 正文内容（端侧 Readability + DeepSeek Fetch 回退）
                  Row(
                    children: [
                      const Text('原文正文', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      if (_loadingContent)
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        TextButton(
                          onPressed: _fetchFullContent,
                          child: const Text('重新提取正文'),
                        ),
                    ],
                  ),
                  if (_contentError != null)
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        _contentError!,
                        style: const TextStyle(fontSize: 12.5, color: Color(0xFFB91C1C)),
                      ),
                    ),
                  SelectableText(
                    (_item.fullContent != null && _item.fullContent!.trim().isNotEmpty)
                        ? _item.fullContent!
                        : _item.summary,
                    style: const TextStyle(fontSize: 14.5, height: 1.72, color: Color(0xFF1F2937)),
                  ),

                  // 合并后的多来源证据链接
                  if (_item.evidenceUrls.length > 1) ...[
                    const SizedBox(height: 18),
                    const Text('同事件多源证据', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    ..._item.evidenceUrls.map(
                      (u) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.link, size: 18),
                        title: Text(u, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () => _openExternal(u),
                      ),
                    ),
                  ],

                  // 卡片内联追问对话记录
                  if (_qaMessages.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    const Text('围绕本文的追问', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    ..._qaMessages.map(
                      (m) => Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: m.role == 'user' ? XiaolvshuTheme.softGreen : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE5E7EB)),
                        ),
                        child: SelectableText(
                          '${m.role == "user" ? "你" : "效率书"}：${m.content}',
                          style: const TextStyle(fontSize: 13.5, height: 1.5),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // 底部追问输入框
            SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _askController,
                        decoration: const InputDecoration(
                          hintText: '对这篇文章追问，或说“以后多推这类”...',
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(20)),
                          ),
                        ),
                        onSubmitted: (_) => _askAboutItem(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: _sendingQuestion ? null : _askAboutItem,
                      icon: _sendingQuestion
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.send_rounded, size: 18),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
