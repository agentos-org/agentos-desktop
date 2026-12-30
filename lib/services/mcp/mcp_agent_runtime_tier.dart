/// agentos-api MCP session runtime tier (see docs/hub_mcp_+_desktop_mcp.md §3-C-1).
///
/// Audit (2025-12): the API contract and the [OpenSpec] model declare `mcpStdio` / `mcpHttp`, but
/// `agentos-api/lib` and the bundled `agentos-harness` contain no in-session implementation that starts MCP by protocol and
/// completes `tools/list` -> tier **B**.
enum McpAgentRuntimeTier {
  /// MCP can be connected by openSpec and its tools used within a session.
  a,

  /// Only the Agent config is persisted; the runtime is not wired to MCP yet.
  b,
}

abstract final class McpAgentRuntimeTierGate {
  static const McpAgentRuntimeTier current = McpAgentRuntimeTier.b;

  static bool get sessionMcpToolsAvailable => current == McpAgentRuntimeTier.a;
}