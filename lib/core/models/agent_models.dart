/// Agent 对话消息（支持用户、助手、系统与工具调用回填）
class AgentMessage {
  final String id;
  final String sessionKey;
  final String role; // 'system' | 'user' | 'assistant' | 'tool'
  final String content;
  final String? toolCallId;
  final String? toolName;
  final DateTime createdAt;

  const AgentMessage({
    required this.id,
    required this.sessionKey,
    required this.role,
    required this.content,
    this.toolCallId,
    this.toolName,
    required this.createdAt,
  });

  Map<String, dynamic> toOpenAiMessage() {
    final map = <String, dynamic>{
      'role': role,
      'content': content,
    };
    if (toolCallId != null) {
      map['tool_call_id'] = toolCallId;
    }
    return map;
  }
}

/// 摘要检查点（借鉴 nanobot H/δ 压缩思想：超预算时只压缩已接收前缀）
class SummaryCheckpoint {
  final String sessionKey;
  final String summaryText;
  final int coveredMessageCount;
  final DateTime updatedAt;

  const SummaryCheckpoint({
    required this.sessionKey,
    required this.summaryText,
    required this.coveredMessageCount,
    required this.updatedAt,
  });
}

/// 工具调用结构
class AgentToolCall {
  final String id;
  final String name;
  final Map<String, dynamic> arguments;

  const AgentToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });
}

/// 一次 Agent 回合执行结果
class AgentTurnResult {
  final String replyText;
  final bool profileUpdated;
  final List<String> executedTools;
  final String stopReason; // 'completed' | 'max_iterations' | 'error'
  final String? errorMessage;

  const AgentTurnResult({
    required this.replyText,
    this.profileUpdated = false,
    this.executedTools = const [],
    this.stopReason = 'completed',
    this.errorMessage,
  });
}
