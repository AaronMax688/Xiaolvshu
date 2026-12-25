import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/agent_models.dart';
import '../models/app_settings.dart';

/// LLM 调用异常（带用户可读的中文报错原因与修复建议）
class LlmException implements Exception {
  final String message;
  final String hint;
  final int? statusCode;

  const LlmException({
    required this.message,
    required this.hint,
    this.statusCode,
  });

  @override
  String toString() => '$message（$hint）';
}

/// 统一模型响应
class LlmResponse {
  final String content;
  final List<AgentToolCall> toolCalls;
  final int promptTokens;
  final int completionTokens;

  const LlmResponse({
    required this.content,
    this.toolCalls = const [],
    this.promptTokens = 0,
    this.completionTokens = 0,
  });

  bool get hasToolCalls => toolCalls.isNotEmpty;
}

/// 统一 LLM 客户端（支持 DeepSeek 官方协议及任意 OpenAI 兼容协议）
class LlmClient {
  final Dio dio;

  LlmClient({required this.dio});

  Future<LlmResponse> chat({
    required ModelEndpointConfig endpoint,
    required String apiKey,
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>>? functionTools,
    bool enableDeepSeekWebTools = false,
    bool jsonMode = false,
    double temperature = 0.2,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw const LlmException(
        message: '未配置大模型 API Key',
        hint: '请在「设置」页填写 DeepSeek 或 OpenAI 兼容 API Key',
      );
    }

    final base = endpoint.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final url = base.endsWith('/v1') ? '$base/chat/completions' : '$base/v1/chat/completions';

    final toolsPayload = <Map<String, dynamic>>[];
    if (functionTools != null && functionTools.isNotEmpty) {
      toolsPayload.addAll(functionTools);
    }
    if (enableDeepSeekWebTools && endpoint.isDeepSeek) {
      toolsPayload.addAll(const [
        {'type': 'deepseek_web_search', 'name': 'deepseek_web_search'},
        {'type': 'deepseek_read_url', 'name': 'deepseek_read_url'},
      ]);
    }

    final body = <String, dynamic>{
      'model': endpoint.model.trim(),
      'messages': messages,
      'temperature': temperature,
    };
    if (toolsPayload.isNotEmpty) {
      body['tools'] = toolsPayload;
    }
    if (jsonMode && toolsPayload.isEmpty) {
      body['response_format'] = {'type': 'json_object'};
    }

    try {
      final response = await dio.post<dynamic>(
        url,
        data: body,
        options: Options(
          headers: {
            'Authorization': 'Bearer $cleanKey',
            'Content-Type': 'application/json',
          },
          receiveTimeout: timeout,
          sendTimeout: const Duration(seconds: 20),
        ),
      );
      return _parseResponse(response.data);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401) {
        throw const LlmException(
          message: 'API Key 无效或未通过鉴权 (401)',
          hint: '请核对「设置」中的 API Key 与接口地址是否匹配',
          statusCode: 401,
        );
      }
      if (code == 402) {
        throw const LlmException(
          message: 'API 账户余额不足 (402)',
          hint: '请前往模型服务商控制台充值或切换其他模型 Key',
          statusCode: 402,
        );
      }
      if (code == 429) {
        throw const LlmException(
          message: '模型调用触发限流 (429)',
          hint: '请稍后重试或调小 L1 并发与批大小',
          statusCode: 429,
        );
      }
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        throw const LlmException(
          message: '大模型响应超时',
          hint: '请检查手机网络或切换更快的模型端点',
        );
      }
      throw LlmException(
        message: '大模型请求失败${code != null ? " ($code)" : ""}：${e.message ?? "网络异常"}',
        hint: '请检查网络连接、Base URL 与模型名称是否正确',
        statusCode: code,
      );
    }
  }

  LlmResponse _parseResponse(dynamic raw) {
    if (raw is! Map) {
      throw const LlmException(
        message: '大模型返回了非 JSON 对象结构',
        hint: '请确认配置的 Base URL 是标准 OpenAI / DeepSeek 兼容接口',
      );
    }
    final choices = raw['choices'];
    if (choices is! List || choices.isEmpty) {
      throw const LlmException(
        message: '大模型返回结果为空（缺少 choices）',
        hint: '请检查模型名称是否有效',
      );
    }
    final first = choices.first as Map;
    final msg = (first['message'] as Map?) ?? const {};
    final content = (msg['content'] ?? '').toString().trim();

    final toolCalls = <AgentToolCall>[];
    final rawCalls = msg['tool_calls'];
    if (rawCalls is List) {
      for (final call in rawCalls) {
        if (call is! Map) continue;
        final fn = call['function'];
        if (fn is! Map) continue;
        final name = (fn['name'] ?? '').toString();
        final argStr = (fn['arguments'] ?? '{}').toString();
        Map<String, dynamic> args = {};
        try {
          final decoded = jsonDecode(argStr);
          if (decoded is Map) {
            args = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
        toolCalls.add(
          AgentToolCall(
            id: (call['id'] ?? 'call_${toolCalls.length}').toString(),
            name: name,
            arguments: args,
          ),
        );
      }
    }

    final usage = raw['usage'] is Map ? raw['usage'] as Map : const {};
    return LlmResponse(
      content: content,
      toolCalls: toolCalls,
      promptTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
      completionTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
    );
  }

  /// 健壮的 JSON 对象提取（兼容 ```json 代码块和前后说明文字）
  static Map<String, dynamic>? tryExtractJsonObject(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}

    final fenceMatch = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false).firstMatch(trimmed);
    if (fenceMatch != null) {
      try {
        final decoded = jsonDecode(fenceMatch.group(1)!.trim());
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }

    final start = trimmed.indexOf('{');
    final end = trimmed.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final decoded = jsonDecode(trimmed.substring(start, end + 1));
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }
}
