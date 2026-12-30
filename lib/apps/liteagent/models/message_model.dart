// Message data model
import 'package:get/get.dart';

/// Message role type
class MessageRole {
  static const String user = 'user';
  static const String assistant = 'assistant';
  static const String llm = 'llm';
  static const String tool = 'tool';
  static const String agent = 'agent';
  static const String subagent = 'subagent';
}

/// Message type
class MessageType {
  static const String text = 'text';
  static const String contentList = 'contentList';
  static const String functionCall = 'functionCall';
  static const String toolCalls = 'toolCalls';
  static const String toolReturn = 'toolReturn';
  static const String reflection = 'reflection';
  static const String taskStatus = 'taskStatus';
}

/// Task status type
class TaskStatusType {
  static const String start = 'start';
  static const String done = 'done';
  static const String stop = 'stop';
  static const String exception = 'exception';
  // Sub-Agent related
  static const String subAgentsStart = 'subAgentsStart';
  static const String subAgentsDone = 'subAgentsDone';
  // Tool related
  static const String toolsStart = 'toolsStart';
  static const String toolsDone = 'toolsDone';
}

/// Message target type
class MessageTarget {
  static const String user = 'user';
  static const String agent = 'agent';
  static const String subAgent = 'subAgent';
  static const String tool = 'tool';
  static const String assistant = 'assistant';
  static const String client = 'client';
}

/// Content item
class ContentItem {
  final String type;
  final String message;

  ContentItem({
    required this.type,
    required this.message,
  });

