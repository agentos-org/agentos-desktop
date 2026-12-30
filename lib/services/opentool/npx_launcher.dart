import 'dart:async';
import 'dart:io';

import '../mcp/mcp_probe_child.dart';
import 'windows_mcp_job.dart';

class NpxLaunchException implements Exception {
  const NpxLaunchException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => '$code: $message';
}

/// Runs `npx` for Hub Skill installs. MCP Job-based Windows probing lives in
/// [startNpxForMcpJobProbe] and must not be used for Skill installation.
class NpxLauncher {
  const NpxLauncher({this.timeout = const Duration(seconds: 120)});

  final Duration timeout;

  Future<String> resolveNpxExecutable() async {
    if (Platform.isWindows) {
      final cmd = await _firstExecutableLine(
        () => Process.run('where', ['npx.cmd'], runInShell: true),
      );
      if (cmd != null) return cmd;
      final plain = await _firstExecutableLine(
        () => Process.run('where', ['npx'], runInShell: true),
      );
      if (plain != null) return plain;
    } else {
      final resolved = await _firstExecutableLine(
        () => Process.run('which', ['npx']),
      );
      if (resolved != null) return resolved;
    }
    throw const NpxLaunchException(
      'NPX_NOT_FOUND',
      'npx was not found on PATH',
    );
  }

  /// [installArgv] is the Hub-provided argv including the leading `npx` token.
  Future<int> runSkillInstallArgv(List<String> installArgv) async {
    if (installArgv.length < 2 || installArgv.first != 'npx') {
      throw const NpxLaunchException(
        'NPX_INVALID_ARGV',
        'installArgv must start with npx',
      );
    }
    final executable = await resolveNpxExecutable();
    final args = installArgv.sublist(1);
    final process = await Process.start(
      executable,
      args,
      runInShell: Platform.isWindows,
    );
    try {
      return await process.exitCode.timeout(
        timeout,
        onTimeout: () {
          process.kill(ProcessSignal.sigterm);
          throw const NpxLaunchException(
            'NPX_TIMEOUT',
            'npx install timed out',
          );
        },
      );
    } on NpxLaunchException {
      rethrow;
    } catch (error) {
      process.kill(ProcessSignal.sigterm);
      throw NpxLaunchException('NPX_FAILED', '$error');
    }
  }

  /// MCP probe: `cmd.exe /c npx …` on Windows with Job; direct `npx` elsewhere.
  /// Skill installs must use [runSkillInstallArgv] instead.
  Future<McpProbeChild> startNpxForMcpJobProbe(
    List<String> installArgv, {
    Map<String, String>? environment,
  }) async {
    if (installArgv.length < 2 || installArgv.first != 'npx') {
      throw const NpxLaunchException(
        'NPX_INVALID_ARGV',
        'installArgv must start with npx',
      );
    }
    final npx = await resolveNpxExecutable();
    final args = installArgv.sublist(1);
    final env = <String, String>{
      ...Platform.environment,
      if (environment != null) ...environment,
    };

    if (Platform.isWindows) {
      final job = WindowsMcpJob();
      final process = await Process.start(
        'cmd.exe',
        ['/c', npx, ...args],
        environment: env.isEmpty ? null : env,
        runInShell: false,
      );
      job.attachToDartProcess(process);
      return ProcessMcpProbeChild(process, job: job);
    }

    final process = await Process.start(
      npx,
      args,
      environment: env.isEmpty ? null : env,
      runInShell: false,
    );
    return ProcessMcpProbeChild(process);
  }

  Future<String?> _firstExecutableLine(
    Future<ProcessResult> Function() run,
  ) async {
    try {
      final result = await run();
      if (result.exitCode != 0) return null;
      for (final raw in result.stdout.toString().split(RegExp(r'\r?\n'))) {
        final line = raw.trim();
        if (line.isNotEmpty) return line;
      }
    } catch (_) {}
    return null;
  }
}
