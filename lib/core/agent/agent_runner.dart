import 'dart:convert';

import '../ai/llm_client.dart';
import '../models/agent_models.dart';
import '../models/app_settings.dart';

/// 单个 Agent 工具定义（JSON Schema + 执行回调）
class AgentToolSpec {
  final String name;
  final String description;
  final Map<String, dynamic> parametersSchema;
  final Future<String> Function(Map<String, dynamic> args) execute;

  const AgentToolSpec({
    required this.name,
    required this.description,
    required this.parametersSchema,
    required this.execute,
  });

  Map<String, dynamic> toOpenAiTool() => {
        'type': 'function',
        'function': {
          'name': name,
          'description': description,
          'parameters': parametersSchema,
        },
      };
}

/// 面向模型的工具循环器（借鉴 nanobot AgentRunner，与会话/UI 彻底解耦）
class AgentRunner {
  static const int maxIterations = 5;
  static const int maxToolOutputChars = 3500;
  static const int maxTranscriptChars = 24000;

  final LlmClient llmClient;

  AgentRunner({required this.llmClient});

  Future<AgentTurnResult> run({
    required ModelEndpointConfig endpoint,
    required String apiKey,
    required String systemPrompt,
    required List<Map<String, dynamic>> initialMessages,
    required List<AgentToolSpec> tools,
    bool enableDeepSeekWebTools = false,
  }) async {
    final toolMap = {for (final t in tools) t.name: t};
    final openAiTools = tools.map((t) => t.toOpenAiTool()).toList();
    final transcript = <Map<String, dynamic>>[
      {'role': 'system', 'content': systemPrompt},
      ...initialMessages,
    ];

    final executedToolNames = <String>[];
    var profileUpdated = false;

    for (var step = 0; step < maxIterations; step++) {
      final prepared = _governContextBudget(transcript);

      final response = await llmClient.chat(
        endpoint: endpoint,
        apiKey: apiKey,
        messages: prepared,
        functionTools: openAiTools,
        enableDeepSeekWebTools: enableDeepSeekWebTools,
        temperature: 0.35,
      );

      if (!response.hasToolCalls) {
        final reply = response.content.isNotEmpty
            ? response.content
            : '已完成处理，但模型未返回额外文字说明。';
        return AgentTurnResult(
          replyText: reply,
          profileUpdated: profileUpdated,
          executedTools: executedToolNames,
          stopReason: 'completed',
        );
      }

      // 记录模型发起的 tool_calls
      transcript.add({
        'role': 'assistant',
        'content': response.content,
        'tool_calls': response.toolCalls
            .map(
              (c) => {
                'id': c.id,
                'type': 'function',
                'function': {
                  'name': c.name,
                  'arguments': jsonEncode(c.arguments),
                },
              },
            )
            .toList(),
      });

      // 按顺序执行工具并归一化截断输出，防止撑爆上下文
      for (final call in response.toolCalls) {
        executedToolNames.add(call.name);
        if (call.name == 'update_user_interests') {
          profileUpdated = true;
        }

        final spec = toolMap[call.name];
        String output;
        if (spec == null) {
          output = jsonEncode({'ok': false, 'error': '未知工具：${call.name}'});
        } else {
          try {
            final rawOut = await spec.execute(call.arguments);
            output = _normalizeToolOutput(rawOut);
          } catch (e) {
            output = jsonEncode({'ok': false, 'error': '工具执行失败：$e'});
          }
        }

        transcript.add({
          'role': 'tool',
          'tool_call_id': call.id,
          'content': output,
        });
      }
    }

    return AgentTurnResult(
      replyText: '工具调用已达本回合上限（$maxIterations 轮），已完成前面步骤。你可以继续追问下一步。',
      profileUpdated: profileUpdated,
      executedTools: executedToolNames,
      stopReason: 'max_iterations',
    );
  }

  /// 上下文预算治理：保留系统提示与最新尾段，避免长对话超窗
  List<Map<String, dynamic>> _governContextBudget(List<Map<String, dynamic>> messages) {
    if (messages.length <= 4) return messages;
    var total = messages.fold<int>(0, (s, m) => s + m.toString().length);
    if (total <= maxTranscriptChars) return messages;

    final systemMsg = messages.first;
    final tail = <Map<String, dynamic>>[];
    var acc = systemMsg.toString().length;

    for (var i = messages.length - 1; i >= 1; i--) {
      final len = messages[i].toString().length;
      if (acc + len > maxTranscriptChars && tail.isNotEmpty) break;
      tail.insert(0, messages[i]);
      acc += len;
    }
    return [systemMsg, ...tail];
  }

  String _normalizeToolOutput(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '{"ok": true, "message": "操作已完成"}';
    if (trimmed.length <= maxToolOutputChars) return trimmed;
    return '${trimmed.substring(0, maxToolOutputChars)}\n...(输出已按上下文预算截断)';
  }
}