  factory ContentItem.fromJson(Map<String, dynamic> json) {
    return ContentItem(
      type: json['type'] as String? ?? 'text',
      message: json['message'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'type': type,
        'message': message,
      };
}

/// Token usage statistics
class TokenUsage {
  final int promptTokens;
  final int completionTokens;
  final int totalTokens;

  TokenUsage({
    required this.promptTokens,
    required this.completionTokens,
    required this.totalTokens,
  });

  factory TokenUsage.fromJson(Map<String, dynamic> json) {
    return TokenUsage(
      promptTokens: json['promptTokens'] as int? ?? 0,
      completionTokens: json['completionTokens'] as int? ?? 0,
      totalTokens: json['totalTokens'] as int? ?? 0,
    );
  }
}

/// Completion information
class CompletionsInfo {
  final TokenUsage usage;
  final String id;
  final String model;

  CompletionsInfo({
    required this.usage,
    required this.id,
    required this.model,
  });

  factory CompletionsInfo.fromJson(Map<String, dynamic> json) {
    return CompletionsInfo(
      usage: TokenUsage.fromJson(json['usage'] as Map<String, dynamic>? ?? {}),
      id: json['id'] as String? ?? '',
      model: json['model'] as String? ?? '',
    );
  }
}

/// Agent message
class AgentMessage {
  final String sessionId;
  final String? agentId;
  final String? parentTaskId;
  final String taskId;
  final String role;
  final String to;
  final String type;
  final dynamic content;
  final String? reasoningContent;
  final CompletionsInfo? completions;
  final DateTime createTime;

  // UI state
  bool isStreaming;

  AgentMessage({
    required this.sessionId,
    this.agentId,
    this.parentTaskId,
    required this.taskId,
    required this.role,
    required this.to,
    required this.type,
    required this.content,
    this.reasoningContent,
    this.completions,
    required this.createTime,
    this.isStreaming = false,
  });

  factory AgentMessage.fromJson(Map<String, dynamic> json) {
    return AgentMessage(
      sessionId: json['sessionId'] as String? ?? '',
      agentId: json['agentId'] as String?,
      parentTaskId: json['parentTaskId'] as String?,
      taskId: json['taskId'] as String? ?? '',
      role: json['role'] as String? ?? '',
      to: json['to'] as String? ?? '',
      type: json['type'] as String? ?? '',
      content: json['content'],
      reasoningContent: json['reasoningContent'] as String?,
      completions: json['completions'] != null
          ? CompletionsInfo.fromJson(json['completions'] as Map<String, dynamic>)
          : null,
      createTime: json['createTime'] != null
          ? DateTime.parse(json['createTime'] as String)
          : DateTime.now(),
    );
  }

  /// Get the text content
  String get textContent {
    if (content == null) return '';

    if (content is String) {
      return content as String;
    }

    if (content is List) {
      // content_list type
      final list = content as List;
      final textParts = <String>[];
      for (final item in list) {
        if (item is Map<String, dynamic>) {
          final type = item['type'] as String?;
          if (type == 'text') {
            textParts.add(item['message'] as String? ?? '');
          }
        }
      }
      return textParts.join('\n');
    }

    if (content is Map) {
      // Complex types such as task_status
      final map = content as Map<String, dynamic>;
      if (map.containsKey('status')) {
        return '[${  'taskStatus'.trParams({'status': '${map['status']}'})}]';
      }
      return content.toString();
    }

    return content.toString();
  }

  /// Whether it is a user message
  bool get isUserMessage => role == MessageRole.user;

  /// Whether it is an assistant message
  bool get isAssistantMessage =>
      role == MessageRole.assistant || role == MessageRole.llm || role == MessageRole.agent;

  /// Whether it is a text message
  bool get isTextMessage => type == MessageType.text || type == MessageType.contentList;

  /// Whether it is a task status message
  bool get isTaskStatusMessage => type == MessageType.taskStatus;

  /// Whether it should be displayed
  bool get shouldDisplay {
    // Filter out task status messages, tool calls, etc.
    if (isTaskStatusMessage) return false;
    if (type == MessageType.functionCall) return false;
    if (type == MessageType.toolCalls) return false;
    if (type == MessageType.toolReturn) return false;

    // Filter out sub-task messages (those with a parentTaskId are internal messages of sub-Agents)
    if (parentTaskId != null) return false;

    // User message: role=user, to=agent
    if (isUserMessage && to == MessageTarget.agent) return true;

    // Assistant message: role=agent, to=user (the final reply to the user)
    if (isAssistantMessage && to == MessageTarget.user) return true;

    return false;
  }
}

/// Agent message chunk (streaming)
class AgentMessageChunk {
  final String sessionId;
  final String? agentId;
  final String? parentTaskId;
  final String taskId;
  final String role;
  final String to;
  final String type;
  final dynamic part;
  final DateTime createTime;

  AgentMessageChunk({
    required this.sessionId,
    this.agentId,
    this.parentTaskId,
    required this.taskId,
    required this.role,
    required this.to,
    required this.type,
    required this.part,
    required this.createTime,
  });

  factory AgentMessageChunk.fromJson(Map<String, dynamic> json) {
    return AgentMessageChunk(
      sessionId: json['sessionId'] as String? ?? '',
      agentId: json['agentId'] as String?,
      parentTaskId: json['parentTaskId'] as String?,
      taskId: json['taskId'] as String? ?? '',
      role: json['role'] as String? ?? '',
      to: json['to'] as String? ?? '',
      type: json['type'] as String? ?? '',
      part: json['part'],
      createTime: json['createTime'] != null
          ? DateTime.parse(json['createTime'] as String)
          : DateTime.now(),
    );
  }

  /// Get the text part
  String get textPart {
    if (part == null) return '';
    if (part is String) return part as String;
    return '';
  }
}

/// User task (send a message)
class UserTask {
  final List<ContentItem> content;
  final bool? isChunk;

  UserTask({
    required this.content,
    this.isChunk,
  });

  Map<String, dynamic> toJson() => {
        'content': content.map((c) => c.toJson()).toList(),
        if (isChunk != null) 'isChunk': isChunk,
      };

  /// Create a text message
  factory UserTask.text(String message, {bool stream = true}) {
    return UserTask(
      content: [ContentItem(type: 'text', message: message)],
      isChunk: stream,
    );
  }

  /// Create an image-and-text message
  factory UserTask.withImage(String text, String imageUrl, {bool stream = true}) {
    return UserTask(
      content: [
        ContentItem(type: 'text', message: text),
        ContentItem(type: 'image_url', message: imageUrl),
      ],
      isChunk: stream,
    );
  }
}

/// Chat display message (simplified, used for UI display)
class ChatDisplayMessage {
  final String id;
  final String role;
  String content;
  final DateTime timestamp;
  bool isStreaming;
  String? reasoningContent;

  /// Associated task ID (used to associate the call chain)
  String? taskId;

  ChatDisplayMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.timestamp,
    this.isStreaming = false,
    this.reasoningContent,
    this.taskId,
  });

  /// Create from AgentMessage
  factory ChatDisplayMessage.fromAgentMessage(AgentMessage message) {
    return ChatDisplayMessage(
      id: message.taskId,
      role: message.isUserMessage ? 'user' : 'assistant',
      content: message.textContent,
      timestamp: message.createTime,
      isStreaming: message.isStreaming,
      reasoningContent: message.reasoningContent,
      taskId: message.taskId,
    );
  }

  /// Create a user message
  factory ChatDisplayMessage.user(String content) {
    return ChatDisplayMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      role: 'user',
      content: content,
      timestamp: DateTime.now(),
    );
  }

  /// Create an assistant message placeholder
  factory ChatDisplayMessage.assistantPlaceholder() {
    return ChatDisplayMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      role: 'assistant',
      content: '',
      timestamp: DateTime.now(),
      isStreaming: true,
    );
  }

  bool get isUser => role == 'user';
  bool get isAssistant => role == 'assistant';
}
