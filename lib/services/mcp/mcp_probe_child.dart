import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../opentool/windows_mcp_job.dart';

/// Stdio child process used only for MCP probe; disposed after handshake.
abstract class McpProbeChild {
  Stream<List<int>> get stdoutStream;

  Stream<List<int>> get stderrStream;

  void writeToStdin(List<int> bytes);

  Future<void> dispose();
}

final class ProcessMcpProbeChild implements McpProbeChild {
  ProcessMcpProbeChild(this._process, {WindowsMcpJob? job}) : _job = job;

  final Process _process;
  final WindowsMcpJob? _job;

  @override
  Stream<List<int>> get stdoutStream => _process.stdout;

  @override
  Stream<List<int>> get stderrStream => _process.stderr;

  @override
  void writeToStdin(List<int> bytes) {
    _process.stdin.add(bytes);
  }

  @override
  Future<void> dispose() async {
    try {
      await _process.stdin.close();
    } catch (_) {}
    _process.kill(ProcessSignal.sigterm);
    try {
      await _process.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () {
          _process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
    } catch (_) {
      _process.kill(ProcessSignal.sigkill);
    }
    _job?.close();
  }
}