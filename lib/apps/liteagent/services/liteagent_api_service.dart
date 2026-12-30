import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:agentos_runtime/agentos_runtime.dart';
import 'package:http/http.dart' as http;
import '../models/agent_model.dart';
import '../models/session_model.dart';
import '../models/message_model.dart';

/// LiteAgent API service
class LiteAgentApiService {
  static LiteAgentApiService? _instance;
  static LiteAgentApiService get instance => _instance ??= LiteAgentApiService._();

  LiteAgentApiService._();

  /// API base address
  String get apiBaseUrl => '${ApiConfig.getInternalUrl(AgentServerService.instance.currentPort)}/api/v1';

  /// Get the JSON request headers
  Map<String, String> get jsonHeaders => {
        HttpHeaders.contentTypeHeader: 'application/json',
        HttpHeaders.acceptHeader: 'application/json',
      };

  // ============ Agent management APIs ============

  /// Get the Agent list
  Future<List<AgentInfo>> listAgents() async {
    try {
      final response = await http
          .get(Uri.parse('$apiBaseUrl/agent/list'))
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        return data.map((json) => AgentInfo.fromJson(json)).toList();
      }
      throw Exception('Failed to fetch Agent list: ${response.statusCode}');
    } catch (e) {
      throw Exception('Failed to fetch Agent list: $e');
    }
  }

  /// Get a single Agent
  Future<AgentInfo?> getAgent(String agentId) async {
    try {
      final response = await http
          .get(Uri.parse('$apiBaseUrl/agent?agentId=$agentId'))
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        return AgentInfo.fromJson(jsonDecode(response.body));
      } else if (response.statusCode == 404) {
        return null;
      }
      throw Exception('Failed to fetch Agent: ${response.statusCode}');
    } catch (e) {
      throw Exception('Failed to fetch Agent: $e');
    }
  }

  /// Create an Agent
  Future<String?> createAgent(AgentInfo agent) async {
    try {
      final response = await http
          .post(
            Uri.parse('$apiBaseUrl/agent/create'),
            headers: jsonHeaders,
            body: jsonEncode(agent.toCreateJson()),
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['agentId'] as String?;
      }
      throw Exception('Failed to create Agent: ${response.body}');
    } catch (e) {
      throw Exception('Failed to create Agent: $e');
    }
  }

  /// Update an Agent
  Future<bool> updateAgent(AgentInfo agent) async {
    try {
      final response = await http
          .post(
            Uri.parse('$apiBaseUrl/agent/update?agentId=${agent.agentId}'),
            headers: jsonHeaders,
            body: jsonEncode(agent.toCreateJson()),
          )
          .timeout(const Duration(seconds: 10));

      return response.statusCode == 200;
    } catch (e) {
      throw Exception('Failed to update Agent: $e');
    }
  }

  /// Delete an Agent
  Future<bool> deleteAgent(String agentId) async {
    try {
      final response = await http
          .get(Uri.parse('$apiBaseUrl/agent/delete?agentId=$agentId'))
          .timeout(const Duration(seconds: 10));

      return response.statusCode == 200;
    } catch (e) {
      throw Exception('Failed to delete Agent: $e');
    }
  }

  // ============ Session management APIs ============

  /// Get the list of Sessions associated with an Agent
  Future<List<SessionInfo>> listSessions(String agentId) async {
    try {
      final response = await http
          .get(Uri.parse('$apiBaseUrl/session/list?agentId=$agentId'))
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        return data.map((json) => SessionInfo.fromJson(json)).toList();
      }
      throw Exception('Failed to fetch Session list: ${response.statusCode}');
    } catch (e) {
      throw Exception('Failed to fetch Session list: $e');
    }
  }

  /// Initialize a session (through agentId)
  Future<SessionDto?> initSessionByAgentId(String agentId) async {
    try {
      final response = await http
          .post(
            Uri.parse('$apiBaseUrl/initSession?agentId=$agentId'),
            headers: jsonHeaders,
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        return SessionDto.fromJson(jsonDecode(response.body));
      }
      throw Exception('Failed to initialize session: ${response.body}');
    } catch (e) {
      throw Exception('Failed to initialize session: $e');
    }
  }

  /// Initialize a session (through Capability, for the Multi-Agent scenario)
  Future<SessionDto?> initSessionByCapability(Map<String, dynamic> capabilityJson) async {
    try {
      final response = await http
          .post(
            Uri.parse('$apiBaseUrl/initSession'),
            headers: jsonHeaders,
            body: jsonEncode(capabilityJson),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        return SessionDto.fromJson(jsonDecode(response.body));
      }
      throw Exception('Failed to initialize session: ${response.body}');
    } catch (e) {
      throw Exception('Failed to initialize session: $e');
    }
  }

  /// Get the session history messages
  Future<List<AgentMessage>> getHistory(String sessionId) async {
    try {
      final response = await http
          .get(Uri.parse('$apiBaseUrl/history?sessionId=$sessionId'))
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        return data.map((json) => AgentMessage.fromJson(json)).toList();
      } else if (response.statusCode == 404) {
        return [];
      }
      throw Exception('Failed to fetch message history: ${response.statusCode}');
    } catch (e) {
      throw Exception('Failed to fetch message history: $e');
    }
  }

  /// Stop a session
  Future<bool> stopSession(String sessionId, {String? taskId}) async {
    try {
      String url = '$apiBaseUrl/stop?sessionId=$sessionId';
      if (taskId != null) {
        url += '&taskId=$taskId';
      }
      final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Clear a session
  Future<bool> clearSession(String sessionId) async {
    try {
      final response = await http
          .get(Uri.parse('$apiBaseUrl/clear?sessionId=$sessionId'))
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  // ============ Chat APIs ============

  /// Send a message (returns an SSE stream)
  Future<Stream<String>> chat(String sessionId, UserTask userTask) async {
    final url = '$apiBaseUrl/chat?sessionId=$sessionId';

    try {
      final httpClient = HttpClient();
      final request = await httpClient.postUrl(Uri.parse(url));

      request.headers.add(HttpHeaders.acceptHeader, 'text/event-stream');
      request.headers.add(HttpHeaders.contentTypeHeader, 'application/json');

      request.add(utf8.encode(jsonEncode(userTask.toJson())));

      final response = await request.close();
      return response.transform(utf8.decoder);
    } catch (e) {
      throw Exception('Failed to send message: $e');
    }
  }

  /// Subscribe to session messages (SSE stream)
  Future<Stream<String>> subscribeSession(String sessionId) async {
    final url = '$apiBaseUrl/session/subscribe?sessionId=$sessionId';

    try {
      final httpClient = HttpClient();
      final request = await httpClient.getUrl(Uri.parse(url));

      request.headers.add(HttpHeaders.acceptHeader, 'text/event-stream');

      final response = await request.close();
      return response.transform(utf8.decoder);
    } catch (e) {
      throw Exception('Failed to subscribe to session: $e');
    }
  }

  // ============ Utility methods ============

  /// Parse SSE data
  static List<SSEEvent> parseSSEData(String data) {
    final events = <SSEEvent>[];
    final eventRegex = RegExp(r'event:(\w+)\ndata:(.*?)\n\n', dotAll: true);
    final matches = eventRegex.allMatches(data);

    for (var match in matches) {
      final eventName = match.group(1);
      final eventData = match.group(2);

      if (eventName != null && eventData != null) {
        events.add(SSEEvent(event: eventName, data: eventData));
      }
    }

    return events;
  }
}

/// SSE event
class SSEEvent {
  final String event;
  final String data;

  SSEEvent({required this.event, required this.data});

  /// Parse the data as JSON
  Map<String, dynamic>? parseJson() {
    try {
      return jsonDecode(data);
    } catch (e) {
      return null;
    }
  }

  /// Whether it is a message event
  bool get isMessage => event == 'message';

  /// Whether it is a chunk event
  bool get isChunk => event == 'chunk';

  /// Whether it is a function call event
  bool get isFunctionCall => event == 'function_call';
}

/// SSE event type
class SSEEventType {
  static const String message = 'message';
  static const String chunk = 'chunk';
  static const String functionCall = 'function_call';
}
