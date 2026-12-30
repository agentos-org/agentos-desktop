/// Outcome of a one-shot MCP connectivity probe (initialize + tools/list).
enum McpProbeStatus {
  idle,
  probing,
  connected,
  needsCredentials,
  failed,
}

class McpProbeResult {
  const McpProbeResult._({
    required this.status,
    this.toolNames = const [],
    this.message,
  });

  const McpProbeResult.connected({required List<String> toolNames})
    : this._(status: McpProbeStatus.connected, toolNames: toolNames);

  const McpProbeResult.needsCredentials({String? message})
    : this._(
        status: McpProbeStatus.needsCredentials,
        message: message ?? 'HTTP 401',
      );

  const McpProbeResult.failed(String message)
    : this._(status: McpProbeStatus.failed, message: message);

  final McpProbeStatus status;
  final List<String> toolNames;
  final String? message;

  bool get isSuccess => status == McpProbeStatus.connected;
}

/// Per-instance probe state shown in the MCP Tab.
class McpProbeUiState {
  const McpProbeUiState({
    this.status = McpProbeStatus.idle,
    this.toolNames = const [],
    this.message,
  });

  final McpProbeStatus status;
  final List<String> toolNames;
  final String? message;

  factory McpProbeUiState.fromResult(McpProbeResult result) => McpProbeUiState(
    status: result.status,
    toolNames: result.toolNames,
    message: result.message,
  );

  bool get isProbing => status == McpProbeStatus.probing;
}