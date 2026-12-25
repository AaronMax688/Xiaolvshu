import 'package:material_ui/material_ui.dart';

import '../../core/agent/turn_orchestrator.dart';
import '../../core/app_container.dart';
import '../../core/models/agent_models.dart';
import '../../core/models/interest_profile.dart';
import '../theme/app_theme.dart';

/// 策展助手页：用自然语言管理关注点、屏蔽词与权重，支持调用本地检索与联网检索工具
class AgentChatPage extends StatefulWidget {
  final AppContainer container;
  final VoidCallback? onProfileUpdated;

  const AgentChatPage({
    super.key,
    required this.container,
    this.onProfileUpdated,
  });

  @override
  State<AgentChatPage> createState() => _AgentChatPageState();
}

class _AgentChatPageState extends State<AgentChatPage> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<AgentMessage> _messages = [];
  InterestProfile _profile = InterestProfile.defaultProfile();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final p = await widget.container.database.loadInterestProfile();
    final msgs = await widget.container.database.loadSessionMessages(
      TurnOrchestrator.curatorSessionKey,
    );
    if (!mounted) return;
    setState(() {
      _profile = p;
      _messages = msgs;
    });
  }

  Future<void> _send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _sending) return;
    _inputController.clear();

    setState(() => _sending = true);
    try {
      final settings = await widget.container.database.loadSettings();
      bool profileUpdated = false;

      if (settings.useRemoteDesktopServer && settings.remoteServerUrl.trim().isNotEmpty) {
        final now = DateTime.now();
        await widget.container.database.appendAgentMessage(
          AgentMessage(
            id: 'u_${now.microsecondsSinceEpoch}',
            sessionKey: TurnOrchestrator.curatorSessionKey,
            role: 'user',
            content: trimmed,
            createdAt: now,
          ),
        );
        try {
          final remoteRes = await widget.container.remoteServerClient.sendRemoteAgentChat(
            baseUrl: settings.remoteServerUrl.trim(),
            sessionKey: TurnOrchestrator.curatorSessionKey,
            message: trimmed,
          );
          profileUpdated = remoteRes.profileUpdated;
          await widget.container.database.appendAgentMessage(
            AgentMessage(
              id: 'a_${DateTime.now().microsecondsSinceEpoch}',
              sessionKey: TurnOrchestrator.curatorSessionKey,
              role: 'assistant',
              content: remoteRes.replyText,
              createdAt: DateTime.now(),
            ),
          );
          if (profileUpdated) {
            final latest = await widget.container.remoteServerClient
                .fetchInterestProfile(settings.remoteServerUrl.trim());
            await widget.container.database.saveInterestProfile(latest);
          }
        } catch (e) {
          await widget.container.database.appendAgentMessage(
            AgentMessage(
              id: 'a_${DateTime.now().microsecondsSinceEpoch}',
              sessionKey: TurnOrchestrator.curatorSessionKey,
              role: 'assistant',
              content: '通过本地电脑服务端执行对话失败：$e',
              createdAt: DateTime.now(),
            ),
          );
        }
      } else {
        final result = await widget.container.turnOrchestrator.handleUserTurn(
          sessionKey: TurnOrchestrator.curatorSessionKey,
          userInput: trimmed,
        );
        profileUpdated = result.profileUpdated;
      }

      await _loadData();
      if (profileUpdated) {
        widget.onProfileUpdated?.call();
      }
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _editInterestsManually() async {
    final rawCtrl = TextEditingController(text: _profile.rawInterestsText);
    final negCtrl = TextEditingController(text: _profile.negativeKeywords.join(', '));
    final boostCtrl = TextEditingController(text: _profile.boostedKeywords.join(', '));

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('直接编辑关注点画像'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: rawCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: '核心关注方向（自然语言）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: boostCtrl,
                decoration: const InputDecoration(
                  labelText: '正向强化词（逗号分隔）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: negCtrl,
                decoration: const InputDecoration(
                  labelText: '负向屏蔽词（逗号分隔）',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );

    if (saved == true) {
      List<String> splitCsv(String s) => s
          .split(RegExp(r'[,，、]+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final updated = _profile.copyWith(
        rawInterestsText: rawCtrl.text.trim(),
        boostedKeywords: splitCsv(boostCtrl.text),
        negativeKeywords: splitCsv(negCtrl.text),
      );
      await widget.container.database.saveInterestProfile(updated);
      await _loadData();
      widget.onProfileUpdated?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('策展助手 · Agent', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          TextButton.icon(
            onPressed: _editInterestsManually,
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: const Text('手动编辑画像'),
          ),
        ],
      ),
      body: Column(
        children: [
          // 当前关注点画像速览卡
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '当前 USER_INTERESTS',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: XiaolvshuTheme.deepGreen,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _profile.rawInterestsText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
                if (_profile.negativeKeywords.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '已屏蔽：${_profile.negativeKeywords.join(" · ")}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF6B7280)),
                  ),
                ],
              ],
            ),
          ),

          Expanded(
            child: _messages.isEmpty
                ? _buildQuickStarter()
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    itemCount: _messages.length,
                    itemBuilder: (_, idx) {
                      final m = _messages[idx];
                      final isUser = m.role == 'user';
                      return Align(
                        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 320),
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isUser ? XiaolvshuTheme.brandGreen : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: isUser ? null : Border.all(color: const Color(0xFFE5E7EB)),
                          ),
                          child: SelectableText(
                            m.content,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.5,
                              color: isUser ? Colors.white : const Color(0xFF111827),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),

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
                      controller: _inputController,
                      decoration: const InputDecoration(
                        hintText: '例：最近多盯端侧 AI 芯片，少推融资八卦...',
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(20)),
                        ),
                      ),
                      onSubmitted: _send,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : () => _send(_inputController.text),
                    icon: _sending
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
    );
  }

  Widget _buildQuickStarter() {
    const prompts = [
      '最近帮我紧盯端侧 AI 与开源 Agent，少推融资八卦',
      '帮我搜一下本地库里关于开源模型的文章',
      '帮我立刻拉取一轮最新关注资讯',
    ];
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          '我是你隐身在瀑布流背后的信息策展助手。直接告诉我你的阅读偏好变化，我会自动更新筛选规则并执行工具：',
          style: TextStyle(fontSize: 13.5, color: Color(0xFF4B5563), height: 1.6),
        ),
        const SizedBox(height: 14),
        ...prompts.map(
          (p) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ActionChip(
              avatar: const Icon(Icons.auto_awesome, size: 16),
              label: Text(p),
              onPressed: () => _send(p),
            ),
          ),
        ),
      ],
    );
  }
}
