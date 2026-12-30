// Agent data model
import 'package:get/get.dart';
import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;

/// Protocol type constants
class Protocol {
  static const String openapi = 'openapi';
  static const String jsonrpcHttp = 'jsonrpcHttp';
  static const String opentool = 'opentool';
  static const String mcpStdio = 'mcpStdio';
  static const String mcpHttp = 'mcpHttp';

  /// Get the protocol display name
  static String getDisplayName(String protocol) {
    switch (protocol) {
      case openapi:
        return 'OpenAPI';
      case jsonrpcHttp:
        return 'JSON-RPC HTTP';
      case opentool:
        return 'OpenTool';
      case mcpStdio:
        return 'MCP Stdio';
      case mcpHttp:
        return 'MCP HTTP';
      default:
        return protocol;
    }
  }

  /// Get the list of all protocols
  static List<String> get all => [openapi, mcpStdio, mcpHttp, opentool, jsonrpcHttp];
}

/// Pipeline strategy type constants
class PipelineStrategyType {
  static const String parallel = 'parallel';
  static const String serial = 'serial';
  static const String reject = 'reject';

  /// Get the strategy display name
  static String getDisplayName(String strategy) {
    switch (strategy) {
      case parallel:
        return 'parallelMode'.tr;
      case serial:
        return 'serialMode'.tr;
      case reject:
        return 'rejectMode'.tr;
      default:
        return strategy;
    }
  }

  /// Get the list of all strategies
  static List<String> get all => [parallel, serial, reject];

  /// Get the tool pipeline strategy list (parallel and serial only)
  static List<String> get toolStrategies => [parallel, serial];
}

/// API Key type
class ApiKeyType {
  static const String header = 'header';
  static const String query = 'query';
  static const String bearer = 'bearer';
}

/// API Key configuration
class ApiKeyConfig {
  final String type;
  final String apiKey;

  ApiKeyConfig({
    required this.type,
    required this.apiKey,
  });

