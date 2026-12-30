import 'package:agentos_runtime/agentos_runtime.dart' hide RuntimeTrString;
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/mcp/mcp_agent_runtime_tier.dart';
import '../../liteagent/models/agent_model.dart';
import '../../liteagent/services/liteagent_api_service.dart';

/// Pick a LiteAgent and return its [agentId], or null if cancelled.
Future<String?> showMcpLiteAgentExportDialog(BuildContext context) async {
  if (!AgentServerService.instance.isRunning) {
    return null;
  }
  final agents = await LiteAgentApiService.instance.listAgents();
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (ctx) => _McpLiteAgentExportDialog(agents: agents),
  );
}

class _McpLiteAgentExportDialog extends StatelessWidget {
  const _McpLiteAgentExportDialog({required this.agents});

  final List<AgentInfo> agents;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tierB = !McpAgentRuntimeTierGate.sessionMcpToolsAvailable;
    return AlertDialog(
      title: Text('mcpExportSelectAgent'.tr),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tierB)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'mcpExportTierBHint'.tr,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? Colors.white60 : Colors.grey.shade700,
                  ),
                ),
              ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: agents.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                  final agent = agents[index];
                  final toolCount = agent.capability.openSpecList?.length ?? 0;
                  return ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(
                        color: isDark ? Colors.white12 : Colors.grey.shade300,
                      ),
                    ),
                    title: Text(agent.name),
                    subtitle: Text(
                      'mcpExportAgentToolCount'.trParams({
                        'count': '$toolCount',
                      }),
                      style: const TextStyle(fontSize: 12),
                    ),
                    onTap: () => Navigator.of(context).pop(agent.agentId),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('cancel'.tr),
        ),
      ],
    );
  }
}