  factory ApiKeyConfig.fromJson(Map<String, dynamic> json) {
    return ApiKeyConfig(
      type: json['type'] as String? ?? ApiKeyType.bearer,
      apiKey: json['apiKey'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'type': type,
        'apiKey': apiKey,
      };
}

/// OpenSpec configuration (tool specification)
class OpenSpecConfig {
  final String openSpec;
  final String protocol;
  final String? serverUrl;
  final ApiKeyConfig? apiKey;

  OpenSpecConfig({
    required this.openSpec,
    required this.protocol,
    this.serverUrl,
    this.apiKey,
  });

  factory OpenSpecConfig.fromJson(Map<String, dynamic> json) {
    return OpenSpecConfig(
      openSpec: json['openSpec'] as String? ?? '',
      protocol: json['protocol'] as String? ?? Protocol.mcpStdio,
      serverUrl: json['serverUrl'] as String?,
      apiKey: json['apiKey'] != null
          ? ApiKeyConfig.fromJson(json['apiKey'] as Map<String, dynamic>)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'openSpec': openSpec,
        'protocol': protocol,
        if (serverUrl != null) 'serverUrl': serverUrl,
        if (apiKey != null) 'apiKey': apiKey!.toJson(),
      };

  OpenSpecConfig copyWith({
    String? openSpec,
    String? protocol,
    String? serverUrl,
    ApiKeyConfig? apiKey,
  }) {
    return OpenSpecConfig(
      openSpec: openSpec ?? this.openSpec,
      protocol: protocol ?? this.protocol,
      serverUrl: serverUrl ?? this.serverUrl,
      apiKey: apiKey ?? this.apiKey,
    );
  }

  /// Parse the tool name from a JSON string
  String get toolName {
    try {
      final Map<String, dynamic> json = _parseJson(openSpec);
      // Try to get the name from different formats
      return json['name'] as String? ??
          json['info']?['title'] as String? ??
          json['command'] as String? ??
          'unnamedTool'.tr;
    } catch (_) {
      return 'unnamedTool'.tr;
    }
  }

  /// Parse the tool description from a JSON string
  String get toolDescription {
    try {
      final Map<String, dynamic> json = _parseJson(openSpec);
      return json['description'] as String? ??
          json['info']?['description'] as String? ??
          '';
    } catch (_) {
      return '';
    }
  }

  Map<String, dynamic> _parseJson(String jsonStr) {
    try {
      return Map<String, dynamic>.from(
        (jsonStr.startsWith('{') ? jsonStr : '{}') as dynamic,
      );
    } catch (_) {
      return {};
    }
  }
}

/// LLM Provider type constants
///
/// Kept consistent with liteagent_server: the server only supports openai and lite_oneapi.
class LLMProviderType {
  static const String openai = 'openai';
  static const String liteOneApi = 'lite_oneapi';

  /// List of providers allowed by the server
  static List<String> get all => [openai, liteOneApi];

  static String getDisplayName(String provider) {
    switch (provider) {
      case openai:
        return 'OpenAI';
      case liteOneApi:
        return 'LiteOneAPI';
      default:
        return provider;
    }
  }
}

/// lite_oneapi upstream adapter type constants
///
/// The values are the adapters lite_oneapi really supports (openai/deepseek/glm/kimi/mimo/minimax/qwen),
/// and display names are delegated to [ModelProvider].
///
/// Note: `OpenAI Compatible` among the model providers ([ModelProvider.openaiCompatible])
/// is not a standalone adapter, and is folded back to `openai` by [ModelProvider.adapter] when sending requests,
/// so it is **not** listed here as a selectable adapter.
class LiteOneApiAdapter {
  static const String openai = ModelProvider.openai;
  static const String deepseek = ModelProvider.deepseek;
  static const String glm = ModelProvider.glm;
  static const String kimi = ModelProvider.kimi;
  static const String mimo = ModelProvider.mimo;
  static const String minimax = ModelProvider.minimax;
  static const String qwen = ModelProvider.qwen;

  /// List of adapters lite_oneapi really supports (excluding `openai_compatible`).
  static const List<String> all = [
    openai,
    deepseek,
    glm,
    kimi,
    mimo,
    minimax,
    qwen,
  ];

  static String getDisplayName(String adapter) =>
      ModelProvider.displayName(adapter);
}

/// LLM configuration
class LLMConfig {
  /// LLM provider used by the server.
  ///
  /// Per requirement b: when agentos_desktop uses liteagent it is always `lite_oneapi`,
  /// and `provider=openai` is no longer sent. Upstream vendors are distinguished through [adapter].
  final String provider;
  final String baseUrl;
  final String apiKey;
  final String model;

  /// When provider=lite_oneapi, specifies the upstream protocol/vendor adapter.
  final String? adapter;
  final double temperature;
  final int maxTokens;
  final double topP;
  final bool supportsToolCalling;
  final bool supportsDeepThinking;

  LLMConfig({
    this.provider = LLMProviderType.liteOneApi,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    this.adapter,
    this.temperature = 0.7,
    this.maxTokens = 4096,
    this.topP = 1.0,
    this.supportsToolCalling = true,
    this.supportsDeepThinking = false,
  });

  factory LLMConfig.fromJson(Map<String, dynamic> json) {
    return LLMConfig(
      provider: (json['provider'] as String?)?.trim().isNotEmpty == true
          ? (json['provider'] as String)
          : LLMProviderType.liteOneApi,
      baseUrl: json['baseUrl'] as String? ?? '',
      apiKey: json['apiKey'] as String? ?? '',
      model: json['model'] as String? ?? '',
      adapter: (json['adapter'] as String?)?.trim().isNotEmpty == true
          ? (json['adapter'] as String)
          : null,
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0.7,
      maxTokens: json['maxTokens'] as int? ?? 4096,
      topP: (json['topP'] as num?)?.toDouble() ?? 1.0,
      supportsToolCalling: json['supportsToolCalling'] as bool? ?? true,
      supportsDeepThinking: json['supportsDeepThinking'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'provider': provider,
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
        // adapter is only sent when it is lite_oneapi and has a value
        if (provider == LLMProviderType.liteOneApi &&
            adapter != null &&
            adapter!.isNotEmpty)
          'adapter': adapter,
        'temperature': temperature,
        'maxTokens': maxTokens,
        'topP': topP,
        'supportsToolCalling': supportsToolCalling,
        'supportsDeepThinking': supportsDeepThinking,
      };

  LLMConfig copyWith({
    String? provider,
    String? baseUrl,
    String? apiKey,
    String? model,
    String? adapter,
    double? temperature,
    int? maxTokens,
    double? topP,
    bool? supportsToolCalling,
    bool? supportsDeepThinking,
  }) {
    return LLMConfig(
      provider: provider ?? this.provider,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      adapter: adapter ?? this.adapter,
      temperature: temperature ?? this.temperature,
      maxTokens: maxTokens ?? this.maxTokens,
      topP: topP ?? this.topP,
      supportsToolCalling: supportsToolCalling ?? this.supportsToolCalling,
      supportsDeepThinking: supportsDeepThinking ?? this.supportsDeepThinking,
    );
  }
}

/// Agent capability configuration
class AgentCapability {
  final LLMConfig llmConfig;
  final String systemPrompt;
  final List<OpenSpecConfig>? openSpecList;
  final dynamic callbackOpenTool;
  final List<dynamic>? sessionList;
  final int timeoutSeconds;
  final String taskPipelineStrategy;
  final String? toolPipelineStrategy;
  final bool? auto;
  final bool? enableThinking;

  AgentCapability({
    required this.llmConfig,
    required this.systemPrompt,
    this.openSpecList,
    this.callbackOpenTool,
    this.sessionList,
    this.timeoutSeconds = 3600,
    this.taskPipelineStrategy = PipelineStrategyType.parallel,
    this.toolPipelineStrategy,
    this.auto,
    this.enableThinking,
  });

  factory AgentCapability.fromJson(Map<String, dynamic> json) {
    final llmConfigJson = json['llmConfig'] as Map<String, dynamic>? ?? {};
    final openSpecListJson = json['openSpecList'] as List<dynamic>?;
    // Convert the strategy value to lowercase for consistency
    final taskStrategy = (json['taskPipelineStrategy'] as String?)?.toLowerCase() ?? PipelineStrategyType.parallel;
    final toolStrategy = (json['toolPipelineStrategy'] as String?)?.toLowerCase();
    return AgentCapability(
      llmConfig: LLMConfig.fromJson(llmConfigJson),
      systemPrompt: json['systemPrompt'] as String? ?? '',
      openSpecList: openSpecListJson
          ?.map((e) => OpenSpecConfig.fromJson(e as Map<String, dynamic>))
          .toList(),
      callbackOpenTool: json['callbackOpenTool'],
      sessionList: json['sessionList'] as List<dynamic>?,
      timeoutSeconds: json['timeoutSeconds'] as int? ?? 3600,
      taskPipelineStrategy: taskStrategy,
      toolPipelineStrategy: toolStrategy,
      auto: json['auto'] as bool?,
      enableThinking: json['enableThinking'] as bool?,
    );
  }

  Map<String, dynamic> toJson() => {
        'llmConfig': llmConfig.toJson(),
        'systemPrompt': systemPrompt,
        if (openSpecList != null && openSpecList!.isNotEmpty)
          'openSpecList': openSpecList!.map((e) => e.toJson()).toList(),
        if (callbackOpenTool != null) 'callbackOpenTool': callbackOpenTool,
        if (sessionList != null) 'sessionList': sessionList,
        'timeoutSeconds': timeoutSeconds,
        'taskPipelineStrategy': taskPipelineStrategy,
        if (toolPipelineStrategy != null) 'toolPipelineStrategy': toolPipelineStrategy,
        if (auto != null) 'auto': auto,
        if (enableThinking != null) 'enableThinking': enableThinking,
      };

  AgentCapability copyWith({
    LLMConfig? llmConfig,
    String? systemPrompt,
    List<OpenSpecConfig>? openSpecList,
    dynamic callbackOpenTool,
    List<dynamic>? sessionList,
    int? timeoutSeconds,
    String? taskPipelineStrategy,
    String? toolPipelineStrategy,
    bool? auto,
    bool? enableThinking,
    bool clearOpenSpecList = false,
  }) {
    return AgentCapability(
      llmConfig: llmConfig ?? this.llmConfig,
      systemPrompt: systemPrompt ?? this.systemPrompt,
      openSpecList: clearOpenSpecList ? null : (openSpecList ?? this.openSpecList),
      callbackOpenTool: callbackOpenTool ?? this.callbackOpenTool,
      sessionList: sessionList ?? this.sessionList,
      timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
      taskPipelineStrategy: taskPipelineStrategy ?? this.taskPipelineStrategy,
      toolPipelineStrategy: toolPipelineStrategy ?? this.toolPipelineStrategy,
      auto: auto ?? this.auto,
      enableThinking: enableThinking ?? this.enableThinking,
    );
  }

  /// Get the number of tools
  int get toolCount => openSpecList?.length ?? 0;

  /// Whether tools are configured
  bool get hasTools => openSpecList != null && openSpecList!.isNotEmpty;
}

/// Agent information
class AgentInfo {
  final String agentId;
  String name;
  AgentCapability capability;
  List<String>? subAgentList; // List of sub-Agent IDs
  DateTime? createTime;
  DateTime? updateTime;

  AgentInfo({
    required this.agentId,
    required this.name,
    required this.capability,
    this.subAgentList,
    this.createTime,
    this.updateTime,
  });

  factory AgentInfo.fromJson(Map<String, dynamic> json) {
    final capabilityJson = json['capability'] as Map<String, dynamic>? ?? {};
    final subAgentListJson = json['subAgentList'] as List<dynamic>?;
    return AgentInfo(
      agentId: json['agentId'] as String? ?? '',
      name: json['name'] as String? ?? 'unnamedAgent'.tr,
      capability: AgentCapability.fromJson(capabilityJson),
      subAgentList: subAgentListJson
          ?.map((e) => (e is Map<String, dynamic>) ? (e['agentId'] as String? ?? '') : '')
          .where((id) => id.isNotEmpty)
          .toList(),
      createTime: json['createTime'] != null ? DateTime.parse(json['createTime'] as String) : null,
      updateTime: json['updateTime'] != null ? DateTime.parse(json['updateTime'] as String) : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'agentId': agentId,
        'name': name,
        'capability': capability.toJson(),
        if (subAgentList != null && subAgentList!.isNotEmpty)
          'subAgentList': subAgentList!.map((id) => {'agentId': id}).toList(),
        if (createTime != null) 'createTime': createTime!.toIso8601String(),
        if (updateTime != null) 'updateTime': updateTime!.toIso8601String(),
      };

  /// JSON used to create/update an Agent (without agentId and time fields)
  Map<String, dynamic> toCreateJson() => {
        'name': name,
        'capability': capability.toJson(),
        if (subAgentList != null && subAgentList!.isNotEmpty)
          'subAgentList': subAgentList!.map((id) => {'agentId': id}).toList(),
      };

  /// Get the system prompt
  String get systemPrompt => capability.systemPrompt;

  /// Get the LLM configuration
  LLMConfig get llmConfig => capability.llmConfig;

  /// Get the model name
  String get modelName => capability.llmConfig.model;
}
